package org.ehviewer.mobile

import android.os.SystemClock
import kotlinx.coroutines.suspendCancellableCoroutine
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.Cookie
import okhttp3.Dispatcher
import okhttp3.Dns
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import org.json.JSONObject
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.net.UnknownHostException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

private const val browserAgent = "Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/131.0 Mobile Safari/537.36"

internal fun thumbnailOrigin(url: HttpUrl): String? = when {
    url.scheme != "https" -> null
    url.host == "s.exhentai.org" -> "https://exhentai.org/"
    url.host == "ehgt.org" || url.host.endsWith(".ehgt.org") -> "https://e-hentai.org/"
    else -> null
}

class Network(private val preferences: PreferencesStore, private val sessions: SessionStore) {
    private val dnsCache = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()
    private val pool = ConnectionPool(28, 5, TimeUnit.MINUTES)
    private val core = OkHttpClient.Builder()
        .connectionPool(pool)
        .dispatcher(Dispatcher().apply { maxRequests = 64; maxRequestsPerHost = 16 })
        .followRedirects(false).followSslRedirects(false)
        .dns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                val now = SystemClock.elapsedRealtime()
                val hit = dnsCache[hostname]
                if (hit != null && hit.first > now) return hit.second
                val resolved = Dns.SYSTEM.lookup(hostname).filter(::isPublicAddress)
                    .ifEmpty { throw UnknownHostException(hostname) }
                dnsCache[hostname] = (now + 300_000L) to resolved
                return resolved
            }
        })
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()
    @Volatile private var configured: Pair<String, OkHttpClient> = "" to core

    fun prewarm(site: Site) {
        val active = client()
        covers()
        if (preferences.state.value.proxy.isNotBlank()) return
        val hosts = listOf(site.host, if (site == Site.Private) "s.exhentai.org" else "ehgt.org")
        hosts.forEach { host -> runCatching { active.dns.lookup(host) } }
    }

    @Synchronized
    fun client(): OkHttpClient {
        val input = preferences.state.value.proxy
        if (configured.first == input) return configured.second
        dnsCache.clear()
        configured = input to (proxy(input)?.let { core.newBuilder().proxy(it).dns(Dns.SYSTEM).build() } ?: core)
        return configured.second
    }

    private val coverDispatcher = Dispatcher().apply { maxRequests = 32; maxRequestsPerHost = 12 }
    @Volatile private var coverClient: Pair<OkHttpClient, OkHttpClient>? = null

    @Synchronized
    fun covers(): OkHttpClient {
        val reader = client()
        val current = coverClient
        if (current?.first === reader) return current.second
        val covers = reader.newBuilder().dispatcher(coverDispatcher).followRedirects(true)
            .addNetworkInterceptor { chain ->
                val original = chain.request()
                val request = original.newBuilder().removeHeader("Referer").header("User-Agent", browserAgent)
                thumbnailOrigin(original.url)?.let { origin ->
                    request.header("Referer", origin)
                    if (original.url.host == "s.exhentai.org") {
                        sessions.value.header(origin.toHttpUrl())?.let { request.header("Cookie", it) }
                    }
                }
                chain.proceed(request.build())
            }.build()
        coverClient = reader to covers
        return covers
    }

    suspend fun html(url: HttpUrl, form: FormBody? = null, session: Session = sessions.value): String =
        response(url, session, form, allowImages = false) { it.body?.string().orEmpty() }

    suspend fun showPage(pageUrl: HttpUrl, gallery: Gallery, number: Int, key: String, session: Session): ImagePage {
        val endpoint = if (pageUrl.host == Site.Private.host) {
            "https://exhentai.org/api.php".toHttpUrl()
        } else "https://api.e-hentai.org/api.php".toHttpUrl()
        val imageKey = pageUrl.pathSegments.getOrNull(1) ?: throw ReaderFailure("页图链接无效。")
        val data = JSONObject().put("method", "showpage").put("gid", gallery.id.toLong())
            .put("page", number).put("imgkey", imageKey).put("showkey", key)
        val payload = data.toString().toRequestBody("application/json".toMediaType())
        return response(endpoint, session, payload, allowImages = false, pageApiReferer = pageUrl,
            callTimeoutMs = 5000) { reply ->
            HtmlParser.showPage(pageUrl, JSONObject(reply.body?.string().orEmpty()))
        }
    }

    suspend fun refreshPass(session: Session = sessions.value): Session {
        if (!session.connected) throw ReaderFailure("请先登录或导入 Cookie。")
        val url = "https://exhentai.org/".toHttpUrl()
        return response(url, session.copy(pass = ""), allowImages = false) { answer ->
            val pass = Cookie.parseAll(answer.request.url, answer.headers).firstOrNull { it.name == "igneous" }?.value
                ?: throw ReaderFailure("站点未签发里站通行证。请检查网络和账号权限。")
            if (pass.equals("mystery", true) || pass.equals("expired", true) || pass.isBlank()) {
                throw ReaderFailure("站点暂未授权里站访问。")
            }
            Session.fromCookies("ipb_member_id=${session.member}; ipb_pass_hash=${session.hash}; igneous=$pass; sk=${session.accessKey}")
        }
    }

    suspend fun probe(site: Site, session: Session) {
        val url = CatalogRequest(site, Channel.Cloud).url()
        val source = html(url, session = session)
        HtmlParser.catalog(url, source)
    }

    suspend fun <T> response(
        start: HttpUrl,
        session: Session = sessions.value,
        form: RequestBody? = null,
        allowImages: Boolean = true,
        pageApiReferer: HttpUrl? = null,
        connectTimeoutMs: Long = 0,
        readTimeoutMs: Long = 0,
        callTimeoutMs: Long = 0,
        consume: (Response) -> T
    ): T {
        var url = start
        var post = form
        val baseClient = client()
        val effectiveClient = if (connectTimeoutMs > 0 || readTimeoutMs > 0) {
            baseClient.newBuilder().apply {
                if (connectTimeoutMs > 0) connectTimeout(connectTimeoutMs, TimeUnit.MILLISECONDS)
                if (readTimeoutMs > 0) readTimeout(readTimeoutMs, TimeUnit.MILLISECONDS)
            }.build()
        } else baseClient
        repeat(6) {
            val apiRequest = pageApiReferer != null && url == start && url.encodedPath == "/api.php" && post != null
            if (!apiRequest && !url.isSite() && (!allowImages || !isMediaUrl(url))) throw ReaderFailure("站点返回了无法使用的链接。")
            val request = Request.Builder().url(url)
                .header("User-Agent", browserAgent)
                .apply {
                    thumbnailOrigin(url)?.let { header("Referer", it) }
                    val referer = pageApiReferer?.takeIf { apiRequest }
                    session.header(referer ?: url)?.let { header("Cookie", it) }
                    if (referer != null) {
                        header("Origin", "https://${referer.host}")
                        header("Referer", referer.toString())
                    }
                    if (post != null && url.host == start.host) post(requireNotNull(post))
                }.build()
            val call = effectiveClient.newCall(request)
            if (callTimeoutMs > 0) call.timeout().timeout(callTimeoutMs, TimeUnit.MILLISECONDS)
            val outcome = call.consume { reply ->
                if (reply.isRedirect) {
                    if (apiRequest) throw ReaderFailure("站点暂时无法按页加载。")
                    val location = reply.header("Location")?.let(reply.request.url::resolve)
                        ?: throw ReaderFailure("站点返回了无效的重定向。")
                    Navigation<T>(redirect = location)
                } else {
                    if (!reply.isSuccessful) throw ReaderFailure(when (reply.code) {
                        401, 403 -> "站点拒绝访问。请检查会话和网络。"
                        404 -> "站点找不到此内容。"
                        429 -> "请求过于频繁，请稍后重试。"
                        509 -> "图片配额已用完，请等待恢复。"
                        else -> "站点返回 HTTP ${reply.code}。"
                    })
                    Navigation(value = consume(reply))
                }
            }
            if (outcome.redirect == null) return requireNotNull(outcome.value)
            url = outcome.redirect
            post = null
        }
        throw ReaderFailure("站点重定向次数过多。")
    }

    private data class Navigation<T>(val value: T? = null, val redirect: HttpUrl? = null)

    companion object {
        fun isMediaUrl(url: HttpUrl): Boolean = HtmlParser.safeImage(url, url.toString()) != null

        fun proxy(raw: String): Proxy? {
            if (raw.isBlank()) return null
            val uri = runCatching { URI(raw) }.getOrNull()
            if (uri?.host == null || uri.port !in 1..65535 || uri.userInfo != null ||
                uri.path.orEmpty().isNotBlank() || uri.query != null || uri.fragment != null
            ) throw ReaderFailure("代理格式为 http://主机:端口 或 socks5://主机:端口。")
            val type = when (uri.scheme) {
                "http" -> Proxy.Type.HTTP
                "socks5" -> Proxy.Type.SOCKS
                else -> throw ReaderFailure("代理协议仅支持 HTTP 和 SOCKS5。")
            }
            return Proxy(type, InetSocketAddress.createUnresolved(uri.host, uri.port))
        }
    }
}

private suspend fun <T> Call.consume(transform: (Response) -> T): T =
    suspendCancellableCoroutine { target ->
        target.invokeOnCancellation { cancel() }
        enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) {
                if (!target.isActive) return
                val reason = when (e) {
                    is UnknownHostException -> "无法解析站点，请检查网络或代理。"
                    is java.net.SocketTimeoutException -> "连接超时，请重试或检查代理。"
                    else -> "网络请求失败，请检查连接和代理。"
                }
                target.resumeWithException(ReaderFailure(reason))
            }
            override fun onResponse(call: Call, response: Response) {
                response.use {
                    if (!target.isActive) return
                    val result = runCatching { transform(it) }
                    target.resumeWith(result)
                }
            }
        })
    }

fun favoriteEndpoint(gallery: Gallery): HttpUrl =
    requireNotNull(gallery.url.toHttpUrlOrNull()).let { url ->
        url.newBuilder().encodedPath("/gallerypopups.php").query(null)
            .addQueryParameter("gid", gallery.id).addQueryParameter("t", url.pathSegments[2])
            .addQueryParameter("act", "addfav").build()
    }
