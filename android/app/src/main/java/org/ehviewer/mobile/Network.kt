package org.ehviewer.mobile

import android.content.Context
import android.net.ConnectivityManager
import android.net.DnsResolver
import android.os.Build
import android.os.CancellationSignal
import androidx.annotation.RequiresApi
import android.webkit.CookieManager
import android.webkit.WebView
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withTimeoutOrNull
import okhttp3.Call
import okhttp3.Callback
import okhttp3.ConnectionPool
import okhttp3.Cookie
import okhttp3.Dispatcher
import okhttp3.Dns
import okhttp3.EventListener
import okhttp3.Protocol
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
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Proxy
import java.net.URI
import java.net.UnknownHostException
import java.net.SocketException
import java.net.SocketTimeoutException
import java.util.concurrent.LinkedBlockingQueue
import javax.net.ssl.SSLException
import java.util.concurrent.TimeUnit
import kotlin.coroutines.resumeWithException

internal fun chromeAgent(version: String?): String {
    val major = version?.substringBefore('.')?.toIntOrNull()?.takeIf { it in 50..999 } ?: 131
    return "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/$major.0.0.0 Mobile Safari/537.36"
}

private val browserAgent by lazy { chromeAgent(runCatching { WebView.getCurrentWebViewPackage()?.versionName }.getOrNull()) }
private const val HTML_ACCEPT = "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8"
private val PRIVATE_ORIGIN_URL = "https://exhentai.org/".toHttpUrl()
private val PUBLIC_API_URL = "https://api.e-hentai.org/api.php".toHttpUrl()
private val PRIVATE_API_URL = "https://s.exhentai.org/api.php".toHttpUrl()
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

// Android already caches DNS by network. A second hostname-only cache outlives VPN changes.
internal fun publicAnswers(hostname: String, addresses: List<InetAddress>): List<InetAddress> =
    addresses.filter(::isPublicAddress).distinct().ifEmpty { throw UnknownHostException(hostname) }

private val siteDns = object : Dns {
    override fun lookup(hostname: String): List<InetAddress> =
        if (Build.VERSION.SDK_INT >= 29 && isGalleryHost(hostname)) dualStack(hostname, false)
        else publicAnswers(hostname, Dns.SYSTEM.lookup(hostname))
}

private fun isGalleryHost(host: String) = Site.entries.any { it.host == host } ||
    host == "api.e-hentai.org" || host == "ehgt.org" || host.endsWith(".ehgt.org") ||
    host == "s.exhentai.org" || host.endsWith(".hath.network")

@RequiresApi(29)
private fun dualStack(hostname: String, fresh: Boolean): List<InetAddress> {
    val results = LinkedBlockingQueue<List<InetAddress>>()
    val signals = listOf(CancellationSignal(), CancellationSignal())
    val flags = if (fresh) DnsResolver.FLAG_NO_CACHE_LOOKUP else DnsResolver.FLAG_EMPTY
    try {
        val resolver = DnsResolver.getInstance()
        // Ask the current network's resolver for A and AAAA concurrently, including on VPNs.
        for ((index, type) in listOf(DnsResolver.TYPE_AAAA, DnsResolver.TYPE_A).withIndex()) {
            resolver.query(null, hostname, type, flags, { it.run() }, signals[index],
                object : DnsResolver.Callback<List<InetAddress>> {
                    override fun onAnswer(answer: List<InetAddress>, rcode: Int) {
                        results.offer(if (rcode == 0) answer.filter(::isPublicAddress) else emptyList())
                    }
                    override fun onError(error: DnsResolver.DnsException) { results.offer(emptyList()) }
                })
        }
        val first = results.poll(2, TimeUnit.SECONDS)
        if (first != null) {
            val second = results.poll(if (first.isEmpty()) 1500L else 150L, TimeUnit.MILLISECONDS)
            val answers = (first + second.orEmpty()).distinct()
            if (answers.isNotEmpty()) return answers
        }
    } catch (_: InterruptedException) {
        Thread.currentThread().interrupt()
        throw java.io.InterruptedIOException("DNS interrupted")
    } catch (_: RuntimeException) {
        // Vendor resolver unavailable.
    } finally {
        signals.forEach { it.cancel() }
    }
    return publicAnswers(hostname, Dns.SYSTEM.lookup(hostname))
}

