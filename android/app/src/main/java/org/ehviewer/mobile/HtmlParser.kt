package org.ehviewer.mobile

import okhttp3.HttpUrl
import org.json.JSONObject
import org.jsoup.Jsoup
import org.jsoup.nodes.Document
import org.jsoup.nodes.Element
import org.jsoup.parser.Parser
import org.jsoup.select.QueryParser

object HtmlParser {
    internal fun accountPalette(html: String): Map<String, Int> {
        val doc = Jsoup.parse(html)
        val enabled = requireNotNull(doc.getElementById("tagset_enable"))
        if (!enabled.hasAttr("checked")) return emptyMap()
        val fallback = doc.getElementById("tagcolor")?.attr("value").orEmpty()
        return buildMap {
            for (row in doc.select("div[id^=usertag_]")) {
                val tag = row.selectFirst("[id^=tagpreview_]") ?: continue
                val key = tag.attr("title").trim().replace('_', ' ').lowercase()
                if (':' !in key) continue
                val raw = row.selectFirst("input[id^=tagcolor_]")?.attr("value").orEmpty().ifEmpty { fallback }
                val color = TagTools.color("background:$raw") ?: TagTools.color(tag.attr("style"))
                if (color != null) put(key, color)
            }
        }
    }

    private val pageCount = Regex("""([\d,]+)\s+pages?\b""", RegexOption.IGNORE_CASE)
    private val cssImage = Regex("""url\(\s*['"]?([^'")]+)['"]?\s*\)""", RegexOption.IGNORE_CASE)
    private val dimensions = Regex("""(?:^|;)\s*(width|height)\s*:\s*(\d{1,6})px\b""", RegexOption.IGNORE_CASE)
    private val coordinates = Regex(
        """(?:\)|background-position\s*:)\s*(?:no-repeat\s+)?(-?\d{1,6}px|-?0)\s+(-?\d{1,6}px|-?0)(?=[\s;/!]|$)""",
        RegexOption.IGNORE_CASE
    )
    private val retry = Regex("""\bnl\(['"]([^'"]+)['"]\)""")
    private val showKey = Regex("""\bshowkey\s*=\s*['"]([0-9a-zA-Z_-]+)['"]""")
    private val ratingPos = Regex("""(-?\d+)px\s+(-?\d+)px""")
    private val archivePathRx = Regex("""['"]([^'"]*archiver\.php\?[^'"]+)['"]""")
    private val quotaUsedLimit = Regex("""([\d,]+)\s*/\s*([\d,]+)""")
    private val quotaResetCost = Regex("""([\d,]+)\s*GP""", RegexOption.IGNORE_CASE)
    private val favTimesRx = Regex("""\s*times?$""", RegexOption.IGNORE_CASE)
    private val multiNewlineRx = Regex("\n{3,}")

    // Compiled-regex fast path for reader page HTML & showpage JSON (~20x faster than full Jsoup DOM).
    private val imgIdTagRx = Regex("""<img\b[^>]*\bid\s*=\s*['"]img['"][^>]*>""", RegexOption.IGNORE_CASE)
    private val anyImgTagRx = Regex("""<img\b[^>]*>""", RegexOption.IGNORE_CASE)
    private val attrDataSrcRx = Regex("""\bdata-src\s*=\s*['"]([^'"]+)['"]""", RegexOption.IGNORE_CASE)
    private val attrSrcRx = Regex("""(?<!-)\bsrc\s*=\s*['"]([^'"]+)['"]""", RegexOption.IGNORE_CASE)
    private val attrDataOrigRx = Regex("""\bdata-original\s*=\s*['"]([^'"]+)['"]""", RegexOption.IGNORE_CASE)
    private val fullImgHrefRx = Regex("""<a\b[^>]*\bhref\s*=\s*['"]([^'"]*fullimg[^'"]*)['"]""", RegexOption.IGNORE_CASE)

    private val ignoredLanguageTags = setOf("language:translated", "language:rewrite")
    private val emptyCatalogMarkers = listOf(
        "no hits found", "no unfiltered results", "you do not have any favorites", "there are no favorites"
    )
    private val imageAttrs = listOf("data-src", "src", "data-original")
    private val allowedImageDomains = listOf(
        "ehgt.org", "hath.network", "ehwiki.org", "e-hentai.org", "exhentai.org"
    )

