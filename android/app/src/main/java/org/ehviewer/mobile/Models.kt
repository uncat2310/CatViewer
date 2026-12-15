package org.ehviewer.mobile

import androidx.compose.runtime.Immutable
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import org.json.JSONArray
import org.json.JSONObject

enum class Site(val host: String, val label: String) {
    Public("e-hentai.org", "表站"),
    Private("exhentai.org", "里站")
}

enum class Channel(val path: String, val label: String) {
    Latest("", "最新"),
    Popular("popular", "热门"),
    Watched("watched", "关注"),
    Cloud("favorites.php", "云端收藏"),
    Top("toplist.php", "排行榜")
}

enum class ReadingMode(val label: String, val shortLabel: String) {
    Single("单页翻页", "单页"),
    RightToLeft("双页 · 右至左", "双页 RTL"),
    LeftToRight("双页 · 左至右", "双页 LTR"),
    Scroll("条漫滚动", "条漫")
}

enum class PictureQuality(val label: String, val subtitle: String) {
    Standard("标准画质", "使用站点按账号设置返回的图片，实际尺寸取决于图源"),
    Preferred("优先原图", "优先加载原图，无原图时自动回退"),
    Original("严格原图", "仅加载未重采样原图，拒绝降级")
}

enum class Appearance(val label: String) {
    System("跟随系统"),
    Light("浅色"),
    Dark("深色")
}

enum class PageTurnStyle(val label: String) {
    Slide("平移"),
    Curl("仿真"),
    Cover("覆盖"),
    None("无动画")
}

enum class Fit(val label: String) {
    Screen("适应屏幕"),
    Width("适应宽度"),
    Actual("原始比例")
}

@Immutable
data class Preferences(
    val site: Site = Site.Public,
    val mode: ReadingMode = ReadingMode.Single,
    val pageTurn: PageTurnStyle = PageTurnStyle.Slide,
    val quality: PictureQuality = PictureQuality.Standard,
    val fit: Fit = Fit.Screen,
    val appearance: Appearance = Appearance.System,
    val prefetch: Int = 12,
    val downloadParallelism: Int = 6,
    val wifiOnlyDownload: Boolean = false,
    val cacheMb: Int = 1024,
    val metaMinutes: Int = 15,
    val proxy: String = "",
    val compactCatalog: Boolean = false,
    val continuousScroll: Boolean = true,
    val tapZoneFlip: Boolean = true,
    val volumeKeyFlip: Boolean = true,
    val autoCheckUpdates: Boolean = true,
    val lastShelf: String = Shelf.Cloud.name
)

@Immutable
data class Category(val name: String, val label: String, val mask: Int)

val categories = listOf(
    Category("Doujinshi", "同人志", 2),
    Category("Manga", "漫画", 4),
    Category("Artist CG", "画师 CG", 8),
    Category("Game CG", "游戏 CG", 16),
    Category("Western", "西方", 512),
    Category("Non-H", "非 H", 256),
    Category("Image Set", "图集", 32),
    Category("Cosplay", "Cosplay", 64),
    Category("Asian Porn", "亚洲", 128),
    Category("Misc", "杂项", 1)
)

private val categoryLabelByLower: Map<String, String> = categories.associate { it.name.lowercase() to it.label }
private val galleryTokenRegex = Regex("[0-9a-fA-F]{10}")
private const val PUBLIC_GALLERY_PREFIX = "https://e-hentai.org/g/"
private const val PRIVATE_GALLERY_PREFIX = "https://exhentai.org/g/"

private fun fastGalleryHostAndId(url: String): Pair<String, String> {
    val host: String
    val idStart: Int
    when {
        url.startsWith(PUBLIC_GALLERY_PREFIX) -> {
            host = Site.Public.host
            idStart = PUBLIC_GALLERY_PREFIX.length
        }
        url.startsWith(PRIVATE_GALLERY_PREFIX) -> {
            host = Site.Private.host
            idStart = PRIVATE_GALLERY_PREFIX.length
        }
        else -> {
            val addr = requireNotNull(galleryAddress(url))
            return addr.host to addr.pathSegments[1]
        }
    }
    val idEnd = url.indexOf('/', idStart)
    if (idEnd > idStart) {
        val id = url.substring(idStart, idEnd)
        if (id.all(Char::isDigit) && id.toLongOrNull()?.let { it > 0 } == true) {
            return host to id
        }
    }
    val addr = requireNotNull(galleryAddress(url))
    return addr.host to addr.pathSegments[1]
}

internal fun supportsFilter(channel: Channel): Boolean =
    channel == Channel.Latest || channel == Channel.Watched

