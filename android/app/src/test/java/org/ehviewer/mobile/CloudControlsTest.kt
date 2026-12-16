package org.ehviewer.mobile

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class CloudControlsTest {
    @Test fun customNamesSortFirstWithoutRenumbering() {
        val folders = listOf(Folder(9, "Favorites 9"), Folder(5, "Art"), Folder(0, ""), Folder(2, "Travel"))
        assertEquals(listOf(2, 5, 0, 9), folders.namedFirst().map { it.slot })
    }
    @Test fun orderUsesStableSlotsAcrossMovesAndRenames() {
        val initial = (0..9).map { Folder(it, if (it == 2) "Art" else "") }.namedFirst()
        val order = initial.moveFolder(9, 0)
        val renamed = initial.map { if (it.slot == 5) Folder(5, "Art") else it }
        assertEquals(listOf(9, 2, 0, 1, 3, 4, 5, 6, 7, 8), renamed.inFolderOrder(order).map { it.slot })
        assertEquals(listOf(9, 5), renamed.filter { it.slot == 5 || it.slot == 9 }.inFolderOrder(order).map { it.slot })
        assertEquals(initial, initial.inFolderOrder(List(10) { 0 }))
        assertEquals(initial.map { it.slot }, renamed.inFolderOrder(order).moveFolder(0, 9))
    }
    @Test fun draggingOnlyShiftsRowsBetweenSourceAndDestination() {
        assertEquals(listOf(0, 0, 0, -1, -1, -1, 0), (-1..5).map { folderShift(it, 1, 4) })
        assertEquals(listOf(0, 0, 1, 1, 1, 0, 0), (-1..5).map { folderShift(it, 4, 1) })
    }
    @Test fun folderOrderMatchesAppleAndWindows() {
        val cipher = HistoryCipher(java.util.Base64.getEncoder().encodeToString(ByteArray(32) { it.toByte() }))
        val raw = cipher.open("CV3.AAECAwQFBgcICQoLdDvnKvPcoHjoIqfv09AZD7vutQCTTjpEWVPWtyxeZdBlKZnLmPgir0XFTI7tskte3GpQv2qwwr9b9B18edKTjMoN8Urj4RZRLGSaXt+/NNEIvfhQRVdmXsUI77UpMahyaZx41ajUXU82")
        val account = SyncedFolderOrder.account("42")
        val order = SyncedFolderOrder.parse(raw, account)
        assertEquals(SyncedFolderOrder(1700000000000L, "9071234568"), order)
        assertArrayEquals(raw, order.encode(account))
        assertThrows(Exception::class.java) { SyncedFolderOrder.parse(raw, SyncedFolderOrder.account("43")) }
        assertThrows(Exception::class.java) { SyncedFolderOrder(10, "0000000000") }
        assertTrue(order > order.copy(at = 1))
        assertTrue(order > order.copy(slots = "0123456789"))
    }
    @Test fun directoryKeyIsIndependentOfPassword() {
        val key = HistoryCodec.key()
        val encoded = HistoryCipher(key).seal("[]".encodeToByteArray())
        assertTrue(encoded.startsWith("CV3."))
        assertEquals("[]", HistoryCipher(key).open(encoded).decodeToString())
        assertThrows(Exception::class.java) { HistoryCipher(HistoryCodec.key()).open(encoded) }
        assertThrows(Exception::class.java) { HistoryCipher("AAAA") }
        val first = SyncProfile(address = "https://example.org/dav", token = "one")
        val second = first.copy(address = "https://example.org/dav/CatViewer/", token = "two")
        assertEquals(HistoryCodec.url(first.address), HistoryCodec.url(second.address))
    }
    @Test fun metadataMergesIndependentlyFromProgress() {
        val g = Gallery("https://e-hentai.org/g/123/0123456789/", "Test", "https://ehgt.org/x.jpg",
            "Manga", 100, "Chinese", "4.7", "2026-01-01", tagKeys = listOf("language:chinese"),
            tagColors = mapOf("language:chinese" to 12))
        val rich = HistoryCodec.portable(Entry(g, 4, 50, true))
        val old = Entry(Gallery(g.url, g.title, pages = 100), 7, 100, true)
        val merged = HistoryCodec.merge(rich, old)
        assertEquals(7, merged.page)
        assertEquals(100L, merged.timestamp)
        assertEquals(g.cover, merged.gallery.cover)
        val saved = mapOf(g.key to old)
        val result = HistoryCodec.apply(saved, saved, mapOf(g.key to rich), 0).getValue(g.key)
        assertTrue(result.favorite && result.gallery.tagColors.isEmpty())
        assertEquals(g.tagKeys, result.gallery.tagKeys)
        assertEquals("4.7", result.gallery.rating)
        assertEquals("", HistoryCodec.safeCover("https://evil.example/x"))
        val removed = Entry(Gallery(g.url, ""), 0, 100)
        assertEquals(removed, HistoryCodec.merge(removed, merged))
        val complete = mapOf(g.key to result)
        assertSame(complete, HistoryCodec.apply(complete, complete, mapOf(g.key to rich), 0))
    }
    @Test fun progressScheduling() {
        assertEquals(2000L, HistoryCodec.progressDelay(100000, 100000, null))
        assertEquals(10000L, HistoryCodec.progressDelay(102000, 102000, 100000))
        assertEquals(1000L, HistoryCodec.progressDelay(119000, 100000, 99000))
        assertEquals(0L, HistoryCodec.progressDelay(121000, 100000, null))
    }
    @Test fun deletingAndReadingAgain() {
        val g = Gallery("https://e-hentai.org/g/123/0123456789/", "title")
        val item = Entry(g, 10, 55, true)
        val book = mapOf(g.key to item)
        val removal = Entry(Gallery(g.url, ""), 0, 55)
        assertTrue(HistoryCodec.valid(removal) && HistoryCodec.newer(removal, item))
        val removed = HistoryCodec.apply(book, book, mapOf(g.key to removal), 0)
        assertEquals(item.copy(page = 0), removed[g.key])
        val recent = mapOf(g.key to item.copy(page = 2, timestamp = 60))
        assertEquals(recent, HistoryCodec.apply(removed, removed, recent, 55))
        assertEquals(recent, HistoryCodec.apply(recent, book, emptyMap(), 70))
        val plain = mapOf(g.key to item.copy(favorite = false))
        assertTrue(HistoryCodec.apply(plain, plain, emptyMap(), 55).isEmpty())
    }
    @Test fun crossPlatformHistory() {
        val key = java.util.Base64.getEncoder().encodeToString(ByteArray(32) { it.toByte() })
        val data = "CV3.AAECAwQFBgcICQoLHHn0breJ4CGvKeP/wZpCQqyzqlyVFSsdUUmK93pGZ50wIp3Tn/Agq0CRSdqwvgcawnsU5C66xvgFtWxwYJeAnJUe6lijsEEEb3aQWtujLJhZ7axATFJkRN+c6u5CwY69+8hp1pRx+CqsLEPvA/4e4x6ytkYBNDS/M5lo5A=="
        val plaintext = HistoryCipher(key).open(data)
        assertTrue(plaintext.decodeToString().contains("\"page\":17"))
        assertThrows(Exception::class.java) { HistoryCipher(HistoryCodec.key()).open(data) }
        assertArrayEquals(plaintext, HistoryCipher(key).open(HistoryCipher(key).seal(plaintext)))
        val g = Gallery("https://e-hentai.org/g/123/0123456789/", "test")
        assertTrue(HistoryCodec.newer(Entry(g, 8, 55), Entry(g, 23, 49)))
        assertFalse(HistoryCodec.valid(Entry(g, 0, 55)))
        assertEquals("https://example.org/dav/CatViewer/",
            HistoryCodec.url("https://example.org/dav/CatViewer/"))
    }

    @Test fun folderNamesAreIndependentOfCountAndPagination() {
        val html = """
            <div class="fp" onclick="go('?favcat=9')"><div>0</div><div>2026</div></div>
            <a href="?favcat=9&amp;next=123">Next</a>
            <a href="?favcat=4">A &amp; B</a>
            <a href="?favcat=5&amp;prev=1">Previous</a>There are no favorites
        """
        val items = HtmlParser.catalog("https://e-hentai.org/favorites.php".toHttpUrl(), html)
        assertEquals(listOf(Folder(4, "A & B"), Folder(9, "2026")), items.folders)
    }

    @Test fun renamePreservesOtherPreferences() {
        val folders = (0..9).joinToString("") { "<input name='favorite_$it' value='A &amp; B'>" }
        val html = """
            <form method='post'>$folders
            <input name='enabled' type='checkbox' checked><input name='off' type='checkbox'>
            <input name='disabled' disabled><input name='token' type='hidden' value='kept'>
            <select name='co'><option>one</option><option selected value='2'>two</option></select>
            <textarea name='xu'>line &amp; next</textarea><input name='apply' type='submit' value='Apply'></form>
        """
        val form = renameForm(html, 9, "新名称")
        val fields = (0 until form.size).associate { form.name(it) to form.value(it) }
        assertEquals("新名称", fields["favorite_9"])
        assertEquals("A & B", fields["favorite_0"])
        assertEquals("on", fields["enabled"])
        assertEquals("2", fields["co"])
        assertEquals("line & next", fields["xu"])
        assertEquals("kept", fields["token"])
        assertNull(fields["off"])
        assertNull(fields["disabled"])
        assertThrows(ReaderFailure::class.java) { renameForm(html.replace("favorite_5", "other"), 9, "新名称") }
        assertThrows(ReaderFailure::class.java) { renameForm(html, 0, "x".repeat(21)) }
    }
}
