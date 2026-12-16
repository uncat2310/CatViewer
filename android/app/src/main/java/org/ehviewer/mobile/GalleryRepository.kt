package org.ehviewer.mobile

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapRegionDecoder
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.util.LruCache
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.json.JSONObject
import org.jsoup.Jsoup
import java.io.File
import java.io.OutputStream
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

private val HEX_CHARS = "0123456789abcdef".toCharArray()
private val HOME_URL = "https://e-hentai.org/home.php".toHttpUrl()
private val archiveTypes = setOf("org", "res")
private val archiveSizeRx = Regex("(?i)\\b[KMGT]i?B\\b")
private val archiveCostRx = Regex("(?i)gp|credits|free")
private val archiveFundsRx = Regex("(?i)Current funds:\\s*[0-9,]+\\s*(?:GP|Credits)(?:\\s+[0-9,]+\\s*Credits)?")
private val archiveRedirectRx = Regex("""document\.location\s*=\s*["']([^"']+)["']""")
private val pngMagic = byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)
internal val zipMagic = byteArrayOf(80, 75, 3, 4)
private val gifHeaders = setOf("GIF87a", "GIF89a")
private val avifHeaders = setOf("ftypavif", "ftypavis")

class GalleryRepository(
    private val context: Context,
    private val preferences: PreferencesStore,
    private val sessions: SessionStore,
    private val network: Network,
    private val downloads: DownloadStore
) {
    private val metadata = File(context.cacheDir, "catalog").apply { mkdirs() }
    private val snapshots = File(context.cacheDir, "catalog_snap").apply { mkdirs() }
    private val pictures = File(context.cacheDir, "images").apply { mkdirs() }
    private val maintenanceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val imageLocks = List(64) { Mutex() }
    private val diskLock = Any()
    private val sheetLocks = List(24) { Mutex() }
    private val detailLocks = List(24) { Mutex() }
    private val routeLocks = List(16) { Mutex() }
    private val showPageGate = Semaphore(6)
    private val catalogMemory = LruCache<String, TimedCatalog>(24)
    private val inflightCatalogs = ConcurrentHashMap<String, CompletableDeferred<Catalog>>()
    private val details = LruCache<String, TimedDetail>(36)
    private val indexes = LruCache<String, TimedIndex>(48)
    private val inflightIndexes = ConcurrentHashMap<String, CompletableDeferred<Map<Int, Preview>>>()
    private val routes = LruCache<String, RouteKey>(24)
    private val pageMeta = LruCache<String, TimedPage>(160)
    private val recentReads = LruCache<String, Long>(1024)
    private val slowHosts = ConcurrentHashMap<String, Long>()
    private val trimRunning = AtomicBoolean(false)

    private data class TimedCatalog(val value: Catalog, val expires: Long)
    private data class TimedDetail(val value: Detail, val expires: Long)
    private data class TimedIndex(val values: Map<Int, Preview>, val expires: Long)
    private data class TimedPage(val value: ImagePage, val expires: Long)
    private data class RouteKey(val value: String?, val retryAt: Long = 0)
    @Volatile private var lastTrim = 0L

    private fun <T> readSnapshot(
        snapFile: File,
        htmlFile: File,
        field: String,
        fromJson: (JSONObject) -> T?,
        fromHtml: (String) -> T,
        toJson: (T) -> JSONObject
    ): Pair<T, Boolean>? {
        val now = System.currentTimeMillis()
        val metaMinutes = preferences.state.value.metaMinutes
        if (snapFile.isFile) {
            val parsed = runCatching {
                val json = JSONObject(snapFile.readText())
                val savedAt = json.optLong("savedAt", snapFile.lastModified())
                val item = fromJson(json.getJSONObject(field)) ?: return@runCatching null
                item to isSnapshotFresh(savedAt, now, metaMinutes)
            }.getOrNull()
            if (parsed != null) return parsed
            snapFile.delete()
        }
        if (htmlFile.isFile) {
            val savedAt = htmlFile.lastModified()
            val parsed = runCatching { fromHtml(htmlFile.readText()) }.getOrNull()
            if (parsed != null) {
                writeSnapshotFile(snapFile, field, savedAt, toJson(parsed))
                htmlFile.delete()
                return parsed to isSnapshotFresh(savedAt, now, metaMinutes)
            }
        }
        return null
    }

    /** Fast JSON snapshot read (~3ms) without awaiting AndroidKeyStore decryption. */
    suspend fun catalogSnapshot(url: HttpUrl): CatalogSnapshot? = withContext(Dispatchers.IO) {
        val scopeKey = sessions.fastScopeKey() ?: sessions.awaitReady().cacheKey
        readCatalogSnapshot(scopeKey, url)
    }

    private fun readCatalogSnapshot(scopeKey: String, url: HttpUrl): CatalogSnapshot? {
        val key = digest("$scopeKey|$url")
        return readSnapshot(
            snapFile = File(snapshots, "$key.json"),
            htmlFile = File(metadata, "$key.html"),
            field = "catalog",
            fromJson = Catalog::fromJson,
            fromHtml = { HtmlParser.catalog(url, it) },
            toJson = Catalog::toJson
        )?.let { (cat, fresh) -> CatalogSnapshot(cat, fresh) }
    }

    suspend fun catalog(url: HttpUrl, fresh: Boolean = false): Catalog {
        val session = sessions.awaitReady()
        val scopeKey = session.cacheKey
        val memKey = "$scopeKey|$url"
        val nowMono = SystemClock.elapsedRealtime()
        if (!fresh) {
            catalogMemory.get(memKey)?.let { cached ->
                if (cached.expires > nowMono) return cached.value
            }
        }
        suspend fun fetch(): Catalog {
            val result = withContext(Dispatchers.IO) {
                if (!fresh) {
                    readCatalogSnapshot(scopeKey, url)?.takeIf(CatalogSnapshot::fresh)?.catalog?.let {
                        return@withContext it
                    }
                }
                val parsed = HtmlParser.catalog(url, network.html(url, session = session))
                if (preferences.state.value.metaMinutes > 0 && session == sessions.value) {
                    writeSnapshotFile(
                        File(snapshots, "${digest("$scopeKey|$url")}.json"),
                        "catalog",
                        System.currentTimeMillis(),
                        parsed.toJson()
                    )
                }
                parsed
            }
            if (session == sessions.value) {
                val ttlMs = maxOf(preferences.state.value.metaMinutes, 1) * 60_000L
                catalogMemory.put(memKey, TimedCatalog(result, SystemClock.elapsedRealtime() + ttlMs))
            }
            return result
        }
        return if (fresh) fetch() else inflightCatalogs.joinOrFetch(memKey, ::fetch)
    }

    suspend fun prefetchCatalog(url: HttpUrl): Catalog? = readerResult { catalog(url) }.getOrNull()

    private fun writeSnapshotFile(target: File, field: String, savedAt: Long, data: JSONObject) {
        val payload = JSONObject().put("savedAt", savedAt).put(field, data).toString()
        synchronized(diskLock) {
            runCatching { atomicWriteFile(snapshots, "snap-", target) { it.writeText(payload) } }
        }
    }

    private fun detailUrl(root: HttpUrl, overview: Int): HttpUrl =
        if (overview > 0) root.newBuilder().addQueryParameter("p", overview.toString()).build() else root

    private fun readDetailSnapshot(scopeKey: String, url: HttpUrl): Pair<Detail, Boolean>? = readSnapshot(
        snapFile = File(snapshots, "${digest("detail|$scopeKey|$url")}.json"),
        htmlFile = File(metadata, "${digest("$scopeKey|$url")}.html"),
        field = "detail",
        fromJson = { data ->
            Detail.fromJson(data)?.takeUnless { detail ->
                // Old parsers saved a whole sprite sheet as the thumbnail for several pages.
                val seen = hashSetOf<String>()
                detail.previews.values.any { it.image.isNotBlank() && it.sprite == null && !seen.add(it.image) }
            }
        },
        fromHtml = { HtmlParser.detail(url, it) },
        toJson = Detail::toJson
    )

    /** Returns cached detail from memory or fast JSON disk snapshot for instant DetailsScreen rendering. */
    suspend fun cachedDetail(gallery: Gallery, overview: Int = 0): Pair<Detail, Boolean>? = withContext(Dispatchers.IO) {
        val scopeKey = sessions.fastScopeKey() ?: sessions.awaitReady().cacheKey
        val root = galleryAddress(gallery.url) ?: return@withContext null
        val key = "$scopeKey|$root|$overview"
        val nowMono = SystemClock.elapsedRealtime()
        details.get(key)?.let { cached ->
            return@withContext cached.value to (cached.expires > nowMono)
        }
        val snap = readDetailSnapshot(scopeKey, detailUrl(root, overview)) ?: return@withContext null
        if (snap.second) {
            val ttl = preferences.state.value.metaMinutes * 60_000L
            details.put(key, TimedDetail(snap.first, nowMono + maxOf(ttl, 30_000L)))
        }
        snap
    }

    suspend fun detail(gallery: Gallery, overview: Int = 0, fresh: Boolean = false): Detail {
        return withContext(Dispatchers.IO) {
            val session = sessions.awaitReady()
            val scopeKey = session.cacheKey
            val root = requireNotNull(galleryAddress(gallery.url))
            val key = "$scopeKey|$root|$overview"
            detailLocks[stripe(key, detailLocks.size)].withLock {
                val nowMono = SystemClock.elapsedRealtime()
                val cached = details.get(key)
                if (!fresh && cached != null && cached.expires > nowMono) {
                    return@withLock cached.value
                }
                val url = detailUrl(root, overview)
                val ttl = preferences.state.value.metaMinutes * 60_000L
                if (!fresh) {
                    readDetailSnapshot(scopeKey, url)?.takeIf { it.second }?.first?.let { diskDetail ->
                        details.put(key, TimedDetail(diskDetail, SystemClock.elapsedRealtime() + maxOf(ttl, 30_000L)))
                        return@withLock diskDetail
                    }
                }
                val parsed = HtmlParser.detail(url, network.html(url, session = session))
                if (ttl > 0 && session == sessions.value) {
                    writeSnapshotFile(
                        File(snapshots, "${digest("detail|$scopeKey|$url")}.json"),
                        "detail",
                        System.currentTimeMillis(),
                        parsed.toJson()
                    )
                }
                val deadline = SystemClock.elapsedRealtime() + maxOf(ttl, 30_000L)
                details.put(key, TimedDetail(parsed, deadline))
                indexes.put(key, TimedIndex(parsed.previews, deadline))
                parsed
            }
        }
    }

    private suspend fun previewGroup(
        gallery: Gallery, session: Session, group: Int, fresh: Boolean = false
    ): Map<Int, Preview> {
        val root = galleryAddress(gallery.url) ?: throw ReaderFailure("画廊链接无效。")
        val key = "${session.cacheKey}|$root|$group"
        val now = SystemClock.elapsedRealtime()
        if (!fresh) {
            indexes.get(key)?.takeIf { it.expires > now }?.let { return it.values }
            details.get(key)?.takeIf { it.expires > now }?.let { return it.value.previews }
        }
        return inflightIndexes.joinOrFetch("$key|$fresh") {
            if (group == 0) {
                if (sessions.value != session) throw ReaderFailure("账号已变化，请重新打开。")
                return@joinOrFetch detail(gallery, fresh = fresh).previews
            }
            val url = detailUrl(root, group)
            val disk = if (fresh) null else readDetailSnapshot(session.cacheKey, url)?.takeIf { it.second }
            val values = disk?.first?.previews ?: HtmlParser.previewIndex(url, network.html(url, session = session))
            if (sessions.value == session) {
                val ttl = maxOf(preferences.state.value.metaMinutes * 60_000L, 30_000L)
                indexes.put(key, TimedIndex(values, SystemClock.elapsedRealtime() + ttl))
            }
            values
        }
    }

    /** Proactively fetches the next overview chunk before the reader crosses a 20/40-page boundary. */
    suspend fun warmPageIndex(gallery: Gallery, currentPage: Int) {
        if (gallery.pages <= 1) return
        readerResult {
            val session = sessions.awaitReady()
            val first = previewGroup(gallery, session, 0)
            val chunkSize = first.keys.maxOrNull()?.takeIf { it > 0 } ?: return
            val currentChunk = (currentPage - 1) / chunkSize
            val chunkEnd = (currentChunk + 1) * chunkSize
            if (currentPage >= chunkEnd - 8 && chunkEnd < gallery.pages) {
                previewGroup(gallery, session, currentChunk + 1)
            }
        }
    }

    private fun cachedPageFile(session: Session, gallery: Gallery, number: Int, quality: PictureQuality): Pair<String, File> {
        // Keep v0.1.0 disk filenames valid across upgrades.
        val key = digest("${session.member}|${session.hash}|${session.pass}|${gallery.key}|${gallery.url}|$number|$quality")
        return key to File(pictures, "$key.image")
    }

    private suspend fun fetchPageToTemp(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        session: Session,
        temp: File,
        reload: Boolean,
        slots: DownloadSlots? = null
    ) {
        suspend fun resolve(): Pair<HttpUrl, ImagePage> {
            val links = pageLinks(number) { group, fresh -> previewGroup(gallery, session, group, fresh) }
            return links.current to resolveImage(links, gallery, number, session, reload)
        }
        val (initial, data) = if (slots == null) resolve() else slots.metadata.withPermit { resolve() }
        try {
            suspend fun fetch() = fetchWithFailover(initial, data, quality, session, temp, reload, galleryAddress(gallery.url))
            if (slots == null) fetch() else slots.images.withPermit { fetch() }
        } catch (error: Exception) {
            evictPageMeta(gallery, number, session)
            throw error
        }
    }

    suspend fun page(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        offline: Boolean = false,
        reload: Boolean = false
    ): File = withContext(Dispatchers.IO) {
        val record = downloads.records.value[gallery.key]
        if (!reload && record != null && (offline || record.quality == quality)) {
            downloads.page(gallery, number, record.quality).takeIf(File::isFile)?.let { return@withContext it }
        }
        if (offline) throw ReaderFailure("这一页尚未下载。联网后可继续下载。")
        val session = sessions.awaitReady()
        val (key, picture) = cachedPageFile(session, gallery, number, quality)
        imageLocks[stripe(key, imageLocks.size)].withLock {
            if (!reload && picture.isFile) {
                recentReads.put(picture.path, System.currentTimeMillis())
                return@withLock picture
            }
            atomicWriteFile(pictures, "page-", picture) { temp ->
                fetchPageToTemp(gallery, number, quality, session, temp, reload)
            }
            recentReads.put(picture.path, System.currentTimeMillis())
            scheduleTrim()
            picture
        }
    }

    /**
     * Streams a gallery page directly into the offline target file without double-writing through the read cache.
     * Reuses an existing read-cache file if already downloaded, and returns transferred byte count.
     */
    internal suspend fun downloadPageTo(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        target: File,
        slots: DownloadSlots
    ): Long = withContext(Dispatchers.IO) {
        if (target.isFile && target.length() > 0L) return@withContext 0L
        val session = sessions.awaitReady()
        val (key, cached) = cachedPageFile(session, gallery, number, quality)
        val directory = requireNotNull(target.parentFile)
        imageLocks[stripe(key, imageLocks.size)].withLock {
            if (target.isFile && target.length() > 0L) return@withLock 0L
            var bytes = 0L
            atomicWriteFile(directory, "download-", target) { temp ->
                if (cached.isFile && cached.length() > 0L) {
                    cached.copyTo(temp, overwrite = true)
                } else {
                    fetchPageToTemp(gallery, number, quality, session, temp, reload = false, slots = slots)
                }
                bytes = temp.length()
            }
            bytes
        }
    }

    /** Fast-failover H@H download: skips known slow nodes and switches via ?nl= up to 2 hops on stalls. */
    private suspend fun fetchWithFailover(
        pageUrl: HttpUrl,
        initialData: ImagePage,
        quality: PictureQuality,
        session: Session,
        target: File,
        forceSwitch: Boolean,
        detail: HttpUrl?
    ) {
        var currentUrl = pageUrl
        var current = initialData
        val tried = mutableSetOf<String>()
        val skipFirst = forceSwitch || (isHostSlow(current.image.host) && current.retryKey != null)
        if (skipFirst && current.retryKey != null) {
            val skipKey = requireNotNull(current.retryKey)
            tried.add(skipKey)
            currentUrl = pageUrl.newBuilder().setQueryParameter("nl", skipKey).build()
            current = HtmlParser.image(currentUrl, network.html(currentUrl, session = session, referer = detail))
        }
        var lastError: java.io.IOException? = null
        val maxAttempts = if (current.retryKey != null) 3 else 1
        for (attempt in 0 until maxAttempts) {
            val hasNextHop = attempt < maxAttempts - 1 && current.retryKey?.let { it !in tried } == true
            val quickTimeout = hasNextHop && quality != PictureQuality.Original
            try {
                fetchQuality(current, quality, session, target, currentUrl, quickTimeout)
                slowHosts.remove(current.image.host)
                return
            } catch (error: java.io.IOException) {
                lastError = error
                if (shouldAbortFailover(error) || !hasNextHop) throw error
                markHostSlow(current.image.host)
                val nextNl = current.retryKey ?: throw error
                tried.add(nextNl)
                currentUrl = pageUrl.newBuilder().setQueryParameter("nl", nextNl).build()
                current = HtmlParser.image(currentUrl, network.html(currentUrl, session = session, referer = detail))
            }
        }
        throw lastError ?: ReaderFailure("本页图片加载失败，请重试。")
    }

    private fun isHostSlow(host: String): Boolean {
        val until = slowHosts[host] ?: return false
        if (until <= SystemClock.elapsedRealtime()) {
            slowHosts.remove(host)
            return false
        }
        return true
    }

    private fun markHostSlow(host: String) {
        if (host.isNotBlank() && !Site.entries.any { it.host == host }) {
            slowHosts[host] = SystemClock.elapsedRealtime() + 180_000L
        }
    }

    private fun evictPageMeta(gallery: Gallery, number: Int, session: Session) {
        pageMeta.remove("${session.cacheKey}|${gallery.url}|$number")
    }

    private suspend fun resolveImage(
        links: PageLinks, gallery: Gallery, number: Int, session: Session, reload: Boolean
    ): ImagePage {
        val url = links.current
        val route = "${session.cacheKey}|${gallery.url}"
        val metaKey = "$route|$number"
        val now = SystemClock.elapsedRealtime()
        if (!reload) {
            pageMeta.get(metaKey)?.takeIf { it.expires > now }?.let { return it.value }
        } else {
            pageMeta.remove(metaKey)
            return readImageHtml(url, session, route, gallery).also {
                pageMeta.put(metaKey, TimedPage(it, now + 480_000L))
            }
        }
        if (routes.get(route) == null) {
            routeLocks[stripe(route, routeLocks.size)].withLock {
                if (routes.get(route) == null) {
                    return readImageHtml(url, session, route, gallery).also {
                        pageMeta.put(metaKey, TimedPage(it, SystemClock.elapsedRealtime() + 480_000L))
                    }
                }
            }
        }
        val saved = routes.get(route)
        if (saved?.value != null && saved.retryAt <= now) {
            val data = showPageGate.withPermit {
                readerResult { network.showPage(url, gallery, number, saved.value, session, links.previous) }
            }
            data.getOrNull()?.let { resolved ->
                pageMeta.put(metaKey, TimedPage(resolved, SystemClock.elapsedRealtime() + 480_000L))
                return resolved
            }
            val failure = data.exceptionOrNull()
            if (failure != null && shouldAbortFailover(failure)) throw failure
            if (routes.get(route) == saved) routes.put(route, RouteKey(saved.value, now + 30_000L))
        }
        return readImageHtml(url, session, route, gallery).also {
            pageMeta.put(metaKey, TimedPage(it, SystemClock.elapsedRealtime() + 480_000L))
        }
    }

    private suspend fun readImageHtml(url: HttpUrl, session: Session, route: String, gallery: Gallery): ImagePage =
        HtmlParser.image(url, network.html(url, session = session, referer = galleryAddress(gallery.url))).also { page ->
            val active = routes.get(route)
            val key = page.showKey
            if (active == null || (key != null && active.value != key)) routes.put(route, RouteKey(key))
        }

    private suspend fun fetchQuality(
        data: ImagePage, quality: PictureQuality, session: Session, target: File, pageUrl: HttpUrl, quick: Boolean = false
    ) {
        if (quality != PictureQuality.Standard && data.original != null) {
            try {
                streamImage(data.original, session, target, referer = pageUrl)
                return
            } catch (error: java.io.IOException) {
                if (quality == PictureQuality.Original || shouldAbortFailover(error)) throw error
            }
        } else if (quality == PictureQuality.Original) {
            throw ReaderFailure("站点没有提供可用的原图链接。可在设置更改图片质量。")
        }
        streamImage(data.image, session, target, quickTimeout = quick)
    }

    private suspend fun streamImage(
        url: HttpUrl,
        session: Session,
        target: File,
        quickTimeout: Boolean = false,
        referer: HttpUrl? = null
    ) {
        network.response(url, session, quickTimeout = quickTimeout, imageRead = true, referer = referer) { reply ->
            val body = requireNotNull(reply.body)
            val source = body.source()
            val prefix = source.peek().readByteArray(minOf(16, if (source.request(16)) 16 else source.buffer.size))
            if (imageExtension(prefix) == null) {
                throw ReaderFailure("图片服务器未返回有效图片，可能需要登录或更换线路。")
            }
            val size = if (reply.header("Content-Encoding") == null) reply.header("Content-Length")?.toLongOrNull()
                ?: body.contentLength() else -1L
            val hash = imageDigest(reply.request.url)
            target.outputStream().buffered().use { output ->
                copyVerifiedImage(source, output, hash, size, quickTimeout)
            }
        }
    }

    private fun spriteTileFile(sheetUrl: String, sprite: Sprite): File =
        File(pictures, "${digest("sprite|$sheetUrl|$sprite")}.image")

    /**
     * Single-pass sprite-sheet slicing: when a sprite sheet is downloaded/opened, slices ALL missing
     * sibling tiles sharing that sheet in ONE BitmapRegionDecoder pass instead of 20 serial opens.
     */
    suspend fun thumbnail(preview: Preview, siblings: List<Preview> = emptyList()): Any? = withContext(Dispatchers.IO) {
        val sprite = preview.sprite
        if (preview.image.isBlank() || sprite == null) return@withContext preview.image.ifBlank { null }
        val target = spriteTileFile(preview.image, sprite)
        if (target.isFile) {
            recentReads.put(target.path, System.currentTimeMillis())
            return@withContext target
        }
        val sheetKey = digest("sheet|${preview.image}")
        val original = File(pictures, "$sheetKey.image")
        sheetLocks[stripe(sheetKey, sheetLocks.size)].withLock {
            if (target.isFile) {
                recentReads.put(target.path, System.currentTimeMillis())
                return@withLock target
            }
            val session = sessions.awaitReady()
            if (!original.isFile) {
                atomicWriteFile(pictures, "sheet-", original) { temp ->
                    streamImage(preview.image.toHttpUrl(), session, temp)
                }
            }
            val batch = buildList {
                if (siblings.isEmpty()) {
                    add(preview)
                } else {
                    var seenTarget = false
                    for (item in siblings) {
                        if (item.image == preview.image && item.sprite != null) {
                            add(item)
                            if (item.sprite == sprite) seenTarget = true
                        }
                    }
                    if (!seenTarget) add(preview)
                }
            }
            sliceSheetTiles(original, batch)
            if (!target.isFile) return@withLock null
            recentReads.put(target.path, System.currentTimeMillis())
            scheduleTrim()
            target
        }
    }

    @Suppress("DEPRECATION")
    private fun sliceSheetTiles(source: File, items: List<Preview>) {
        val missing = items.mapNotNull { item ->
            val sp = item.sprite ?: return@mapNotNull null
            val out = spriteTileFile(item.image, sp)
            if (out.isFile) null else sp to out
        }
        if (missing.isEmpty()) return
        val decoder = runCatching {
            if (Build.VERSION.SDK_INT >= 31) BitmapRegionDecoder.newInstance(source.path)
            else BitmapRegionDecoder.newInstance(source.path, false)
        }.getOrNull() ?: return
        try {
            val now = System.currentTimeMillis()
            val sheetW = decoder.width
            val sheetH = decoder.height
            for ((sp, outFile) in missing) {
                if (sp.x < 0 || sp.y < 0 || sp.width <= 0 || sp.height <= 0 ||
                    sp.width > sheetW - sp.x || sp.height > sheetH - sp.y
                ) continue
                val crop = runCatching {
                    decoder.decodeRegion(Rect(sp.x, sp.y, sp.x + sp.width, sp.y + sp.height), null)
                }.getOrNull() ?: continue
                try {
                    runCatching {
                        atomicWriteFile(pictures, "thumb-", outFile) { temp ->
                            val ok = temp.outputStream().buffered().use { crop.compress(Bitmap.CompressFormat.JPEG, 88, it) }
                            if (!ok) throw ReaderFailure("缩略图编码失败")
                        }
                        recentReads.put(outFile.path, now)
                    }
                } finally {
                    crop.recycle()
                }
            }
        } finally {
            decoder.recycle()
        }
    }

    suspend fun favoriteOptions(gallery: Gallery): FavoriteOptions = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        HtmlParser.favoriteOptions(network.html(favoriteEndpoint(gallery), session = session))
    }

    suspend fun updateFavorite(gallery: Gallery, slot: Int?, note: String, member: String) = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        if (!session.connected || session.member != member) throw ReaderFailure("账号已变化，请重新打开。")
        val endpoint = favoriteEndpoint(gallery)
        submitFavorite(slot, note) { form ->
            val html = network.html(endpoint, form, session = session)
            if (form != null) invalidateCloudFavoriteCaches(gallery, session)
            html
        }
    }

    suspend fun renameFolder(slot: Int, name: String) = withContext(Dispatchers.IO) {
        val auth = sessions.awaitReady()
        if (!auth.connected) throw ReaderFailure("请先登录。")
        val url = "https://e-hentai.org/uconfig.php".toHttpUrl()
        val fields = renameForm(network.html(url, session = auth), slot, name)
        currentCoroutineContext().ensureActive()
        if (sessions.value.cacheKey != auth.cacheKey) throw ReaderFailure("账号已变化，请重新打开。")
        network.html(url, fields, auth)
        val check = Jsoup.parse(network.html(url, session = auth))
        if (check.selectFirst("input[name=favorite_$slot]")?.attr("value") != name) {
            throw ReaderFailure("未能确认改名，请刷新云端收藏核对。")
        }
        invalidateCloudFavoriteCaches(null, auth)
    }

    suspend fun postComment(gallery: Gallery, text: String) = withContext(Dispatchers.IO) {
        val auth = sessions.awaitReady()
        if (!auth.connected || text.isBlank()) throw ReaderFailure("请先登录并填写评论。")
        val url = galleryAddress(gallery.url)?.newBuilder()?.addQueryParameter("hc", "1")?.build()
            ?: throw ReaderFailure("画廊地址无效。")
        val page = Jsoup.parse(network.html(url, session = auth))
        if (page.selectFirst("textarea[name=commenttext_new]") == null) {
            throw ReaderFailure("当前页面不允许评论，请检查登录状态。")
        }
        val old = page.select(".c6").eachText()
        val query = text.trim().replace(Regex("\\s+"), " ")
        fun confirmed(html: String) = Jsoup.parse(html).select(".c6").eachText().any { it !in old && it.contains(query) }
        currentCoroutineContext().ensureActive()
        if (sessions.value.cacheKey != auth.cacheKey) throw ReaderFailure("账号已变化，请重新打开。")
        val response = network.html(url, FormBody.Builder().add("commenttext_new", text).build(), auth)
        if (!confirmed(response) && !confirmed(network.html(url, session = auth))) {
            throw ReaderFailure("未能确认发表，请刷新评论核对，避免重复提交。")
        }
    }

    private suspend fun invalidateCloudFavoriteCaches(gallery: Gallery?, session: Session) {
        catalogMemory.snapshot().keys.forEach { key ->
            if ("favorites.php" in key) catalogMemory.remove(key)
        }
        val scope = session.cacheKey
        val root = gallery?.let { galleryAddress(it.url) }
        if (root != null) {
            details.snapshot().keys.forEach { key ->
                if (key.startsWith("$scope|$root|")) details.remove(key)
            }
        }
        withContext(Dispatchers.IO) {
            if (root != null) {
                File(snapshots, digest("detail|$scope|$root") + ".json").delete()
                File(metadata, digest("$scope|$root") + ".html").delete()
            }
            val bases = listOf(
                "https://e-hentai.org/favorites.php",
                "https://exhentai.org/favorites.php"
            )
            bases.forEach { base ->
                val urls = buildList(11) {
                    add(base)
                    for (s in 0..9) add("$base?favcat=$s")
                }
                urls.flatMap { url ->
                    val sep = if ('?' in url) "&" else "?"
                    listOf(url, "$url$sep" + "inline_set=fs_f", "$url$sep" + "inline_set=fs_p")
                }.forEach { u ->
                    val hash = digest("$scope|$u")
                    File(snapshots, "$hash.json").delete()
                    File(metadata, "$hash.html").delete()
                }
            }
        }
    }

    suspend fun quota(): ImageQuota = fetchQuota(null)

    suspend fun resetQuota(): ImageQuota = fetchQuota(
        FormBody.Builder().add("reset_imagelimit", "Reset Limit").build()
    )

    private suspend fun fetchQuota(form: FormBody?): ImageQuota =
        HtmlParser.parseImageQuota(network.html(HOME_URL, form, session = sessions.awaitReady()))

    suspend fun archiveOptions(url: HttpUrl): ArchiveOptions {
        val session = sessions.awaitReady()
        val html = network.html(url, session = session)
        val doc = Jsoup.parse(html)
        val options = doc.select("form").mapNotNull { form ->
            val type = form.selectFirst("input[name=dltype]")?.attr("value")?.takeIf { it in archiveTypes }
                ?: return@mapNotNull null
            val label = form.selectFirst("input[name=dlcheck]")?.attr("value")?.takeIf(String::isNotBlank)
                ?: if (type == "org") "Download Original Archive" else "Download Resample Archive"
            val values = (form.parent()?.takeIf { it.select("strong").isNotEmpty() } ?: form.parent()?.parent())
                ?.select("strong")?.map { it.text() }.orEmpty()
            val size = values.firstOrNull { archiveSizeRx.containsMatchIn(it) }.orEmpty()
            val cost = values.firstOrNull { it != size && archiveCostRx.containsMatchIn(it) }
                ?: "费用由站点结算"
            ArchiveOption(type, label, size, cost)
        }
        if (options.isEmpty()) throw HtmlParser.pageFailure(url, doc, "未找到可用的官方归档。")
        val balance = archiveFundsRx.find(doc.text())?.value.orEmpty()
        return ArchiveOptions(url, options, balance)
    }

    suspend fun archive(url: HttpUrl, option: ArchiveOption, destination: Uri) = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        val temp = File.createTempFile("archive-", ".part", context.cacheDir)
        try {
            val form = FormBody.Builder().add("dltype", option.type).add("dlcheck", option.description).build()
            val html = network.html(url, form, session = session)
            val doc = Jsoup.parse(html)
            val raw = doc.selectFirst("#continue a[href], a[href*=/archive/]")
                ?.attr("href") ?: archiveRedirectRx.find(html)?.groupValues?.get(1)?.replace("&amp;", "&")
            val download = raw?.let(url::resolve)?.newBuilder()?.setQueryParameter("start", "1")?.build()
                ?: throw HtmlParser.pageFailure(url, doc, "站点未返回下载链接，请检查归档和账户余额。")
            network.response(download, session = session) { reply ->
                val source = requireNotNull(reply.body).source()
                if (!source.request(4) || !source.peek().readByteArray(4).contentEquals(zipMagic)) {
                    throw ReaderFailure("服务器未返回有效的 ZIP 文件。")
                }
                temp.outputStream().buffered().use { source.inputStream().copyTo(it) }
            }
            openOutput(destination).use { out -> temp.inputStream().use { it.copyTo(out) } }
        } finally {
            temp.delete()
        }
    }

    suspend fun export(record: DownloadRecord, destination: Uri) = withContext(Dispatchers.IO) {
        val gallery = record.gallery
        if (downloads.downloaded(record) != gallery.pages || gallery.pages <= 0) {
            throw ReaderFailure("下载完成后才可导出。")
        }
        ZipOutputStream(openOutput(destination).buffered()).use { zip ->
            zip.setLevel(0)
            for (index in 1..gallery.pages) {
                val file = downloads.page(gallery, index, record.quality)
                val extension = fileExtension(file).orEmpty()
                if (extension.isEmpty()) throw ReaderFailure("第 $index 页损坏，请重新下载。")
                zip.putNextEntry(ZipEntry("%05d.%s".format(Locale.ROOT, index, extension)))
                file.inputStream().use { it.copyTo(zip) }
                zip.closeEntry()
            }
        }
    }

    suspend fun saveImage(file: File, destination: Uri) = withContext(Dispatchers.IO) {
        openOutput(destination).use { out -> file.inputStream().use { it.copyTo(out) } }
    }

    fun cacheSize(): Long {
        val covers = File(context.cacheDir, "coil_covers")
        return listOf(metadata, snapshots, pictures, covers).sumOf { dir ->
            dir.walkTopDown().filter(File::isFile).sumOf(File::length)
        }
    }

    private fun clearCatalogCache() {
        catalogMemory.evictAll()
        details.evictAll()
        indexes.evictAll()
        routes.evictAll()
        pageMeta.evictAll()
        slowHosts.clear()
        metadata.listFiles().orEmpty().filter { it.extension == "html" }.forEach(File::delete)
        snapshots.listFiles().orEmpty().filter { it.extension == "json" }.forEach(File::delete)
    }

    fun clearCache() = synchronized(diskLock) {
        clearCatalogCache()
        recentReads.evictAll()
        pictures.listFiles().orEmpty().filter { it.extension == "image" }.forEach(File::delete)
    }

    private fun scheduleTrim() {
        val now = System.currentTimeMillis()
        if (now - lastTrim < 4_000L || !trimRunning.compareAndSet(false, true)) return
        lastTrim = now
        maintenanceScope.launch {
            try {
                trimOffHotPath()
            } finally {
                trimRunning.set(false)
            }
        }
    }

    private fun trimOffHotPath() {
        val files = buildList {
            for (dir in listOf(metadata, snapshots, pictures)) {
                dir.listFiles()?.filterTo(this) { file ->
                    when (file.extension) {
                        "html", "json", "image" -> true
                        else -> false
                    }
                }
            }
        }
        val ceiling = preferences.state.value.cacheMb * 1024L * 1024L
        var bytes = files.sumOf(File::length)
        if (bytes <= ceiling) return
        for ((file, _) in evictionOrder(files, recentReads.snapshot())) {
            if (bytes <= ceiling) break
            val size = file.length()
            if (file.delete()) bytes -= size
        }
    }

    private fun openOutput(uri: Uri): OutputStream =
        context.contentResolver.openOutputStream(uri, "wt") ?: throw ReaderFailure("无法打开保存位置。")
}