    fun catalog(base: HttpUrl, html: String): Catalog {
        val doc = Jsoup.parse(html)
        // Parse each repeated selector once per document, never sharing evaluator state across requests.
        val anchors = QueryParser.parse("a[href]")
        val titles = QueryParser.parse(".glink")
        val tags = QueryParser.parse(".gt, .gtl, .gtw")
        val images = QueryParser.parse("img")
        val categories = QueryParser.parse(".cn, .cs")
        val ratings = QueryParser.parse(".ir")
        val posted = QueryParser.parse("[id^=posted_]")
        val galleries = doc.select(".itg tr, .itg .gl1t, .itg .gl1e, .itg .gl1m").mapNotNull { item ->
            val anchor = item.select(anchors).firstNotNullOfOrNull { a ->
                base.resolve(a.attr("href"))?.let(::galleryAddress)?.let { a to it }
            } ?: return@mapNotNull null
            val title = item.selectFirst(titles)?.text().orEmpty().ifBlank { anchor.first.text() }
            if (title.isBlank()) return@mapNotNull null
            val nodes = item.select(tags)
            val keyed = nodes.mapNotNull { tag ->
                val key = tag.attr("title").ifBlank(tag::text).trim().lowercase().replace('_', ' ')
                if (':' in key) key to TagTools.color(tag.attr("style")) else null
            }
            val colors = keyed.mapNotNull { (key, rgb) -> rgb?.let { key to it } }.toMap()
            val language = nodes.firstNotNullOfOrNull { tag ->
                tag.attr("title").ifBlank(tag::text)
                    .takeIf { it.startsWith("language:") && it !in ignoredLanguageTags }
            }?.substringAfter(':').orEmpty()
            Gallery(
                url = anchor.second.toString(),
                title = title,
                cover = item.select(images).firstNotNullOfOrNull { imageUrl(base, it) }.orEmpty(),
                category = item.selectFirst(categories)?.text().orEmpty(),
                pages = pages(item.text()),
                language = language,
                highlights = colors.values.distinct().take(4),
                tagKeys = keyed.map { it.first }.distinct(),
                tagColors = colors,
                rating = rating(item.selectFirst(ratings)?.attr("style").orEmpty()),
                posted = item.selectFirst(posted)?.text().orEmpty(),
                id = anchor.second.pathSegments[1]
            )
        }.distinctBy(Gallery::key)
        if (galleries.isEmpty()) {
            val message = doc.text().lowercase()
            if (emptyCatalogMarkers.none(message::contains)) {
                throw pageFailure(base, doc, "站点未返回可识别的画廊列表。")
            }
        }
        val pttLinks = doc.select(".ptt a[href]")
        fun resolveLink(anchor: Element): HttpUrl? {
            val link = base.resolve(anchor.attr("href"))?.takeIf { it.isSite() && it.host == base.host } ?: return null
            val sort = base.queryParameter("inline_set")
            val target = if (base.encodedPath == "/favorites.php" && link.encodedPath == base.encodedPath && sort != null) {
                link.newBuilder().setQueryParameter("inline_set", sort).build()
            } else link
            return target.takeUnless { it == base }
        }
        fun cursor(selector: String, legacy: String): HttpUrl? =
            doc.select(selector).firstNotNullOfOrNull(::resolveLink)
                ?: pttLinks.firstNotNullOfOrNull { a -> if (a.text() == legacy) resolveLink(a) else null }

        val folders = if (base.encodedPath.endsWith("/favorites.php")) {
            val bySlot = sortedMapOf<Int, Folder>()
            val slotPattern = Regex("""[?&]favcat=(\d)(?!\d)""")
            for (row in doc.select(".fp[onclick]")) {
                val slot = slotPattern.find(row.attr("onclick"))?.groupValues?.get(1)?.toIntOrNull() ?: continue
                val label = row.select("div").lastOrNull()?.text().orEmpty()
                if (label.isNotBlank()) bySlot[slot] = Folder(slot, label)
            }
            for (link in doc.select("a[href*=favcat]")) {
                val url = base.resolve(link.attr("href")) ?: continue
                if (url.host != base.host || url.encodedPath != "/favorites.php" ||
                    url.queryParameterNames.any { it in setOf("next", "prev", "seek", "jump", "last", "page") }
                ) continue
                val slot = url.queryParameter("favcat")?.toIntOrNull() ?: continue
                if (slot in 0..9 && link.text().isNotBlank()) bySlot.putIfAbsent(slot, Folder(slot, link.text()))
            }
            bySlot.values.toList()
        } else emptyList()

        return Catalog(
            galleries, base, cursor("#dfirst[href], #ufirst[href]", "1"),
            cursor("#dprev[href], #uprev[href]", "<"), cursor("#dnext[href], #unext[href]", ">"),
            cursor("#dlast[href], #ulast[href]", ">>"), folders, doc.selectedText(".searchtext")
        )
    }

