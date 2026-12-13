package org.ehviewer.mobile

import android.content.Context
import android.net.Uri
import android.os.SystemClock
import android.util.LruCache
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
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
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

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
    private val imageLocks = List(64) { Mutex() }
    private val metadataLocks = List(32) { Mutex() }
    private val diskLock = Any()
    private val sheetLocks = List(24) { Mutex() }
    private val detailLocks = List(24) { Mutex() }
    private val routeLocks = List(16) { Mutex() }
    // Pace E-Hentai showpage JSON API calls so multi-page prefetch bursts never trip anti-flood limits.
    private val showPageGate = Semaphore(2)
    private val catalogMemory = LruCache<String, TimedCatalog>(24)
    private val inflightCatalogs = ConcurrentHashMap<String, CompletableDeferred<Catalog>>()
    private val details = LruCache<String, TimedDetail>(36)
    private val routes = LruCache<String, RouteKey>(24)
    private val pageMeta = LruCache<String, TimedPage>(160)
    private val recentReads = LruCache<String, Long>(1024)
    private val slowHosts = ConcurrentHashMap<String, Long>()

    private data class TimedCatalog(val value: Catalog, val expires: Long)
    private data class TimedDetail(val value: Detail, val expires: Long)
    private data class TimedPage(val value: ImagePage, val expires: Long)
    private data class RouteKey(val value: String?, val retryAt: Long = 0)
    private var lastTrim = 0L

    /** Fast JSON snapshot read (~3ms) for instant startup & Stale-While-Revalidate. */
    suspend fun catalogSnapshot(url: HttpUrl): CatalogSnapshot? = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        val scopeKey = session.cacheKey()
        val key = digest("$scopeKey|$url")
        val snapFile = File(snapshots, "$key.json")
        val now = System.currentTimeMillis()
        val metaMinutes = preferences.state.value.metaMinutes
        if (snapFile.isFile) {
            val parsed = runCatching {
                val json = JSONObject(snapFile.readText())
                val savedAt = json.optLong("savedAt", snapFile.lastModified())
                val catalog = Catalog.fromJson(json.getJSONObject("catalog")) ?: return@runCatching null
                CatalogSnapshot(catalog, isSnapshotFresh(savedAt, now, metaMinutes))
            }.getOrNull()
            if (parsed != null) return@withContext parsed
            snapFile.delete()
        }
        // Fallback: upgrade legacy HTML cache on first launch after update.
        val htmlFile = File(metadata, "$key.html")
        if (htmlFile.isFile) {
            val savedAt = htmlFile.lastModified()
            val parsed = runCatching { HtmlParser.catalog(url, htmlFile.readText()) }.getOrNull()
            if (parsed != null) {
                writeCatalogSnapshot(scopeKey, url, parsed, savedAt)
                return@withContext CatalogSnapshot(parsed, isSnapshotFresh(savedAt, now, metaMinutes))
            }
        }
        null
    }

    suspend fun catalog(url: HttpUrl, fresh: Boolean = false): Catalog {
        val session = sessions.awaitReady()
        val memKey = "${session.cacheKey()}|$url"
        val nowMono = SystemClock.elapsedRealtime()
        if (!fresh) {
            catalogMemory.get(memKey)?.let { cached ->
                if (cached.expires > nowMono) return cached.value
            }
            inflightCatalogs[memKey]?.let { existing ->
                return existing.await()
            }
        }
        val deferred = CompletableDeferred<Catalog>()
        val joined = if (!fresh) inflightCatalogs.putIfAbsent(memKey, deferred) else null
        if (joined != null) {
            return joined.await()
        }
        return try {
            val result = metadata(url, fresh, HtmlParser::catalog)
            if (session == sessions.value) {
                val ttlMs = maxOf(preferences.state.value.metaMinutes, 1) * 60_000L
                catalogMemory.put(memKey, TimedCatalog(result, SystemClock.elapsedRealtime() + ttlMs))
                withContext(Dispatchers.IO) {
                    writeCatalogSnapshot(session.cacheKey(), url, result, System.currentTimeMillis())
                }
            }
            deferred.complete(result)
            result
        } catch (t: Throwable) {
            deferred.completeExceptionally(t)
            throw t
        } finally {
            inflightCatalogs.remove(memKey, deferred)
        }
    }

    /** Quietly prefetches a catalog URL into RAM + disk cache if not already fresh or in-flight. */
    suspend fun prefetchCatalog(url: HttpUrl): Catalog? {
        val session = sessions.awaitReady()
        val memKey = "${session.cacheKey()}|$url"
        catalogMemory.get(memKey)?.let { cached ->
            if (cached.expires > SystemClock.elapsedRealtime()) return cached.value
        }
        return runCatching { catalog(url, fresh = false) }.getOrNull()
    }

    private fun writeCatalogSnapshot(scopeKey: String, url: HttpUrl, catalog: Catalog, savedAt: Long) {
        val key = digest("$scopeKey|$url")
        val file = File(snapshots, "$key.json")
        val payload = JSONObject().put("savedAt", savedAt).put("catalog", catalog.toJson()).toString()
        synchronized(diskLock) {
            val temp = File.createTempFile("snap-", ".part", snapshots)
            try {
                temp.writeText(payload)
                java.nio.file.Files.move(
                    temp.toPath(),
                    file.toPath(),
                    java.nio.file.StandardCopyOption.REPLACE_EXISTING
                )
            } catch (_: Exception) {
                // Non-fatal: snapshot is a read-through optimization.
            } finally {
                temp.delete()
            }
        }
    }

    /** Returns cached detail from memory or disk (even if stale) for instant DetailsScreen rendering. */
    suspend fun cachedDetail(gallery: Gallery, overview: Int = 0): Pair<Detail, Boolean>? = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        val root = galleryAddress(gallery.url) ?: return@withContext null
        val key = "${session.cacheKey()}|$root|$overview"
        val nowMono = SystemClock.elapsedRealtime()
        details.get(key)?.let { cached ->
            return@withContext cached.value to (cached.expires > nowMono)
        }
        val url = root.newBuilder().apply {
            if (overview > 0) addQueryParameter("p", overview.toString())
        }.build()
        val file = File(metadata, "${digest("${session.cacheKey()}|$url")}.html")
        if (!file.isFile) return@withContext null
        val ttl = preferences.state.value.metaMinutes * 60_000L
        val isFresh = ttl > 0 && (System.currentTimeMillis() - file.lastModified()) in 0 until ttl
        val parsed = runCatching { HtmlParser.detail(url, file.readText()) }.getOrNull() ?: return@withContext null
        if (isFresh) {
            details.put(key, TimedDetail(parsed, nowMono + maxOf(ttl, 30_000L)))
        }
        parsed to isFresh
    }

    suspend fun detail(gallery: Gallery, overview: Int = 0, fresh: Boolean = false): Detail {
        return withContext(Dispatchers.IO) {
            val session = sessions.awaitReady()
            val root = requireNotNull(galleryAddress(gallery.url))
            val key = "${session.cacheKey()}|$root|$overview"
            detailLocks[stripe(key, detailLocks.size)].withLock {
                val cached = details.get(key)
                if (!fresh && cached != null && cached.expires > SystemClock.elapsedRealtime()) {
                    return@withLock cached.value
                }
                val url = root.newBuilder().apply {
                    if (overview > 0) addQueryParameter("p", overview.toString())
                }.build()
                metadata(url, fresh, HtmlParser::detail).also { detail ->
                    val ttl = preferences.state.value.metaMinutes * 60_000L
                    details.put(key, TimedDetail(detail, SystemClock.elapsedRealtime() + maxOf(ttl, 30_000L)))
                }
            }
        }
    }

    /** Proactively fetches the next overview HTML chunk before the reader crosses a 20/40-page boundary. */
    suspend fun warmPageIndex(gallery: Gallery, currentPage: Int) {
        if (gallery.pages <= 1) return
        readerResult {
            val first = detail(gallery, 0)
            val chunkSize = first.previews.keys.maxOrNull()?.takeIf { it > 0 } ?: return
            val currentChunk = (currentPage - 1) / chunkSize
            val chunkEnd = (currentChunk + 1) * chunkSize
            if (currentPage >= chunkEnd - 8 && chunkEnd < gallery.pages) {
                detail(gallery, currentChunk + 1)
            }
        }
    }

    private suspend fun <T> metadata(url: HttpUrl, fresh: Boolean, parse: (HttpUrl, String) -> T): T =
        withContext(Dispatchers.IO) {
            val session = sessions.awaitReady()
            val scopeKey = session.cacheKey()
            val key = digest("$scopeKey|$url")
            val file = File(metadata, "$key.html")
            metadataLocks[stripe(key, metadataLocks.size)].withLock {
                val ttl = preferences.state.value.metaMinutes * 60_000L
                val isCurrent = file.isFile && System.currentTimeMillis() - file.lastModified() in 0 until ttl
                if (!fresh && isCurrent) {
                    try {
                        return@withLock parse(url, file.readText())
                    } catch (_: java.io.IOException) {
                        file.delete()
                    }
                }
                val source = network.html(url, session = session)
                val result = parse(url, source)
                if (ttl > 0 && session == sessions.value) {
                    synchronized(diskLock) {
                        if (session == sessions.value) {
                            val temp = File.createTempFile("metadata-", ".part", metadata)
                            try {
                                temp.writeText(source)
                                java.nio.file.Files.move(temp.toPath(), file.toPath(),
                                    java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                            } finally {
                                temp.delete()
                            }
                        }
                    }
                }
                result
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
        // Keep v0.1.0 disk filenames valid across upgrades.
        val key = digest("${session.member}|${session.hash}|${session.pass}|${gallery.key}|${gallery.url}|$number|$quality")
        val picture = File(pictures, "$key.image")
        imageLocks[stripe(key, imageLocks.size)].withLock {
            if (!reload && picture.isFile) {
                recentReads.put(picture.path, System.currentTimeMillis())
                return@withLock picture
            }
            val temp = File.createTempFile("page-", ".part", pictures)
            try {
                val initial = pageAddress(gallery, number)
                val data = resolveImage(initial, gallery, number, session, reload)
                try {
                    fetchWithFailover(initial, data, quality, session, temp, reload)
                } catch (error: Exception) {
                    evictPageMeta(gallery, number, session)
                    throw error
                }
                java.nio.file.Files.move(temp.toPath(), picture.toPath(), java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                trim()
                picture
            } finally {
                temp.delete()
            }
        }
    }

    /**
     * Streams a gallery page directly into the offline target file without double-writing through the read cache.
     * Reuses an existing read-cache file if already downloaded, and returns transferred byte count.
     */
    suspend fun downloadPageTo(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        target: File
    ): Long = withContext(Dispatchers.IO) {
        if (target.isFile && target.length() > 0L) return@withContext 0L
        val session = sessions.awaitReady()
        val key = digest("${session.member}|${session.hash}|${session.pass}|${gallery.key}|${gallery.url}|$number|$quality")
        val cached = File(pictures, "$key.image")
        val directory = requireNotNull(target.parentFile)
        directory.mkdirs()
        imageLocks[stripe(key, imageLocks.size)].withLock {
            if (target.isFile && target.length() > 0L) return@withLock 0L
            val temp = File.createTempFile("download-", ".part", directory)
            try {
                if (cached.isFile && cached.length() > 0L) {
                    cached.copyTo(temp, overwrite = true)
                } else {
                    val initial = pageAddress(gallery, number)
                    val data = resolveImage(initial, gallery, number, session, reload = false)
                    try {
                        fetchWithFailover(initial, data, quality, session, temp, forceSwitch = false)
                    } catch (error: Exception) {
                        evictPageMeta(gallery, number, session)
                        throw error
                    }
                }
                val bytes = temp.length()
                java.nio.file.Files.move(
                    temp.toPath(),
                    target.toPath(),
                    java.nio.file.StandardCopyOption.REPLACE_EXISTING
                )
                bytes
            } finally {
                temp.delete()
            }
        }
    }

    /** Fast-failover H@H download: skips known slow nodes and switches via ?nl= up to 2 hops on stalls. */
    private suspend fun fetchWithFailover(
        pageUrl: HttpUrl,
        initialData: ImagePage,
        quality: PictureQuality,
        session: Session,
        target: File,
        forceSwitch: Boolean
    ) {
        var currentUrl = pageUrl
        var current = initialData
        val skipFirst = forceSwitch || (isHostSlow(current.image.host) && current.retryKey != null)
        if (skipFirst && current.retryKey != null) {
            currentUrl = currentUrl.newBuilder().addQueryParameter("nl", current.retryKey).build()
            current = HtmlParser.image(currentUrl, network.html(currentUrl, session = session))
        }
        var lastError: java.io.IOException? = null
        val maxAttempts = if (current.retryKey != null) 3 else 1
        for (attempt in 0 until maxAttempts) {
            val hasNextHop = attempt < maxAttempts - 1 && current.retryKey != null
            val quickTimeout = hasNextHop && quality != PictureQuality.Original
            try {
                fetchQuality(current, quality, session, target, quickTimeout)
                slowHosts.remove(current.image.host)
                return
            } catch (error: java.io.IOException) {
                lastError = error
                if (shouldAbortFailover(error) || !hasNextHop) throw error
                markHostSlow(current.image.host)
                val nextNl = current.retryKey ?: throw error
                currentUrl = currentUrl.newBuilder().addQueryParameter("nl", nextNl).build()
                current = HtmlParser.image(currentUrl, network.html(currentUrl, session = session))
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
        pageMeta.remove("${session.cacheKey()}|${gallery.url}|$number")
    }

    private suspend fun resolveImage(
        url: HttpUrl, gallery: Gallery, number: Int, session: Session, reload: Boolean
    ): ImagePage {
        val route = "${session.cacheKey()}|${gallery.url}"
        val metaKey = "$route|$number"
        val now = SystemClock.elapsedRealtime()
        if (!reload) {
            pageMeta.get(metaKey)?.takeIf { it.expires > now }?.let { return it.value }
        } else {
            pageMeta.remove(metaKey)
            return readImageHtml(url, session, route).also {
                pageMeta.put(metaKey, TimedPage(it, now + 480_000L))
            }
        }
        if (routes.get(route) == null) {
            routeLocks[stripe(route, routeLocks.size)].withLock {
                if (routes.get(route) == null) {
                    return readImageHtml(url, session, route).also {
                        pageMeta.put(metaKey, TimedPage(it, SystemClock.elapsedRealtime() + 480_000L))
                    }
                }
            }
        }
        val saved = routes.get(route)
        if (saved?.value != null && saved.retryAt <= now) {
            val data = showPageGate.withPermit {
                readerResult { network.showPage(url, gallery, number, saved.value, session) }
            }
            data.getOrNull()?.let { resolved ->
                pageMeta.put(metaKey, TimedPage(resolved, SystemClock.elapsedRealtime() + 480_000L))
                return resolved
            }
            val failure = data.exceptionOrNull()
            if (failure?.message?.contains("配额") == true) throw failure
            if (routes.get(route) == saved) routes.put(route, RouteKey(saved.value, now + 30_000L))
        }
        return readImageHtml(url, session, route).also {
            pageMeta.put(metaKey, TimedPage(it, SystemClock.elapsedRealtime() + 480_000L))
        }
    }

    private suspend fun readImageHtml(url: HttpUrl, session: Session, route: String): ImagePage =
        HtmlParser.image(url, network.html(url, session = session)).also { page ->
            val active = routes.get(route)
            val key = page.showKey
            if (active == null || (key != null && active.value != key)) routes.put(route, RouteKey(key))
        }

    private suspend fun pageAddress(gallery: Gallery, number: Int): HttpUrl {
        val first = detail(gallery)
        first.previews[number]?.let { return it.url }
        val size = first.previews.keys.maxOrNull()?.takeIf { it > 0 }
            ?: throw ReaderFailure("站点没有提供页图索引。")
        val index = (number - 1) / size
        return detail(gallery, index).previews[number]?.url
            ?: throw ReaderFailure("找不到第 $number 页。")
    }

    private suspend fun fetchQuality(
        data: ImagePage, quality: PictureQuality, session: Session, target: File, quick: Boolean = false
    ) {
        if (quality != PictureQuality.Standard && data.original != null) {
            try {
                streamImage(data.original, session, target)
                return
            } catch (error: java.io.IOException) {
                if (quality == PictureQuality.Original) throw error
            }
        } else if (quality == PictureQuality.Original) {
            throw ReaderFailure("站点没有提供可用的原图链接。可在设置更改图片质量。")
        }
        streamImage(
            data.image,
            session,
            target,
            connectTimeoutMs = if (quick) 4_000 else 0,
            readTimeoutMs = if (quick) 6_000 else 0
        )
    }

    private suspend fun streamImage(
        url: HttpUrl,
        session: Session,
        target: File,
        connectTimeoutMs: Long = 0,
        readTimeoutMs: Long = 0
    ) {
        network.response(
            url,
            session,
            connectTimeoutMs = connectTimeoutMs,
            readTimeoutMs = readTimeoutMs
        ) { reply ->
            val body = requireNotNull(reply.body)
            val source = body.source()
            val prefix = source.peek().readByteArray(minOf(16, if (source.request(16)) 16 else source.buffer.size))
            if (imageExtension(prefix) == null) {
                throw ReaderFailure("图片服务器未返回有效图片，可能需要登录或更换线路。")
            }
            target.outputStream().buffered().use { output -> source.inputStream().copyTo(output) }
        }
    }

    suspend fun thumbnail(preview: Preview): Any? = withContext(Dispatchers.IO) {
        if (preview.image.isBlank() || preview.sprite == null) return@withContext preview.image.ifBlank { null }
        val sprite = preview.sprite
        val key = digest("sprite|${preview.image}|$sprite")
        val target = File(pictures, "$key.image")
        imageLocks[stripe(key, imageLocks.size)].withLock {
            if (!target.isFile) {
                val session = sessions.awaitReady()
                val sheetKey = digest("sheet|${preview.image}")
                val original = File(pictures, "$sheetKey.image")
                val crop = sheetLocks[stripe(sheetKey, sheetLocks.size)].withLock {
                    if (!original.isFile) {
                        val temp = File.createTempFile("sheet-", ".part", pictures)
                        try {
                            streamImage(preview.image.toHttpUrl(), session, temp)
                            java.nio.file.Files.move(temp.toPath(), original.toPath(),
                                java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                        } finally {
                            temp.delete()
                        }
                    }
                    decodeSprite(original, sprite)
                } ?: return@withLock null
                val temp = File.createTempFile("thumb-", ".part", pictures)
                try {
                    val written = temp.outputStream().use { crop.compress(android.graphics.Bitmap.CompressFormat.JPEG, 88, it) }
                    if (!written) return@withLock null
                    java.nio.file.Files.move(temp.toPath(), target.toPath(),
                        java.nio.file.StandardCopyOption.REPLACE_EXISTING)
                    trim()
                } finally {
                    crop.recycle()
                    temp.delete()
                }
            }
            recentReads.put(target.path, System.currentTimeMillis())
            target
        }
    }

    @Suppress("DEPRECATION")
    private fun decodeSprite(source: File, sprite: Sprite): android.graphics.Bitmap? {
        val decoder = if (android.os.Build.VERSION.SDK_INT >= 31) {
            android.graphics.BitmapRegionDecoder.newInstance(source.path)
        } else android.graphics.BitmapRegionDecoder.newInstance(source.path, false)
        return try {
            if (sprite.x < 0 || sprite.y < 0 || sprite.width <= 0 || sprite.height <= 0 ||
                sprite.width > decoder.width - sprite.x || sprite.height > decoder.height - sprite.y
            ) return null
            decoder.decodeRegion(android.graphics.Rect(sprite.x, sprite.y,
                sprite.x + sprite.width, sprite.y + sprite.height), null)
        } finally {
            decoder.recycle()
        }
    }

    suspend fun favoriteOptions(gallery: Gallery): FavoriteOptions {
        val session = sessions.awaitReady()
        return HtmlParser.favoriteOptions(network.html(favoriteEndpoint(gallery), session = session))
    }

    suspend fun updateFavorite(gallery: Gallery, slot: Int?, note: String) {
        val session = sessions.awaitReady()
        val endpoint = favoriteEndpoint(gallery)
        val selected = if (slot != null) slot.toString() else "favdel"
        val data = FormBody.Builder().add("favcat", selected).add("favnote", note.take(200))
            .add("apply", if (slot != null) "Add to Favorites" else "Apply Changes").add("update", "1").build()
        val result = network.html(endpoint, data, session = session)
        if (result.isBlank() || Regex("log on|logged in|invalid gallery", RegexOption.IGNORE_CASE).containsMatchIn(result)) {
            throw ReaderFailure("云端收藏更新失败，请检查会话。")
        }
        val saved = favoriteOptions(gallery)
        if (saved.selected != slot) throw ReaderFailure("站点未确认收藏更新，请重试。")
    }

    suspend fun quota(): ImageQuota {
        val session = sessions.awaitReady()
        val url = "https://e-hentai.org/home.php".toHttpUrl()
        return HtmlParser.parseImageQuota(network.html(url, session = session))
    }

    suspend fun resetQuota(): ImageQuota {
        val session = sessions.awaitReady()
        val url = "https://e-hentai.org/home.php".toHttpUrl()
        val form = FormBody.Builder().add("reset_imagelimit", "Reset Limit").build()
        return HtmlParser.parseImageQuota(network.html(url, form, session = session))
    }

    suspend fun archiveOptions(url: HttpUrl): ArchiveOptions {
        val session = sessions.awaitReady()
        val html = network.html(url, session = session)
        val doc = Jsoup.parse(html)
        val options = doc.select("form").mapNotNull { form ->
            val type = form.selectFirst("input[name=dltype]")?.attr("value")?.takeIf { it in setOf("org", "res") }
                ?: return@mapNotNull null
            val label = form.selectFirst("input[name=dlcheck]")?.attr("value")?.takeIf(String::isNotBlank)
                ?: if (type == "org") "Download Original Archive" else "Download Resample Archive"
            val values = (form.parent()?.takeIf { it.select("strong").isNotEmpty() } ?: form.parent()?.parent())
                ?.select("strong")?.map { it.text() }.orEmpty()
            val size = values.firstOrNull { Regex("(?i)\\b[KMGT]i?B\\b").containsMatchIn(it) }.orEmpty()
            val cost = values.firstOrNull { it != size && Regex("(?i)gp|credits|free").containsMatchIn(it) }
                ?: "费用由站点结算"
            ArchiveOption(type, label, size, cost)
        }
        if (options.isEmpty()) throw HtmlParser.pageFailure(url, html, "未找到可用的官方归档。")
        val balance = Regex("(?i)Current funds:\\s*[0-9,]+\\s*(?:GP|Credits)(?:\\s+[0-9,]+\\s*Credits)?")
            .find(doc.text())?.value.orEmpty()
        return ArchiveOptions(url, options, balance)
    }

    suspend fun archive(url: HttpUrl, option: ArchiveOption, destination: Uri) = withContext(Dispatchers.IO) {
        val session = sessions.awaitReady()
        val temp = File.createTempFile("archive-", ".part", context.cacheDir)
        try {
            val form = FormBody.Builder().add("dltype", option.type).add("dlcheck", option.description).build()
            val html = network.html(url, form, session = session)
            val raw = Jsoup.parse(html).selectFirst("#continue a[href], a[href*=/archive/]")
                ?.attr("href") ?: Regex("""document\.location\s*=\s*["']([^"']+)["']""")
                .find(html)?.groupValues?.get(1)?.replace("&amp;", "&")
            val download = raw?.let(url::resolve)?.newBuilder()?.setQueryParameter("start", "1")?.build()
                ?: throw HtmlParser.pageFailure(url, html, "站点未返回下载链接，请检查归档和账户余额。")
            network.response(download, session = session) { reply ->
                val source = requireNotNull(reply.body).source()
                if (!source.request(4) || !source.peek().readByteArray(4).contentEquals(byteArrayOf(80, 75, 3, 4))) {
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

    fun cacheSize(): Long = synchronized(diskLock) {
        val covers = File(context.cacheDir, "coil_covers")
        listOf(metadata, snapshots, pictures, covers).sumOf { dir ->
            dir.walkTopDown().filter(File::isFile).sumOf(File::length)
        }
    }

    fun clearCatalogCache() = synchronized(diskLock) {
        catalogMemory.evictAll()
        details.evictAll()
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

    private fun trim() = synchronized(diskLock) {
        val now = System.currentTimeMillis()
        if (now - lastTrim < 4_000) return@synchronized
        lastTrim = now
        val files = listOf(metadata, snapshots, pictures).flatMap { it.listFiles().orEmpty().asList() }
            .filter { it.extension == "html" || it.extension == "json" || it.extension == "image" }
        val ceiling = preferences.state.value.cacheMb * 1024L * 1024
        var bytes = files.sumOf(File::length)
        if (bytes <= ceiling) return@synchronized
        files.sortedBy { recentReads.get(it.path) ?: it.lastModified() }.forEach { file ->
            if (bytes <= ceiling) return@forEach
            val size = file.length()
            if (file.delete()) bytes -= size
        }
    }

    private fun openOutput(uri: Uri): OutputStream =
        context.contentResolver.openOutputStream(uri, "wt") ?: throw ReaderFailure("无法打开保存位置。")
}

internal fun stripe(key: String, size: Int): Int = (key.hashCode() and Int.MAX_VALUE) % size

internal fun shouldAbortFailover(error: Throwable): Boolean {
    val msg = error.message.orEmpty()
    return "配额" in msg || "原图链接" in msg
}

private fun Session.cacheKey(): String = digest("$member|$hash|$pass")

fun imageExtension(bytes: ByteArray): String? = when {
    bytes.size >= 3 && bytes[0] == 0xFF.toByte() && bytes[1] == 0xD8.toByte() && bytes[2] == 0xFF.toByte() -> "jpg"
    bytes.size >= 8 && bytes.sliceArray(0..7).contentEquals(byteArrayOf(-119, 80, 78, 71, 13, 10, 26, 10)) -> "png"
    bytes.size >= 6 && String(bytes, 0, 6, Charsets.US_ASCII) in setOf("GIF87a", "GIF89a") -> "gif"
    bytes.size >= 12 && String(bytes, 0, 4, Charsets.US_ASCII) == "RIFF" &&
        String(bytes, 8, 4, Charsets.US_ASCII) == "WEBP" -> "webp"
    bytes.size >= 12 && String(bytes, 4, 8, Charsets.US_ASCII) in setOf("ftypavif", "ftypavis") -> "avif"
    else -> null
}

fun digest(value: String): String = MessageDigest.getInstance("SHA-256")
    .digest(value.toByteArray()).joinToString("") { "%02x".format(it) }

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