// A user request that joined a cancelled prefetch still needs the catalog.
// Retry ownership only while this caller is alive, never on HTTP or parser failures.
internal suspend fun <T> ConcurrentHashMap<String, CompletableDeferred<T>>.joinOrFetch(
    key: String, fetch: suspend () -> T
): T {
    val pending = CompletableDeferred<T>()
    while (true) {
        val active = putIfAbsent(key, pending) ?: break
        try {
            return active.await()
        } catch (_: CancellationException) {
            currentCoroutineContext().ensureActive()
            remove(key, active)
        }
    }
    return try {
        fetch().also { pending.complete(it) }
    } catch (error: Throwable) {
        pending.completeExceptionally(error)
        throw error
    } finally {
        remove(key, pending)
    }
}

// Freeze recency before sorting: a comparator must not query the filesystem or a mutable LRU.
internal fun evictionOrder(files: List<File>, reads: Map<String, Long>): List<Pair<File, Long>> =
    files.map { it to (reads[it.path] ?: it.lastModified()) }.sortedBy { it.second }

internal fun stripe(key: String, size: Int): Int = (key.hashCode() and Int.MAX_VALUE) % size

internal fun shouldAbortFailover(error: Throwable): Boolean {
    val msg = error.message.orEmpty()
    return "配额" in msg || "原图链接" in msg || "频繁" in msg || "登录" in msg || "人机验证" in msg ||
        "站点限制" in msg || "代理要求" in msg || "安全连接失败" in msg
}