    fun detail(base: HttpUrl, html: String): Detail {
        val doc = Jsoup.parse(html)
        val address = galleryAddress(base) ?: throw ReaderFailure("画廊链接无效。")
        val title = doc.selectedText("#gn")
        if (title.isBlank()) throw pageFailure(base, doc, "找不到画廊，链接可能已失效。")
        val info = doc.select("#gdd tr").mapNotNull { row ->
            val cells = row.select("td")
            if (cells.size == 2) cells[0].text().trimEnd(':') to cells[1].text() else null
        }.toMap()
        val gid = address.pathSegments[1]
        val previews = previews(base, gid, doc)
        val cover = doc.select("#gd1 [style]").firstNotNullOfOrNull {
            cssImage.find(it.attr("style"))?.groupValues?.get(1)?.let { value -> safeImage(base, value) }
        } ?: doc.selectFirst("#gd1 img")?.let { imageUrl(base, it) }.orEmpty()
        val tagColors = mutableMapOf<String, Int>()
        val tags = doc.select("#taglist tr").associate { row ->
            val namespace = row.selectedText(".tc").trimEnd(':')
            namespace to row.select("td:nth-child(2) a").map { node ->
                val raw = node.text()
                val color = TagTools.color(node.parent()?.attr("style").orEmpty())
                    ?: TagTools.color(node.attr("style"))
                if (color != null) tagColors[TagTools.key(namespace, raw)] = color
                raw
            }
        }.filterValues(List<String>::isNotEmpty)
        val archivePath = archivePathRx.find(html)?.groupValues?.get(1)?.replace("&amp;", "&")
        val rawFav = doc.selectedText("#favcount").trim()
        val favLocalized = when {
            rawFav.isBlank() || rawFav.equals("Never", true) -> ""
            rawFav.equals("Once", true) -> "1 次"
            else -> rawFav.replace(favTimesRx, " 次")
        }
        val comments = doc.select("#cdiv .c1").mapNotNull { block ->
            val bodyEl = block.selectFirst(".c6") ?: return@mapNotNull null
            bodyEl.select("br").after("\\n")
            val body = bodyEl.text().replace("\\n", "\n").replace(multiNewlineRx, "\n\n").trim()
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
                url = address.toString(),
                title = title,
                cover = cover,
                category = doc.selectedText("#gdc .cn, #gdc .cs"),
                pages = pages(info["Length"].orEmpty()).takeIf { it > 0 } ?: previews.keys.maxOrNull() ?: 0,
                language = info["Language"].orEmpty().substringBefore(" TR"),
                rating = doc.selectedText("#rating_label").removePrefix("Average: ").takeIf { it.toFloatOrNull() != null }.orEmpty(),
                posted = info["Posted"].orEmpty(),
                id = gid,
                historyUploader = doc.selectedText("#gdn a"),
                tagKeys = tags.flatMap { (ns, values) -> values.map { TagTools.key(ns, it) } },
                tagColors = tagColors,
                highlights = tagColors.values.distinct().take(4)
            ),
            originalTitle = doc.selectedText("#gj"),
            uploader = doc.selectedText("#gdn a"),
            size = info["File Size"].orEmpty(),
            favoritedCount = favLocalized,
            isCloudFavorite = doc.selectedText("#favoritelink").trim().let {
                it.isNotEmpty() && !it.equals("Add to Favorites", ignoreCase = true)
            },
            ratingCount = doc.selectedText("#rating_count").trim(),
            tags = tags,
            tagColors = tagColors,
            previews = previews,
            comments = comments,
            archive = archivePath?.let(base::resolve)?.takeIf { it.isSite() && it.host == base.host }
        )
    }

    fun image(base: HttpUrl, html: String): ImagePage =
        parseImage(base, html, requireImgId = true).copy(showKey = showKey.find(html)?.groupValues?.get(1))

    fun showPage(base: HttpUrl, json: JSONObject): ImagePage {
        if (json.has("error")) {
            val message = json.optString("error").lowercase()
            if ("509" in message || "limit" in message || "quota" in message) {
                throw ReaderFailure("图片配额已用完，请等待恢复。")
            }
            throw ReaderFailure("站点暂时无法按页加载。")
        }
        val combined = buildString {
            append(json.optString("i3")).append('\n')
            append(json.optString("i6")).append('\n')
            append(json.optString("i7"))
        }
        return parseImage(base, combined, requireImgId = false)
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

    private fun parseImage(base: HttpUrl, html: String, requireImgId: Boolean): ImagePage {
        fastParseImage(base, html, requireImgId)?.let { return it }
        val doc = Jsoup.parse(html)
        val selector = if (requireImgId) "#img" else "#img, img"
        val image = doc.selectFirst(selector)?.let { imageUrl(base, it) }?.let(base::resolve)
            ?: throw pageFailure(base, doc, "找不到本页图片。")
        checkNotQuotaGif(image)
        val original = doc.select("a[href*=fullimg]").firstNotNullOfOrNull { node ->
            base.resolve(node.attr("href"))?.takeIf { it.isSite() }
        }
        return ImagePage(image, original, retry.find(html)?.groupValues?.get(1))
    }

    private fun fastParseImage(base: HttpUrl, html: String, requireImgId: Boolean): ImagePage? {
        val tag = imgIdTagRx.find(html)?.value
            ?: (if (!requireImgId) anyImgTagRx.find(html)?.value else null)
            ?: return null
        val rawSrc = extractAttrUrl(tag) ?: return null
        val image = safeImage(base, rawSrc)?.let(base::resolve) ?: return null
        checkNotQuotaGif(image)
        val original = fullImgHrefRx.findAll(html).firstNotNullOfOrNull { match ->
            base.resolve(unescapeAttr(match.groupValues[1]))?.takeIf { it.isSite() }
        }
        return ImagePage(image, original, retry.find(html)?.groupValues?.get(1))
    }

    private fun extractAttrUrl(imgTag: String): String? {
        attrDataSrcRx.find(imgTag)?.groupValues?.get(1)?.let { return unescapeAttr(it) }
        attrSrcRx.find(imgTag)?.groupValues?.get(1)?.let { return unescapeAttr(it) }
        attrDataOrigRx.find(imgTag)?.groupValues?.get(1)?.let { return unescapeAttr(it) }
        return null
    }

    private fun unescapeAttr(raw: String): String =
        if ('&' in raw) Parser.unescapeEntities(raw, true) else raw

    private fun checkNotQuotaGif(image: HttpUrl) {
        val fileName = image.pathSegments.last().lowercase()
        if (fileName == "509.gif" || fileName == "509s.gif") {
            throw ReaderFailure("图片配额已用完，请等待恢复。")
        }
    }

    // The popup may render the radio and the folder name in separate cells.
    private fun favoriteLabel(input: Element, labels: Map<String, String>): String {
        if (input.id().isNotBlank()) labels[input.id()]?.takeIf { it.isNotBlank() }?.let { return it }
        val cell = input.parent()
        for (row in listOfNotNull(cell, cell?.parent())) {
            if (row.normalName() !in listOf("label", "div", "span", "p", "li", "td", "tr")) continue
            if (row.select("input, textarea").size != 1) continue
            row.text().takeIf { it.isNotBlank() }?.let { return it }
        }
        return ""
    }

    fun favoriteOptions(html: String): FavoriteOptions {
        val doc = Jsoup.parse(html)
        val inputs = doc.select("input[name=favcat]")
        val labelsById = doc.select("label[for]").associate { it.attr("for") to it.text() }
        val folders = inputs.mapNotNull {
            val number = it.attr("value").toIntOrNull()?.takeIf { slot -> slot in 0..9 } ?: return@mapNotNull null
            val label = favoriteLabel(it, labelsById)
            Folder(number, label.ifBlank { "收藏夹 ${number + 1}" })
        }.distinctBy(Folder::slot)
        if (folders.isEmpty()) throw ReaderFailure("站点没有返回可识别的云端收藏夹，请稍后重试。")
        val hasFavdel = inputs.any { it.attr("value").equals("favdel", ignoreCase = true) }
        val applyVal = doc.selectFirst("input[name=apply]")?.attr("value").orEmpty()
        val isFavorited = hasFavdel || applyVal.equals("Apply Changes", ignoreCase = true)
        val selected = if (isFavorited) {
            inputs.firstOrNull { it.hasAttr("checked") }?.attr("value")?.toIntOrNull()
                ?.takeIf { it in 0..9 } ?: throw ReaderFailure("无法确认当前收藏分类，请稍后重试。")
        } else null
        val note = doc.selectFirst("textarea[name=favnote]")?.wholeText().orEmpty()
        return FavoriteOptions(folders, selected, normalizedFavoriteNote(note))
    }

    fun previewIndex(base: HttpUrl, html: String): Map<Int, Preview> {
        val address = galleryAddress(base) ?: throw ReaderFailure("画廊链接无效。")
        val doc = Jsoup.parse(html)
        val result = previews(base, address.pathSegments[1], doc)
        if (result.isEmpty() && doc.selectFirst("#gn") == null) {
            throw pageFailure(base, doc, "画廊没有返回可用的预览。")
        }
        return result
    }

    private fun previews(base: HttpUrl, gid: String, doc: Element): Map<Int, Preview> =
        doc.select("#gdt a[href]").mapNotNull { a ->
            val link = base.resolve(a.attr("href"))?.takeIf { it.isSite() && it.host == base.host }
                ?: return@mapNotNull null
            val parts = link.pathSegments
            if (parts.size < 3 || parts[0] != "s" || parts[2].substringBefore('-') != gid) return@mapNotNull null
            val page = parts[2].substringAfter('-').toIntOrNull()?.takeIf { it > 0 } ?: return@mapNotNull null
            val style = a.selectFirst("[style*=url]")?.attr("style")?.takeIf { it.contains("url(", ignoreCase = true) }
                ?: a.attr("style").takeIf { it.contains("url(", ignoreCase = true) }
                ?: a.parent()?.attr("style")?.takeIf { it.contains("url(", ignoreCase = true) }
                ?: ""
            val image = cssImage.find(style)?.groupValues?.get(1)?.let { safeImage(base, it) }
                ?: a.selectFirst("img")?.let { imageUrl(base, it) }.orEmpty()
            var width: Int? = null
            var height: Int? = null
            for (m in dimensions.findAll(style)) {
                if (m.groupValues[1].equals("width", ignoreCase = true)) width = m.groupValues[2].toInt()
                else height = m.groupValues[2].toInt()
            }
            val xy = coordinates.find(style)
            val x = xy?.groupValues?.get(1)?.lowercase()?.removeSuffix("px")?.toInt()
            val y = xy?.groupValues?.get(2)?.lowercase()?.removeSuffix("px")?.toInt()
            val sprite = if (x != null && y != null && x <= 0 && y <= 0 &&
                width != null && height != null && width > 0 && height > 0
            ) {
                Sprite(-x, -y, width, height)
            } else null
            page to Preview(page, link, image, sprite)
        }.toMap()

    fun pageFailure(base: HttpUrl, doc: Document, fallback: String): ReaderFailure {
        val value = doc.text().lowercase()
        val message = when {
            doc.selectFirst("#challenge-form, #cf-challenge-running") != null ||
                doc.title().startsWith("Just a moment", ignoreCase = true) ->
                "站点要求人机验证，请在网页登录页完成验证。"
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
        imageAttrs.firstNotNullOfOrNull { safeImage(base, image.attr(it)) }

    fun safeImage(base: HttpUrl, value: String): String? = value.takeIf(String::isNotBlank)
        ?.let(base::resolve)?.takeIf { url ->
            url.scheme == "https" && url.username.isEmpty() && url.password.isEmpty() &&
                (url.isSite() || isPublicIpLiteral(url.host) ||
                    allowedImageDomains.any { url.host == it || url.host.endsWith(".$it") })
        }?.toString()
}

internal fun normalizedFavoriteNote(note: String): String =
    note.replace("\r\n", "\n").replace('\r', '\n').trim()