@Immutable
data class Gallery(
    val url: String,
    val title: String,
    val cover: String = "",
    val category: String = "",
    val pages: Int = 0,
    val language: String = "",
    val rating: String = "",
    val posted: String = "",
    val id: String = fastGalleryHostAndId(url).second,
    val highlights: List<Int> = emptyList(),
    val tagKeys: List<String> = emptyList(),
    val tagColors: Map<String, Int> = emptyMap(),
    val historyUploader: String = ""
) {
    // The ranking feed is public, but the detail and all its actions belong to the selected site.
    fun forRanking(site: Site?): Gallery {
        if (site == null) return this
        val address = galleryAddress(url) ?: return this
        if (address.host == site.host) return this
        return copy(url = address.newBuilder().host(site.host).build().toString())
    }

    // Computed once per instance to avoid repeated HttpUrl/Regex allocations during 120fps scrolling.
    val key: String = fastGalleryHostAndId(url).first + "_" + id
    val categoryLabel: String = categoryLabelByLower[category.lowercase()] ?: category
    val languageLabel: String = when (language.trim().lowercase()) {
        "chinese" -> "中文"
        "japanese" -> "日语"
        "english" -> "英语"
        "korean" -> "韩语"
        "russian" -> "俄语"
        "spanish" -> "西语"
        "french" -> "法语"
        "german" -> "德语"
        "portuguese" -> "葡语"
        "italian" -> "意语"
        "vietnamese" -> "越语"
        "thai" -> "泰语"
        "speechless", "textless" -> "无字"
        "text cleaned" -> "去字"
        "not applicable", "other", "n/a" -> ""
        else -> language
    }

    fun withPalette(palette: Map<String, Int>): Gallery {
        val keys = tagKeys.ifEmpty {
            if (language.isBlank()) emptyList() else listOf(TagTools.key("language", language))
        }
        val colors = buildMap { keys.forEach { key -> palette[key]?.let { put(key, it) } } }
        return copy(tagKeys = keys, tagColors = colors, highlights = colors.values.distinct().take(4))
    }

    fun toJson() = JSONObject().put("url", url).put("title", title).put("cover", cover)
        .put("category", category).put("pages", pages).put("language", language)
        .put("rating", rating).put("posted", posted).put("historyUploader", historyUploader)
        .apply {
            if (tagKeys.isNotEmpty()) put("tagKeys", JSONArray(tagKeys))
            if (tagColors.isNotEmpty()) put("tagColors", JSONObject(tagColors))
            if (highlights.isNotEmpty()) put("highlights", JSONArray(highlights))
        }

    companion object {
        fun fromJson(data: JSONObject) = Gallery(
            data.getString("url"), data.getString("title"), data.optString("cover"),
            data.optString("category"), data.optInt("pages"), data.optString("language"),
            data.optString("rating"), data.optString("posted"),
            historyUploader = data.optString("historyUploader"),
            highlights = data.optJSONArray("highlights")?.let { a -> List(minOf(a.length(), 4)) { a.optInt(it) } }.orEmpty(),
            tagKeys = data.optJSONArray("tagKeys")?.let { a -> List(a.length()) { a.optString(it) } }.orEmpty(),
            tagColors = data.optJSONObject("tagColors")?.let { obj ->
                obj.keys().asSequence().associateWith { obj.optInt(it) }
            }.orEmpty()
        )
    }
}

@Immutable
data class Entry(val gallery: Gallery, val page: Int = 0, val timestamp: Long = 0, val favorite: Boolean = false)

@Immutable
data class Folder(val slot: Int, val label: String)

@Immutable
data class Catalog(
    val galleries: List<Gallery>,
    val url: HttpUrl,
    val first: HttpUrl?,
    val previous: HttpUrl?,
    val next: HttpUrl?,
    val last: HttpUrl?,
    val folders: List<Folder>,
    val resultCount: String
) {
    fun toJson(): JSONObject = JSONObject()
        .put("url", url.toString())
        .put("first", first?.toString().orEmpty())
        .put("previous", previous?.toString().orEmpty())
        .put("next", next?.toString().orEmpty())
        .put("last", last?.toString().orEmpty())
        .put("resultCount", resultCount)
        .put("folders", JSONArray().apply {
            folders.forEach { put(JSONObject().put("slot", it.slot).put("label", it.label)) }
        })
        .put("galleries", JSONArray().apply {
            galleries.forEach { put(it.toJson()) }
        })

    companion object {
        fun fromJson(data: JSONObject): Catalog? = runCatching {
            val baseUrl = data.optString("url").toHttpUrlOrNull() ?: return null
            val foldersArr = data.optJSONArray("folders")
            val parsedFolders = buildList {
                if (foldersArr != null) {
                    for (i in 0 until foldersArr.length()) {
                        val obj = foldersArr.optJSONObject(i) ?: continue
                        val slot = obj.optInt("slot", -1)
                        if (slot in 0..9) add(Folder(slot, obj.optString("label")))
                    }
                }
            }
            val galleriesArr = data.optJSONArray("galleries")
            val parsedGalleries = buildList {
                if (galleriesArr != null) {
                    for (i in 0 until galleriesArr.length()) {
                        val obj = galleriesArr.optJSONObject(i) ?: continue
                        runCatching { Gallery.fromJson(obj) }.getOrNull()?.let(::add)
                    }
                }
            }
            Catalog(
                galleries = parsedGalleries,
                url = baseUrl,
                first = data.optString("first").takeIf(String::isNotBlank)?.toHttpUrlOrNull(),
                previous = data.optString("previous").takeIf(String::isNotBlank)?.toHttpUrlOrNull(),
                next = data.optString("next").takeIf(String::isNotBlank)?.toHttpUrlOrNull(),
                last = data.optString("last").takeIf(String::isNotBlank)?.toHttpUrlOrNull(),
                folders = parsedFolders,
                resultCount = data.optString("resultCount")
            )
        }.getOrNull()
    }
}

