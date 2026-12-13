package org.ehviewer.mobile

import org.junit.Assert.assertEquals
import org.junit.Test

class TagNavigationTest {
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
        assertEquals("2.1.13", CURRENT_APP_VERSION)
        assertEquals(true, isNewerVersion("2.1.8", "v2.1.9"))
        assertEquals(true, isNewerVersion("2.1.10", "v2.1.13"))
        assertEquals(false, isNewerVersion("2.1.13", "2.1.13"))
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
