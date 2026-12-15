package org.ehviewer.mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import androidx.work.WorkInfo
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.security.KeyStore
import java.util.BitSet
import java.util.UUID
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

internal inline fun atomicWriteFile(dir: File, prefix: String, target: File, write: (File) -> Unit) {
    dir.mkdirs()
    val temp = File.createTempFile(prefix, ".part", dir)
    try {
        write(temp)
        Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
    } finally {
        temp.delete()
    }
}

internal class AsyncPreloader<T>(private val load: () -> T) {
    private val ready = CompletableDeferred<T>()
    @Volatile private var started = false

    val isCompleted: Boolean get() = ready.isCompleted

    fun preload(scope: CoroutineScope) {
        if (started) return
        synchronized(this) {
            if (started) return
            started = true
        }
        scope.launch(Dispatchers.IO) { runLoad() }
    }

    suspend fun await(): T {
        if (ready.isCompleted) return ready.await()
        if (!started) {
            withContext(Dispatchers.IO) { runLoad() }
        }
        return ready.await()
    }

    fun completeIfPending(value: T) {
        ready.complete(value)
    }

    private fun runLoad() {
        if (ready.isCompleted) return
        val result = load()
        ready.complete(result)
    }
}

class PreferencesStore(context: Context) {
    private val prefs = context.getSharedPreferences("preferences", Context.MODE_PRIVATE)
    private val _state = MutableStateFlow(loadInitial())
    val state = _state.asStateFlow()

    private fun loadInitial(): Preferences {
        val version = prefs.getInt("prefsVersion", 1)
        val rawPrefetch = prefs.getInt("prefetch", 12).coerceIn(0, 15)
        val rawParallel = prefs.getInt("downloadParallelism", 6).coerceIn(1, 8)
        val rawCacheMb = prefs.getInt("cacheMb", 1024).coerceIn(64, 2048)
        val rawVolumeFlip = prefs.getBoolean("volumeKeyFlip", true)
        val initial = Preferences(
            site = enumOr(prefs.getString("site", null), Site.Public),
            mode = enumOr(prefs.getString("mode", null), ReadingMode.Single),
            pageTurn = enumOr(prefs.getString("pageTurn", null), PageTurnStyle.Slide),
            quality = enumOr(prefs.getString("quality", null), PictureQuality.Standard),
            fit = enumOr(prefs.getString("fit", null), Fit.Screen),
            appearance = enumOr(prefs.getString("appearance", null), Appearance.System),
            prefetch = if (version < 2 && rawPrefetch in 1..5) 12 else rawPrefetch,
            downloadParallelism = if (version < 3 && rawParallel <= 3) 6 else rawParallel,
            wifiOnlyDownload = prefs.getBoolean("wifiOnlyDownload", false),
            cacheMb = if (version < 2 && rawCacheMb <= 256) 1024 else rawCacheMb,
            metaMinutes = prefs.getInt("metaMinutes", 15).coerceIn(0, 120),
            proxy = prefs.getString("proxy", "").orEmpty(),
            compactCatalog = prefs.getBoolean("compactCatalog", false),
            continuousScroll = prefs.getBoolean("continuousScroll", true),
            tapZoneFlip = prefs.getBoolean("tapZoneFlip", true),
            volumeKeyFlip = if (version < 2) true else rawVolumeFlip,
            autoCheckUpdates = prefs.getBoolean("autoCheckUpdates", true),
            lastShelf = enumOr(prefs.getString("lastShelf", null), Shelf.Cloud).name
        )
        if (version < 3) persist(initial)
        return initial
    }

    fun update(transform: (Preferences) -> Preferences) {
        val value = transform(_state.value)
        persist(value)
        _state.value = value
    }

    fun resetRecommended() = update { current ->
        Preferences(
            site = current.site,
            proxy = current.proxy,
            compactCatalog = current.compactCatalog,
            lastShelf = current.lastShelf
        )
    }

