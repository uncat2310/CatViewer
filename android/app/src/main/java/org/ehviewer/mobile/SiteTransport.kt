package org.ehviewer.mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.http.HttpEngine
import android.net.http.HttpException
import android.net.http.NetworkException
import android.net.http.UploadDataProvider
import android.net.http.UploadDataSink
import android.net.http.UrlRequest
import android.net.http.UrlResponseInfo
import android.os.Build
import android.os.SystemClock
import android.os.ext.SdkExtensions
import androidx.annotation.RequiresExtension
import okhttp3.Headers
import okhttp3.Interceptor
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.asResponseBody
import okio.Buffer
import okio.Source
import okio.Timeout
import okio.buffer
import java.io.IOException
import java.io.InterruptedIOException
import java.net.Proxy
import java.net.ProxySelector
import java.net.SocketException
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.nio.ByteBuffer
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong

internal enum class ReadKind { SITE, SITE_API, COVER, IMAGE }

internal fun supportsSystemEngine(extension: Int, build: String): Boolean =
    extension >= 7 && build.substringBefore('.') !in setOf("V816", "OS2")

// Only our read-only showpage request can have a body. Never send arbitrary URLs to another engine.
internal fun canUseSystemEngine(request: Request, proxy: Proxy?, systemProxy: Boolean): Boolean {
    if (proxy != null || systemProxy) return false
    val url = request.url
    return when (request.tag(ReadKind::class.java)) {
        ReadKind.SITE -> request.method == "GET" && url.isSite()
        ReadKind.SITE_API -> request.method == "POST" && request.body?.contentType()?.subtype == "json" &&
            url.toString() in setOf("https://api.e-hentai.org/api.php", "https://s.exhentai.org/api.php")
        ReadKind.COVER, ReadKind.IMAGE -> request.method == "GET" && url.isHttps &&
            url.username.isEmpty() && url.password.isEmpty() &&
            (url.isSite() || thumbnailOrigin(url) != null || url.host.endsWith(".hath.network"))
        null -> false
    }
}

internal fun interface SiteEngine {
    fun load(request: Request, cancelled: () -> Boolean): Response
}

// A failing UDP route shouldn't delay every page. A network change resets this immediately.
internal class EngineHealth(private val clock: () -> Long = SystemClock::elapsedRealtime) {
    private val retryAt = AtomicLong()
    fun ready() = clock() >= retryAt.get()
    fun failed() = retryAt.set(clock() + 60_000L)
    fun reset() = retryAt.set(0L)
}

private fun platformEngine(context: Context): Lazy<SiteEngine?> = lazy {
    try {
        if (Build.VERSION.SDK_INT >= 31 &&
            SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S) >= 7 &&
            supportsSystemEngine(SdkExtensions.getExtensionVersion(Build.VERSION_CODES.S), Build.VERSION.INCREMENTAL)
        ) AndroidSiteEngine(context) else null
    } catch (_: LinkageError) {
        null
    } catch (_: RuntimeException) {
        null
    }
}

