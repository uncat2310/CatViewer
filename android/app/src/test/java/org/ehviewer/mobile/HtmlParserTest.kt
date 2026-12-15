package org.ehviewer.mobile

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class HtmlParserTest {
    @Test
    fun wholeCookiePasteIgnoresUnrelatedFieldsAndRejectsConflictingValues() {
        val junk = "event=123; other=foo; ".repeat(250)
        val raw = "\uFEFFCookie：IPB_MEMBER_ID=42； ipb_pass_hash=fixtureOnly; " + junk + "sk=test_key; sk=test_key"
        assertEquals(Session("42", "fixtureOnly", "", "test_key"), Session.fromCookies(raw, pasted = true))
        assertThrows(ReaderFailure::class.java) { Session.fromCookies("$raw; ipb_member_id=43", pasted = true) }
        assertThrows(ReaderFailure::class.java) { Session.fromCookies("ipb_member_id=42; other=ipb_pass_hash=fixtureOnly", pasted = true) }
    }

    @Test fun detailKeepsListColorsThroughCacheThenNetwork() {
        val url = "https://e-hentai.org/g/123/123456789a/"
        val seed = Gallery(url, "Book", tagColors = mapOf("other:full color" to 0x3377cc))
        val detail = Detail(Gallery(url, "Book"), tags = mapOf(
            "other" to listOf("full color", "sample"), "artist" to listOf("full color")))
        val cached = detail.displayGallery(seed)
        assertEquals(seed.tagColors, cached.tagColors)
        val refreshed = detail.displayGallery(cached, mapOf("other:sample" to 0))
        assertEquals(listOf(0x3377cc, 0), refreshed.highlights)
        assertNull(refreshed.tagColors["artist:full color"])
        assertEquals(0x123456, detail.copy(tagColors = mapOf("other:full color" to 0x123456))
            .displayGallery(seed).tagColors["other:full color"])
        assertTrue(detail.displayGallery(seed.copy(id = "888")).tagColors.isEmpty())
    }

    @Test fun pastedHeadersAndMultilineCookies() {
        val raw = "Cookie: ipb_member_id=123;\r\nCookie: ipb_pass_hash=\"abcde123\"; sk=key12"
        assertEquals(Session("123", "abcde123", "", "key12"), Session.fromCookies(raw))
        assertEquals(Session("123", "abcde123"), Session.fromCookies("ipb_member_id：123；ipb_pass_hash: abcde123"))
        assertThrows(ReaderFailure::class.java) { Session.fromCookies("ipb_member_id=0; ipb_pass_hash=abcde123") }
        assertThrows(ReaderFailure::class.java) { Session.fromCookies("$raw; sk=bad value") }
    }

    @Test fun paletteRestoresOldHistoryWithoutColoringOtherNamespaces() {
        val html = """<input id="tagset_enable" checked><div id="usertag_1">
            <div id="tagpreview_1" title="language:japanese" style="background:radial-gradient(#a58be6,#856bc6)"></div>
            <input id="tagcolor_1" value="#A58BE6"></div>"""
        val palette = HtmlParser.accountPalette(html)
        val old = Gallery("https://e-hentai.org/g/123/123456789a/", "Example", language = "Japanese")
        assertEquals(listOf(0xa58be6), old.withPalette(palette).highlights)
        assertTrue(old.copy(tagKeys = listOf("artist:japanese")).withPalette(palette).highlights.isEmpty())
        assertTrue(HtmlParser.accountPalette(html.replace("checked", "")).isEmpty())
        assertTrue(old.withPalette(palette).withPalette(emptyMap()).highlights.isEmpty())
    }

    @Test fun savedSearchPreservesExactQueryAndCategories() {
        val item = SavedSearch("language:\"japanese$\" artist:one", 2)
        assertEquals(item, SavedSearch.decode(item.encoded))
        assertTrue(SavedSearch("", 2).valid)
        assertTrue(item.title.contains(" · 排除"))
        assertTrue(SavedSearch("", allCategoryBits xor 2).title.startsWith("仅看"))
        assertNull(SavedSearch.decode("0: "))
        assertNull(SavedSearch.decode("bad"))
        assertNull(SavedSearch.decode("-1:book"))
    }

    @org.junit.Test fun thumbnailRefererIsScopedToTheImageHost() {
        org.junit.Assert.assertEquals("https://exhentai.org/", thumbnailOrigin("https://s.exhentai.org/a".toHttpUrl()))
        org.junit.Assert.assertEquals("https://e-hentai.org/", thumbnailOrigin("https://ehgt.org/a".toHttpUrl()))
        org.junit.Assert.assertNull(thumbnailOrigin("https://s.exhentai.org.example.org/a".toHttpUrl()))
        org.junit.Assert.assertNull(thumbnailOrigin("http://s.exhentai.org/a".toHttpUrl()))
    }

    private val base = "https://e-hentai.org/".toHttpUrl()
    @Test
    fun detailReadsPersonalCloudStatusIndependentlyOfTotalCount() {
        val base = "<h1 id='gn'>Sample</h1><span id='favcount'>45 times</span>"
        fun saved(label: String) = HtmlParser.detail(gallery, "$base<a id='favoritelink'>$label</a>").isCloudFavorite
        assertEquals(false, saved(""))
        assertEquals(false, saved(" Add to Favorites "))
        assertEquals(true, saved("精选"))
    }

    private val gallery = "https://e-hentai.org/g/1234/aa001122bb/".toHttpUrl()

    @Test fun rankingAlwaysUsesThePublicEndpoint() {
        val request = CatalogRequest(Site.Private, Channel.Top, toplist = "13").url()
        assertEquals("https://e-hentai.org/toplist.php?tl=13", request.toString())
    }

    @Test fun galleryLinkKeepsOnlyCanonicalSiteAndPath() {
        assertEquals(gallery, galleryAddress("${gallery}?p=1#preview"))
        assertNull(galleryAddress("https://e-hentai.org.example/g/1234/aa001122bb/"))
        assertNull(galleryAddress("https://someone@e-hentai.org/g/1234/aa001122bb/"))
        assertNull(galleryAddress("https://e-hentai.org:7331/g/1234/aa001122bb/"))
        assertNull(galleryAddress("https://e-hentai.org/g/0/aa001122bb/"))
    }

    @Test fun catalogDecodesSearchCursorsAndFiltersExternalLinks() {
        val source = """
            <table class="itg"><tr><td><div class="cn">Manga</div></td>
            <td><a href="/g/1234/aa001122bb/"><div class="glink">海边的邮局 &amp; 海图</div></a>
            <div class="glthumb"><img data-src="https://thumbs.ehgt.org/samples/cover.jpg"></div>
            <div class="gtw" title="artist:example" style="color:#f1f1f1;border-color:#5f0000;background:radial-gradient(#5f0000,#7F0000) !important"></div>
              <div class="gt" title="language:japanese"></div><div>24 pages</div></td></tr></table>
            <a id="dnext" href="/?next=1234-0&amp;f_search=sea">Next</a>
            <a id="dprev" href="https://example.com/">Previous</a>
        """.trimIndent()
        val data = HtmlParser.catalog(base, source)
        val book = data.galleries.single()
        assertEquals("海边的邮局 & 海图", book.title)
        assertEquals("漫画", book.categoryLabel)
        assertEquals("japanese", book.language)
        assertEquals(listOf(0x7F0000), book.highlights)
        assertEquals(24, book.pages)
        assertEquals("1234-0", data.next?.queryParameter("next"))
        assertNull(data.previous)
    }

    @Test fun catalogRecognizesEmptyResultsAndPrivateBlank() {
        assertTrue(HtmlParser.catalog(base, "<div>No hits found</div>").galleries.isEmpty())
        val failure = assertThrows(ReaderFailure::class.java) {
            HtmlParser.catalog("https://exhentai.org/".toHttpUrl(), "")
        }
        assertTrue(failure.message.orEmpty().contains("通行证"))
    }

    @Test fun detailExtractsSpriteAndRejectsPreviewForDifferentGallery() {
        val data = HtmlParser.detail(gallery, """
            <h1 id="gn">海边的邮局</h1><h1 id="gj">海辺の郵便局</h1>
            <div id="gdd"><table><tr><td>Length:</td><td>36 pages</td></tr>
            <tr><td>Language:</td><td>Japanese TR</td></tr></table></div>
            <div id="gd1"><div style="background:url(https://ehgt.org/covers/one.jpg)"></div></div>
            <div id="gdt"><a href="/s/a0b1c2d3e4/1234-27"><div
                style="width:100px;height:130px;background:url(https://ehgt.org/sheets/one.jpg) -200px -130px"></div></a>
                <a href="/s/a0b1c2d3e4/2345-2">ignore</a></div>
            <table id="taglist"><tr><td class="tc">language:</td><td><div style="color:#fff;border-color:#333;background:radial-gradient(#333, #19a)"><a>japanese</a></div></td></tr></table>
        """.trimIndent())
        assertEquals(36, data.gallery.pages)
        assertEquals("Japanese", data.gallery.language)
        assertEquals("海辺の郵便局", data.originalTitle)
        assertEquals(listOf("japanese"), data.tags["language"])
        assertEquals(0x1199AA, data.tagColors["language:japanese"])
        assertNull(TagTools.color("color:#abcxyz"))
        assertEquals("artist:my name", TagTools.key("artist", "My_Name"))
        assertEquals(Sprite(200, 130, 100, 130), data.previews.getValue(27).sprite)
        assertFalse(data.previews.containsKey(2))
    }

    @Test fun previewOffsetsAcceptUnitlessZeroAndSeparateBackgroundPosition() {
        val data = HtmlParser.detail(gallery, """
            <h1 id="gn">Sample</h1><div id="gdt">
            <a href="/s/a0b1c2d3e4/1234-1"><div style="width:200px;height:114px;background:url(https://ehgt.org/m/x.jpg) -400px 0 no-repeat"></div></a>
            <a href="/s/a0b1c2d3e4/1234-2" style="max-width:80px; width : 100px; HEIGHT:140px;background-image:url(https://ehgt.org/m/x.jpg);background-position: 0 -140px"></a>
            <a href="/s/a0b1c2d3e4/1234-3"><img src="https://ehgt.org/m/y.jpg"></a>
            </div>
        """.trimIndent()).previews
        assertEquals(Sprite(400, 0, 200, 114), data.getValue(1).sprite)
        assertEquals(Sprite(0, 140, 100, 140), data.getValue(2).sprite)
        assertNull(data.getValue(3).sprite)
        assertEquals("https://ehgt.org/m/y.jpg", data.getValue(3).image)
    }

    @Test fun imagePageExtractsOriginalAndNodeRetry() {
        val image = HtmlParser.image(gallery, """
            <img id="img" src="https://cache.hath.network/h/stream.jpg">
            <a href="/fullimg.php?gid=1234&amp;page=2">Original</a>
            <a onclick="return nl('retry-key')">Switch host</a>
        """.trimIndent())
        assertEquals("cache.hath.network", image.image.host)
        assertEquals("2", image.original?.queryParameter("page"))
        assertEquals("retry-key", image.retryKey)
        assertThrows(ReaderFailure::class.java) {
            HtmlParser.image(gallery, """<img id="img" src="https://cache.hath.network/h/509.gif">""")
        }
    }

    @Test fun cookiesNeverLeaveTheFirstPartyHosts() {
        val session = Session.fromCookies("ipb_member_id=42; ipb_pass_hash=abcd0123; igneous=secret123")
        assertEquals("ipb_member_id=42; ipb_pass_hash=abcd0123", session.header(base))
        assertTrue(session.header("https://exhentai.org/".toHttpUrl()).orEmpty().endsWith("igneous=secret123"))
        assertNull(session.header("https://thumbs.ehgt.org/".toHttpUrl()))
        assertNull(session.header("http://e-hentai.org/".toHttpUrl()))
        assertThrows(ReaderFailure::class.java) {
            Session.fromCookies("ipb_member_id=42; ipb_pass_hash=abc d")
        }
    }

    @Test fun searchSyntaxAndCategoryMaskAreEncodedAsQueryParameters() {
        val request = CatalogRequest(Site.Private, Channel.Watched, "language:\"japanese$\" & sea", 6)
        assertEquals("language:\"japanese$\" & sea", request.url().queryParameter("f_search"))
        assertEquals("6", request.url().queryParameter("f_cats"))
        assertEquals("watched", request.url().pathSegments.single())
    }

    @Test fun imageQuotaSupportsBothIpBasedAndAccountLimits() {
        val ipHtml = """
            <div class="homebox"><h2>Image Limits</h2>
            <p>You are currently using IP-based limits. No restrictions are currently in effect.</p></div>
        """.trimIndent()
        val ipQuota = HtmlParser.parseImageQuota(ipHtml)
        assertEquals("ip_unrestricted", ipQuota.mode)

        val accHtml = """
            <div class="homebox"><h2>Image Limits</h2>
            <p>You are currently at <strong>125</strong> towards a limit of <strong>5,000</strong>.
            Reset Cost: <strong>500 GP</strong></p></div>
        """.trimIndent()
        val accQuota = HtmlParser.parseImageQuota(accHtml)
        assertEquals("account", accQuota.mode)
        assertEquals(125, accQuota.used)
        assertEquals(5000, accQuota.limit)
        assertEquals(500, accQuota.resetCost)
    }

    @Test fun onlyExact509QuotaGifTriggersLimitNotNormalFilenamesContaining509() {
        val base = "https://e-hentai.org/s/abcdef1234/1001-1".toHttpUrl()
        val normalPixivHtml = """<img id="img" src="https://1.2.3.4/h/abc/keystamp=1;fileindex=1/125098312_p0.jpg" />"""
        val normalDateHtml = """<img id="img" src="https://1.2.3.4/h/abc/20250915_01.png" />"""
        val parsed1 = HtmlParser.image(base, normalPixivHtml)
        val parsed2 = HtmlParser.image(base, normalDateHtml)
        assertEquals("125098312_p0.jpg", parsed1.image.pathSegments.last())
        assertEquals("20250915_01.png", parsed2.image.pathSegments.last())

        val quota509 = """<img id="img" src="https://ehgt.org/g/509.gif" />"""
        val quota509s = """<img id="img" src="https://s.exhentai.org/img/509s.gif" />"""
        assertThrows(ReaderFailure::class.java) { HtmlParser.image(base, quota509) }
        assertThrows(ReaderFailure::class.java) { HtmlParser.image(base, quota509s) }
    }
}
