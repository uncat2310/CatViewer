package org.ehviewer.mobile

import okhttp3.HttpUrl
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Element

object HtmlParser {
    private val pageCount = Regex("""([\d,]+)\s+pages?\b""", RegexOption.IGNORE_CASE)
    private val cssImage = Regex("""url\(\s*['"]?([^'")]+)['"]?\)""")
    private val dimensions = Regex("""(width|height):\s*(\d+)px""")
    private val coordinates = Regex("""\)\s*(-?\d+)px\s+(-?\d+)px""")
    private val retry = Regex("""\bnl\(['"]([^'"]+)['"]\)""")
    private val showKey = Regex("""\bshowkey\s*=\s*['"]([0-9a-zA-Z_-]+)['"]""")
    private val ratingPos = Regex("""(-?\d+)px\s+(-?\d+)px""")
    private val archivePathRx = Regex("""['"]([^'"]*archiver\.php\?[^'"]+)['"]""")
    private val quotaUsedLimit = Regex("""([\d,]+)\s*/\s*([\d,]+)""")
    private val quotaResetCost = Regex("""([\d,]+)\s*GP""", RegexOption.IGNORE_CASE)

    fun catalog(base: HttpUrl, html: String): Catalog {
        val doc = Jsoup.parse(html)
        val galleries = doc.select(".itg tr, .itg .gl1t, .itg .gl1e, .itg .gl1m").mapNotNull { item ->
            val anchor = item.select("a[href]").firstNotNullOfOrNull { a ->
                galleryAddress(base.resolve(a.attr("href"))?.toString().orEmpty())?.let { a to it }
            } ?: return@mapNotNull null
            val title = item.selectedText(".glink").ifBlank { anchor.first.text() }
            if (title.isBlank()) return@mapNotNull null
            val language = item.select(".gt, .gtl").map { it.attr("title").ifBlank(it::text) }
                .firstOrNull { it.startsWith("language:") && it !in setOf("language:translated", "language:rewrite") }
                ?.substringAfter(':').orEmpty()
            Gallery(
                anchor.second.toString(), title,
                item.select(".glthumb img, .gl3t img, .gl1e img, img").firstNotNullOfOrNull {
                    imageUrl(base, it)
                }.orEmpty(),
                item.selectedText(".cn, .cs"), pages(item.text()), language,
                rating(item.selectFirst(".ir")?.attr("style").orEmpty()), item.selectedText("[id^=posted_]")
            )
        }.distinctBy(Gallery::key)
        val message = doc.text().lowercase()
        val empty = listOf(
            "no hits found", "no unfiltered results", "you do not have any favorites", "there are no favorites"
        ).any(message::contains)
        if (galleries.isEmpty() && !empty) throw pageFailure(base, html, "站点未返回可识别的画廊列表。")
        fun cursor(selector: String, legacy: String? = null): HttpUrl? {
            val links = doc.select(selector).toList() + doc.select(".ptt a[href]").filter { it.text() == legacy }
            return links.firstNotNullOfOrNull { anchor ->
                base.resolve(anchor.attr("href"))?.takeIf { it.isSite() && it.host == base.host && it != base }
            }
        }
        val folders = doc.select("a[href*=favcat]").mapNotNull {
            val slot = base.resolve(it.attr("href"))?.queryParameter("favcat")?.toIntOrNull()
            if (slot == null || slot !in 0..9) null else Folder(slot, it.text().ifBlank { "收藏夹 ${slot + 1}" })
        }.distinctBy(Folder::slot).sortedBy(Folder::slot)
        return Catalog(
            galleries, base, cursor("#dfirst[href], #ufirst[href]", "1"),
            cursor("#dprev[href], #uprev[href]", "<"), cursor("#dnext[href], #unext[href]", ">"),
            cursor("#dlast[href], #ulast[href]", ">>"), folders, doc.selectedText(".searchtext")
        )
    }