    private fun persist(value: Preferences) {
        prefs.edit {
            putInt("prefsVersion", 3)
            putString("site", value.site.name)
            putString("mode", value.mode.name)
            putString("pageTurn", value.pageTurn.name)
            putString("quality", value.quality.name)
            putString("fit", value.fit.name)
            putString("appearance", value.appearance.name)
            putInt("prefetch", value.prefetch)
            putInt("downloadParallelism", value.downloadParallelism)
            putBoolean("wifiOnlyDownload", value.wifiOnlyDownload)
            putInt("cacheMb", value.cacheMb)
            putInt("metaMinutes", value.metaMinutes)
            putString("proxy", value.proxy)
            putBoolean("compactCatalog", value.compactCatalog)
            putBoolean("continuousScroll", value.continuousScroll)
            putBoolean("tapZoneFlip", value.tapZoneFlip)
            putBoolean("volumeKeyFlip", value.volumeKeyFlip)
            putBoolean("autoCheckUpdates", value.autoCheckUpdates)
            putString("lastShelf", value.lastShelf)
        }
    }
}

private val cookieNames = setOf("ipb_member_id", "ipb_pass_hash", "igneous", "sk")
private val memberIdRegex = Regex("[0-9]{1,20}")
private val passHashRegex = Regex("[a-zA-Z0-9_-]{8,256}")
private val cookieTokenRegex = Regex("[a-zA-Z0-9_-]{1,256}")

internal fun validProfileKey(value: String) = cookieTokenRegex.matches(value)

data class Session(val member: String = "", val hash: String = "", val pass: String = "", val accessKey: String = "") {
    val connected: Boolean = member.isNotBlank() && hash.isNotBlank()
    val privateReady: Boolean = connected && pass.isNotBlank() &&
        !pass.equals("mystery", true) && !pass.equals("expired", true)
    val cacheKey: String = if (connected) "profile-" + digest("$member|$hash|$pass|$accessKey") else "guest"

    private val publicHeader: String? = if (!connected) null else buildString {
        append("ipb_member_id=").append(member)
        append("; ipb_pass_hash=").append(hash)
        if (accessKey.isNotBlank()) append("; sk=").append(accessKey)
    }
    private val privateHeader: String? = if (!connected) null else buildString {
        append("ipb_member_id=").append(member)
        append("; ipb_pass_hash=").append(hash)
        if (privateReady) append("; igneous=").append(pass)
        if (accessKey.isNotBlank()) append("; sk=").append(accessKey)
    }

    fun header(url: HttpUrl): String? {
        if (!connected || !url.isSite()) return null
        return if (url.host == Site.Private.host) privateHeader else publicHeader
    }

    override fun toString() = "Session(connected=$connected, privateReady=$privateReady)"

    companion object {
        fun fromCookies(raw: String, pasted: Boolean = false): Session {
            val fields = buildMap<String, String> {
                for (line in raw.splitToSequence(';', '；', '\n', '\r')) {
                    val part = line.trim().removePrefix("\uFEFF")
                    val colon = part.indexOfAny(charArrayOf(':', '：'))
                    val field = if (colon > 0 && part.take(colon).trim().equals("Cookie", ignoreCase = true)) {
                        part.substring(colon + 1).trim()
                    } else part
                    val index = field.indexOfAny(charArrayOf('=', ':', '：'))
                    if (index <= 0) continue
                    val key = field.substring(0, index).trim().lowercase()
                    if (key !in cookieNames) continue
                    val value = field.substring(index + 1).trim().removeSurrounding("\"")
                    if (value.isEmpty()) continue
                    val prior = put(key, value)
                    if (pasted && prior != null && prior != value) {
                        throw ReaderFailure("$key 有多个不同的值，请只粘贴同一次登录的 Cookie。")
                    }
                }
            }
            val member = fields["ipb_member_id"].orEmpty()
            val hash = fields["ipb_pass_hash"].orEmpty()
            val pass = fields["igneous"].orEmpty()
            val accessKey = fields["sk"].orEmpty()
            if (member == "0" || !memberIdRegex.matches(member)) throw ReaderFailure("ipb_member_id 需要填写有效的数字账号。")
            if (!passHashRegex.matches(hash)) throw ReaderFailure("ipb_pass_hash 缺失或格式不正确，请复制完整值。")
            if (pass.isNotEmpty() && !cookieTokenRegex.matches(pass)) throw ReaderFailure("请检查 igneous 的格式。")
            if (accessKey.isNotEmpty() && !validProfileKey(accessKey)) throw ReaderFailure("请检查 sk 的格式。")
            return Session(member, hash, pass, accessKey)
        }
    }
}

