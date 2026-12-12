package org.ehviewer.mobile

import android.app.Application
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.SystemClock
import androidx.work.BackoffPolicy
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.ForegroundInfo
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkInfo
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import coil.ImageLoader
import coil.ImageLoaderFactory
import coil.disk.DiskCache
import coil.memory.MemoryCache
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.channels.Channel as CoroutineChannel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File
import java.util.Locale
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

private const val DOWNLOAD_CHANNEL_ID = "catviewer_downloads"
private const val DOWNLOAD_NOTIFICATION_ID = 1001

internal fun effectiveDownloadParallelism(quality: PictureQuality, configured: Int): Int = when (quality) {
    PictureQuality.Standard -> configured.coerceIn(1, 8)
    PictureQuality.Preferred -> configured.coerceIn(1, 2)
    PictureQuality.Original -> 1
}

internal fun isRetryableDownloadError(error: Throwable): Boolean {
    if (error is CancellationException) return false
    val msg = error.message.orEmpty()
    if (error is ReaderFailure) {
        if ("配额" in msg || "登录" in msg || "找不到" in msg || "页数" in msg || "原图链接" in msg || "拒绝访问" in msg) {
            return false
        }
        return "超时" in msg || "网络" in msg || "无法解析" in msg || "频繁" in msg || "HTTP 5" in msg
    }
    return error is java.io.IOException
}

internal fun formatTransferRate(bytesPerSec: Long): String = when {
    bytesPerSec <= 0L -> ""
    bytesPerSec < 1024L -> "$bytesPerSec B/s"
    bytesPerSec < 1024L * 1024L -> "%.0f KB/s".format(Locale.ROOT, bytesPerSec / 1024.0)
    else -> "%.1f MB/s".format(Locale.ROOT, bytesPerSec / (1024.0 * 1024.0))
}

internal data class WorkCandidate(val state: WorkInfo.State, val enqueuedAt: Long)

internal fun selectPreferredWorkIndex(candidates: List<WorkCandidate>): Int {
    if (candidates.isEmpty()) return -1
    return candidates.indices.maxWith(
        compareBy<Int>(
            { workActiveRank(candidates[it].state) },
            { candidates[it].enqueuedAt },
            { workFinishedTieBreak(candidates[it].state) }
        )
    )
}

private fun workActiveRank(state: WorkInfo.State): Int = when (state) {
    WorkInfo.State.RUNNING -> 3
    WorkInfo.State.ENQUEUED, WorkInfo.State.BLOCKED -> 2
    else -> 1
}

private fun workFinishedTieBreak(state: WorkInfo.State): Int = when (state) {
    WorkInfo.State.SUCCEEDED -> 3
    WorkInfo.State.FAILED -> 2
    else -> 1
}

class ReaderApplication : Application(), ImageLoaderFactory {
    val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    val preferences by lazy { PreferencesStore(this) }
    val sessions by lazy { SessionStore(this) }
    val library by lazy { LibraryStore(this) }
    val downloads by lazy { DownloadStore(this) }
    val network by lazy { Network(preferences, sessions) }
    val repository by lazy { GalleryRepository(this, preferences, sessions, network, downloads) }
    val updater by lazy { AppUpdater(this, network) }
    val transfer by lazy { DownloadQueue(this) }

    @Volatile private var startupSnapshot: Pair<CatalogRequest, Deferred<CatalogSnapshot?>>? = null

    override fun onCreate() {
        super.onCreate()
        // Move all startup disk/keystore/DNS initialization off the Main Thread immediately.
        sessions.preload(appScope)
        library.preload(appScope)
        downloads.preload(appScope)
        val initialSite = preferences.state.value.site
        val initialRequest = CatalogRequest(initialSite, Channel.Latest)
        startupSnapshot = initialRequest to appScope.async(Dispatchers.IO) {
            runCatching { repository.catalogSnapshot(initialRequest.url()) }.getOrNull()
        }
        appScope.launch(Dispatchers.IO) {
            network.prewarm(initialSite)
        }
    }

    suspend fun consumeStartupSnapshot(request: CatalogRequest): CatalogSnapshot? {
        val pending = startupSnapshot ?: return null
        if (pending.first != request) return null
        startupSnapshot = null
        return pending.second.await()
    }

    override fun newImageLoader(): ImageLoader = ImageLoader.Builder(this)
        .callFactory { okhttp3.Call.Factory { request -> network.covers().newCall(request) } }
        .memoryCache {
            MemoryCache.Builder(this)
                .maxSizePercent(0.30)
                .build()
        }
        .diskCache {
            DiskCache.Builder()
                .directory(File(cacheDir, "coil_covers"))
                .maxSizeBytes(160L * 1024 * 1024)
                .build()
        }
        .allowHardware(true)
        .allowRgb565(true)
        .respectCacheHeaders(false)
        .crossfade(false)
        .build()
}

class DownloadQueue(private val app: ReaderApplication) {
    private val manager = WorkManager.getInstance(app)
    private val locks = List(32) { Mutex() }
    // Run one gallery at full multi-thread speed at a time so each finishes fast and shares one clean notification.
    internal val activeGate = Semaphore(1)