    fun detail(base: HttpUrl, html: String): Detail {
        val doc = Jsoup.parse(html)
        val address = galleryAddress(base.toString()) ?: throw ReaderFailure("画廊链接无效。")
        val title = doc.selectedText("#gn")
        if (title.isBlank()) throw pageFailure(base, html, "找不到画廊，链接可能已失效。")
        val info = doc.select("#gdd tr").mapNotNull { row ->
            val cells = row.select("td")
            if (cells.size == 2) cells[0].text().trimEnd(':') to cells[1].text() else null
        }.toMap()
        val previews = previews(base, html, doc)
        val cover = doc.select("#gd1 [style]").firstNotNullOfOrNull {
            cssImage.find(it.attr("style"))?.groupValues?.get(1)?.let { value -> safeImage(base, value) }
        } ?: doc.selectFirst("#gd1 img")?.let { imageUrl(base, it) }.orEmpty()
        val tags = doc.select("#taglist tr").associate { row ->
            row.selectedText(".tc").trimEnd(':') to row.select("td:nth-child(2) a").map(Element::text)
        }.filterValues(List<String>::isNotEmpty)
        val archivePath = archivePathRx.find(html)?.groupValues?.get(1)?.replace("&amp;", "&")
        val rawFav = doc.selectedText("#favcount").trim()
        val favLocalized = when {
            rawFav.isBlank() || rawFav.equals("Never", true) -> ""
            rawFav.equals("Once", true) -> "1 次"
            else -> rawFav.replace(Regex("""\s*times?$""", RegexOption.IGNORE_CASE), " 次")
        }
        val comments = doc.select("#cdiv .c1").mapNotNull { block ->
            val bodyEl = block.selectFirst(".c6") ?: return@mapNotNull null
            bodyEl.select("br").after("\\n")
            val body = bodyEl.text().replace("\\n", "\n").replace(Regex("\n{3,}"), "\n\n").trim()
            if (body.isBlank()) return@mapNotNull null
            val author = block.selectedText(".c3 a").ifBlank { "匿名" }
            val meta = block.selectedText(".c3").substringBefore(" by ").removePrefix("Posted on ").trim()
            GalleryComment(author, meta, body)
        }.ifEmpty {
            doc.select("#cdiv .c6").mapNotNull { el ->
                el.text().trim().takeIf(String::isNotBlank)?.let { GalleryComment("评论", "", it) }
            }
        }
        return Detail(
            gallery = Gallery(
                address.toString(), title, cover, doc.selectedText("#gdc .cn, #gdc .cs"),
                pages(info["Length"].orEmpty()).takeIf { it > 0 } ?: previews.keys.maxOrNull() ?: 0,
                info["Language"].orEmpty().substringBefore(" TR"),
                doc.selectedText("#rating_label").removePrefix("Average: ").takeIf { it.toFloatOrNull() != null }.orEmpty(),
                info["Posted"].orEmpty()
            ),
            originalTitle = doc.selectedText("#gj"),
            uploader = doc.selectedText("#gdn a"),
            size = info["File Size"].orEmpty(),
            favoritedCount = favLocalized,
            ratingCount = doc.selectedText("#rating_count").trim(),
            tags = tags,
            previews = previews,
            comments = comments,
            archive = archivePath?.let(base::resolve)?.takeIf { it.isSite() && it.host == base.host }
        )
    }

    fun image(base: HttpUrl, html: String): ImagePage =
        parseImage(base, html, "#img").copy(showKey = showKey.find(html)?.groupValues?.get(1))

    fun showPage(base: HttpUrl, json: JSONObject): ImagePage {
        if (json.has("error")) {
            val message = json.optString("error").lowercase()
            if ("509" in message || "limit" in message || "quota" in message) {
                throw ReaderFailure("图片配额已用完，请等待恢复。")
            }
            throw ReaderFailure("站点暂时无法按页加载。")
        }
        return parseImage(base, listOf("i3", "i6", "i7").joinToString("\n") { json.optString(it) }, "#img, img")
    }

    fun parseImageQuota(html: String): ImageQuota {
        val doc = Jsoup.parse(html)
        val sectionText = doc.select("h1,h2,h3")
            .firstOrNull { it.text().contains("Image Limits", true) }
            ?.parent()?.text().orEmpty()
            .ifBlank { doc.text() }
        val lower = sectionText.lowercase()
        if (lower.contains("ip-based limits") || lower.contains("currently using ip-based")) {
            val unrestricted = lower.contains("no restrictions") || !lower.contains("restricted")
            return ImageQuota(
                mode = if (unrestricted) "ip_unrestricted" else "ip_restricted",
                summary = if (unrestricted) "当前为 IP 配额模式，暂无访问限制" else "当前 IP 触发图片访问限制，请稍候或使用官方原包"
            )
        }
        val strongs = doc.select(".homebox strong").map { it.text().replace(",", "").trim() }
        val numbers = strongs.mapNotNull { it.toIntOrNull() }
        val slash = quotaUsedLimit.find(sectionText)
        val used = slash?.groupValues?.get(1)?.replace(",", "")?.toIntOrNull() ?: numbers.getOrNull(0)
        val limit = slash?.groupValues?.get(2)?.replace(",", "")?.toIntOrNull() ?: numbers.getOrNull(1)
        if (used != null && limit != null && limit > 0) {
            val resetCost = quotaResetCost.find(sectionText)?.groupValues?.get(1)?.replace(",", "")?.toIntOrNull() ?: 0
            return ImageQuota(
                mode = "account",
                used = used,
                limit = limit,
                resetCost = resetCost,
                summary = "已用 $used / $limit"
            )
        }
        val cleaned = sectionText.removePrefix("Image Limits").trim()
        if (cleaned.isNotBlank() && !lower.contains("log in") && !lower.contains("logged in")) {
            return ImageQuota(mode = "ip_unrestricted", summary = cleaned.take(120))
        }
        throw ReaderFailure("暂时无法读取图片配额，请检查登录状态。")
    }