class SessionStore(context: Context) {
    private val appContext = context.applicationContext
    private val prefs by lazy { appContext.getSharedPreferences("session", Context.MODE_PRIVATE) }
    private val _state = MutableStateFlow(Session())
    val state = _state.asStateFlow()
    @Volatile var value: Session = Session()
        private set
    private val preloader = AsyncPreloader { finishLoad() }

    fun preload(scope: CoroutineScope) = preloader.preload(scope)

    suspend fun awaitReady(): Session {
        preloader.await()
        return value
    }

    /** Non-blocking scope key from plain SharedPreferences to bypass AndroidKeyStore IPC on cold start. */
    fun fastScopeKey(): String? {
        if (preloader.isCompleted) return value.cacheKey
        prefs.getString("scopeKey", null)?.takeIf { it == "guest" || it.startsWith("profile-") }?.let { return it }
        return if (!prefs.contains("encrypted")) "guest" else null
    }

    private fun finishLoad(): Session {
        val decrypted = load()
        synchronized(this) {
            if (!preloader.isCompleted) {
                value = decrypted
                _state.value = decrypted
                if (prefs.getString("scopeKey", null) != decrypted.cacheKey) {
                    prefs.edit { putString("scopeKey", decrypted.cacheKey) }
                }
            }
            return value
        }
    }

    @Suppress("UseKtx") // Check commit success before updating the active session.
    @Synchronized
    fun save(session: Session) {
        if (session.connected) {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
            val bytes = JSONObject().put("member", session.member).put("hash", session.hash)
                .put("pass", session.pass).put("key", session.accessKey).toString().toByteArray(Charsets.UTF_8)
            val encoded = Base64.encodeToString(cipher.iv + cipher.doFinal(bytes), Base64.NO_WRAP)
            check(prefs.edit().putString("encrypted", encoded).putString("scopeKey", session.cacheKey).commit())
        } else check(prefs.edit().remove("encrypted").putString("scopeKey", "guest").commit())
        value = session
        _state.value = session
        preloader.completeIfPending(session)
    }

    private fun load(): Session = runCatching {
        val encoded = prefs.getString("encrypted", null) ?: return Session()
        val bytes = Base64.decode(encoded, Base64.NO_WRAP)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding").apply {
            init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, bytes.copyOfRange(0, 12)))
        }
        val json = JSONObject(cipher.doFinal(bytes.copyOfRange(12, bytes.size)).toString(Charsets.UTF_8))
        Session(json.getString("member"), json.getString("hash"), json.getString("pass"), json.optString("key"))
    }.getOrDefault(Session())

    private fun key() = deviceSecret("gallery-session-v1")
}

internal fun deviceSecret(alias: String): SecretKey {
    val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
    return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
        init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        generateKey()
    }
}

/**
 * A reader edits one book repeatedly. Keep that edit separately until a full collection is
 * requested, so a page turn neither copies nor compares every entry in the library.
 * Snapshots never point at older snapshots, and remain safe to read during background writes.
 */
internal class LibrarySnapshot(
    private val base: Map<String, Entry> = emptyMap(),
    private val change: Entry? = null
) {
    operator fun get(key: String): Entry? = if (change?.gallery?.key == key) change else base[key]

    val asMap by lazy { if (change == null) base else base + (change.gallery.key to change) }
    val values get() = asMap.values

    fun updated(entry: Entry): LibrarySnapshot {
        val key = entry.gallery.key
        val stable = if (change == null || change.gallery.key == key) base else asMap
        return if (!entry.favorite && entry.page == 0) LibrarySnapshot(stable - key)
        else LibrarySnapshot(stable, entry)
    }
}

class LibraryStore(context: Context) {
    private val appContext = context.applicationContext
    private val legacyPrefs by lazy { appContext.getSharedPreferences("library", Context.MODE_PRIVATE) }
    private val storageFile by lazy { File(appContext.filesDir, "library_v2.json") }
    private val persistScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val diskWriteLock = Any()
    private val _entries = MutableStateFlow(LibrarySnapshot())
    internal val entries = _entries.asStateFlow()
    private val _latestResume = MutableStateFlow<Entry?>(null)
    val latestResume = _latestResume.asStateFlow()
    private val removedKeys = mutableSetOf<String>()
    private var historyClearedBeforeLoad = false
    private var persistJob: Job? = null
    private var dirty = false
    private val preloader = AsyncPreloader { loadFromDisk() }

