package org.ehviewer.mobile

import android.content.Context
import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import coil.ImageLoader
import coil.request.ImageRequest
import coil.size.Precision
import coil.size.Scale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File

internal data class PageFile(val file: File, val aspect: Float, val revision: Long)

internal data class PageDecodeSize(val width: Int, val height: Int, val fit: Fit) {
    fun request(context: Context, image: PageFile): ImageRequest = ImageRequest.Builder(context)
        .data(image.file)
        .memoryCacheKey("${image.file.path}:${image.revision}:$width:$height:$fit")
        .precision(Precision.INEXACT)
        .allowHardware(true)
        .apply {
            if (fit == Fit.Actual) size(coil.size.Size.ORIGINAL)
            else size(width.coerceAtLeast(1), height.coerceAtLeast(1))
        }
        .scale(if (fit == Fit.Width) Scale.FILL else Scale.FIT)
        .crossfade(false)
        .build()
}

internal fun readerPageOrder(page: Int, total: Int, stride: Int, ahead: Int, backwards: Boolean): List<Int> {
    val first = ((page - 1) / stride) * stride + 1
    val end = minOf(total, first + stride - 1)
    val forward = (end + 1)..minOf(total, end + ahead)
    val back = (first - 1) downTo maxOf(1, first - ahead)
    return buildList {
        add(page)
        for (visible in first..end) if (visible != page) add(visible)
        if (ahead > 0) {
            if (backwards) {
                addAll(back)
                if (end < total) add(end + 1)
            } else {
                addAll(forward)
                if (first > 1) add(first - 1)
            }
        }
    }
}

internal fun shouldAutoRetryPrefetch(
    errorMessage: String?,
    attempts: Int,
    nowMs: Long,
    nextRetryAtMs: Long,
    urgent: Boolean
): Boolean {
    if (errorMessage.isNullOrBlank()) return false
    if ("配额" in errorMessage || "原图链接" in errorMessage || "尚未下载" in errorMessage || "登录" in errorMessage) {
        return false
    }
    val maxAttempts = if (urgent) 3 else 2
    return attempts < maxAttempts && nowMs >= nextRetryAtMs
}

