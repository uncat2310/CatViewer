package org.ehviewer.mobile

import java.net.Proxy
import java.net.SocketTimeoutException
import java.io.IOException
import okhttp3.FormBody
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.*
import org.junit.Test

class SiteTransportTest {
    private val page = Request.Builder().url("https://e-hentai.org/").tag(ReadKind::class.java, ReadKind.SITE).build()
    private val image = page.newBuilder().url("https://ehgt.org/cover.jpg").tag(ReadKind::class.java, ReadKind.COVER).build()

    private fun answer(request: Request, status: Int = 200, value: String = "native") =
        Response.Builder().request(request).protocol(Protocol.HTTP_2).code(status)
            .message("fixture").body(value.toResponseBody()).build()

    private class TransportFixture(val engine: SiteEngine) {
        var time = 0L
        var manual = false
        var proxy = false
        var fallback = 0
        val transport = SiteTransport(lazy { engine }, { manual }, { proxy }, { it }) { time }
        val client = OkHttpClient.Builder().addInterceptor(transport).addInterceptor {
            fallback++
            Response.Builder().request(it.request()).protocol(Protocol.HTTP_1_1).code(200)
                .message("fixture").body("fallback".toResponseBody()).build()
        }.build()
        fun load(request: Request) = client.newCall(request).execute().use { it.body.string() }
    }

    @Test fun compatibleDevicesAndBrowserIdentity() {
        assertTrue(supportsSystemEngine(7, "123456"))
        assertFalse(supportsSystemEngine(6, "123456"))
        assertFalse(supportsSystemEngine(10, "V816.1"))
        assertFalse(supportsSystemEngine(15, "OS2.0.1"))
        assertTrue(chromeAgent("141.1.1").contains("Chrome/141.0.0.0"))
        assertFalse(chromeAgent("13\r\nBad: test").contains("Bad"))
    }

    @Test fun switchesOnceThenRecoversOnNewNetworkOrCooldown() {
        var attempts = 0
        val f = TransportFixture { request, _ ->
            attempts++
            if (attempts < 3) throw SocketTimeoutException()
            answer(request)
        }
        val trace = SiteTrace()
        val first = page.newBuilder().tag(SiteTrace::class.java, trace).build()
        assertEquals("fallback", f.load(first))
        assertTrue(trace.switchedEngine)
        assertEquals("fallback", f.load(page))
        assertEquals(1, attempts)
        f.transport.reset()
        assertEquals("fallback", f.load(page))
        f.time = 60_000L
        assertEquals("native", f.load(page))
        assertEquals(3, attempts)
        assertEquals(3, f.fallback)
    }

    @Test fun mediaAndPagesHaveSeparateCooldowns() {
        val f = TransportFixture { request, _ ->
            if (request.url == image.url) throw SocketTimeoutException()
            answer(request)
        }
        assertEquals("fallback", f.load(image))
        assertEquals("native", f.load(page))
        assertEquals(1, f.fallback)
    }

    @Test fun proxyAndInvalidatedRouteNeverFallThroughToNative() {
        val f = TransportFixture { _, _ -> throw AssertionError("unexpected native connection") }
        f.proxy = true
        assertEquals("fallback", f.load(page))
        f.proxy = false
        f.manual = true
        assertThrows(IOException::class.java) { f.load(page) }
        assertEquals(1, f.fallback)
        assertFalse(canUseSystemEngine(page, Proxy.NO_PROXY, false))
    }

    @Test fun httpErrorsAndRedirectsAreNotReplayed() {
        for (code in listOf(302, 403, 407, 429, 509)) {
            val f = TransportFixture { request, _ -> answer(request, code) }
            f.client.newCall(page).execute().use { assertEquals(code, it.code) }
            assertEquals(0, f.fallback)
        }
    }

    @Test fun allowlistedReadsOnly() {
        val form = FormBody.Builder().add("comment", "test").build()
        val post = page.newBuilder().post(form).build()
        assertFalse(canUseSystemEngine(post, null, false))
        val api = post.newBuilder().url("https://api.e-hentai.org/api.php")
            .tag(ReadKind::class.java, ReadKind.SITE_API).build()
        assertFalse(canUseSystemEngine(api, null, false))
        val json = api.newBuilder().post("{}".toRequestBody("application/json".toMediaType())).build()
        assertTrue(canUseSystemEngine(json, null, false))
        val privateApi = json.newBuilder().url("https://s.exhentai.org/api.php").build()
        assertTrue(canUseSystemEngine(privateApi, null, false))
        assertFalse(canUseSystemEngine(privateApi, null, true))
        assertFalse(canUseSystemEngine(json.newBuilder().url("https://example.com/api.php").build(), null, false))
        assertTrue(canUseSystemEngine(image, null, false))
        assertFalse(canUseSystemEngine(image.newBuilder().url("https://ehgt.org.invalid/a").build(), null, false))
        assertFalse(canUseSystemEngine(page.newBuilder().url("https://github.com/").build(), null, false))
        assertFalse(canUseSystemEngine(page.newBuilder().tag(ReadKind::class.java, null).build(), null, false))
    }
}