@Immutable
data class CatalogSnapshot(val catalog: Catalog, val fresh: Boolean)

internal fun isSnapshotFresh(savedAtMs: Long, nowMs: Long, metaMinutes: Int): Boolean {
    if (metaMinutes <= 0) return false
    val age = nowMs - savedAtMs
    return age in 0 until (metaMinutes * 60_000L)
}

@Immutable
data class Preview(val page: Int, val url: HttpUrl, val image: String = "", val sprite: Sprite? = null)

@Immutable
data class Sprite(val x: Int, val y: Int, val width: Int, val height: Int)

@Immutable
data class GalleryComment(val author: String, val posted: String, val text: String)

@Immutable
data class Detail(
    val gallery: Gallery,
    val originalTitle: String = "",
    val uploader: String = "",
    val size: String = "",
    val favoritedCount: String = "",
    val isCloudFavorite: Boolean = false,
    val ratingCount: String = "",
    val tags: Map<String, List<String>> = emptyMap(),
    val tagColors: Map<String, Int> = emptyMap(),
    val previews: Map<Int, Preview> = emptyMap(),
    val comments: List<GalleryComment> = emptyList(),
    val archive: HttpUrl? = null
) {
    // A cached or fresh detail response may omit styling even for tags colored in the list.
    internal fun displayGallery(seed: Gallery, palette: Map<String, Int> = emptyMap()): Gallery {
        val source = seed.takeIf { it.key == gallery.key }
        val keys = tags.flatMap { (namespace, values) -> values.map { TagTools.key(namespace, it) } }
            .ifEmpty { gallery.tagKeys.ifEmpty { source?.tagKeys.orEmpty() } }
        val colors = source?.tagColors.orEmpty() + palette + gallery.tagColors + tagColors
        return gallery.copy(tagKeys = keys).withPalette(colors)
    }

    fun toJson(): JSONObject = JSONObject()
        .put("gallery", gallery.toJson())
        .put("originalTitle", originalTitle)
        .put("uploader", uploader)
        .put("size", size)
        .put("favoritedCount", favoritedCount)
        .put("isCloudFavorite", isCloudFavorite)
        .put("ratingCount", ratingCount)
        .put("archive", archive?.toString().orEmpty())
        .put("tags", JSONObject().apply {
            tags.forEach { (ns, list) -> put(ns, JSONArray(list)) }
        })
        .put("previews", JSONArray().apply {
            previews.values.forEach { p ->
                val obj = JSONObject()
                    .put("page", p.page)
                    .put("url", p.url.toString())
                    .put("image", p.image)
                p.sprite?.let { s ->
                    obj.put("sx", s.x).put("sy", s.y).put("sw", s.width).put("sh", s.height)
                }
                put(obj)
            }
        })
        .put("comments", JSONArray().apply {
            comments.forEach { c ->
                put(JSONObject().put("author", c.author).put("posted", c.posted).put("text", c.text))
            }
        })

    companion object {
        fun fromJson(data: JSONObject): Detail? = runCatching {
            val gallery = Gallery.fromJson(data.getJSONObject("gallery"))
            val tagsObj = data.optJSONObject("tags")
            val parsedTags = linkedMapOf<String, List<String>>()
            if (tagsObj != null) {
                val keys = tagsObj.keys()
                while (keys.hasNext()) {
                    val ns = keys.next()
                    val arr = tagsObj.optJSONArray(ns) ?: continue
                    val list = buildList(arr.length()) {
                        for (i in 0 until arr.length()) add(arr.optString(i))
                    }
                    if (list.isNotEmpty()) parsedTags[ns] = list
                }
            }
            val previewsArr = data.optJSONArray("previews")
            val parsedPreviews = linkedMapOf<Int, Preview>()
            if (previewsArr != null) {
                for (i in 0 until previewsArr.length()) {
                    val obj = previewsArr.optJSONObject(i) ?: continue
                    val page = obj.optInt("page", 0)
                    val url = obj.optString("url").toHttpUrlOrNull() ?: continue
                    if (page <= 0) continue
                    val sw = obj.optInt("sw", 0)
                    val sh = obj.optInt("sh", 0)
                    val sprite = if (sw > 0 && sh > 0) {
                        Sprite(obj.optInt("sx", 0), obj.optInt("sy", 0), sw, sh)
                    } else null
                    parsedPreviews[page] = Preview(page, url, obj.optString("image"), sprite)
                }
            }
            val commentsArr = data.optJSONArray("comments")
            val parsedComments = buildList {
                if (commentsArr != null) {
                    for (i in 0 until commentsArr.length()) {
                        val obj = commentsArr.optJSONObject(i) ?: continue
                        val text = obj.optString("text")
                        if (text.isNotBlank()) {
                            add(GalleryComment(obj.optString("author"), obj.optString("posted"), text))
                        }
                    }
                }
            }
            Detail(
                gallery = gallery,
                originalTitle = data.optString("originalTitle"),
                uploader = data.optString("uploader"),
                size = data.optString("size"),
                favoritedCount = data.optString("favoritedCount"),
                isCloudFavorite = data.optBoolean("isCloudFavorite"),
                ratingCount = data.optString("ratingCount"),
                tags = parsedTags,
                tagColors = gallery.tagColors,
                previews = parsedPreviews,
                comments = parsedComments,
                archive = data.optString("archive").takeIf(String::isNotBlank)?.toHttpUrlOrNull()
            )
        }.getOrNull()
    }
}

