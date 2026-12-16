package org.ehviewer.mobile

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okio.Buffer
import org.json.JSONObject
import org.junit.Assert.*
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.net.SocketTimeoutException

class PageResourcesTest {
    private val base = "https://e-hentai.org/g/7/123456789a/".toHttpUrl()

    @Test fun previewDensityChangeRefreshesMissingGroupOnce() = runBlocking {
        val calls = mutableListOf<Pair<Int, Boolean>>()
        val links = pageLinks(7) { group, fresh ->
            calls.add(group to fresh)
            val size = if (group == 0 && !fresh) 2 else 4
            (1..size).associate { n ->
                val page = group * size + n
                page to Preview(page, base.resolve("/s/key/7-$page")!!)
            }
        }
        assertEquals(listOf(0 to false, 3 to false, 0 to true, 1 to true), calls)
        assertEquals("/s/key/7-7", links.current.encodedPath)
        assertEquals("/s/key/7-6", links.previous?.encodedPath)
    }

    @Test fun previewIndexRejectsForeignPagesAndStopsOnPersistentMiss() {
        val rows = HtmlParser.previewIndex(base, """<div id=gdt>
            <a href="/s/a/7-1"></a><a href="/s/b/8-2"></a>
            <a href="https://exhentai.org/s/x/7-3"></a></div>""")
        assertEquals(setOf(1), rows.keys)
        var calls = 0
        assertThrows(ReaderFailure::class.java) { runBlocking { pageLinks(2) { _, _ -> calls++; rows } } }
        assertEquals(4, calls)
    }

    @Test fun metadataPreservesLocalTagsAndRejectsUnrelatedTokensAndHosts() {
        val one = Gallery(base.toString(), "local", tagKeys = listOf("language:english"), rating = "4.5")
        val data = JSONObject("""{"gmetadata":[{"gid":7,"token":"123456789a","filecount":"32",
            "tags":["language:japanese"],"rating":"3.0","thumb":"https://ehgt.org/a.jpg"}]}""")
        val filled = mergeMetadata(base, listOf(one), data).getValue(one.url)
        assertEquals(one.copy(pages = 32, language = "english", cover = "https://ehgt.org/a.jpg"), filled)
        assertFalse(filled.needsMetadata())
        assertTrue(mergeMetadata(base, listOf(one.copy(url = one.url.replace("89a","89b"))), data).isEmpty())
        assertTrue(mergeMetadata("https://exhentai.org/".toHttpUrl(), listOf(one), data).isEmpty())
        val row = data.getJSONArray("gmetadata").getJSONObject(0)
        row.put("thumb", "https://127.0.0.1/secret")
        assertEquals("", mergeMetadata(base, listOf(one), data).getValue(one.url).cover)
    }

    @Test fun optionalPreferencesNeverBlockGuestOrRepeatOnTimeout() = runBlocking {
        var now = 0L
        var calls = 0
        val resolver = ProfileResolver { now }
        val session = Session("7", "fixture")
        assertEquals(Session(), resolver.resolve(Session(), { session }) { error("guest") })
        val requests = List(6) {
            async {
                resolver.resolve(session, { session }) {
                    calls++
                    delay(10)
                    throw SocketTimeoutException()
                }
            }
        }
        assertTrue(requests.awaitAll().all { it == session })
        assertEquals(1, calls)
        now += 61_000L
        assertEquals("sample", resolver.resolve(session, { session }) { "sample" }.accessKey)
        assertEquals("sample", resolver.resolve(session, { session }) { error("cached") }.accessKey)
        val other = Session("8", "other")
        assertEquals(other, resolver.resolve(other, { other }) { null })
    }

    @Test fun preferencesRespectRateLimitsAndAccountChanges() {
        val resolver = ProfileResolver { 0L }
        val session = Session("7", "fixture")
        assertThrows(ReaderFailure::class.java) {
            runBlocking { resolver.resolve(session, { session }) { throw ReaderFailure("请求过于频繁") } }
        }
        runBlocking {
            resolver.resolve(session, { Session() }) { "old" }
            assertEquals("new", resolver.resolve(session, { session }) { "new" }.accessKey)
        }
    }

    @Test fun apiAndReferrerAreSiteBound() {
        assertEquals("api.e-hentai.org", siteApi(base).host)
        assertEquals("s.exhentai.org", siteApi("https://exhentai.org/".toHttpUrl()).host)
        assertThrows(ReaderFailure::class.java) { siteApi("https://example.com/".toHttpUrl()) }
        assertNull(sameSiteReferer(base, "https://exhentai.org/".toHttpUrl()))
        assertEquals(base, sameSiteReferer(base, base.resolve("?q=private#x")))
    }

    @Test fun loginAndChallengeDoNotTriggerImageRetries() {
        val builder = Response.Builder().request(Request.Builder().url(base).build())
            .protocol(Protocol.HTTP_2).message("test")
        val redirect = builder.code(302).header("Location", "/bounce_login.php").build()
        val challenge = builder.code(403).header("cf-mitigated","challenge").build()
        for (reply in listOf(redirect, challenge)) {
            val failure = assertThrows(ReaderFailure::class.java) { checkSiteResponse(reply) }
            assertTrue(shouldAbortFailover(failure))
            assertFalse(isRetryableDownloadError(failure))
        }
    }

    @Test fun verifiesHashAndLengthWhileStreaming() {
        val hash = "a9993e364706816aba3e25717850c26c9cd0d89d"
        assertEquals(hash, imageDigest("https://a.hath.network/h/$hash-3-foo".toHttpUrl()))
        assertNull(imageDigest("https://a.hath.network.example/h/$hash-3-foo".toHttpUrl()))
        fun copy(text: String, expected: Long) = ByteArrayOutputStream().also {
            copyVerifiedImage(Buffer().writeUtf8(text), it, hash, expected, false)
        }
        assertEquals("abc", copy("abc", 3).toString("UTF-8"))
        assertThrows(ReaderFailure::class.java) { copy("abd", 3) }
        assertThrows(ReaderFailure::class.java) { copy("abc", 4) }
        assertThrows(ReaderFailure::class.java) { copy("", -1) }
    }

    @Test fun onlySlowStreamsWithAlternatesSwitch() {
        fun copy(canSwitch: Boolean): Int {
            var clock = 0L
            val out = ByteArrayOutputStream()
            copyVerifiedImage(Buffer().write(ByteArray(100000)), out, null, 100000, canSwitch) {
                clock += 6_000_000_000L
                clock
            }
            return out.size()
        }
        assertEquals(100000, copy(false))
        assertThrows(SocketTimeoutException::class.java) { copy(true) }
    }
}
