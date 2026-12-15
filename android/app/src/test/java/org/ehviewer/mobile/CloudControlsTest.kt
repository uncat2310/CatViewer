package org.ehviewer.mobile

import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

class CloudControlsTest {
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