    private fun parseImage(base: HttpUrl, html: String, selector: String): ImagePage {
        val doc = Jsoup.parse(html)
        val image = doc.selectFirst(selector)?.let { imageUrl(base, it) }?.let(base::resolve)
            ?: throw pageFailure(base, html, "找不到本页图片。")
        val fileName = image.pathSegments.last().lowercase()
        if (fileName == "509.gif" || fileName == "509s.gif") {
            throw ReaderFailure("图片配额已用完，请等待恢复。")
        }
        val original = doc.select("a[href*=fullimg]").firstNotNullOfOrNull { node ->
            base.resolve(node.attr("href"))?.takeIf { it.isSite() }
        }
        return ImagePage(image, original, retry.find(html)?.groupValues?.get(1))
    }

    fun favoriteOptions(html: String): FavoriteOptions {
        val doc = Jsoup.parse(html)
        val inputs = doc.select("input[name=favcat]")
        val folders = inputs.mapNotNull {
            val number = it.attr("value").toIntOrNull()?.takeIf { slot -> slot in 0..9 } ?: return@mapNotNull null
            val id = it.id()
            val label = doc.select("label").firstOrNull { label -> id.isNotBlank() && label.attr("for") == id }?.text()
                ?: it.parent()?.text().orEmpty()
            Folder(number, label.ifBlank { "收藏夹 ${number + 1}" })
        }.distinctBy(Folder::slot)
        if (folders.isEmpty()) throw ReaderFailure("无法读取云端收藏夹，请检查登录状态。")
        return FavoriteOptions(
            folders,
            inputs.firstOrNull { it.hasAttr("checked") }?.attr("value")?.toIntOrNull(),
            doc.selectedText("textarea[name=favnote]")
        )
    }

    private fun previews(base: HttpUrl, html: String, doc: Element): Map<Int, Preview> {
        val gid = galleryAddress(base.toString())?.pathSegments?.get(1) ?: return emptyMap()
        return doc.select("#gdt a[href]").mapNotNull { a ->
            val link = base.resolve(a.attr("href"))?.takeIf { it.isSite() && it.host == base.host }
                ?: return@mapNotNull null
            val parts = link.pathSegments
            if (parts.size < 3 || parts[0] != "s" || parts[2].substringBefore('-') != gid) return@mapNotNull null
            val page = parts[2].substringAfter('-').toIntOrNull()?.takeIf { it > 0 } ?: return@mapNotNull null
            val styles = listOfNotNull(a.selectFirst("[style*=url]")?.attr("style"), a.attr("style"), a.parent()?.attr("style"))
            val style = styles.firstOrNull { "url(" in it }.orEmpty()
            val image = cssImage.find(style)?.groupValues?.get(1)?.let { safeImage(base, it) }
                ?: a.selectFirst("img")?.let { imageUrl(base, it) }.orEmpty()
            val size = dimensions.findAll(style).associate { it.groupValues[1] to it.groupValues[2].toInt() }
            val xy = coordinates.find(style)
            val width = size["width"]
            val height = size["height"]
            val sprite = if (xy != null && width != null && height != null) {
                Sprite(-xy.groupValues[1].toInt(), -xy.groupValues[2].toInt(), width, height)
            } else null
            page to Preview(page, link, image, sprite)
        }.toMap().also {
            if (it.isEmpty() && html.isBlank()) throw pageFailure(base, html, "找不到画廊分页。")
        }
    }

    fun pageFailure(base: HttpUrl, html: String, fallback: String): ReaderFailure {
        val value = Jsoup.parse(html).text().lowercase()
        val message = when {
            value.contains("temporarily banned") -> "当前网络暂时受到站点限制，请稍后重试。"
            value.contains("bandwidth exceeded") -> "图片配额已用完，请等待恢复。"
            value.contains("log in") || value.contains("logged in") -> "站点要求登录。请到设置检查会话。"
            value.isBlank() && base.host == Site.Private.host -> "里站返回空白。请检查账号权限和里站通行证。"
            else -> fallback
        }
        return ReaderFailure(message)
    }

    private fun pages(text: String): Int =
        pageCount.find(text)?.groupValues?.get(1)?.replace(",", "")?.toIntOrNull() ?: 0

    private fun rating(style: String): String {
        val position = ratingPos.find(style) ?: return ""
        val x = position.groupValues[1].toInt()
        val y = position.groupValues[2].toInt()
        val stars = (5 + x / 16f - if (y <= -20) 0.5f else 0f).coerceIn(0f, 5f)
        return stars.toString()
    }

    private fun Element.selectedText(css: String): String = selectFirst(css)?.text().orEmpty()

    private fun imageUrl(base: HttpUrl, image: Element): String? =
        listOf("data-src", "src", "data-original").firstNotNullOfOrNull { safeImage(base, image.attr(it)) }

    fun safeImage(base: HttpUrl, value: String): String? = value.takeIf(String::isNotBlank)
        ?.let(base::resolve)?.takeIf { url ->
            url.scheme == "https" && url.username.isEmpty() && url.password.isEmpty() &&
                (url.isSite() || isPublicIpLiteral(url.host) || listOf(
                    "ehgt.org", "hath.network", "ehwiki.org", "e-hentai.org", "exhentai.org"
                ).any { url.host == it || url.host.endsWith(".$it") })
        }?.toString()
}
