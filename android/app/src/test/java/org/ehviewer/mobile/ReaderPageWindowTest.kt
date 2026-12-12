package org.ehviewer.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ReaderPageWindowTest {
    @Test fun adjacentPagesFollowNavigationDirection() {
        assertEquals(listOf(8, 9, 10, 11, 7), readerPageOrder(8, 30, 1, 3, false))
        assertEquals(listOf(8, 7, 6, 5, 9), readerPageOrder(8, 30, 1, 3, true))
    }

    @Test fun visibleSpreadAlwaysPrecedesSpeculation() {
        assertEquals(listOf(6, 5, 7, 8, 4), readerPageOrder(6, 30, 2, 2, false))
        assertEquals(listOf(6, 5), readerPageOrder(6, 30, 2, 0, false))
    }

    @Test fun endpointsAndOddSpreadsDoNotSpeculateOutsideGallery() {
        assertEquals(listOf(1), readerPageOrder(1, 1, 2, 10, true))
        assertEquals(listOf(9, 8, 7, 6), readerPageOrder(9, 9, 2, 3, true))
        val pages = readerPageOrder(1, 9, 2, 10, false)
        assertEquals((1..9).toList(), pages)
        assertTrue(pages.all { it in 1..9 })
    }

    @Test fun transientPrefetchErrorsAutoRetryWithBackoffWhilePermanentErrorsDoNot() {
        assertTrue(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 0, nowMs = 5_000L, nextRetryAtMs = 4_000L, urgent = false))
        assertFalse(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 0, nowMs = 3_000L, nextRetryAtMs = 4_000L, urgent = false))
        // Urgent pages also respect backoff window so transient errors do not burn all 3 attempts in 0ms.
        assertFalse(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 0, nowMs = 3_000L, nextRetryAtMs = 4_000L, urgent = true))
        assertTrue(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 2, nowMs = 4_000L, nextRetryAtMs = 4_000L, urgent = true))
        assertFalse(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 2, nowMs = 10_000L, nextRetryAtMs = 4_000L, urgent = false))
        assertFalse(shouldAutoRetryPrefetch("连接超时，请重试或检查代理。", attempts = 3, nowMs = 10_000L, nextRetryAtMs = 4_000L, urgent = true))
        assertFalse(shouldAutoRetryPrefetch("图片配额已用完，请等待恢复。", attempts = 0, nowMs = 10_000L, nextRetryAtMs = 0L, urgent = true))
        assertFalse(shouldAutoRetryPrefetch("这一页尚未下载。联网后可继续下载。", attempts = 0, nowMs = 10_000L, nextRetryAtMs = 0L, urgent = true))
    }
}