/** Lifecycle and priority of each image are independent of its page composition. */
internal class ReaderPageWindow(
    private val context: Context,
    private val repository: GalleryRepository,
    private val loader: ImageLoader,
    private val scope: CoroutineScope,
    private val request: ReaderRequest,
    private val quality: PictureQuality
) {
    private class Slot {
        val state = mutableStateOf(Load<PageFile>(busy = true))
        var transfer: Job? = null
        var decode: Job? = null
        var mounted: Int = 0
        var autoRetries: Int = 0
        var nextRetryAt: Long = 0L
    }

    private val pages = mutableMapOf<Int, Slot>()
    private val decodeSlots = Semaphore(3)
    private val _readyCount = mutableIntStateOf(0)
    val readyCount: State<Int> = _readyCount
    private var ordered = listOf(request.start)
    private var visible = setOf(request.start)
    private var retained = (maxOf(1, request.start - 2)..minOf(request.gallery.pages, request.start + 6)).toSet()
    private var near = emptySet<Int>()
    private var size: PageDecodeSize? = null
    private var indexWarmJob: Job? = null
    private var retryPumpJob: Job? = null

    fun observe(number: Int): State<Load<PageFile>> = slot(number).state

    fun mount(number: Int) {
        slot(number).mounted++
        if (number in visible) {
            present(number)
        } else {
            // Let pump() schedule offscreen pages in strict priority order so page 1 primes showKey cleanly
            // without a 6-way cold burst dropping page 3.
            pump()
        }
    }

    fun unmount(number: Int) {
        val slot = pages[number] ?: return
        slot.mounted--
        if (slot.mounted == 0 && number !in retained) forget(number, slot)
    }

    fun present(number: Int) {
        val item = slot(number)
        if (item.state.value.error == null) load(number)
    }

    fun update(number: Int, stride: Int, distance: Int, backwards: Boolean, spec: PageDecodeSize) {
        val prefetch = when {
            request.offline || quality == PictureQuality.Standard -> distance
            quality == PictureQuality.Preferred -> minOf(distance, 4)
            else -> minOf(distance, 2)
        }
        val next = readerPageOrder(number, request.gallery.pages, stride, prefetch, backwards)
        val nextVisible = next.take(minOf(stride, next.size, request.gallery.pages - ((number - 1) / stride) * stride)).toSet()
        if (size != spec) pages.values.forEach { it.decode?.cancel(); it.decode = null }
        val newlyVisible = nextVisible - visible
        visible = nextVisible
        ordered = next
        near = if (spec.fit == Fit.Actual) emptySet() else next.filterNot(visible::contains).take(stride + 4).toSet()
        size = spec
        retained = (next + ((number - stride - 1)..(number + stride + 1))).toSet()
        pages.toList().forEach { (id, slot) ->
            if (id !in retained && slot.mounted == 0) {
                forget(id, slot)
            } else if (id !in near && id !in visible && slot.decode != null) {
                slot.decode?.cancel()
                slot.decode = null
            }
        }
        visible.forEach {
            val s = slot(it)
            if (it in newlyVisible && s.state.value.error != null) {
                s.state.value = Load(busy = true)
            }
            present(it)
            warm(it)
        }
        if (!request.offline) {
            indexWarmJob?.cancel()
            indexWarmJob = scope.launch { repository.warmPageIndex(request.gallery, number) }
        }
        recount()
        pump()
    }

    fun retry(number: Int, reload: Boolean = false) {
        val slot = slot(number)
        slot.transfer?.cancel()
        slot.transfer = null
        slot.decode?.cancel()
        slot.decode = null
        slot.autoRetries = 0
        slot.nextRetryAt = 0L
        slot.state.value = if (reload) Load(slot.state.value.value, busy = true) else Load(busy = true)
        load(number, reload)
    }

    fun decodeFailed(number: Int, image: PageFile) {
        val slot = slot(number)
        if (slot.state.value.value == image && !slot.state.value.busy) {
            slot.state.value = Load(error = "无法显示本页图片，请重试。")
            recount()
        }
    }

    fun dispose() {
        indexWarmJob?.cancel()
        indexWarmJob = null
        retryPumpJob?.cancel()
        retryPumpJob = null
        ordered = emptyList()
        visible = emptySet()
        near = emptySet()
        retained = emptySet()
        pages.toList().forEach { (number, slot) -> forget(number, slot) }
        _readyCount.intValue = 0
    }

    private fun forget(number: Int, slot: Slot) {
        slot.transfer?.cancel()
        slot.decode?.cancel()
        pages.remove(number)
    }

    private fun recount() {
        _readyCount.intValue = ordered.count { pages[it]?.state?.value?.value != null }
    }

    private fun pump() {
        val visibleStillLoading = !request.offline && visible.any { id ->
            val s = pages[id]
            s != null && s.state.value.value == null && s.transfer?.isActive == true
        }
        val baseLimit = when {
            request.offline || quality == PictureQuality.Standard -> 5
            quality == PictureQuality.Preferred -> 2
            else -> 1
        }
        // While the currently visible page is still priming on cold open, keep background concurrency gentle
        // so E-Hentai never drops page 2/3 to burst throttling; once visible finishes, fan out to full speed.
        val limit = if (visibleStillLoading) minOf(baseLimit, 2) else baseLimit
        val activeBackground = pages.count { (number, slot) ->
            number !in visible && slot.transfer?.isActive == true
        }
        var available = (limit - activeBackground).coerceAtLeast(0)
        val now = SystemClock.elapsedRealtime()
        val immediateNext = ordered.filterNot(visible::contains).take(2).toSet()
        var earliestRetryDelay = Long.MAX_VALUE

        for (number in ordered.filterNot(visible::contains)) {
            warm(number)
            if (available <= 0) continue
            val state = slot(number)
            if (state.transfer?.isActive == true || state.state.value.value != null) continue
            val err = state.state.value.error
            if (err == null) {
                available--
                load(number)
            } else {
                val urgent = number in immediateNext
                val maxAttempts = if (urgent) 3 else 2
                if (shouldAutoRetryPrefetch(err, state.autoRetries, now, state.nextRetryAt, urgent)) {
                    state.autoRetries++
                    state.state.value = Load(busy = true)
                    available--
                    load(number)
                } else if (state.autoRetries < maxAttempts && state.nextRetryAt > now &&
                    shouldAutoRetryPrefetch(err, state.autoRetries, state.nextRetryAt, state.nextRetryAt, urgent)
                ) {
                    earliestRetryDelay = minOf(earliestRetryDelay, state.nextRetryAt - now)
                }
            }
        }

        if (earliestRetryDelay < Long.MAX_VALUE && retryPumpJob?.isActive != true) {
            retryPumpJob = scope.launch {
                delay(earliestRetryDelay.coerceIn(300L, 4_000L))
                retryPumpJob = null
                pump()
            }
        }
    }

    private fun load(number: Int, reload: Boolean = false) {
        val item = slot(number)
        if (item.transfer?.isActive == true || (!reload && item.state.value.value != null)) return
        item.transfer = scope.launch {
            val outcome = readerResult {
                val file = repository.page(request.gallery, number, quality, request.offline, reload)
                val aspect = withContext(Dispatchers.IO) {
                    val dimensions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(file.path, dimensions)
                    if (dimensions.outWidth > 0 && dimensions.outHeight > 0) {
                        dimensions.outWidth.toFloat() / dimensions.outHeight
                    } else 0.72f
                }
                PageFile(file, aspect, file.lastModified())
            }
            item.state.value = outcome.fold(
                onSuccess = {
                    item.autoRetries = 0
                    item.nextRetryAt = 0L
                    Load(it)
                },
                onFailure = { error ->
                    val backoffMs = if (item.autoRetries == 0) 1_200L else 3_000L
                    item.nextRetryAt = SystemClock.elapsedRealtime() + backoffMs
                    Load(item.state.value.value, error = error.userMessage())
                }
            )
            item.transfer = null
            recount()
            if (number in near || number in visible) warm(number)
            pump()
        }
    }

    private fun warm(number: Int) {
        if (number !in near && number !in visible) return
        val slot = slot(number)
        val spec = size ?: return
        val page = slot.state.value.value ?: return
        if (slot.decode != null) return
        slot.decode = scope.launch {
            decodeSlots.withPermit { loader.execute(spec.request(context, page)) }
        }
    }

    private fun slot(number: Int) = pages.getOrPut(number, ::Slot)
}
