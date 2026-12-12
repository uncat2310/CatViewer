package org.ehviewer.mobile

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.core.content.edit
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import okhttp3.HttpUrl
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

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
            tapZoneFlip = prefs.getBoolean("tapZoneFlip", true),
            volumeKeyFlip = if (version < 2) true else rawVolumeFlip,
            showReaderStatus = prefs.getBoolean("showReaderStatus", true),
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
            putBoolean("tapZoneFlip", value.tapZoneFlip)
            putBoolean("volumeKeyFlip", value.volumeKeyFlip)
            putBoolean("showReaderStatus", value.showReaderStatus)
            putBoolean("autoCheckUpdates", value.autoCheckUpdates)
            putString("lastShelf", value.lastShelf)
        }
    }
}

data class Session(val member: String = "", val hash: String = "", val pass: String = "", val accessKey: String = "") {
    val connected: Boolean get() = member.isNotBlank() && hash.isNotBlank()
    val privateReady: Boolean
        get() = connected && pass.isNotBlank() &&
            !pass.equals("mystery", true) && !pass.equals("expired", true)

    fun header(url: HttpUrl): String? {
        if (!connected || !url.isSite()) return null
        return buildList {
            add("ipb_member_id=$member")
            add("ipb_pass_hash=$hash")
            if (url.host == Site.Private.host && privateReady) add("igneous=$pass")
            if (accessKey.isNotBlank()) add("sk=$accessKey")
        }.joinToString("; ")
    }

    override fun toString() = "Session(connected=$connected, privateReady=$privateReady)"

    companion object {
        fun fromCookies(raw: String): Session {
            val fields = raw.split(';', '\n', '\r').mapNotNull { line ->
                val pair = line.trim().split('=', limit = 2)
                if (pair.size == 2) pair[0].trim() to pair[1].trim() else null
            }.toMap()
            val member = fields["ipb_member_id"].orEmpty()
            val hash = fields["ipb_pass_hash"].orEmpty()
            val pass = fields["igneous"].orEmpty()
            val accessKey = fields["sk"].orEmpty()
            if (!member.matches(Regex("[0-9]{1,20}")) ||
                !hash.matches(Regex("[a-zA-Z0-9_-]{8,256}")) ||
                (pass.isNotEmpty() && !pass.matches(Regex("[a-zA-Z0-9_-]{1,256}"))) ||
                (accessKey.isNotEmpty() && !accessKey.matches(Regex("[a-zA-Z0-9_-]{1,256}")))
            ) throw ReaderFailure("请检查 ipb_member_id、ipb_pass_hash 和 igneous 的格式。")
            return Session(member, hash, pass, accessKey)
        }
    }
}

class SessionStore(context: Context) {
    private val appContext = context.applicationContext
    private val prefs by lazy { appContext.getSharedPreferences("session", Context.MODE_PRIVATE) }
    private val ready = CompletableDeferred<Session>()
    private val _state = MutableStateFlow(Session())
    val state = _state.asStateFlow()
    @Volatile var value: Session = Session()
        private set
    @Volatile private var preloadStarted = false

    fun preload(scope: CoroutineScope) {
        if (preloadStarted) return
        synchronized(this) {
            if (preloadStarted) return
            preloadStarted = true
        }
        scope.launch(Dispatchers.IO) { finishLoad() }
    }

    suspend fun awaitReady(): Session {
        if (ready.isCompleted) return value
        if (!preloadStarted) {
            withContext(Dispatchers.IO) { finishLoad() }
        }
        return ready.await()
    }

    private fun finishLoad() {
        val decrypted = load()
        synchronized(this) {
            if (!ready.isCompleted) {
                value = decrypted
                _state.value = decrypted
                ready.complete(decrypted)
            }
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
            check(prefs.edit().putString("encrypted", encoded).commit())
        } else check(prefs.edit().remove("encrypted").commit())
        value = session
        _state.value = session
        if (!ready.isCompleted) ready.complete(session)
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

    private fun key(): SecretKey {
        val alias = "gallery-session-v1"
        val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (keyStore.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").run {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
            generateKey()
        }
    }
}

class LibraryStore(context: Context) {
    private val appContext = context.applicationContext
    private val prefs by lazy { appContext.getSharedPreferences("library", Context.MODE_PRIVATE) }
    private val _entries = MutableStateFlow<Map<String, Entry>>(emptyMap())
    val entries = _entries.asStateFlow()
    private val ready = CompletableDeferred<Unit>()
    private val removedKeys = mutableSetOf<String>()
    private var historyClearedBeforeLoad = false
    @Volatile private var preloadStarted = false

    fun preload(scope: CoroutineScope) {
        if (preloadStarted) return
        synchronized(this) {
            if (preloadStarted) return
            preloadStarted = true
        }
        scope.launch(Dispatchers.IO) { loadFromDisk() }
    }

    suspend fun awaitReady() {
        if (ready.isCompleted) return
        if (!preloadStarted) {
            withContext(Dispatchers.IO) { loadFromDisk() }
        }
        ready.await()
    }

    private fun loadFromDisk() {
        val loaded = prefs.all.mapNotNull { (_, raw) ->
            runCatching {
                val json = JSONObject(raw as String)
                val gallery = Gallery.fromJson(json.getJSONObject("gallery"))
                if (gallery.cover.startsWith("file:///android_asset/")) null
                else Entry(gallery, json.getInt("page"), json.getLong("timestamp"), json.getBoolean("favorite"))
            }.getOrNull()
        }.associateBy { it.gallery.key }
        synchronized(this) {
            if (!ready.isCompleted) {
                val inMemory = _entries.value
                if (historyClearedBeforeLoad) {
                    prefs.edit {
                        loaded.forEach { (key, entry) ->
                            if (key in removedKeys || key in inMemory) return@forEach
                            if (entry.favorite) {
                                val kept = entry.copy(page = 0, timestamp = 0)
                                val encoded = JSONObject().put("gallery", kept.gallery.toJson())
                                    .put("page", 0).put("timestamp", 0L).put("favorite", true)
                                putString(key, encoded.toString())
                            } else {
                                remove(key)
                            }
                        }
                    }
                }
                _entries.value = mergePreloadedLibrary(loaded, inMemory, removedKeys, historyClearedBeforeLoad)
                removedKeys.clear()
                historyClearedBeforeLoad = false
                ready.complete(Unit)
            }
        }
    }