    val work: Flow<Map<String, WorkInfo>> = manager.getWorkInfosByTagFlow(TAG).map { list ->
        list.flatMap { info -> info.tags.filter { it.startsWith(PREFIX) }.map { it.removePrefix(PREFIX) to info } }
            .groupBy({ it.first }, { it.second }).mapValues { (_, works) ->
                val candidates = works.map { info ->
                    val ts = info.tags.firstNotNullOfOrNull { tag ->
                        if (tag.startsWith(TS_PREFIX)) tag.removePrefix(TS_PREFIX).toLongOrNull() else null
                    } ?: 0L
                    WorkCandidate(info.state, ts)
                }
                works[selectPreferredWorkIndex(candidates)]
            }
    }

    fun enqueue(record: DownloadRecord) {
        app.downloads.add(record)
        val key = record.gallery.key
        val networkType = if (app.preferences.state.value.wifiOnlyDownload) {
            NetworkType.UNMETERED
        } else {
            NetworkType.CONNECTED
        }
        val request = OneTimeWorkRequestBuilder<DownloadWorker>()
            .setInputData(workDataOf("gallery" to key))
            .setConstraints(Constraints.Builder().setRequiredNetworkType(networkType).build())
            .setBackoffCriteria(BackoffPolicy.EXPONENTIAL, 15, TimeUnit.SECONDS)
            .addTag(TAG)
            .addTag(PREFIX + key)
            .addTag(TS_PREFIX + System.currentTimeMillis())
            .build()
        manager.enqueueUniqueWork(PREFIX + key, ExistingWorkPolicy.KEEP, request)
    }

    fun pause(key: String) {
        manager.cancelUniqueWork(PREFIX + key)
    }

    suspend fun remove(record: DownloadRecord) = withContext(Dispatchers.IO) {
        manager.cancelUniqueWork(PREFIX + record.gallery.key).result.get()
        lock(record.gallery.key).withLock { app.downloads.remove(record) }
    }

    fun lock(key: String) = locks[stripe(key, locks.size)]

    companion object {
        private const val TAG = "offline-download"
        private const val PREFIX = "gallery-download:"
        private const val TS_PREFIX = "gallery-ts:"
    }
}

private class RollingRateMeter(private val windowMs: Long = 2_500L) {
    private val samples = ArrayDeque<Pair<Long, Long>>()
    private var totalBytes = 0L

    @Synchronized
    fun record(bytes: Long, nowMs: Long = SystemClock.elapsedRealtime()): Long {
        if (bytes > 0L) {
            samples.addLast(nowMs to bytes)
            totalBytes += bytes
        }
        val cutoff = nowMs - windowMs
        while (samples.isNotEmpty() && samples.first().first < cutoff) {
            totalBytes -= samples.removeFirst().second
        }
        if (samples.isEmpty() || totalBytes <= 0L) return 0L
        val elapsedMs = (nowMs - samples.first().first).coerceAtLeast(350L)
        return (totalBytes * 1000L) / elapsedMs
    }
}

private fun ensureDownloadNotificationChannel(context: Context) {
    val manager = context.getSystemService(NotificationManager::class.java) ?: return
    if (manager.getNotificationChannel(DOWNLOAD_CHANNEL_ID) != null) return
    val channel = NotificationChannel(
        DOWNLOAD_CHANNEL_ID,
        "离线下载进度",
        NotificationManager.IMPORTANCE_LOW
    ).apply {
        description = "仅在存在下载任务时显示进度，无任务时自动关闭"
        setShowBadge(false)
        enableLights(false)
        enableVibration(false)
    }
    manager.createNotificationChannel(channel)
}

private fun buildDownloadForegroundInfo(
    context: Context,
    title: String,
    completed: Int,
    total: Int,
    bytesPerSec: Long
): ForegroundInfo {
    ensureDownloadNotificationChannel(context)
    val openIntent = Intent(context, MainActivity::class.java)
        .putExtra(EXTRA_OPEN_SECTION, Section.Downloads.name)
        .addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
    val pending = PendingIntent.getActivity(
        context,
        DOWNLOAD_NOTIFICATION_ID,
        openIntent,
        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
    )
    val pct = if (total > 0) (completed * 100 / total).coerceIn(0, 100) else 0
    val rate = formatTransferRate(bytesPerSec)
    val statusLine = buildString {
        append("$completed / $total 页 ($pct%)")
        if (rate.isNotEmpty()) append(" · $rate")
    }
    val notification = Notification.Builder(context, DOWNLOAD_CHANNEL_ID)
        .setSmallIcon(android.R.drawable.stat_sys_download)
        .setContentTitle(title)
        .setContentText(statusLine)
        .setOngoing(true)
        .setOnlyAlertOnce(true)
        .setProgress(total.coerceAtLeast(1), completed.coerceIn(0, total.coerceAtLeast(1)), total <= 0)
        .setContentIntent(pending)
        .build()
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
        ForegroundInfo(DOWNLOAD_NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
    } else {
        ForegroundInfo(DOWNLOAD_NOTIFICATION_ID, notification)
    }
}

class DownloadWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val app = applicationContext as ReaderApplication
        val key = inputData.getString("gallery") ?: return@withContext Result.failure()
        app.sessions.awaitReady()
        app.downloads.awaitReady()

        app.transfer.activeGate.withPermit {
            app.transfer.lock(key).withLock {
                val record = app.downloads.records.value[key] ?: return@withLock Result.failure()
                val gallery = record.gallery
                val total = gallery.pages
                if (total <= 0) return@withLock Result.failure(workDataOf("error" to "站点没有提供画廊页数。"))

                val remaining = (1..total).filterNot { page ->
                    val file = app.downloads.page(gallery, page, record.quality)
                    file.isFile && file.length() > 0L
                }
                val initialDone = total - remaining.size
                if (remaining.isEmpty()) {
                    setProgress(workDataOf("completed" to total, "bytesPerSec" to 0L))
                    return@withLock Result.success()
                }

                // Promote to an on-demand Foreground Service ONLY while pages are actively transferring.
                // WorkManager automatically tears down the service as soon as doWork() returns.
                val foregroundActive = runCatching {
                    setForeground(buildDownloadForegroundInfo(applicationContext, gallery.title, initialDone, total, 0L))
                }.isSuccess

                val completedCount = AtomicInteger(initialDone)
                val progressMutex = Mutex()
                var lastProgressEmit = 0L
                var lastNotifEmit = SystemClock.elapsedRealtime()
                val rateMeter = RollingRateMeter()

                suspend fun emitStatus(bytes: Long, force: Boolean = false) {
                    val rate = rateMeter.record(bytes, SystemClock.elapsedRealtime())
                    progressMutex.withLock {
                        val done = completedCount.get()
                        val now = SystemClock.elapsedRealtime()
                        if (force || now - lastProgressEmit >= 300L) {
                            lastProgressEmit = now
                            setProgress(workDataOf("completed" to done, "bytesPerSec" to rate))
                        }
                        if (foregroundActive && (force || now - lastNotifEmit >= 800L)) {
                            lastNotifEmit = now
                            runCatching {
                                setForeground(
                                    buildDownloadForegroundInfo(applicationContext, gallery.title, done, total, rate)
                                )
                            }
                        }
                    }
                }

                suspend fun downloadPageWithRetry(page: Int): Long {
                    val target = app.downloads.page(gallery, page, record.quality)
                    var lastError: Exception? = null
                    repeat(3) { attempt ->
                        currentCoroutineContext().ensureActive()
                        try {
                            return app.repository.downloadPageTo(gallery, page, record.quality, target)
                        } catch (error: CancellationException) {
                            throw error
                        } catch (error: Exception) {
                            lastError = error
                            if (!isRetryableDownloadError(error) || attempt >= 2) throw error
                            delay(if (attempt == 0) 600L else 1_500L)
                        }
                    }
                    throw requireNotNull(lastError)
                }

                emitStatus(0L, force = true)

                val outcome = readerResult {
                    val parallel = effectiveDownloadParallelism(
                        record.quality,
                        app.preferences.state.value.downloadParallelism
                    )
                    // Pre-warm gallery overview index once before fanning out workers.
                    readerResult { app.repository.detail(gallery, 0) }

                    // Prime showKey on the first page so subsequent workers hit the fast JSON showpage API immediately.
                    val poolPages = if (parallel > 1 && remaining.size > 1) {
                        val firstPage = remaining.first()
                        val bytes = downloadPageWithRetry(firstPage)
                        currentCoroutineContext().ensureActive()
                        completedCount.incrementAndGet()
                        emitStatus(bytes)
                        remaining.drop(1)
                    } else {
                        remaining
                    }

                    if (poolPages.isNotEmpty()) {
                        val queue = CoroutineChannel<Int>(CoroutineChannel.UNLIMITED)
                        poolPages.forEach { queue.trySend(it) }
                        queue.close()
                        val workerCount = minOf(parallel, poolPages.size)
                        coroutineScope {
                            repeat(workerCount) {
                                launch(Dispatchers.IO) {
                                    for (page in queue) {
                                        currentCoroutineContext().ensureActive()
                                        if (page % 16 == 0) {
                                            launch { app.repository.warmPageIndex(gallery, page) }
                                        }
                                        val bytes = downloadPageWithRetry(page)
                                        currentCoroutineContext().ensureActive()
                                        completedCount.incrementAndGet()
                                        emitStatus(bytes)
                                    }
                                }
                            }
                        }
                    }
                }

                outcome.fold(
                    onSuccess = {
                        progressMutex.withLock {
                            setProgress(workDataOf("completed" to total, "bytesPerSec" to 0L))
                        }
                        Result.success()
                    },
                    onFailure = { error ->
                        if (isRetryableDownloadError(error) && runAttemptCount < 3) {
                            Result.retry()
                        } else {
                            Result.failure(workDataOf("error" to error.userMessage()))
                        }
                    }
                )
            }
        }
    }
}
