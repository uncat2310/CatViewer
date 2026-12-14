package org.ehviewer.mobile

import androidx.work.WorkInfo
import kotlinx.coroutines.CancellationException
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class PerformanceAndDownloadTest {
    @Test
    fun snapshotFreshnessRespectsMetaMinutesAndClockSkew() {
        val now = 1_700_000_000_000L
        assertTrue(isSnapshotFresh(now - 60_000L, now, 15))
        assertFalse(isSnapshotFresh(now - 16 * 60_000L, now, 15))
        assertFalse(isSnapshotFresh(now - 1_000L, now, 0))
        assertFalse(isSnapshotFresh(now + 10_000L, now, 15))
    }

    @Test
    fun downloadParallelismScalesByQualitySafely() {
        assertEquals(6, effectiveDownloadParallelism(PictureQuality.Standard, 6))
        assertEquals(8, effectiveDownloadParallelism(PictureQuality.Standard, 12))
        assertEquals(1, effectiveDownloadParallelism(PictureQuality.Standard, 0))
        assertEquals(2, effectiveDownloadParallelism(PictureQuality.Preferred, 6))
        assertEquals(1, effectiveDownloadParallelism(PictureQuality.Preferred, 1))
        assertEquals(1, effectiveDownloadParallelism(PictureQuality.Original, 8))
    }

    @Test
    fun downloadLookaheadKeepsImageLimitsAndSingleWorkerMode() {
        val slots = DownloadSlots(PictureQuality.Standard, 6)
        assertEquals(10, slots.window)
        assertEquals(6, slots.images.availablePermits)
        assertEquals(6, slots.metadata.availablePermits)
        assertEquals(1, DownloadSlots(PictureQuality.Standard, 1).window)
        assertEquals(1, DownloadSlots(PictureQuality.Original, 8).window)
        assertEquals(2, DownloadSlots(PictureQuality.Preferred, 8).window)
        assertTrue(shouldAbortFailover(ReaderFailure("请求过于频繁，请稍后重试。")))
    }

    @Test
    fun retryClassificationSeparatesTransientNetworkFromPermanentErrors() {
        assertTrue(isRetryableDownloadError(ReaderFailure("连接超时，请重试或检查代理。")))
        assertTrue(isRetryableDownloadError(ReaderFailure("网络请求失败，请检查连接和代理。")))
        assertTrue(isRetryableDownloadError(ReaderFailure("请求过于频繁，请稍后重试。")))
        assertTrue(isRetryableDownloadError(ReaderFailure("站点返回 HTTP 503。")))
        assertTrue(isRetryableDownloadError(IOException("reset by peer")))

        assertFalse(isRetryableDownloadError(ReaderFailure("图片配额已用完，请等待恢复。")))
        assertFalse(isRetryableDownloadError(ReaderFailure("站点拒绝访问。请检查会话和网络。")))
        assertFalse(isRetryableDownloadError(ReaderFailure("站点找不到此内容。")))
        assertFalse(isRetryableDownloadError(ReaderFailure("站点没有提供可用的原图链接。可在设置更改图片质量。")))
        assertFalse(isRetryableDownloadError(CancellationException("paused")))
    }

    @Test
    fun transferRateFormattingCoversBytesKilobytesAndMegabytes() {
        assertEquals("", formatTransferRate(0L))
        assertEquals("", formatTransferRate(-100L))
        assertEquals("512 B/s", formatTransferRate(512L))
        assertEquals("256 KB/s", formatTransferRate(256L * 1024L))
        assertEquals("3.5 MB/s", formatTransferRate((3.5 * 1024 * 1024).toLong()))
    }

    @Test
    fun sessionPrivateReadyRejectsMysteryAndExpiredPassesCaseInsensitively() {
        assertTrue(Session("42", "abcd1234", "validpass").privateReady)
        assertFalse(Session("42", "abcd1234", "").privateReady)
        assertFalse(Session("42", "abcd1234", "mystery").privateReady)
        assertFalse(Session("42", "abcd1234", "MYSTERY").privateReady)
        assertFalse(Session("42", "abcd1234", "expired").privateReady)
        assertFalse(Session("42", "abcd1234", "EXPIRED").privateReady)
    }

    @Test
    fun laterCookieDomainsOverrideEarlierStaleCookiesOnAccountSwitch() {
        val merged = listOf(
            "ipb_member_id=100; ipb_pass_hash=oldhash0000; igneous=stale001",
            "ipb_member_id=200; ipb_pass_hash=newhash9999"
        ).joinToString("; ")
        val session = Session.fromCookies(merged)
        assertEquals("200", session.member)
        assertEquals("newhash9999", session.hash)
    }

    @Test
    fun failoverAbortsImmediatelyOnQuotaAndMissingOriginalErrors() {
        assertTrue(shouldAbortFailover(ReaderFailure("图片配额已用完，请等待恢复。")))
        assertTrue(shouldAbortFailover(ReaderFailure("站点没有提供可用的原图链接。可在设置更改图片质量。")))
        assertFalse(shouldAbortFailover(ReaderFailure("连接超时，请重试或检查代理。")))
    }

    @Test
    fun preferredWorkSelectionPrefersActiveAndNewestFinishedRuns() {
        val oldFailedThenNewSucceeded = listOf(
            WorkCandidate(WorkInfo.State.FAILED, 1_000L),
            WorkCandidate(WorkInfo.State.SUCCEEDED, 2_000L)
        )
        assertEquals(1, selectPreferredWorkIndex(oldFailedThenNewSucceeded))

        val oldSucceededThenNewFailed = listOf(
            WorkCandidate(WorkInfo.State.SUCCEEDED, 1_000L),
            WorkCandidate(WorkInfo.State.FAILED, 2_000L)
        )
        assertEquals(1, selectPreferredWorkIndex(oldSucceededThenNewFailed))

        val failedAndRunning = listOf(
            WorkCandidate(WorkInfo.State.FAILED, 3_000L),
            WorkCandidate(WorkInfo.State.RUNNING, 2_000L),
            WorkCandidate(WorkInfo.State.ENQUEUED, 2_500L)
        )
        assertEquals(1, selectPreferredWorkIndex(failedAndRunning))
    }

    @Test
    fun preloadedStoreMergeDoesNotResurrectRemovedOrClearedItems() {
        val g1 = Gallery("https://e-hentai.org/g/1001/0123456789/", "G1", pages = 10)
        val g2 = Gallery("https://e-hentai.org/g/1002/0123456789/", "G2", pages = 20)
        val g3 = Gallery("https://e-hentai.org/g/1003/0123456789/", "G3", pages = 30)

        val diskLib = mapOf(
            g1.key to Entry(g1, page = 5, timestamp = 100L, favorite = false),
            g2.key to Entry(g2, page = 7, timestamp = 200L, favorite = true),
            g3.key to Entry(g3, page = 3, timestamp = 300L, favorite = false)
        )
        val mergedLib = mergePreloadedLibrary(
            loaded = diskLib,
            inMemory = emptyMap(),
            removedKeys = setOf(g3.key),
            historyCleared = true
        )
        assertEquals(setOf(g2.key), mergedLib.keys)
        assertEquals(0, mergedLib[g2.key]?.page)
        assertTrue(mergedLib[g2.key]?.favorite == true)

        val diskDl = mapOf(
            g1.key to DownloadRecord(g1, PictureQuality.Standard),
            g2.key to DownloadRecord(g2, PictureQuality.Standard)
        )
        val mergedDl = mergePreloadedDownloads(
            loaded = diskDl,
            inMemory = emptyMap(),
            removedKeys = setOf(g1.key)
        )
        assertEquals(setOf(g2.key), mergedDl.keys)
    }
}
