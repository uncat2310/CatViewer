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

    @Test fun randomizedModeSwitchingAndSpreadBoundariesNeverCrashOrDriftOutOfRange() {
        val rng = java.util.Random(0xC472026L)
        val modes = ReadingMode.entries
        for (totalPages in listOf(0, 1, 2, 3, 19, 20, 21, 500)) {
            val safeTotal = totalPages.coerceAtLeast(1)
            var currentPage = 1
            var mode = ReadingMode.Single

            repeat(300) {
                val stride = if (mode == ReadingMode.RightToLeft || mode == ReadingMode.LeftToRight) 2 else 1
                val rtl = mode == ReadingMode.RightToLeft
                when (rng.nextInt(5)) {
                    0 -> mode = modes[rng.nextInt(modes.size)]
                    1 -> {
                        val delta = if (rng.nextBoolean()) 1 else -1
                        val dest = readerStepDestination(currentPage, delta, totalPages, stride)
                        if (dest != null) {
                            assertTrue(dest in 1..safeTotal)
                            currentPage = dest
                        }
                    }
                    2 -> {
                        val raw = rng.nextInt(safeTotal + 10) - 4
                        currentPage = raw.coerceIn(1, safeTotal)
                    }
                    3 -> {
                        val count = readerSpreadCount(totalPages, stride)
                        val rawIdx = rng.nextInt(count + 6) - 2
                        val pages = readerSpreadPages(rawIdx, totalPages, stride, rtl)
                        assertTrue(pages.isNotEmpty())
                        assertTrue(pages.all { it in 1..safeTotal })
                        if (rtl && pages.size == 2) {
                            assertTrue(pages[0] > pages[1])
                        }
                        val first = pages.min()
                        val last = pages.max()
                        if (currentPage !in first..last) currentPage = first
                    }
                    else -> {
                        val idx = readerSpreadIndex(currentPage, totalPages, stride)
                        val pages = readerSpreadPages(idx, totalPages, stride, rtl)
                        assertTrue(currentPage in pages)
                        val order = readerPageOrder(currentPage, safeTotal, stride, 6, rng.nextBoolean())
                        assertEquals(currentPage, order.first())
                        assertTrue(order.all { it in 1..safeTotal })
                    }
                }
            }
        }
    }
}