fun imageExtension(bytes: ByteArray): String? = when {
    bytes.size >= 3 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte() -> "jpg"
    bytes.size >= 8 && bytes.sliceArray(0..7).contentEquals(pngMagic) -> "png"
    bytes.size >= 6 && String(bytes, 0, 6, Charsets.US_ASCII) in gifHeaders -> "gif"
    bytes.size >= 12 && String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" &&
        String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "webp"
    bytes.size >= 12 && String(bytes, 4, 8, Charsets.US_ASCII) in avifHeaders -> "avif"
    else -> null
}

fun digest(value: String): String {
    val bytes = MessageDigest.getInstance("SHA-256").digest(value.toByteArray())
    val out = CharArray(bytes.size * 2)
    for (i in bytes.indices) {
        val v = bytes[i].toInt() and 0xFF
        out[i * 2] = HEX_CHARS[v ushr 4]
        out[i * 2 + 1] = HEX_CHARS[v and 0x0F]
    }
    return String(out)
}

inline fun <T> readerResult(block: () -> T): Result<T> = try {
    Result.success(block())
} catch (error: CancellationException) {
    throw error
} catch (error: Exception) {
    Result.failure(error)
}

fun Throwable.userMessage(): String =
    if (this is ReaderFailure) message.orEmpty() else "操作未完成，请检查网络或存储空间后重试。"

