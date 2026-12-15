package org.ehviewer.mobile

import android.os.SystemClock
import android.webkit.CookieManager
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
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
private val PRIVATE_ORIGIN_URL = "https://exhentai.org/".toHttpUrl()
private val PUBLIC_API_URL = "https://api.e-hentai.org/api.php".toHttpUrl()
private val PRIVATE_API_URL = "https://exhentai.org/api.php".toHttpUrl()
private val JSON_MEDIA_TYPE = "application/json".toMediaType()

internal fun isPublicAddress(ip: InetAddress): Boolean =
    !ip.isAnyLocalAddress && !ip.isLoopbackAddress && !ip.isSiteLocalAddress &&
        !ip.isLinkLocalAddress && !ip.isMulticastAddress &&
        (ip.address.size != 16 || ip.address[0].toInt() and 0xFE != 0xFC) &&
        (ip.address.size != 4 || (ip.address[0].toInt() and 0xFF) in 1..223)

internal fun isPublicIpLiteral(host: String): Boolean {
    val v4 = host.split('.')
    val numeric4 = v4.size == 4 && v4.all { it.toIntOrNull() in 0..255 }
    val numeric6 = host.contains(':') && host.all { it in "0123456789abcdefABCDEF:." }
    return (numeric4 || numeric6) && runCatching { isPublicAddress(InetAddress.getByName(host)) }.getOrDefault(false)
}

internal fun clearWebCookies(scope: CoroutineScope) {
    CookieManager.getInstance().removeAllCookies(null)
    scope.launch(Dispatchers.IO) { runCatching { CookieManager.getInstance().flush() } }
}

internal fun thumbnailOrigin(url: HttpUrl): String? = when {
    url.scheme != "https" -> null
    url.host == "s.exhentai.org" -> "https://exhentai.org/"
    url.host == "ehgt.org" || url.host.endsWith(".ehgt.org") -> "https://e-hentai.org/"
    else -> null
}