    fun preload(scope: CoroutineScope) = preloader.preload(scope)

    suspend fun awaitReady() = preloader.await()

    private fun loadFromDisk() {
        val loaded: Map<String, Entry>
        var migratedFromLegacy = false
        if (storageFile.isFile) {
            loaded = readJsonFile(storageFile)
        } else {
            loaded = readLegacyPrefs()
            migratedFromLegacy = loaded.isNotEmpty()
        }
        var shouldPersist = migratedFromLegacy
        synchronized(this) {
            if (preloader.isCompleted) return
            val inMemory = _entries.value.asMap
            if (historyClearedBeforeLoad || inMemory.isNotEmpty() || removedKeys.isNotEmpty()) {
                shouldPersist = true
            }
            val merged = mergePreloadedLibrary(loaded, inMemory, removedKeys, historyClearedBeforeLoad)
            _entries.value = LibrarySnapshot(merged)
            _latestResume.value = findLatestResume(merged)
            removedKeys.clear()
            historyClearedBeforeLoad = false
            dirty = shouldPersist
            preloader.completeIfPending(Unit)
        }
        if (shouldPersist && persistLatest() && migratedFromLegacy) {
            // Free the legacy multi-MB SharedPreferences XML so Android QueuedWork never ANRs on onStop().
            runCatching { legacyPrefs.edit { clear() } }
        }
    }

    @Synchronized
    fun progress(gallery: Gallery, page: Int) {
        val before = _entries.value[gallery.key]
        if (before?.page == page && before.gallery == gallery) return
        val next = Entry(gallery, page, System.currentTimeMillis(), before?.favorite == true)
        put(next)
        if (page > 0) {
            val cur = _latestResume.value
            if (cur == null || next.timestamp >= cur.timestamp) {
                _latestResume.value = next
            }
        }
    }

    @Synchronized
    fun favorite(gallery: Gallery) {
        val before = _entries.value[gallery.key] ?: Entry(gallery, timestamp = System.currentTimeMillis())
        val nextFav = !before.favorite
        val ts = if (nextFav && before.timestamp == 0L) System.currentTimeMillis() else before.timestamp
        put(before.copy(favorite = nextFav, timestamp = ts))
    }

    @Synchronized
    fun removeProgress(gallery: Gallery) {
        val existing = _entries.value[gallery.key] ?: return
        put(existing.copy(page = 0, timestamp = if (existing.favorite) existing.timestamp else 0L))
        if (_latestResume.value?.gallery?.key == gallery.key) {
            _latestResume.value = findLatestResume(_entries.value.asMap)
        }
    }

    @Synchronized
    internal fun applyHistory(before: Map<String, Entry>, records: Map<String, Entry>, cutoff: Long) {
        val current = _entries.value.asMap
        val result = HistoryCodec.apply(current, before, records, cutoff)
        if (result != current) {
            _entries.value = LibrarySnapshot(result)
            _latestResume.value = findLatestResume(result)
            dirty = true
            schedulePersist(immediate = true)
        }
    }

    @Synchronized
    fun clearHistory() {
        if (!preloader.isCompleted) historyClearedBeforeLoad = true
        val current = _entries.value.asMap
        val next = linkedMapOf<String, Entry>()
        current.forEach { (key, entry) ->
            if (entry.favorite) {
                next[key] = entry.copy(page = 0, timestamp = 0)
            } else if (!preloader.isCompleted) {
                removedKeys.add(key)
            }
        }
        _entries.value = LibrarySnapshot(next)
        _latestResume.value = null
        dirty = true
        schedulePersist(immediate = true)
    }

    @Synchronized
    fun flushNow() {
        if (!dirty) return
        schedulePersist(immediate = true)
    }

    private fun put(entry: Entry) {
        val key = entry.gallery.key
        if (!preloader.isCompleted) {
            if (!entry.favorite && entry.page == 0) removedKeys.add(key) else removedKeys.remove(key)
        }
        _entries.value = _entries.value.updated(entry)
        dirty = true
        schedulePersist(immediate = false)
    }

