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
        assertEquals("2.1.4", CURRENT_APP_VERSION)
        assertEquals(true, isNewerVersion("2.1.2", "v2.1.3"))
        assertEquals(true, isNewerVersion("2.1.3", "v2.1.4"))
        assertEquals(false, isNewerVersion("2.1.4", "2.1.4"))
    }

    @Test
    fun cloudFavoritesIsFirstAndDefaultLibraryShelf() {
        assertEquals(Shelf.Cloud, Shelf.entries.first())
        assertEquals(Shelf.Cloud.name, Preferences().lastShelf)
    }
}
