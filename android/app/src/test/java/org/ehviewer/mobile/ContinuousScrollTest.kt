package org.ehviewer.mobile

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ContinuousScrollTest {
    @Test
    fun continuousScrollDefaultsToEnabled() {
        assertTrue(Preferences().continuousScroll)
    }

    @Test
    fun pageForItemIndexTracksPageBoundariesAccurately() {
        val starts = listOf(
            PageBoundary(0, 3),
            PageBoundary(25, 4),
            PageBoundary(48, 5)
        )
        assertEquals(3, pageForItemIndex(starts, -2, fallbackPage = 1))
        assertEquals(3, pageForItemIndex(starts, 0, fallbackPage = 1))
        assertEquals(3, pageForItemIndex(starts, 24, fallbackPage = 1))
        assertEquals(4, pageForItemIndex(starts, 25, fallbackPage = 1))
        assertEquals(4, pageForItemIndex(starts, 47, fallbackPage = 1))
        assertEquals(5, pageForItemIndex(starts, 48, fallbackPage = 1))
        assertEquals(5, pageForItemIndex(starts, 99, fallbackPage = 1))
        assertEquals(7, pageForItemIndex(emptyList(), 10, fallbackPage = 7))
    }

    @Test
    fun mergeAppendedCatalogDeduplicatesAndPreservesBaseNavigation() {
        val g1 = Gallery("https://e-hentai.org/g/1001/0123456789/", "G1", pages = 10)
        val g2 = Gallery("https://e-hentai.org/g/1002/0123456789/", "G2", pages = 20)
        val g3 = Gallery("https://e-hentai.org/g/1003/0123456789/", "G3", pages = 30)

        val firstUrl = "https://e-hentai.org/".toHttpUrl()
        val prevUrl = "https://e-hentai.org/?prev=99".toHttpUrl()
        val page2Url = "https://e-hentai.org/?next=100".toHttpUrl()
        val page3Url = "https://e-hentai.org/?next=200".toHttpUrl()
        val page4Url = "https://e-hentai.org/?next=300".toHttpUrl()
        val lastUrl = "https://e-hentai.org/?prev=1".toHttpUrl()

        val baseCat = Catalog(
            galleries = listOf(g1, g2),
            url = page2Url,
            first = firstUrl,
            previous = prevUrl,
            next = page3Url,
            last = lastUrl,
            folders = emptyList(),
            resultCount = "Showing 50 results"
        )
        val initial = BrowseState(
            request = CatalogRequest(Site.Public, Channel.Latest),
            result = Load(baseCat),
            index = 2,
            pages = mapOf(2 to page2Url),
            pageStarts = listOf(PageBoundary(0, 2)),
            appending = true,
            scrollResetToken = 4
        )
        val nextCat = Catalog(
            galleries = listOf(g2, g3),
            url = page3Url,
            first = firstUrl,
            previous = page2Url,
            next = page4Url,
            last = null,
            folders = emptyList(),
            resultCount = "Showing 50 results"
        )

        val (merged, newItems) = mergeAppendedCatalog(initial, nextCat)
        val mergedCat = requireNotNull(merged.result.value)

        assertEquals(listOf(g3), newItems)
        assertEquals(listOf(g1, g2, g3), mergedCat.galleries)
        assertEquals(page2Url, mergedCat.url)
        assertEquals(firstUrl, mergedCat.first)
        assertEquals(prevUrl, mergedCat.previous)
        assertEquals(page4Url, mergedCat.next)
        assertEquals(lastUrl, mergedCat.last)
        assertEquals(listOf(PageBoundary(0, 2), PageBoundary(2, 3)), merged.pageStarts)
        assertEquals(page3Url, merged.pages[3])
        assertEquals(2, merged.index)
        assertEquals(4, merged.scrollResetToken)
        assertFalse(merged.appending)
        assertNull(merged.appendError)
    }

    @Test
    fun shiftPageBoundariesAfterRemovalKeepsLaterPagesAligned() {
        val starts = listOf(
            PageBoundary(0, 1),
            PageBoundary(25, 2),
            PageBoundary(50, 3)
        )
        val shifted = shiftPageBoundariesAfterRemoval(starts, removedIndex = 10)
        assertEquals(
            listOf(PageBoundary(0, 1), PageBoundary(24, 2), PageBoundary(49, 3)),
            shifted
        )
        assertEquals(1, pageForItemIndex(shifted, 23, fallbackPage = 1))
        assertEquals(2, pageForItemIndex(shifted, 24, fallbackPage = 1))
        assertEquals(3, pageForItemIndex(shifted, 49, fallbackPage = 1))
    }
}
