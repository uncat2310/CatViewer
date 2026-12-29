package org.ehviewer.mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class TagNavigationTest {
    @Test fun compactLabelsPreserveStableColorPriority() {
        val keys = listOf("plain", "second", "third", "fourth", "last")
        assertEquals(keys.take(3), leadingCatalogTags(keys, emptyMap()))
        assertEquals(listOf("second", "last", "plain"), leadingCatalogTags(keys, mapOf("last" to 1, "second" to 2)))
        assertEquals(listOf("second", "third", "fourth"), leadingCatalogTags(keys, keys.drop(1).associateWith { 1 }))
        assertEquals(emptyList<String>(), leadingCatalogTags(emptyList(), mapOf("last" to 1)))
    }

    @Test
    fun profileSettingsDoNotShareAnonymousCatalogSnapshots() {
        val session = Session("11", "fixtureOnly")
        val profiled = session.copy(accessKey = "sample_123")
        assertEquals(false, session.cacheKey == profiled.cacheKey)
        assertEquals(true, validProfileKey("sample_123"))
        assertEquals(false, validProfileKey("a; other=x"))
        assertEquals(true, profiled.header(CatalogRequest(Site.Public, Channel.Watched).url())!!.contains("sk=sample_123"))
    }

    @Test
    fun cloudSortSurvivesSearchFolderAndCursor() {
        val request = CatalogRequest(Site.Public, Channel.Cloud, query = "art", folder = 2)
        assertEquals("fs_f", request.url().queryParameter("inline_set"))
        val url = request.copy(sortByPosted = true).url()
        assertEquals("fs_p", url.queryParameter("inline_set"))
        assertEquals("art", url.queryParameter("f_search"))
        assertEquals("2", url.queryParameter("favcat"))
        val next = HtmlParser.catalog(url, """<div class="itg"><div class="gl1t"><a href="/g/123/abcdef1234/">Example</a></div></div>
            <a id="dnext" href="/favorites.php?next=20&amp;inline_set=fs_f">Next</a>""").next
        assertEquals("20", next?.queryParameter("next"))
        assertEquals(listOf("fs_p"), next?.queryParameterValues("inline_set"))
        assertEquals(null, CatalogRequest(Site.Public).url().queryParameter("inline_set"))
    }

    @Test
    fun pageJumpValidatesBeforeClosingThePanel() {
        assertEquals(null, pageInputError("", null))
        assertEquals(null, pageInputError("12", 12))
        assertEquals("页码从 1 开始", pageInputError("0", 12))
        assertEquals("最多可跳到第 12 页", pageInputError("13", 12))
        assertEquals("请输入有效页码", pageInputError("999999999999", null))
        assertEquals(null, pageInputError("999", 1000))
    }

    @Test
    fun pageWalkUsesNearestEarlierKnownPage() {
        val visited = setOf(1, 5, 99)
        assertEquals(null, pageInputError("30", null, visited))
        assertEquals("请先跳到第 30 页，再继续向后跳转", pageInputError("31", null, visited))
        assertEquals(null, pageInputError("99", null, visited))
        assertEquals(null, pageInputError("26", null, emptySet()))
    }

    @Test
    fun lensFollowsFractionalMotionAndStaysWithinTheDock() {
        assertEquals(0f, dockLensPosition(1f, 400, false), 0.001f)
        assertEquals(0.5f, dockLensPosition(100f, 400, false), 0.001f)
        assertEquals(0.75f, dockLensPosition(125f, 400, false), 0.001f)
        assertEquals(1.5f, dockLensPosition(200f, 400, false), 0.001f)
        assertEquals(2.5f, dockLensPosition(100f, 400, true), 0.001f)
        assertEquals(3f, dockLensPosition(399f, 400, false), 0.001f)
    }

    @Test
    fun dockDragUsesActualWidthAndCancelsOutside() {
        assertEquals(Section.Browse, dockDestination(0f, 400, false))
        assertEquals(Section.Library, dockDestination(100f, 400, false))
        assertEquals(Section.Downloads, dockDestination(299f, 400, false))
        assertEquals(Section.Settings, dockDestination(399f, 400, false))
        assertEquals(Section.Settings, dockDestination(0f, 400, true))
        assertEquals(null, dockDestination(-1f, 400, false))
        assertEquals(null, dockDestination(400f, 400, false))
    }

    @Test
    fun navigationFitsTheAvailableWindow() {
        assertEquals(CatalogNavigation.Dock, catalogNavigation(599f, 960f))
        assertEquals(CatalogNavigation.Bar, catalogNavigation(600f, 960f))
        assertEquals(CatalogNavigation.Bar, catalogNavigation(839f, 900f))
        assertEquals(CatalogNavigation.Rail, catalogNavigation(840f, 600f))
        assertEquals(CatalogNavigation.Dock, catalogNavigation(920f, 380f))
    }

    @Test
    fun loadedPageJumpsAccountForHeadersAndResumeCard() {
        val pages = listOf(PageBoundary(0, 2), PageBoundary(25, 3))
        assertEquals(26, loadedPageIndex(pages, 3, 1))
        assertEquals(27, loadedPageIndex(pages, 3, 2))
        assertEquals(null, loadedPageIndex(pages, 1, 1))
    }

    @Test
    fun rankingRoutesGalleryWithoutChangingFeedOrToken() {
        val request = CatalogRequest(Site.Private, Channel.Top)
        assertEquals(Site.Public.host, request.url().host)
        val item = Gallery("https://e-hentai.org/g/123/abcdef1234/", "Sample", pages = 226)
        val ranked = item.forRanking(request.site)
        assertEquals("https://exhentai.org/g/123/abcdef1234/", ranked.url)
        assertEquals("exhentai.org_123", ranked.key)
        assertEquals(226, ranked.pages)
        assertEquals(item, ranked.forRanking(Site.Public))
        assertEquals(item, item.forRanking(null))
    }

    @Test
    fun pushCappedPreservesLifoOrderAndEnforcesMaximumDepth() {
        var stack = emptyList<String>()
        stack = pushCapped(stack, "gallery-1", maxSize = 3)
        stack = pushCapped(stack, "gallery-2", maxSize = 3)
        stack = pushCapped(stack, "gallery-3", maxSize = 3)
        assertEquals(listOf("gallery-1", "gallery-2", "gallery-3"), stack)

        stack = pushCapped(stack, "gallery-4", maxSize = 3)
        assertEquals(listOf("gallery-2", "gallery-3", "gallery-4"), stack)
        assertEquals("gallery-4", stack.last())
        assertEquals(listOf("gallery-2", "gallery-3"), stack.dropLast(1))
    }

    @Test
    fun versionBumpIsRecognizedAsNewerForOtaUpgrade() {
        assertEquals("3.1.17", CURRENT_APP_VERSION)
        assertEquals(true, isNewerVersion("3.1.16", "v3.1.17"))
        assertEquals(true, isNewerVersion("3.1.15", "v3.1.16"))
        assertEquals(true, isNewerVersion("3.1.14", "v3.1.15"))
        assertEquals(true, isNewerVersion("3.1.11", "v3.1.14"))
        assertEquals(true, isNewerVersion("3.1.10", "v3.1.11"))
        assertEquals(true, isNewerVersion("3.1.9", "v3.1.10"))
        assertEquals(true, isNewerVersion("3.1.8", "v3.1.9"))
        assertEquals(true, isNewerVersion("3.0.0", "v3.1.0"))
        assertEquals(true, isNewerVersion("2.1.8", "v2.1.9"))
        assertEquals(true, isNewerVersion("2.1.16", "v3.0.0"))
        assertEquals(false, isNewerVersion("3.0.0", "v3.0.0"))
    }

    @Test
    fun cloudFavoritesIsFirstAndDefaultLibraryShelf() {
        assertEquals(Shelf.Cloud, Shelf.entries.first())
        assertEquals(Shelf.Cloud.name, Preferences().lastShelf)
    }

    @Test
    fun favoriteOptionsDistinguishesUnfavoritedDefaultRadioFromFavoritedGallery() {
        val unfavoritedHtml = """
            <html><body><form id="galpop" method="post">
              <div><input id="fav0" type="radio" name="favcat" value="0" checked="checked" /><label for="fav0">Default</label></div>
              <div><input id="fav1" type="radio" name="favcat" value="1" /><label for="fav1">Best</label></div>
              <textarea name="favnote"></textarea>
              <input type="submit" name="apply" value="Add to Favorites" />
            </form></body></html>
        """.trimIndent()
        val parsedUnfav = HtmlParser.favoriteOptions(unfavoritedHtml)
        assertEquals(null, parsedUnfav.selected)

        val favoritedHtml = """
            <html><body><form id="galpop" method="post">
              <div><input id="fav0" type="radio" name="favcat" value="0" /><label for="fav0">Default</label></div>
              <div><input id="fav1" type="radio" name="favcat" value="1" checked="checked" /><label for="fav1">Best</label></div>
              <div><input id="favdel" type="radio" name="favcat" value="favdel" /></div>
              <textarea name="favnote">great</textarea>
              <input type="submit" name="apply" value="Apply Changes" />
            </form></body></html>
        """.trimIndent()
        val parsedFav = HtmlParser.favoriteOptions(favoritedHtml)
        assertEquals(1, parsedFav.selected)
        assertEquals("great", parsedFav.note)
    }
}