@Immutable
data class ImagePage(val image: HttpUrl, val original: HttpUrl?, val retryKey: String?, val showKey: String? = null)

@Immutable
data class ImageQuota(
    val mode: String, // "account" | "ip_unrestricted" | "ip_restricted"
    val used: Int = 0,
    val limit: Int = 0,
    val resetCost: Int = 0,
    val summary: String = ""
)

@Immutable
data class ArchiveOption(val type: String, val description: String, val size: String, val cost: String)

@Immutable
data class ArchiveOptions(val url: HttpUrl, val options: List<ArchiveOption>, val balance: String)

@Immutable
data class FavoriteOptions(val folders: List<Folder>, val selected: Int?, val note: String)

@Immutable
data class DownloadRecord(val gallery: Gallery, val quality: PictureQuality)

@Immutable
data class ReaderRequest(val gallery: Gallery, val start: Int, val offline: Boolean)

@Immutable
data class CatalogRequest(
    val site: Site,
    val channel: Channel = Channel.Latest,
    val query: String = "",
    val exclude: Int = 0,
    val folder: Int? = null,
    val toplist: String = "15",
    val sortByPosted: Boolean = false
) {
    fun url(): HttpUrl = HttpUrl.Builder().scheme("https")
        .host(if (channel == Channel.Top) Site.Public.host else site.host)
        .addPathSegment(channel.path)
        .apply {
            if (query.isNotBlank()) addQueryParameter("f_search", query.trim())
            if (exclude != 0 && supportsFilter(channel)) {
                addQueryParameter("f_cats", exclude.toString())
            }
            folder?.let { addQueryParameter("favcat", it.toString()) }
            if (channel == Channel.Cloud) addQueryParameter("inline_set", if (sortByPosted) "fs_p" else "fs_f")
            if (channel == Channel.Top) addQueryParameter("tl", toplist)
        }.build()
}

fun HttpUrl.isSite(): Boolean =
    scheme == "https" && port == 443 && username.isEmpty() && password.isEmpty() &&
        Site.entries.any { it.host == host }

fun galleryAddress(raw: String): HttpUrl? = raw.trim().toHttpUrlOrNull()?.let(::galleryAddress)

internal fun galleryAddress(url: HttpUrl): HttpUrl? {
    if (!url.isSite()) return null
    val parts = url.pathSegments.filter(String::isNotEmpty)
    if (parts.size != 3 || parts[0] != "g" || parts[1].toLongOrNull()?.let { it > 0 } != true ||
        !galleryTokenRegex.matches(parts[2])
    ) return null
    val path = "/g/${parts[1]}/${parts[2]}/"
    if (url.encodedPath == path && url.encodedQuery == null && url.fragment == null) return url
    return url.newBuilder().encodedPath(path)
        .query(null).fragment(null).build()
}

class ReaderFailure(message: String) : java.io.IOException(message)

internal enum class CatalogNavigation { Dock, Bar, Rail }

internal fun catalogNavigation(widthDp: Float, heightDp: Float): CatalogNavigation = when {
    heightDp < 480 || widthDp < 600 -> CatalogNavigation.Dock
    widthDp < 840 -> CatalogNavigation.Bar
    else -> CatalogNavigation.Rail
}
