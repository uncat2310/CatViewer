package org.ehviewer.mobile

import java.io.IOException
import java.net.ConnectException
import java.net.InetAddress
import java.net.Proxy
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import javax.net.ssl.SSLHandshakeException
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.FormBody
import okhttp3.OkHttpClient
import okhttp3.Request
import org.junit.Assert.*
import org.junit.Test

class NetworkRecoveryTest {
    private val request = Request.Builder().url("https://e-hentai.org/").build()

    @Test fun temporaryFailureRecoversOnce() = runBlocking {
        for (failure in listOf(UnknownHostException(), ConnectException(), SocketTimeoutException())) {
            val attempts = mutableListOf<Boolean>()
            val result = recoverRead(request, true) { retry ->
                attempts += retry
                if (!retry) throw failure
                "ok"
            }
            assertEquals("ok", result)
            assertEquals(listOf(false, true), attempts)
        }
    }

    @Test fun persistentFailureHasBoundedAttempts() = runBlocking {
        var attempts = 0
        val error = runCatching { recoverRead<Unit>(request, true) { attempts++; throw ConnectException() } }
        assertTrue(error.exceptionOrNull() is ConnectException)
        assertEquals(2, attempts)
    }

    @Test fun neverReplayFormsRedirectedWritesOrRejectedRequests() = runBlocking {
        suspend fun once(req: Request, allowed: Boolean, cause: IOException) {
            var attempts = 0
            val result = runCatching { recoverRead<Unit>(req, allowed) { attempts++; throw cause } }
            assertSame(cause, result.exceptionOrNull())
            assertEquals(1, attempts)
        }
        once(request.newBuilder().post(FormBody.Builder().add("test", "1").build()).build(), true, SocketTimeoutException())
        once(request, false, ConnectException())
        once(request.newBuilder().url("https://example.com/").build(), true, UnknownHostException())
        once(request, true, ReaderFailure("HTTP 429"))
        once(request, true, SSLHandshakeException("test"))
    }

    @Test fun cancellationStopsRetry() = runBlocking {
        val first = CompletableDeferred<Unit>()
        var calls = 0
        val job = launch {
            recoverRead<Unit>(request, true) { calls++; first.complete(Unit); throw ConnectException() }
        }
        first.await()
        job.cancelAndJoin()
        assertEquals(1, calls)
    }

    @Test fun recoveryKeepsExplicitProxyDnsAndTls() {
        for (address in listOf("http://127.0.0.1:8080", "socks5://127.0.0.1:1080")) {
            val base = OkHttpClient.Builder().proxy(Network.proxy(address)).build()
            val next = recoveryClient(base)
            assertSame(base.proxy, next.proxy)
            assertNotEquals(Proxy.NO_PROXY, next.proxy)
            assertSame(base.dns, next.dns)
            assertSame(base.hostnameVerifier, next.hostnameVerifier)
            assertEquals(listOf(okhttp3.Protocol.HTTP_1_1), next.protocols)
            assertNotSame(base.connectionPool, next.connectionPool)
            assertEquals(12000, next.callTimeoutMillis)
        }
    }

    @Test fun prioritizeAnotherAddressAndIdentifyFailureStage() {
        val v4 = InetAddress.getByName("192.0.2.1")
        val v6 = InetAddress.getByName("2001:db8::1")
        val next = InetAddress.getByName("192.0.2.2")
        assertEquals(listOf(next, v6, v4), retryOrder(listOf(v4, v6, next), v4))
        assertEquals(listOf(v4, v6), retryOrder(listOf(v6, v4), v6))
        assertEquals(listOf(v6), retryOrder(listOf(v6), v6))
        for (phase in SiteTrace.Phase.entries) {
            val error = networkFailure(SocketTimeoutException("sensitive"), false, phase)
            assertFalse(error.message!!.contains("sensitive"))
            assertTrue(error.message!!.contains("超时"))
        }
    }

    @Test fun filteredAnswersAndErrors() {
        val bad = listOf("127.0.0.1", "192.168.1.1", "::1", "fd00::1").map { InetAddress.getByName(it) }
        val good = InetAddress.getByName("192.0.2.1")
        assertEquals(listOf(good), publicAnswers("example.org", bad + good + good))
        assertThrows(UnknownHostException::class.java) { publicAnswers("example.org", bad) }
        assertTrue(networkFailure(UnknownHostException(), false).message!!.contains("DNS"))
        assertTrue(networkFailure(ConnectException(), true).message!!.contains("代理"))
        assertTrue(networkFailure(SocketTimeoutException(), false).message!!.contains("超时"))
    }
}
