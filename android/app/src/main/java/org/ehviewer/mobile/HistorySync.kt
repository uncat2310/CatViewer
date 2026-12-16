package org.ehviewer.mobile

import android.content.Context
import androidx.core.content.edit
import kotlinx.coroutines.*
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.Credentials
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.security.SecureRandom
import java.util.Base64
import java.util.UUID
import java.util.concurrent.TimeUnit
import javax.crypto.Cipher
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.SecretKeySpec

internal data class SyncProfile(
    val address: String = "", val user: String = "",
    val token: String = "", val auto: Boolean = true,
    val device: String = UUID.randomUUID().toString().replace("-", "")
)

internal class HistoryCipher(input: String) {
    private val prefix = "CV3."
    private val key = SecretKeySpec(Base64.getDecoder().decode(input).also {
        require(it.size == 32) { HistoryCodec.INVALID }
    }, "AES")

    fun seal(raw: ByteArray): String {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.ENCRYPT_MODE, key)
        return (prefix + Base64.getEncoder().encodeToString(c.iv + c.doFinal(raw))).also {
            require(it.length <= HistoryCodec.LIMIT) { "记录过多，已停止同步以免截断" }
        }
    }
    fun open(text: String): ByteArray {
        require(text.length <= HistoryCodec.LIMIT) { HistoryCodec.INVALID }
        require(text.startsWith(prefix)) { HistoryCodec.INVALID }
        val bytes = Base64.getDecoder().decode(text.drop(prefix.length))
        require(bytes.size >= 28) { HistoryCodec.INVALID }
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, bytes, 0, 12))
        return c.doFinal(bytes, 12, bytes.size - 12)
    }
}

internal object HistoryCodec {
    const val LIMIT = 8_000_000
    const val INVALID = "云端同步文件缺失或损坏，已停止同步"
    fun progressDelay(now: Long, first: Long, last: Long?) =
        (minOf(first + 20_000, maxOf(now + 2_000, (last ?: (now - 12_000)) + 12_000)) - now).coerceAtLeast(0)
    fun key() = Base64.getEncoder().encodeToString(ByteArray(32).also { SecureRandom().nextBytes(it) })
    fun newer(a: Entry, b: Entry?) = b == null || a.timestamp > b.timestamp ||
        (a.timestamp == b.timestamp && b.page != 0 && (a.page == 0 || a.page > b.page))
    private val link = Regex("https://(?:e-hentai|exhentai)[.]org/g/[1-9][0-9]{0,14}/[0-9a-fA-F]{10}/")
    fun valid(e: Entry) = link.matches(e.gallery.url) && e.gallery.title.toByteArray().size <= 4096 &&
        (e.page in 1..100000 || (e.page == 0 && e.gallery.title.isEmpty() && e.gallery.pages == 0)) && e.gallery.pages in 0..100000 && e.timestamp in 1..32503680000000L
    fun safeCover(raw: String): String {
        if (raw.isEmpty() || raw.length > 2048) return ""
        val url = raw.toHttpUrlOrNull() ?: return ""
        return raw.takeIf {
            url.isHttps && url.port == 443 && url.username.isEmpty() && url.password.isEmpty() &&
                (url.host == "s.exhentai.org" || url.host == "ehgt.org" || url.host.endsWith(".ehgt.org"))
        }.orEmpty()
    }

    // No favorite flag, highlights or per-account tag colors in the shared representation.
    fun portable(e: Entry): Entry {
        val g = e.gallery
        val rating = g.rating.takeIf { it.length <= 16 && (it.toDoubleOrNull() ?: -1.0) in 0.0..5.0 }.orEmpty()
        val gallery = if (e.page == 0) Gallery(g.url, g.title, pages = g.pages) else
            Gallery(g.url, g.title, safeCover(g.cover), g.category.take(80), g.pages, g.language.take(80),
                rating, g.posted.take(80), historyUploader = g.historyUploader.take(256),
                tagKeys = g.tagKeys.take(256).filter { ':' in it && it.toByteArray().size <= 512 })
        return Entry(gallery, e.page, e.timestamp)
    }