    @Synchronized
    fun progress(gallery: Gallery, page: Int) {
        val before = _entries.value[gallery.key]
        if (before?.page == page && before.gallery == gallery) return
        put(Entry(gallery, page, System.currentTimeMillis(), before?.favorite == true))
    }

    @Synchronized
    fun favorite(gallery: Gallery) {
        val before = _entries.value[gallery.key] ?: Entry(gallery)
        put(before.copy(favorite = !before.favorite))
    }

    @Synchronized
    fun removeProgress(gallery: Gallery) {
        _entries.value[gallery.key]?.let { put(it.copy(page = 0, timestamp = 0)) }
    }

    @Synchronized
    fun clearHistory() {
        if (!ready.isCompleted) historyClearedBeforeLoad = true
        val current = _entries.value
        val next = linkedMapOf<String, Entry>()
        prefs.edit {
            current.forEach { (key, entry) ->
                if (entry.favorite) {
                    val kept = entry.copy(page = 0, timestamp = 0)
                    val encoded = JSONObject().put("gallery", kept.gallery.toJson())
                        .put("page", 0).put("timestamp", 0L).put("favorite", true)
                    putString(key, encoded.toString())
                    next[key] = kept
                } else {
                    if (!ready.isCompleted) removedKeys.add(key)
                    remove(key)
                }
            }
        }
        _entries.value = next
    }

    private fun put(entry: Entry) {
        val key = entry.gallery.key
        if (!entry.favorite && entry.page == 0) {
            if (!ready.isCompleted) removedKeys.add(key)
            prefs.edit { remove(key) }
            _entries.value = _entries.value - key
            return
        }
        removedKeys.remove(key)
        val encoded = JSONObject().put("gallery", entry.gallery.toJson()).put("page", entry.page)
            .put("timestamp", entry.timestamp).put("favorite", entry.favorite)
        prefs.edit { putString(key, encoded.toString()) }
        _entries.value = _entries.value + (key to entry)
    }
}

class DownloadStore(context: Context) {
    private val appContext = context.applicationContext
    private val root by lazy { File(appContext.filesDir, "offline").apply { mkdirs() } }
    private val prefs by lazy { appContext.getSharedPreferences("downloads", Context.MODE_PRIVATE) }
    private val _records = MutableStateFlow<Map<String, DownloadRecord>>(emptyMap())
    val records = _records.asStateFlow()
    private val ready = CompletableDeferred<Unit>()
    private val removedKeys = mutableSetOf<String>()
    @Volatile private var preloadStarted = false

    fun preload(scope: CoroutineScope) {
        if (preloadStarted) return
        synchronized(this) {
            if (preloadStarted) return
            preloadStarted = true
        }
        scope.launch(Dispatchers.IO) { loadFromDisk() }
    }

    suspend fun awaitReady() {
        if (ready.isCompleted) return
        if (!preloadStarted) {
            withContext(Dispatchers.IO) { loadFromDisk() }
        }
        ready.await()
    }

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
            if (!ready.isCompleted) {
                _records.value = mergePreloadedDownloads(loaded, _records.value, removedKeys)
                removedKeys.clear()
                ready.complete(Unit)
            }
        }
    }

    fun page(gallery: Gallery, page: Int, quality: PictureQuality): File =
        File(File(root, "${gallery.key}/${quality.name}"), "%05d.image".format(java.util.Locale.ROOT, page))

    fun downloaded(record: DownloadRecord): Int =
        page(record.gallery, 1, record.quality).parentFile?.listFiles()?.count { it.extension == "image" } ?: 0

    @Synchronized
    fun add(record: DownloadRecord) {
        removedKeys.remove(record.gallery.key)
        val json = JSONObject().put("gallery", record.gallery.toJson()).put("quality", record.quality.name)
        prefs.edit { putString(record.gallery.key, json.toString()) }
        _records.value = _records.value + (record.gallery.key to record)
    }

    @Synchronized
    fun remove(record: DownloadRecord) {
        if (!ready.isCompleted) removedKeys.add(record.gallery.key)
        prefs.edit { remove(record.gallery.key) }
        File(root, record.gallery.key).deleteRecursively()
        _records.value = _records.value - record.gallery.key
    }
}

internal fun mergePreloadedLibrary(
    loaded: Map<String, Entry>,
    inMemory: Map<String, Entry>,
    removedKeys: Set<String>,
    historyCleared: Boolean
): Map<String, Entry> {
    val base = (loaded - removedKeys).mapNotNull { (key, entry) ->
        if (!historyCleared) key to entry
        else if (entry.favorite) key to entry.copy(page = 0, timestamp = 0)
        else null
    }.toMap()
    return base + inMemory
}

internal fun mergePreloadedDownloads(
    loaded: Map<String, DownloadRecord>,
    inMemory: Map<String, DownloadRecord>,
    removedKeys: Set<String>
): Map<String, DownloadRecord> = (loaded - removedKeys) + inMemory

inline fun <reified T : Enum<T>> enumOr(value: String?, fallback: T): T =
    enumValues<T>().firstOrNull { it.name == value } ?: fallback