internal class SiteTransport(
    private val engine: Lazy<SiteEngine?>,
    private val configuredProxy: () -> Boolean,
    val hasSystemProxy: (Request) -> Boolean,
    private val coverHeaders: (Request) -> Request,
    clock: () -> Long = SystemClock::elapsedRealtime
) : Interceptor {
    constructor(context: Context, configuredProxy: () -> Boolean, coverHeaders: (Request) -> Request) : this(
        platformEngine(context), configuredProxy, { request ->
            kotlin.runCatching {
                context.getSystemService(ConnectivityManager::class.java)?.defaultProxy != null ||
                    ProxySelector.getDefault()?.select(request.url.toUri())?.any { it.type() != Proxy.Type.DIRECT } == true
            }.getOrDefault(true)
        }, coverHeaders
    )
    private val pages = EngineHealth(clock)
    private val media = EngineHealth(clock)

    fun reset() {
        pages.reset()
        media.reset()
    }

    // Runs on OkHttp's dispatcher. Explicit proxy clients remove this interceptor entirely.
    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        val kind = request.tag(ReadKind::class.java) ?: return chain.proceed(request)
        val health = if (kind == ReadKind.COVER || kind == ReadKind.IMAGE) media else pages
        if (configuredProxy()) throw IOException("Route changed")
        if (!health.ready() || !canUseSystemEngine(request, null, hasSystemProxy(request))) {
            return chain.proceed(request)
        }
        val system = engine.value ?: return chain.proceed(request)
        val routed = if (kind == ReadKind.COVER) coverHeaders(request) else request
        val response = load(system, routed, health, chain.call()::isCanceled)
        if (response != null && !(response.isRedirect && kind == ReadKind.COVER)) return response
        // Let OkHttp's normal cover redirect handler rebuild headers for each hop.
        response?.close()
        if (chain.call().isCanceled() || configuredProxy()) throw IOException("Route changed")
        request.tag(SiteTrace::class.java)?.switchedEngine = true
        return chain.proceed(request)
    }

    private fun load(system: SiteEngine, request: Request, health: EngineHealth, cancelled: () -> Boolean): Response? {
        return try {
            system.load(request, cancelled)
        } catch (error: IOException) {
            if (cancelled()) throw error
            health.failed()
            null
        } catch (_: RuntimeException) {
            health.failed()
            null
        } catch (_: LinkageError) {
            health.failed()
            null
        }
    }
}

@RequiresExtension(extension = Build.VERSION_CODES.S, version = 7)
private class AndroidSiteEngine(context: Context) : SiteEngine {
    private val executor = Executors.newSingleThreadExecutor()
    private val engine = HttpEngine.Builder(context.applicationContext)
        .apply {
            val hints = context.cacheDir.resolve("http_hints")
            if (hints.isDirectory || hints.mkdirs()) {
                setStoragePath(hints.absolutePath)
                setEnableHttpCache(HttpEngine.Builder.HTTP_CACHE_DISK_NO_HTTP, 4096L)
            }
        }
        .setEnableBrotli(true)
        .setEnableHttp2(true)
        .setEnableQuic(true)
        .apply { Site.entries.forEach { addQuicHint(it.host, 443, 443) } }
        .build()

    override fun load(request: Request, cancelled: () -> Boolean): Response {
        val stream = EngineStream(cancelled)
        val builder = engine.newUrlRequestBuilder(request.url.toString(), executor, stream)
            .setCacheDisabled(true).setHttpMethod(request.method)
        for ((name, value) in request.headers) {
            if (name.equals("Accept-Encoding", true) || name.equals("Host", true) || name.equals("Content-Length", true)) continue
            builder.addHeader(name, value)
        }
        request.body?.let { body ->
            val payload = Buffer().also { body.writeTo(it) }.readByteArray()
            builder.addHeader("Content-Type", "application/json")
            builder.setUploadDataProvider(PagePayload(payload), executor)
        }
        return stream.start(builder.build(), request)
    }

    private class PagePayload(data: ByteArray) : UploadDataProvider() {
        private val source = ByteBuffer.wrap(data)
        override fun getLength() = source.capacity().toLong()
        override fun read(sink: UploadDataSink, buffer: ByteBuffer) {
            val n = minOf(buffer.remaining(), source.remaining())
            buffer.put(source.array(), source.position(), n)
            source.position(source.position() + n)
            sink.onReadSucceeded(false)
        }
        override fun rewind(sink: UploadDataSink) {
            source.rewind()
            sink.onRewindSucceeded()
        }
    }
}

// Pull exactly one buffer at a time. Large images still stream to the existing file/cache pipeline.
@RequiresExtension(extension = Build.VERSION_CODES.S, version = 7)
private class EngineStream(private val cancelled: () -> Boolean) : UrlRequest.Callback, Source {
    private val events = LinkedBlockingQueue<Any>()
    private lateinit var call: UrlRequest
    private val chunk by lazy { ByteBuffer.allocateDirect(32 * 1024).apply { limit(0) } }
    private var finished = false
    private var readSeconds = 15
    private val timeout = Timeout().timeout(15, TimeUnit.SECONDS)