    fun merge(a: Entry, b: Entry?): Entry {
        if (b == null || a.gallery.url != b.gallery.url) return if (newer(a, b)) a else requireNotNull(b)
        val keep = if (newer(a, b)) a else b
        val other = if (keep === a) b else a
        if (keep.page == 0 || other.page == 0) return keep
        val filled = fill(keep.gallery, other.gallery)
        return if (filled === keep.gallery) keep else keep.copy(gallery = filled)
    }

    private fun fill(g: Gallery, h: Gallery): Gallery {
        if (g.url != h.url || g === h) return g
        if (g.tagKeys.size >= h.tagKeys.size && (g.pages > 0 || h.pages <= 0) &&
            (g.cover.isNotEmpty() || h.cover.isEmpty()) && (g.category.isNotEmpty() || h.category.isEmpty()) &&
            (g.language.isNotEmpty() || h.language.isEmpty()) && (g.rating.isNotEmpty() || h.rating.isEmpty()) &&
            (g.posted.isNotEmpty() || h.posted.isEmpty()) && (g.historyUploader.isNotEmpty() || h.historyUploader.isEmpty())) return g
        return g.copy(
            cover = g.cover.ifEmpty { h.cover }, category = g.category.ifEmpty { h.category },
            pages = g.pages.takeIf { it > 0 } ?: h.pages, language = g.language.ifEmpty { h.language },
            rating = g.rating.ifEmpty { h.rating }, posted = g.posted.ifEmpty { h.posted },
            historyUploader = g.historyUploader.ifEmpty { h.historyUploader },
            tagKeys = if (g.tagKeys.size >= h.tagKeys.size) g.tagKeys else h.tagKeys
        )
    }

    fun fromRecord(o: JSONObject): Entry {
        val meta = o.optJSONObject("meta")
        val tags = meta?.optJSONArray("tags")
        val g = Gallery(o.getString("url"), o.getString("title"), pages = o.getInt("pages"),
            cover = meta?.optString("cover").orEmpty(), category = meta?.optString("category").orEmpty(),
            language = meta?.optString("language").orEmpty(), rating = meta?.optString("rating").orEmpty(),
            posted = meta?.optString("posted").orEmpty(), historyUploader = meta?.optString("uploader").orEmpty(),
            tagKeys = if (tags == null) emptyList() else List(minOf(256, tags.length())) { tags.optString(it) })
        return portable(Entry(g, o.getInt("page"), o.getLong("at")))
    }

    fun toRecord(e: Entry): JSONObject {
        val g = e.gallery
        val record = JSONObject().put("url", g.url).put("title", g.title)
            .put("pages", g.pages).put("at", e.timestamp).put("page", e.page)
        if (e.page > 0 && (g.cover.isNotEmpty() || g.category.isNotEmpty() || g.tagKeys.isNotEmpty())) {
            record.put("meta", JSONObject().put("cover", g.cover).put("category", g.category)
                .put("language", g.language).put("rating", g.rating).put("posted", g.posted)
                .put("uploader", g.historyUploader).put("tags", JSONArray(g.tagKeys)))
        }
        return record
    }
    fun apply(current: Map<String, Entry>, before: Map<String, Entry>,
              records: Map<String, Entry>, cutoff: Long): Map<String, Entry> {
        // Most pulls have no changes. Copy the map only for the first real edit.
        var result: MutableMap<String, Entry>? = null
        fun writable() = result ?: current.toMutableMap().also { result = it }
        fun remove(key: String, entry: Entry) {
            if (entry.favorite) writable()[key] = entry.copy(page = 0) else writable().remove(key)
        }
        if (cutoff > 0) current.forEach { (key, entry) ->
            if (entry.page > 0 && entry.timestamp <= cutoff && entry == before[key]) remove(key, entry)
        }
        for ((key, item) in records) {
            val old = current[key]
            if (old?.page != before[key]?.page || old?.timestamp != before[key]?.timestamp ||
                item.timestamp <= cutoff) continue
            if (item.page == 0) {
                if (old != null && old.page > 0 && newer(item, old)) remove(key, old)
            } else {
                val gallery = if (old == null) item.gallery else fill(old.gallery, item.gallery)
                if (old != null && old.page > 0 && !newer(item, old)) {
                    if (gallery !== old.gallery) writable()[key] = old.copy(gallery = gallery)
                } else {
                    writable()[key] = item.copy(gallery = gallery, favorite = old?.favorite == true)
                }
            }
        }
        return result ?: current
    }
    fun url(raw: String): String {
        val url = raw.toHttpUrl()
        require(url.isHttps && url.username.isEmpty() && url.password.isEmpty() && url.query == null && url.fragment == null)
        val path = if (url.pathSegments.lastOrNull { it.isNotEmpty() }.equals("CatViewer", true)) "" else "/CatViewer"
        return url.toString().trimEnd('/') + path + "/"
    }
}

