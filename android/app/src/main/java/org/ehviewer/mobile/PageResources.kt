package org.ehviewer.mobile

import okhttp3.HttpUrl
import okio.BufferedSource
import okio.HashingSource
import okio.buffer
import java.io.OutputStream
import java.net.SocketTimeoutException
import java.util.concurrent.TimeUnit

internal data class PageLinks(val current: HttpUrl, val previous: HttpUrl?)

// A change in the site's preview density invalidates the previous group calculation.
// Only refresh when a lookup misses. Never fetch an extra group just to build a Referer.
internal suspend fun pageLinks(
    number: Int,
    load: suspend (group: Int, fresh: Boolean) -> Map<Int, Preview>
): PageLinks {
    if (number < 1) throw ReaderFailure("页码无效。")
    for (fresh in listOf(false, true)) {
        val first = load(0, fresh)
        val size = first.keys.maxOrNull()?.takeIf { it > 0 } ?: continue
        val group = (number - 1) / size
        val rows = if (group == 0) first else load(group, fresh)
        val page = rows[number] ?: continue
        return PageLinks(page.url, (rows[number - 1] ?: first[number - 1])?.url)
    }
    throw ReaderFailure("找不到第 $number 页，请刷新画廊详情。")
}

internal fun sameSiteReferer(target: HttpUrl, candidate: HttpUrl?): HttpUrl? =
    candidate?.takeIf { target.isSite() && it.isSite() && it.host == target.host }
        ?.newBuilder()?.query(null)?.fragment(null)?.build()

// H@H embeds the content SHA-1 in /h/<hash>-... . This is a file integrity check only.
private val contentHash = Regex("^/h/([a-fA-F0-9]{40})(?=[-/.]|$)")

internal fun imageDigest(url: HttpUrl): String? {
    if (!url.isHttps || !url.host.endsWith(".hath.network")) return null
    return contentHash.find(url.encodedPath)?.groupValues?.get(1)?.lowercase()
}

internal fun copyVerifiedImage(
    source: BufferedSource,
    output: OutputStream,
    hash: String?,
    expectedBytes: Long,
    canSwitch: Boolean,
    clock: () -> Long = System::nanoTime
) {
    val hashing = hash?.let { HashingSource.sha1(source) }
    val input = hashing?.buffer() ?: source
    val buffer = ByteArray(32 * 1024)
    var total = 0L
    var windowStart = clock()
    var baseline = 0L
    var slow = 0
    while (true) {
        val count = input.read(buffer)
        if (count == -1) break
        output.write(buffer, 0, count)
        total += count
        // Keep slow but progressing connections when there's no replacement host.
        if (!canSwitch || total == expectedBytes) continue
        val now = clock()
        val elapsed = TimeUnit.NANOSECONDS.toMillis(now - windowStart)
        if (elapsed < 3_000) continue
        slow = if ((total - baseline) * 1000 < elapsed * 8_192L) slow + 1 else 0
        if (slow >= 2) throw SocketTimeoutException("Image transfer stalled")
        baseline = total
        windowStart = now
    }
    if (total == 0L || (expectedBytes >= 0 && total != expectedBytes) ||
        (hashing != null && hashing.hash.hex() != hash)
    ) throw ReaderFailure("图片数据不完整，请重试。")
}