fun fileExtension(file: File): String? = runCatching {
    file.inputStream().use { input ->
        val prefix = ByteArray(16)
        val size = input.read(prefix).coerceAtLeast(0)
        imageExtension(prefix.copyOf(size))
    }
}.getOrNull()

// POST may return a close-window form. Verify once with a fresh GET, never repeat the write.
internal suspend fun submitFavorite(slot: Int?, note: String, fetch: suspend (FormBody?) -> String) {
    val sentNote = if (slot == null) "" else note.take(200)
    val form = FormBody.Builder()
        .add("favcat", slot?.toString() ?: "favdel")
        .add("favnote", sentNote)
        .add("apply", if (slot != null) "Add to Favorites" else "Apply Changes")
        .add("update", "1")
        .build()
    fetch(form)
    val confirmed = try {
        HtmlParser.favoriteOptions(fetch(null))
    } catch (error: CancellationException) {
        throw error
    } catch (_: java.io.IOException) {
        throw ReaderFailure("已提交，暂时无法确认结果。请刷新云端收藏核对，无需重复提交。")
    }
    if (confirmed.selected != slot) throw ReaderFailure("站点返回的收藏状态与所选操作不一致，请刷新云端收藏核对。")
    if (slot != null && confirmed.note != normalizedFavoriteNote(sentNote)) {
        throw ReaderFailure("收藏分类已确认，但备注与提交内容不一致，请重新打开查看。")
    }
}

