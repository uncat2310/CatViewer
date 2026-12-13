package org.ehviewer.mobile

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class CloudFavoriteTest {
    private val empty = "<input name='favcat' value='0' checked>"
    private val saved = "$empty<input name='favcat' value='favdel'><textarea name='favnote'>A  &amp; B\nlogged in</textarea>"

    @Test
    fun verifyAfterUnrelatedFormWithoutResubmitting() = runBlocking {
        val requests = mutableListOf<String>()
        submitFavorite(0, "A  & B\r\nlogged in") { form ->
            requests += if (form == null) "GET" else "POST"
            if (form == null) saved else "<form></form>"
        }
        assertEquals(listOf("POST", "GET"), requests)
    }

    @Test
    fun defaultRadioAfterRemovalIsNotASavedFavorite() = runBlocking {
        submitFavorite(null, "") { form -> if (form == null) empty else "" }
    }

    @Test
    fun rejectMismatchesAndUnknownResults() = runBlocking {
        for ((slot, page) in listOf(2 to saved, 0 to saved, null to saved.replace("checked", ""), 1 to "<form></form>")) {
            var writes = 0
            val error = runCatching {
                submitFavorite(slot, "different") { form ->
                    if (form != null) writes++
                    page
                }
            }.exceptionOrNull()
            assertTrue(error is ReaderFailure)
            assertTrue(error?.message?.contains("登录") == false)
            assertEquals(1, writes)
        }
    }
}