    private fun schedulePersist(immediate: Boolean) {
        persistJob?.cancel()
        persistJob = persistScope.launch {
            preloader.await()
            if (!immediate) delay(1200L)
            persistLatest()
        }
    }

    // Pick the newest snapshot *inside* the writer lock. A cancelled older job cannot
    // replace newer progress, and a failed write leaves the library dirty for flushNow.
    private fun persistLatest(): Boolean = synchronized(diskWriteLock) {
        val snapshot = synchronized(this) {
            if (!dirty) return true
            _entries.value
        }
        val file = storageFile
        val parent = file.parentFile ?: return false
        runCatching {
            atomicWriteFile(parent, "library-", file) { temp ->
                temp.bufferedWriter().use { out ->
                    out.write("[")
                    snapshot.values.forEachIndexed { index, entry ->
                        if (index > 0) out.write(",")
                        out.write(
                            JSONObject().put("gallery", entry.gallery.toJson())
                                .put("page", entry.page).put("timestamp", entry.timestamp)
                                .put("favorite", entry.favorite).toString()
                        )
                    }
                    out.write("]")
                }
            }
        }.onSuccess {
            synchronized(this) { if (_entries.value === snapshot) dirty = false }
        }.isSuccess
    }

    private fun readLegacyPrefs(): Map<String, Entry> = legacyPrefs.all.mapNotNull { (_, raw) ->
        runCatching {
            val json = JSONObject(raw as String)
            val gallery = Gallery.fromJson(json.getJSONObject("gallery"))
            if (gallery.cover.startsWith("file:///android_asset/")) null
            else Entry(gallery, json.getInt("page"), json.getLong("timestamp"), json.getBoolean("favorite"))
        }.getOrNull()
    }.associateBy { it.gallery.key }

    private fun readJsonFile(file: File): Map<String, Entry> = runCatching {
        val arr = JSONArray(file.readText())
        buildMap(arr.length()) {
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                runCatching {
                    val gallery = Gallery.fromJson(obj.getJSONObject("gallery"))
                    if (!gallery.cover.startsWith("file:///android_asset/")) {
                        val entry = Entry(gallery, obj.optInt("page"), obj.optLong("timestamp"), obj.optBoolean("favorite"))
                        put(gallery.key, entry)
                    }
                }
            }
        }
    }.getOrDefault(emptyMap())

    private fun findLatestResume(map: Map<String, Entry>): Entry? {
        var best: Entry? = null
        for (entry in map.values) {
            if (entry.page > 0 && (best == null || entry.timestamp > best.timestamp)) {
                best = entry
            }
        }
        return best
    }
}

/** Confined to the download-count collector. Results remain immutable after publication. */
internal class DownloadCounts {
    private var previous = emptyMap<String, DownloadRecord>()
    private var jobs = emptyMap<String, Pair<UUID, WorkInfo.State>>()
    private var counts = emptyMap<String, Int>()

    fun refresh(
        records: Map<String, DownloadRecord>,
        runs: Map<String, Pair<UUID, WorkInfo.State>>,
        scan: (DownloadRecord) -> Int
    ): Map<String, Int> {
        counts = records.mapValues { (key, record) ->
            if (previous[key] === record && runs[key] == jobs[key]) counts.getValue(key) else scan(record)
        }
        previous = records
        jobs = runs
        return counts
    }
}

private fun pageFileName(page: Int) = page.toString().padStart(5, '0') + ".image"

// Read directory entries once. A new or sparse book should not issue a stat for every absent page.
internal fun missingDownloadPages(directory: File, total: Int): IntArray {
    if (total <= 0) return IntArray(0)
    val names = directory.list()
    val ready = BitSet()
    fun check(page: Int, name: String) {
        val path = File(directory, name)
        if (path.isFile && path.length() > 0L) ready.set(page - 1)
    }
    if (names == null) {
        // If a folder exists but listing failed, retain the original direct lookup behavior.
        if (directory.isDirectory) for (page in 1..total) check(page, pageFileName(page))
    } else {
        for (name in names) {
            if (!name.endsWith(".image")) continue
            val page = name.substringBeforeLast('.').toIntOrNull() ?: continue
            if (page in 1..total && name == pageFileName(page)) check(page, name)
        }
    }
    var cursor = 0
    return IntArray(total - ready.cardinality()) {
        cursor = ready.nextClearBit(cursor) + 1
        cursor
    }
}