internal fun renameForm(html: String, slot: Int, name: String): FormBody {
    if (slot !in 0..9 || name.isBlank() || name.length > 20) throw ReaderFailure("名称须为 1–20 个字符。")
    val invalid = "未能读取完整的账号设置，已取消改名。"
    val form = Jsoup.parse(html).selectFirst("form[method=post]:has(input[name=favorite_0])")
        ?: throw ReaderFailure(invalid)
    val fields = FormBody.Builder()
    for (input in form.select("input[name],textarea[name],select[name]")) {
        val key = input.attr("name")
        if (key.isEmpty() || input.hasAttr("disabled")) continue
        val type = input.attr("type").lowercase()
        if (type in listOf("radio", "checkbox") && !input.hasAttr("checked")) continue
        if (type == "submit" && key != "apply") continue
        val value = when {
            key == "favorite_$slot" -> name
            input.tagName() == "select" -> {
                val options = input.select("option:not([disabled])")
                val selected = options.firstOrNull { it.hasAttr("selected") } ?: options.firstOrNull()
                    ?: throw ReaderFailure(invalid)
                if (selected.hasAttr("value")) selected.attr("value") else selected.text()
            }
            input.tagName() == "textarea" -> input.wholeText()
            type in listOf("checkbox", "radio") && !input.hasAttr("value") -> "on"
            else -> input.attr("value")
        }
        fields.add(key, value)
    }
    val body = fields.build()
    val names = (0 until body.size).map(body::name)
    for (key in (0..9).map { "favorite_$it" } + listOf("apply", "xu", "co")) {
        if (names.count { it == key } != 1) throw ReaderFailure(invalid)
    }
    return body
}