internal data class SyncedFolderOrder(val at: Long, val slots: String) : Comparable<SyncedFolderOrder> {
    init {
        require(at in 1..32503680000000L && slots.length == 10 && slots.toSet() == ('0'..'9').toSet()) {
            HistoryCodec.INVALID
        }
    }

    override fun compareTo(other: SyncedFolderOrder) = compareValuesBy(this, other, { it.at }, { it.slots })
    fun encode(account: String) = "$account:$at:$slots".encodeToByteArray()

    companion object {
        fun account(member: String) = digest("catviewer-folders-v1:$member")
        fun parse(raw: ByteArray, account: String): SyncedFolderOrder {
            val fields = raw.decodeToString().split(':')
            require(fields.size == 3 && fields[0] == account) { HistoryCodec.INVALID }
            return SyncedFolderOrder(fields[1].toLong(), fields[2])
        }
    }
}

// The order and its clock change together. A download must not undo a drag made in flight.
internal class FolderPreferences(context: Context, val member: String) {
    val prefs = context.getSharedPreferences("cloudFolderOrder", Context.MODE_PRIVATE)
    private val clock = "$member.at"
    val slots get() = prefs.getString(member, null)?.split(",")?.map { it.toIntOrNull() ?: -1 }
        ?.takeIf { it.sorted() == (0..9).toList() }
    fun synced(): SyncedFolderOrder? = synchronized(prefs) {
        val at = prefs.getLong(clock, 0)
        slots?.takeIf { at > 0 }?.let { SyncedFolderOrder(at, it.joinToString("")) }
    }
    private fun store(next: List<Int>, at: Long) {
        prefs.edit { putString(member, next.joinToString(",")); putLong(clock, at) }
    }
    fun pin(initial: List<Int>): Boolean = synchronized(prefs) {
        if (member.isBlank() || initial.sorted() != (0..9).toList()) return false
        val saved = slots
        if (saved != null && prefs.contains(clock)) return false
        // A pre-sync order that differs from automatic sorting can seed an empty directory.
        val legacy = saved != null && saved != initial
        store(saved ?: initial, if (legacy) 1 else 0)
        legacy
    }
    fun move(next: List<Int>): Boolean = synchronized(prefs) {
        if (member.isBlank() || next == slots || next.sorted() != (0..9).toList()) return false
        store(next, maxOf(System.currentTimeMillis(), prefs.getLong(clock, 0) + 1))
        true
    }
    fun receive(before: SyncedFolderOrder?, value: SyncedFolderOrder) = synchronized(prefs) {
        if (before == synced() && value != before) store(value.slots.map { it.digitToInt() }, value.at)
    }
}

internal class HistorySync(private val app: ReaderApplication) {
    private val prefs by lazy { app.getSharedPreferences("history-sync-v1", Context.MODE_PRIVATE) }
    private val client by lazy {
        OkHttpClient.Builder().followRedirects(false).followSslRedirects(false)
            .callTimeout(35, TimeUnit.SECONDS).build()
    }
    private val lock = Mutex()
    private var pending: Job? = null
    val message = MutableStateFlow("在其他设备上继续阅读")