class Network(private val preferences: PreferencesStore, private val sessions: SessionStore) {
    private val dnsCache = ConcurrentHashMap<String, Pair<Long, List<InetAddress>>>()
    private val dnsLocks = ConcurrentHashMap<String, Any>()
    private val pool = ConnectionPool(28, 5, TimeUnit.MINUTES)
    private val core = OkHttpClient.Builder()
        .connectionPool(pool)
        .dispatcher(Dispatcher().apply { maxRequests = 64; maxRequestsPerHost = 16 })
        .followRedirects(false).followSslRedirects(false)
        .dns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                val now = SystemClock.elapsedRealtime()
                dnsCache[hostname]?.let { if (it.first > now) return it.second }
                val lock = dnsLocks.computeIfAbsent(hostname) { Any() }
                synchronized(lock) {
                    val afterLockNow = SystemClock.elapsedRealtime()
                    dnsCache[hostname]?.let { if (it.first > afterLockNow) return it.second }
                    val resolved = Dns.SYSTEM.lookup(hostname).filter(::isPublicAddress)
                        .ifEmpty { throw UnknownHostException(hostname) }
                    dnsCache[hostname] = (afterLockNow + 300_000L) to resolved
                    return resolved
                }
            }
        })
        .connectTimeout(8, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()
    @Volatile private var configured: Pair<String, OkHttpClient> = "" to core
    @Volatile private var quickClientCache: Pair<OkHttpClient, OkHttpClient>? = null

    suspend fun prewarm(site: Site) {
        val active = client()
        covers()
        if (preferences.state.value.proxy.isNotBlank()) return
        val hosts = listOf(site.host, if (site == Site.Private) "s.exhentai.org" else "ehgt.org", "api.e-hentai.org")
        coroutineScope {
            hosts.forEach { host -> launch(Dispatchers.IO) { runCatching { active.dns.lookup(host) } } }
        }
    }

    @Synchronized
    fun client(): OkHttpClient {
        val input = preferences.state.value.proxy
        if (configured.first == input) return configured.second
        dnsCache.clear()
        configured = input to (proxy(input)?.let { core.newBuilder().proxy(it).dns(Dns.SYSTEM).build() } ?: core)
        return configured.second
    }

    @Synchronized
    private fun quickClient(base: OkHttpClient): OkHttpClient {
        val current = quickClientCache
        if (current?.first === base) return current.second
        val built = base.newBuilder()
            .connectTimeout(4_000, TimeUnit.MILLISECONDS)
            .readTimeout(6_000, TimeUnit.MILLISECONDS)
            .build()
        quickClientCache = base to built
        return built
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
                        sessions.value.header(PRIVATE_ORIGIN_URL)?.let { request.header("Cookie", it) }
                    }
                }
                chain.proceed(request.build())
            }.build()
        coverClient = reader to covers
        return covers
    }

    private val profileLock = Mutex()
    private var profile: Pair<String, String>? = null

    // Forum cookies can authenticate favorites while leaving gallery preferences inactive.
    // Keep only one account-scoped settings cookie in memory. Never write it back over a new login.
    private suspend fun withProfile(auth: Session): Session {
        if (!auth.connected || auth.accessKey.isNotEmpty()) return auth
        return profileLock.withLock {
            profile?.takeIf { it.first == auth.cacheKey }?.let { return@withLock auth.copy(accessKey = it.second) }
            val home = "https://e-hentai.org/home.php".toHttpUrl()
            val key = response(home, auth, allowImages = false) { reply ->
                Cookie.parseAll(reply.request.url, reply.headers).firstOrNull {
                    reply.request.url == home && it.name == "sk" && it.domain == home.host &&
                        it.expiresAt > System.currentTimeMillis() && validProfileKey(it.value)
                }?.value
            } ?: throw ReaderFailure("未能载入账号设置，请检查网络或重新登录。")
            if (sessions.value == auth) profile = auth.cacheKey to key
            auth.copy(accessKey = key)
        }
    }

    suspend fun html(url: HttpUrl, form: FormBody? = null, session: Session = sessions.value): String {
        val path = url.encodedPath
        val personalized = form == null && url.isSite() &&
            (path == "/" || path == "/watched" || path == "/popular" || path == "/toplist.php" ||
                path.startsWith("/g/") || path.startsWith("/s/"))
        val auth = if (personalized) withProfile(session) else session
        return response(url, auth, form, allowImages = false) { it.body?.string().orEmpty() }
    }

    suspend fun showPage(pageUrl: HttpUrl, gallery: Gallery, number: Int, key: String, session: Session): ImagePage {
        val endpoint = if (pageUrl.host == Site.Private.host) PRIVATE_API_URL else PUBLIC_API_URL
        val imageKey = pageUrl.pathSegments.getOrNull(1) ?: throw ReaderFailure("页图链接无效。")
        val data = JSONObject().put("method", "showpage").put("gid", gallery.id.toLong())
            .put("page", number).put("imgkey", imageKey).put("showkey", key)
        val payload = data.toString().toRequestBody(JSON_MEDIA_TYPE)
        return response(endpoint, withProfile(session), payload, allowImages = false, pageApiReferer = pageUrl,
            callTimeoutMs = 5000) { reply ->
            HtmlParser.showPage(pageUrl, JSONObject(reply.body?.string().orEmpty()))
        }
    }

    suspend fun refreshPass(session: Session = sessions.value): Session {
        if (!session.connected) throw ReaderFailure("请先登录或导入 Cookie。")
        return response(PRIVATE_ORIGIN_URL, session.copy(pass = ""), allowImages = false) { answer ->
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
        quickTimeout: Boolean = false,
        callTimeoutMs: Long = 0,
        consume: (Response) -> T
    ): T {
        var url = start
        var post = form
        val baseClient = client()
        val effectiveClient = when {
            form is FormBody -> baseClient.newBuilder().retryOnConnectionFailure(false).build()
            quickTimeout -> quickClient(baseClient)
            else -> baseClient
        }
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
                    if (post != null && url.host == start.host) {
                        if (post is FormBody) {
                            header("Origin", "https://"+url.host)
                            header("Referer", start.toString())
                        }
                        post(requireNotNull(post))
                    }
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
                        404 -> if (galleryAddress(reply.request.url.toString()) != null) {
                            val site = if (reply.request.url.host == Site.Private.host) Site.Private else Site.Public
                            "${site.label}未找到该画廊（404）。链接可能已失效，或当前账号无法查看。"
                        } else "站点找不到此内容。"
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