class DownloadStore(context: Context) {
    private val appContext = context.applicationContext
    private val root by lazy { File(appContext.filesDir, "offline").apply { mkdirs() } }
    private val prefs by lazy { appContext.getSharedPreferences("downloads", Context.MODE_PRIVATE) }
    private val persistScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val diskLock = Any()
    private val _records = MutableStateFlow<Map<String, DownloadRecord>>(emptyMap())
    val records = _records.asStateFlow()
    private val removedKeys = mutableSetOf<String>()
    private val preloader = AsyncPreloader { loadFromDisk() }

    fun preload(scope: CoroutineScope) = preloader.preload(scope)

    suspend fun awaitReady() = preloader.await()

    private fun loadFromDisk() {
        val loaded = prefs.all.mapNotNull { (_, raw) ->
            runCatching {
                val json = JSONObject(raw as String)
                val gallery = Gallery.fromJson(json.getJSONObject("gallery"))
                if (gallery.cover.startsWith("file:///android_asset/")) null
                else DownloadRecord(gallery, enumOr(json.optString("quality"), PictureQuality.Standard))
            }.getOrNull()
        }.associateBy { it.gallery.key }
        synchronized(this) {
            if (!preloader.isCompleted) {
                _records.value = mergePreloadedDownloads(loaded, _records.value, removedKeys)
                removedKeys.clear()
                preloader.completeIfPending(Unit)
            }
        }
    }

    fun page(gallery: Gallery, page: Int, quality: PictureQuality): File =
        File(directory(gallery, quality), pageFileName(page))

    fun missingPages(record: DownloadRecord): IntArray =
        missingDownloadPages(directory(record.gallery, record.quality), record.gallery.pages)

    fun downloaded(record: DownloadRecord): Int =
        directory(record.gallery, record.quality).list()?.count { it.endsWith(".image") } ?: 0

    private fun directory(gallery: Gallery, quality: PictureQuality) =
        File(root, "${gallery.key}/${quality.name}")

    @Synchronized
    fun add(record: DownloadRecord) {
        val key = record.gallery.key
        removedKeys.remove(key)
        _records.value = _records.value + (key to record)
        persistScope.launch {
            synchronized(diskLock) {
                val active = _records.value[key] ?: return@launch
                val json = JSONObject().put("gallery", active.gallery.toJson()).put("quality", active.quality.name)
                prefs.edit { putString(key, json.toString()) }
            }
        }
    }

    @Synchronized
    fun remove(record: DownloadRecord) {
        val key = record.gallery.key
        if (!preloader.isCompleted) removedKeys.add(key)
        _records.value = _records.value - key
        synchronized(diskLock) {
            prefs.edit { remove(key) }
            File(root, key).deleteRecursively()
        }
    }
}

internal fun mergePreloadedLibrary(
    loaded: Map<String, Entry>,
    inMemory: Map<String, Entry>,
    removedKeys: Set<String>,
    historyCleared: Boolean
): Map<String, Entry> {
    if (!historyCleared && inMemory.isEmpty() && removedKeys.isEmpty()) return loaded
    return buildMap {
        for ((key, entry) in loaded) {
            if (key in removedKeys) continue
            if (!historyCleared) put(key, entry)
            else if (entry.favorite) put(key, entry.copy(page = 0, timestamp = 0))
        }
        putAll(inMemory)
    }
}

internal fun mergePreloadedDownloads(
    loaded: Map<String, DownloadRecord>,
    inMemory: Map<String, DownloadRecord>,
    removedKeys: Set<String>
): Map<String, DownloadRecord> = if (inMemory.isEmpty() && removedKeys.isEmpty()) loaded else buildMap {
    for ((key, record) in loaded) if (key !in removedKeys) put(key, record)
    putAll(inMemory)
}

inline fun <reified T : Enum<T>> enumOr(value: String?, fallback: T): T =
    enumValues<T>().firstOrNull { it.name == value } ?: fallback