// Per-call phase only. Do not include URLs, addresses or cookies in user-facing errors.
internal class SiteTrace : EventListener() {
    enum class Phase { START, DNS, CONNECT, TLS, RESPONSE }
    @Volatile var phase = Phase.START
    @Volatile var viaProxy = false
    @Volatile var switchedEngine = false
    @Volatile var lastAddress: InetAddress? = null

    override fun dnsStart(call: Call, domainName: String) { phase = Phase.DNS }
    override fun connectStart(call: Call, inetSocketAddress: InetSocketAddress, proxy: Proxy) {
        phase = Phase.CONNECT
        viaProxy = proxy.type() != Proxy.Type.DIRECT
        lastAddress = if (viaProxy) null else inetSocketAddress.address
    }
    override fun secureConnectStart(call: Call) { phase = Phase.TLS }
    override fun requestHeadersStart(call: Call) { phase = Phase.RESPONSE }
}

internal fun retryOrder(answers: List<InetAddress>, failed: InetAddress?): List<InetAddress> =
    answers.sortedBy { when {
        it == failed -> 2
        it is java.net.Inet4Address -> 0
        else -> 1
    } }

internal fun recoveryClient(base: OkHttpClient, failed: InetAddress? = null): OkHttpClient {
    val builder = base.newBuilder()
        .connectionPool(ConnectionPool(0, 1, TimeUnit.SECONDS))
        .protocols(listOf(Protocol.HTTP_1_1))
        .callTimeout(12, TimeUnit.SECONDS)
    if (base.proxy == null) {
        builder.dns(object : Dns {
            override fun lookup(hostname: String): List<InetAddress> {
                if (Site.entries.none { it.host == hostname }) return base.dns.lookup(hostname)
                val answers = if (Build.VERSION.SDK_INT >= 29) dualStack(hostname, true) else base.dns.lookup(hostname)
                return retryOrder(answers, failed)
            }
        })
    }
    return builder.build()
}

internal suspend fun <T> recoverRead(request: Request, allowed: Boolean, execute: suspend (Boolean) -> T): T {
    try {
        return execute(false)
    } catch (error: IOException) {
        currentCoroutineContext().ensureActive()
        if (!allowed || request.tag(SiteTrace::class.java)?.switchedEngine == true || request.method != "GET" || !request.url.isSite() ||
            (error !is UnknownHostException && error !is SocketException && error !is SocketTimeoutException &&
                error !is java.io.EOFException && !(error is java.io.InterruptedIOException && error.message == "timeout"))
        ) throw error
    }
    delay(250)
    return execute(true)
}