    private val attempted = mutableMapOf<String, Long>()
    suspend fun repair(candidates: List<Gallery>) {
        for (g in candidates) {
            if (g.cover.isNotBlank() && g.category.isNotBlank()) continue
            if (g.url.startsWith("https://exhentai.org/") && !app.sessions.value.privateReady) continue
            val now = android.os.SystemClock.elapsedRealtime()
            if (now - (attempted[g.url] ?: -180_000L) < 180_000) continue
            delay(900)
            val before = app.library.entries.value.asMap
            val existing = before[g.key] ?: continue
            if (existing.page == 0 || existing.gallery.url != g.url) continue
            try {
                val full = app.repository.detail(g).gallery
                if (full.url == g.url) {
                    val record = existing.copy(gallery = full)
                    app.library.applyHistory(before, mapOf(g.key to record), 0)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Offline or no access. Retain progress and retry on a later visit.
            }
            attempted[g.url] = android.os.SystemClock.elapsedRealtime()
        }
    }

    private fun crypt(bytes: ByteArray, encrypt: Boolean): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        val secret = deviceSecret("catviewer-history-v1")
        if (encrypt) {
            c.init(Cipher.ENCRYPT_MODE, secret)
            return c.iv + c.doFinal(bytes)
        }
        c.init(Cipher.DECRYPT_MODE, secret, GCMParameterSpec(128, bytes, 0, 12))
        return c.doFinal(bytes, 12, bytes.size - 12)
    }

    suspend fun read(): SyncProfile? = withContext(Dispatchers.IO) {
        val saved = prefs.getString("profile", null) ?: return@withContext null
        val o = JSONObject(String(crypt(Base64.getDecoder().decode(saved), false), Charsets.UTF_8))
        if (o.optBoolean("gist", false)) return@withContext null
        SyncProfile(o.getString("address"), o.getString("user"), o.getString("token"),
            o.getBoolean("auto"), o.getString("device"))
    }

    @Suppress("UseKtx")
    private fun save(p: SyncProfile) {
        val data = JSONObject().put("address", p.address).put("user", p.user)
            .put("token", p.token).put("auto", p.auto).put("device", p.device).toString()
        val encrypted = Base64.getEncoder().encodeToString(crypt(data.toByteArray(), true))
        check(prefs.edit().putString("profile", encrypted).putBoolean("auto", p.auto).commit())
    }

    @Suppress("UseKtx")
    suspend fun disconnect() = withContext(Dispatchers.IO) {
        lock.withLock {
            check(prefs.edit().clear().commit())
            message.value = "已断开，云端记录保留"
        }
    }

    suspend fun setAuto(p: SyncProfile) = withContext(Dispatchers.IO) {
        lock.withLock {
            save(p)
            message.value = if (p.auto) "已开启自动同步" else "已改为手动同步"
        }
        if (p.auto) schedule()
    }

    private fun removals() = prefs.all.filterKeys { it.startsWith("removed:") }
        .mapKeys { it.key.removePrefix("removed:") }.mapValues { it.value as Long }

    @Synchronized
    fun deleted(url: String) {
        if (!prefs.contains("profile")) return
        prefs.edit {
            if (url == "*") removals().keys.forEach { remove("removed:$it") }
            putLong("removed:$url", System.currentTimeMillis())
        }
        schedule()
    }

    private var firstTurn: Long? = null
    private var lastRun: Long? = null
    private var urgent = false

    @Synchronized
    fun progress() {
        if (urgent) return
        val now = android.os.SystemClock.elapsedRealtime()
        val first = firstTurn ?: now
        firstTurn = first
        schedule(HistoryCodec.progressDelay(now, first, lastRun), turning = true)
    }

    @Synchronized
    fun schedule(wait: Long = 300, turning: Boolean = false) {
        urgent = !turning
        pending?.cancel()
        pending = app.appScope.launch {
            delay(wait)
            synchronized(this@HistorySync) {
                if (!isActive) return@launch
                pending = null
                urgent = false
                if (firstTurn != null) lastRun = android.os.SystemClock.elapsedRealtime()
                firstTurn = null
            }
            if (prefs.getBoolean("auto", false)) {
                try { sync(null) }
                catch (e: CancellationException) { throw e }
                catch (_: Exception) { message.value = "自动同步未完成，请检查设置" }
            }
        }
    }