    fun start(call: UrlRequest, request: Request): Response {
        this.call = call
        try {
            call.start()
            val kind = request.tag(ReadKind::class.java)
            readSeconds = when (kind) {
                ReadKind.SITE_API -> 4
                ReadKind.IMAGE -> 10
                else -> 15
            }
            val wait = when (kind) {
                ReadKind.SITE_API -> 2
                ReadKind.IMAGE -> 3
                else -> 7
            }
            val info = awaitEvent(wait) as UrlResponseInfo
            val headers = Headers.Builder()
            for ((key, value) in info.headers.asList) {
                if (!key.startsWith(':')) headers.addUnsafeNonAscii(key, value)
            }
            val protocol = when {
                info.negotiatedProtocol.startsWith("h3") -> Protocol.HTTP_3
                info.negotiatedProtocol == "h2" -> Protocol.HTTP_2
                else -> Protocol.HTTP_1_1
            }
            if (BuildConfig.DEBUG) android.util.Log.d("CatViewerNet", "System $kind $protocol ${info.httpStatusCode}")
            return Response.Builder().request(request).protocol(protocol)
                .code(info.httpStatusCode).message(info.httpStatusText)
                .headers(headers.build()).body(buffer().asResponseBody()).build()
        } catch (error: Throwable) {
            close()
            throw error
        }
    }

    private fun awaitEvent(seconds: Int): Any {
        val until = System.nanoTime() + TimeUnit.SECONDS.toNanos(seconds.toLong())
        while (!cancelled()) {
            timeout.throwIfReached()
            val event = try {
                events.poll(150, TimeUnit.MILLISECONDS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                throw InterruptedIOException()
            }
            if (event is IOException) throw event
            if (event != null) return event
            if (System.nanoTime() >= until) throw SocketTimeoutException()
        }
        throw InterruptedIOException("Cancelled")
    }

    override fun read(sink: Buffer, byteCount: Long): Long {
        if (finished) return -1
        if (byteCount == 0L) return 0
        if (!chunk.hasRemaining()) {
            chunk.clear()
            call.read(chunk)
            if (awaitEvent(readSeconds) === Unit) {
                finished = true
                return -1
            }
            chunk.flip()
        }
        val oldLimit = chunk.limit()
        chunk.limit(chunk.position() + minOf(byteCount, chunk.remaining().toLong()).toInt())
        val n = sink.write(chunk)
        chunk.limit(oldLimit)
        return n.toLong()
    }

    override fun timeout() = timeout
    override fun close() {
        if (!finished) call.cancel()
        finished = true
    }

    override fun onRedirectReceived(request: UrlRequest, info: UrlResponseInfo, newLocationUrl: String) {
        // No followRedirect. The caller validates each destination and rebuilds the cookie header.
        events.offer(info)
    }
    override fun onResponseStarted(request: UrlRequest, info: UrlResponseInfo) { events.offer(info) }
    override fun onReadCompleted(request: UrlRequest, info: UrlResponseInfo, byteBuffer: ByteBuffer) { events.offer(byteBuffer) }
    override fun onSucceeded(request: UrlRequest, info: UrlResponseInfo) { events.offer(Unit) }
    override fun onCanceled(request: UrlRequest, info: UrlResponseInfo?) { events.offer(InterruptedIOException("Cancelled")) }
    override fun onFailed(request: UrlRequest, info: UrlResponseInfo?, error: HttpException) {
        val cause = when ((error as? NetworkException)?.errorCode) {
            NetworkException.ERROR_HOSTNAME_NOT_RESOLVED -> UnknownHostException()
            NetworkException.ERROR_TIMED_OUT, NetworkException.ERROR_CONNECTION_TIMED_OUT -> SocketTimeoutException()
            else -> SocketException("System HTTP transport failed")
        }
        events.offer(cause)
    }
}