internal fun networkFailure(error: IOException, proxy: Boolean, phase: SiteTrace.Phase = SiteTrace.Phase.START): IOException = when (error) {
    is ReaderFailure -> error
    is UnknownHostException -> ReaderFailure(if (proxy) "无法解析代理地址，请检查代理设置。" else "域名解析失败，请检查 DNS 或代理设置。")
    is SSLException -> ReaderFailure("安全连接失败，请检查系统时间和代理证书。")
    is java.io.InterruptedIOException -> ReaderFailure(when (phase) {
        SiteTrace.Phase.DNS -> "域名解析超时，请检查 DNS 或代理设置。"
        SiteTrace.Phase.CONNECT -> if (proxy) "连接代理超时，请检查地址和端口。" else "连接站点超时，请确认代理的分应用设置已包含 CatViewer。"
        SiteTrace.Phase.TLS -> "安全握手超时，请检查代理分流或更换节点。"
        SiteTrace.Phase.RESPONSE -> "站点响应超时，请稍后重试或更换节点。"
        SiteTrace.Phase.START -> "请求超时，请检查网络和代理。"
    })
    is SocketException -> ReaderFailure(if (proxy) "代理连接失败，请检查地址和端口。" else "网络连接失败，请检查网络或 VPN。")
    else -> ReaderFailure("网络请求失败，请检查连接和代理。")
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

internal fun siteApi(page: HttpUrl): HttpUrl {
    if (!page.isSite()) throw ReaderFailure("站点链接无效。")
    return if (page.host == Site.Private.host) PRIVATE_API_URL else PUBLIC_API_URL
}

internal fun checkSiteResponse(reply: Response) {
    if (reply.header("cf-mitigated").equals("challenge", true)) {
        throw ReaderFailure("站点需要人机验证，请在网页登录后重试。")
    }
    if (!reply.isRedirect) return
    val to = reply.header("Location")?.let(reply.request.url::resolve) ?: return
    if ((to.isSite() && to.encodedPath == "/bounce_login.php") ||
        (to.host == "forums.e-hentai.org" && to.queryParameter("act").equals("Login", true))
    ) throw ReaderFailure("请登录后再试。")
}

// Imported forum cookies may lack the optional preference cookie. A failed settings
// lookup must not block every gallery request or send parallel readers back to home.php.
internal class ProfileResolver(private val clock: () -> Long = android.os.SystemClock::elapsedRealtime) {
    private val lock = Mutex()
    private var scope = ""
    private var settings = ""
    private var retryAt = 0L

    suspend fun resolve(auth: Session, active: () -> Session, lookup: suspend () -> String?): Session {
        if (!auth.connected || auth.accessKey.isNotEmpty()) return auth
        return lock.withLock {
            if (scope == auth.cacheKey) {
                if (settings.isNotEmpty()) return@withLock auth.copy(accessKey = settings)
                if (clock() < retryAt) return@withLock auth
            }
            val key = try {
                withTimeoutOrNull(3000) { lookup() }
            } catch (error: IOException) {
                currentCoroutineContext().ensureActive()
                if (shouldAbortFailover(error) || "拒绝访问" in error.message.orEmpty()) throw error
                null
            }
            if (active() == auth) {
                scope = auth.cacheKey
                settings = key.orEmpty()
                retryAt = clock() + 60_000L
            }
            if (key == null) auth else auth.copy(accessKey = key)
        }
    }
}

class Network(context: Context, private val preferences: PreferencesStore, private val sessions: SessionStore) {
    private val transport = SiteTransport(
        context, { preferences.state.value.proxy.isNotBlank() }, ::withCoverHeaders
    )
    private val pool = ConnectionPool(28, 5, TimeUnit.MINUTES)
    private val core = OkHttpClient.Builder()
        .connectionPool(pool)
        .dispatcher(Dispatcher().apply { maxRequests = 64; maxRequestsPerHost = 16 })
        .followRedirects(false).followSslRedirects(false)
        .eventListenerFactory { call -> call.request().tag(SiteTrace::class.java) ?: EventListener.NONE }
        .fastFallback(true)
        .addInterceptor(transport)
        .dns(siteDns)
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(15, TimeUnit.SECONDS)
        .writeTimeout(15, TimeUnit.SECONDS)
        .build()
    @Volatile private var configured: Pair<String, OkHttpClient> = "" to core
    @Volatile private var quickClientCache: Pair<OkHttpClient, OkHttpClient>? = null

    // Registered once for the application lifetime. Active downloads keep their streams.
    fun observeDefaultNetwork(context: Context) {
        val manager = context.getSystemService(ConnectivityManager::class.java) ?: return
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: android.net.Network) = refreshRoutes()
            override fun onLost(network: android.net.Network) = refreshRoutes()
        }
        // Some vendor builds restrict network callbacks. Requests must still work.
        runCatching { manager.registerDefaultNetworkCallback(callback) }
    }

    private fun refreshRoutes() {
        transport.reset()
        pool.evictAll()
    }

    suspend fun prewarm(site: Site) {
        val active = client()
        covers()
        if (preferences.state.value.proxy.isNotBlank() ||
            transport.hasSystemProxy(Request.Builder().url("https://${site.host}/").build())) return
        val hosts = listOf(site.host, if (site == Site.Private) "s.exhentai.org" else "ehgt.org", "api.e-hentai.org")
        coroutineScope {
            hosts.forEach { host -> launch(Dispatchers.IO) { runCatching { active.dns.lookup(host) } } }
        }
    }

    @Synchronized
    fun client(): OkHttpClient {
        val input = preferences.state.value.proxy
        if (configured.first == input) return configured.second
        refreshRoutes()
        configured = input to (proxy(input)?.let {
            core.newBuilder().proxy(it).dns(Dns.SYSTEM)
                .apply { interceptors().remove(transport) }.build()
        } ?: core)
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

    private fun withCoverHeaders(original: Request): Request {
        val request = original.newBuilder().removeHeader("Referer").removeHeader("Cookie")
            .header("User-Agent", browserAgent)
        thumbnailOrigin(original.url)?.let { origin ->
            request.header("Referer", origin)
            if (original.url.host == "s.exhentai.org" && original.url.port == 443) {
                sessions.value.header(PRIVATE_ORIGIN_URL)?.let { request.header("Cookie", it) }
            }
        }
        return request.build()
    }

    @Synchronized
    fun covers(): OkHttpClient {
        val reader = client()
        val current = coverClient
        if (current?.first === reader) return current.second
        val covers = reader.newBuilder().dispatcher(coverDispatcher).followRedirects(true)
            .addNetworkInterceptor { chain -> chain.proceed(withCoverHeaders(chain.request())) }.build()
        coverClient = reader to covers
        return covers
    }

    private val profiles = ProfileResolver()
    private suspend fun withProfile(auth: Session): Session =
        profiles.resolve(auth, { sessions.value }) {
            val home = "https://e-hentai.org/home.php".toHttpUrl()
            response(home, auth, allowImages = false) { reply ->
                Cookie.parseAll(reply.request.url, reply.headers).firstOrNull {
                    reply.request.url == home && it.name == "sk" && it.domain == home.host &&
                        it.expiresAt > System.currentTimeMillis() && validProfileKey(it.value)
                }?.value
            }
        }

    suspend fun html(
        url: HttpUrl, form: FormBody? = null, session: Session = sessions.value, referer: HttpUrl? = null
    ): String {
        val path = url.encodedPath
        val personalized = form == null && url.isSite() &&
            (path == "/" || path == "/watched" || path == "/popular" || path == "/toplist.php" ||
                path.startsWith("/g/") || path.startsWith("/s/"))
        val auth = if (personalized) withProfile(session) else session
        return response(url, auth, form, allowImages = false, referer = referer) { it.body?.string().orEmpty() }
    }

    suspend fun galleryMetadata(list: HttpUrl, items: List<Gallery>, session: Session): Map<String, Gallery> {
        val pairs = JSONArray()
        for (item in items.take(25)) {
            val addr = galleryAddress(item.url)?.takeIf { it.host == list.host } ?: continue
            pairs.put(JSONArray().put(addr.pathSegments[1].toLong()).put(addr.pathSegments[2]))
        }
        if (pairs.length() == 0) return emptyMap()
        val payload = JSONObject().put("method", "gdata").put("gidlist", pairs).put("namespace", 1)
        return response(siteApi(list), session, payload.toString().toRequestBody(JSON_MEDIA_TYPE),
            allowImages = false, pageApiReferer = list, callTimeoutMs = 6000) { reply ->
            mergeMetadata(list, items, JSONObject(requireNotNull(reply.body).string()))
        }
    }

    suspend fun showPage(
        pageUrl: HttpUrl, gallery: Gallery, number: Int, key: String, session: Session, previous: HttpUrl?
    ): ImagePage {
        val endpoint = siteApi(pageUrl)
        val imageKey = pageUrl.pathSegments.getOrNull(1) ?: throw ReaderFailure("页图链接无效。")
        val data = JSONObject().put("method", "showpage").put("gid", gallery.id.toLong())
            .put("page", number).put("imgkey", imageKey).put("showkey", key)
        val payload = data.toString().toRequestBody(JSON_MEDIA_TYPE)
        return response(endpoint, withProfile(session), payload, allowImages = false, pageApiReferer = pageUrl,
            callTimeoutMs = 5000, referer = previous) { reply ->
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
        referer: HttpUrl? = null,
        quickTimeout: Boolean = false,
        imageRead: Boolean = false,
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
        var recoverable = !allowImages && form == null && !quickTimeout && callTimeoutMs == 0L
        repeat(6) {
            val apiRequest = pageApiReferer != null && url == siteApi(pageApiReferer) && post != null
            if (pageApiReferer != null && !apiRequest) throw ReaderFailure("站点接口无效。")
            if (!apiRequest && !url.isSite() && (!allowImages || !isMediaUrl(url))) throw ReaderFailure("站点返回了无法使用的链接。")
            val trace = if (recoverable) SiteTrace() else null
            val request = Request.Builder().url(url)
                .tag(SiteTrace::class.java, trace)
                .tag(ReadKind::class.java, when {
                    apiRequest -> ReadKind.SITE_API
                    recoverable -> ReadKind.SITE
                    imageRead && form == null -> ReadKind.IMAGE
                    else -> null
                })
                .header("User-Agent", browserAgent)
                .apply {
                    if (!allowImages && form == null) {
                        header("Accept", HTML_ACCEPT)
                        header("Accept-Language", "en-US,en;q=0.9")
                        header("Referer", "https://${url.host}/")
                    }
                    thumbnailOrigin(url)?.let { header("Referer", it) }
                    val page = pageApiReferer ?: url
                    session.header(page)?.let { header("Cookie", it) }
                    if (apiRequest) {
                        header("Origin", "https://${page.host}")
                        header("Referer", (sameSiteReferer(page, referer) ?: page.newBuilder().query(null).fragment(null).build()).toString())
                    } else if (url == start) {
                        sameSiteReferer(url, referer)?.let { header("Referer", it.toString()) }
                    }
                    if (post != null && url.host == start.host) {
                        if (post is FormBody) {
                            header("Origin", "https://"+url.host)
                            header("Referer", start.toString())
                        }
                        post(requireNotNull(post))
                    }
                }.build()
            suspend fun execute(client: OkHttpClient): Navigation<T> {
                val attempt = if (client === effectiveClient) request else request.newBuilder()
                    .tag(ReadKind::class.java, null).build()
                val call = client.newCall(attempt)
                if (callTimeoutMs > 0) call.timeout().timeout(callTimeoutMs, TimeUnit.MILLISECONDS)
                else if (recoverable) call.timeout().timeout(18, TimeUnit.SECONDS)
                return call.consume { reply ->
                    checkSiteResponse(reply)
                    if (reply.isRedirect) {
                        if (apiRequest) throw ReaderFailure("站点暂时无法按页加载。")
                        val location = reply.header("Location")?.let(reply.request.url::resolve)
                            ?: throw ReaderFailure("站点返回了无效的重定向。")
                        Navigation<T>(redirect = location)
                    } else {
                        if (!reply.isSuccessful) throw ReaderFailure(when (reply.code) {
                            401, 403 -> "站点拒绝访问。请检查会话和网络。"
                            407 -> "代理要求身份验证，请检查代理设置。"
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
            }
            val outcome = try {
                recoverRead(request, recoverable) { retry ->
                    if (!retry) execute(effectiveClient) else {
                        recoverable = false
                        if (client() !== baseClient) throw ReaderFailure("代理设置已更改，请刷新页面。")
                        execute(recoveryClient(effectiveClient, trace?.lastAddress))
                    }
                }
            } catch (error: IOException) {
                throw networkFailure(error, effectiveClient.proxy != null || trace?.viaProxy == true, trace?.phase ?: SiteTrace.Phase.START)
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
                target.resumeWithException(e)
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