    suspend fun sync(profile: SyncProfile?): SyncProfile? = withContext(Dispatchers.IO) {
        lock.withLock {
            val previous = read()
            val p = profile ?: previous?.takeIf { it.auto } ?: return@withLock null
            val same = previous != null && previous.user == p.user &&
                HistoryCodec.url(previous.address) == HistoryCodec.url(p.address.trim())
            val queued = removals()
            app.library.awaitReady()
            val before = app.library.entries.value.asMap
            val session = app.sessions.awaitReady()
            val folders = FolderPreferences(app, if (session.connected) session.member else "")
            val order = folders.synced()
            val (result, merged, cutoff, latest, orderFailed) = exchange(
                p, before, if (same) queued else emptyMap(), folders.member, order
            )
            synchronized(this@HistorySync) {
                if (queued != removals()) {
                    message.value = "本机记录有更新，请稍后重新同步"
                    return@withLock null
                }
                if (profile != null) save(result)
                app.library.applyHistory(before, merged, cutoff)
                if (latest != null && session.member == app.sessions.value.member) folders.receive(order, latest)
                if (queued.isNotEmpty()) prefs.edit { queued.keys.forEach { remove("removed:$it") } }
            }
            message.value = if (orderFailed) "阅读记录已同步，收藏夹排序待重试"
            else "上次同步 " + android.text.format.DateFormat.getTimeFormat(app).format(java.util.Date())
            result
        }
    }

    private data class Reply(val code: Int, val text: String, val tag: String?)
    private data class Result(
        val profile: SyncProfile, val records: Map<String, Entry>, val cutoff: Long, val order: SyncedFolderOrder?,
        val orderFailed: Boolean = false
    )
    private fun exchange(
        original: SyncProfile, local: Map<String, Entry>, deletions: Map<String, Long>,
        member: String, order: SyncedFolderOrder?
    ): Result {
        val p = original.copy(address = original.address.trim())
        require(p.token.isNotBlank() && p.user.isNotBlank() && ':' !in p.user)
        val url = HistoryCodec.url(p.address)
        val auth = Credentials.basic(p.user, p.token, Charsets.UTF_8)
        require(p.device.matches(Regex("[0-9a-f]{32}")))
        fun request(method: String, data: String? = null, tag: String? = null, name: String = ""): Reply {
            val target = url + name
            val mime = "text/plain"
            val req = Request.Builder().url(target).header("Authorization", auth).header("User-Agent", "CatViewer")
                .method(method, data?.toRequestBody(mime.toMediaType()))
            if (method == "PROPFIND") req.header("Depth", "1")
            if (method == "PUT") {
                if (tag == null) req.header("If-None-Match", "*") else req.header("If-Match", tag)
            }
            return client.newCall(req.build()).execute().use {
                val code = it.code
                if (!it.isSuccessful && !(method == "PROPFIND" && code in listOf(404,409)) &&
                    !(method == "MKCOL" && code in listOf(403,405,409))) {
                    error(if (code == 412) "另一台设备刚更新，请重新同步" else "服务返回 $code，请检查地址和权限")
                }
                val source = it.body?.source()
                require(source?.request(10000001) != true) { HistoryCodec.INVALID }
                Reply(code, source?.readUtf8().orEmpty(), it.header("ETag"))
            }
        }
        val merged = mutableMapOf<String, Entry>()
        var cutoff = 0L
        var ownCutoff = 0L
        val own = mutableMapOf<String, Entry>()
        fun add(text: String, cipher: HistoryCipher, mine: Boolean) {
            val list = JSONArray(String(cipher.open(text), Charsets.UTF_8))
            for (i in 0 until list.length()) {
                val o = list.getJSONObject(i)
                if (o.getString("url") == "*") {
                    val at = o.getLong("at")
                    require(o.getInt("page") == 0 && o.getInt("pages") == 0 && o.getString("title").isEmpty()
                        && at in 1..32503680000000L) { HistoryCodec.INVALID }
                    cutoff = maxOf(cutoff, at)
                    if (mine) ownCutoff = at
                    continue
                }
                val entry = HistoryCodec.fromRecord(o)
                val g = entry.gallery
                require(HistoryCodec.valid(entry)) { HistoryCodec.INVALID }
                if (mine) own[g.key] = entry
                merged[g.key] = HistoryCodec.merge(entry, merged[g.key])
            }
        }
        var tag: String? = null
        var res = request("PROPFIND")
        if (res.code in listOf(404,409)) {
            request("MKCOL")
            res = request("PROPFIND")
        }
        require(res.code == 207 && "multistatus" in res.text)
        val names = Regex("(?:/|>)(cv3-[a-f0-9]{32}(?:[.]key|-[a-f0-9]{32}[.]txt))<")
            .findAll(res.text).map { it.groupValues[1] }.toSortedSet()
        val files = names.filter { it.endsWith(".txt") }
        val keyFiles = names.filter { it.endsWith(".key") }
        require(files.size <= 64 && keyFiles.size <= 64) { HistoryCodec.INVALID }
        // Allow concurrent first connections without overwriting another device's key.
        val keys = sortedMapOf<String, HistoryCipher>()
        for (name in keyFiles) {
            keys[name.take(36)] = HistoryCipher(request("GET", name = name).text)
        }
        if (names.isEmpty()) {
            val id = "cv3-" + UUID.randomUUID().toString().replace("-", "")
            val secret = HistoryCodec.key()
            request("PUT", secret, name = "$id.key")
            keys[id] = HistoryCipher(secret)
        }
        require(keys.isNotEmpty()) { HistoryCodec.INVALID }
        val suffix = "-" + p.device + ".txt"
        val keyId = files.firstOrNull { it.endsWith(suffix) }?.take(36) ?: keys.firstKey()
        val filename = keyId + suffix
        for (name in files) {
            val file = request("GET", name = name)
            if (name == filename) tag = requireNotNull(file.tag) { "WebDAV 缺少 ETag" }
            add(file.text, requireNotNull(keys[name.take(36)]) { HistoryCodec.INVALID }, name == filename)
        }
        val oldCutoff = cutoff
        cutoff = maxOf(cutoff, deletions["*"] ?: 0L)
        merged.values.removeAll { it.timestamp <= cutoff }
        var changed = oldCutoff != cutoff || files.isEmpty()
        for ((address, time) in deletions) {
            if (address == "*" || time <= cutoff) continue
            val g = Gallery(address, "")
            val removed = Entry(g, 0, time)
            require(HistoryCodec.valid(removed)) { HistoryCodec.INVALID }
            if (HistoryCodec.newer(removed, merged[g.key])) {
                merged[g.key] = removed
                changed = true
            }
        }
        local.forEach { (k,e) ->
            if (e.timestamp > cutoff && e.page > 0 && HistoryCodec.valid(e)) {
                val next = HistoryCodec.merge(HistoryCodec.portable(e), merged[k])
                if (next != merged[k]) {
                    merged[k] = next
                    changed = true
                }
            }
        }
        if (changed || (tag != null && (ownCutoff != cutoff || own != merged))) {
            require(tag != null || files.size < 64) { HistoryCodec.INVALID }
            val records = JSONArray()
            if (cutoff > 0) records.put(JSONObject().put("url", "*").put("title", "")
                .put("page", 0).put("pages", 0).put("at", cutoff))
            for (e in merged.values) {
                records.put(HistoryCodec.toRecord(e))
            }
            val content = keys.getValue(keyId).seal(records.toString().toByteArray())
            request("PUT", content, tag, filename)
        }
        return try {
            var latest: SyncedFolderOrder? = null
            if (member.isNotEmpty()) {
                val account = SyncedFolderOrder.account(member)
                val pattern = Regex("(?:/|>)(cv3-[a-f0-9]{32}-[a-f0-9]{32}[.]$account[.]order)<")
                val orders = pattern.findAll(res.text).map { it.groupValues[1] }.toSortedSet()
                require(orders.size <= 64) { HistoryCodec.INVALID }
                val ownName = "$keyId-${p.device}.$account.order"
                var ownTag: String? = null
                for (name in orders) {
                    val file = request("GET", name = name)
                    require(file.text.length <= 1024) { HistoryCodec.INVALID }
                    if (name == ownName) ownTag = file.tag
                    val cipher = requireNotNull(keys[name.take(36)]) { HistoryCodec.INVALID }
                    val value = SyncedFolderOrder.parse(cipher.open(file.text), account)
                    if (latest == null || value > latest) latest = value
                }
                if (order != null && (latest == null || (order.at > 1 && order > latest))) {
                    require(if (ownName in orders) ownTag != null else orders.size < 64) { HistoryCodec.INVALID }
                    request("PUT", keys.getValue(keyId).seal(order.encode(account)), ownTag, ownName)
                    latest = order
                }
            }
            Result(p, merged, cutoff, latest)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            Result(p, merged, cutoff, null, orderFailed = true)
        }
    }
}
