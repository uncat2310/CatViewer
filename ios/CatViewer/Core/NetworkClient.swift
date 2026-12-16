import Foundation
import Network

/// Rejects automatic redirects so every hop is manually validated against trusted hosts.
private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

actor NetworkClient {
    static let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private let redirectDelegate = NoRedirectDelegate()
    private var configuredProxy: String = ""
    private var session: URLSession
    private var coverSession: URLSession
    private var monitor: NWPathMonitor?
    private var previousPath: NWPath?
    private var observeNetwork = true
    private var lastRecovery: ContinuousClock.Instant?

    deinit { monitor?.cancel() }

    private func observePathIfNeeded() {
        guard observeNetwork, monitor == nil else { return }
        let observer = NWPathMonitor()
        monitor = observer
        observer.pathUpdateHandler = { [weak self] path in
            Task { await self?.networkChanged(path) }
        }
        observer.start(queue: DispatchQueue(label: "CatViewer.network.path", qos: .utility))
    }

    private func networkChanged(_ path: NWPath) {
        defer { previousPath = path }
        guard let previousPath, previousPath != path, path.status == .satisfied else { return }
        refreshTransports()
    }

    // New requests use the current system route. Let in-flight transfers finish on the old one.
    private func refreshTransports() {
        let old = session
        let oldCover = coverSession
        session = URLSession(configuration: old.configuration, delegate: redirectDelegate, delegateQueue: nil)
        coverSession = URLSession(configuration: oldCover.configuration)
        old.finishTasksAndInvalidate()
        if oldCover !== old { oldCover.finishTasksAndInvalidate() }
    }

    init(initialProxy: String = "") {
        let parsed = try? Self.parseProxy(initialProxy)
        self.configuredProxy = initialProxy
        self.session = Self.makeSession(proxy: parsed, delegate: redirectDelegate, maxPerHost: 12)
        self.coverSession = Self.makeSession(proxy: parsed, delegate: nil, maxPerHost: 12)
    }

    #if DEBUG
        init(testSession: URLSession) {
            self.observeNetwork = false
            self.session = testSession
            self.coverSession = testSession
        }
    #endif

    func applyProxy(_ raw: String) throws {
        if raw == configuredProxy { return }
        let parsed = try Self.parseProxy(raw)
        let oldSession = session
        let oldCover = coverSession
        configuredProxy = raw
        lastRecovery = nil
        session = Self.makeSession(proxy: parsed, delegate: redirectDelegate, maxPerHost: 12)
        coverSession = Self.makeSession(proxy: parsed, delegate: nil, maxPerHost: 12)
        oldSession.finishTasksAndInvalidate()
        oldCover.finishTasksAndInvalidate()
    }

    // MARK: - Proxy Validation (HTTP & SOCKS5 via iOS 17 ProxyConfiguration)

    enum ProxyKind: Equatable, Sendable {
        case http(host: String, port: UInt16)
        case socks5(host: String, port: UInt16)
    }

    static func parseProxy(_ raw: String) throws -> ProxyKind? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return nil }
        guard let comps = URLComponents(string: trimmed),
              let scheme = comps.scheme?.lowercased(),
              let host = comps.host, !host.isEmpty,
              let port = comps.port, (1...65535).contains(port),
              comps.user == nil, comps.password == nil,
              comps.path.isEmpty, comps.query == nil, comps.fragment == nil
        else {
            throw CatError("代理格式为 http://主机:端口 或 socks5://主机:端口。", issue: .network)
        }
        switch scheme {
        case "http": return .http(host: host, port: UInt16(port))
        case "socks5": return .socks5(host: host, port: UInt16(port))
        default: throw CatError("代理协议仅支持 HTTP 和 SOCKS5。", issue: .network)
        }
    }

    private static func makeSession(proxy: ProxyKind?, delegate: URLSessionDelegate?, maxPerHost: Int) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.httpMaximumConnectionsPerHost = maxPerHost
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 60
        config.urlCache = nil
        if let proxy { config.proxyConfigurations = proxyConfigurations(for: proxy) }
        return URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
    }

    static func proxyConfigurations(for proxy: ProxyKind) -> [ProxyConfiguration] {
        switch proxy {
        case let .http(host, port):
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return [] }
            return [ProxyConfiguration(httpCONNECTProxy: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort))]
        case let .socks5(host, port):
            guard let nwPort = NWEndpoint.Port(rawValue: port) else { return [] }
            return [ProxyConfiguration(socksv5Proxy: NWEndpoint.hostPort(host: NWEndpoint.Host(host), port: nwPort))]
        }
    }

    // MARK: - Core Requests

    static func thumbnailOrigin(for url: URL) -> String? {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased() else { return nil }
        if host == "s.exhentai.org" { return "https://exhentai.org/" }
        if host == "ehgt.org" || host.hasSuffix(".ehgt.org") { return "https://e-hentai.org/" }
        return nil
    }

    // A forum login alone can open favorites, but gallery filters and Watched require sk.
    // Share a single in-flight lookup for this session. Do not overwrite stored login state.
    private var profile: (scope: String, id: UUID, task: Task<String, Error>)?

    private func withProfile(_ auth: Session) async throws -> Session {
        guard auth.connected, auth.accessKey.isEmpty else { return auth }
        if profile?.scope != auth.cacheKey {
            let task = Task<String, Error> {
                let home = URL(string: "https://e-hentai.org/home.php")!
                let (_, response) = try await requestData(start: home, auth: auth)
                guard response.url == home,
                      let raw = response.value(forHTTPHeaderField: "Set-Cookie"),
                      let key = HTTPCookie.cookies(withResponseHeaderFields: ["Set-Cookie": raw], for: home).first(where: {
                          $0.name == "sk" && $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == Site.public.host &&
                          ($0.expiresDate ?? .distantFuture) > Date()
                      })?.value,
                      key.range(of: #"^[a-zA-Z0-9_-]{1,256}$"#, options: .regularExpression) != nil
                else { throw CatError("未能载入账号设置，请检查网络或重新登录。") }
                return key
            }
            profile = (auth.cacheKey, UUID(), task)
        }
        guard let active = profile else { throw CancellationError() }
        var result = auth
        do {
            result.accessKey = try await active.task.value
        } catch {
            if profile?.id == active.id { profile = nil }
            throw error
        }
        try Task.checkCancellation()
        return result
    }

    func fetchHTML(
        _ url: URL,
        form: [(String, String)]? = nil,
        session auth: Session
    ) async throws -> String {
        let body: Data? = form.map { pairs in
            var allowed = CharacterSet.alphanumerics
            allowed.insert(charactersIn: "-._*")
            let encoded = pairs.map { key, val -> String in
                let ek = (key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key).replacingOccurrences(of: "%20", with: "+")
                let ev = (val.addingPercentEncoding(withAllowedCharacters: allowed) ?? val).replacingOccurrences(of: "%20", with: "+")
                return "\(ek)=\(ev)"
            }.joined(separator: "&")
            return Data(encoded.utf8)
        }
        let personalized = form == nil && url.isCatSite &&
            (["/", "/watched", "/popular", "/toplist.php"].contains(url.path) ||
             url.path.hasPrefix("/g/") || url.path.hasPrefix("/s/"))
        let effective = personalized ? try await withProfile(auth) : auth
        let (data, _) = try await requestData(
            start: url,
            auth: effective,
            postBody: body,
            contentType: body != nil ? "application/x-www-form-urlencoded; charset=utf-8" : nil
        )
        return String(data: data, encoding: .utf8) ?? String(decoding: data, as: UTF8.self)
    }

    func fetchShowPage(
        pageURL: URL,
        gallery: Gallery,
        number: Int,
        showKey: String,
        auth: Session
    ) async throws -> ImagePage {
        let endpoint: URL = (pageURL.host?.lowercased() == Site.private.host)
            ? URL(string: "https://exhentai.org/api.php")!
            : URL(string: "https://api.e-hentai.org/api.php")!
        let parts = pageURL.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2, let gid = Int64(gallery.gid) else {
            throw CatError("页图链接无效。")
        }
        let payload: [String: Any] = [
            "method": "showpage",
            "gid": gid,
            "page": number,
            "imgkey": parts[1],
            "showkey": showKey
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let (data, _) = try await requestData(
            start: endpoint,
            auth: try await withProfile(auth),
            postBody: body,
            contentType: "application/json",
            pageAPIReferer: pageURL,
            timeout: 5.5
        )
        return try HTMLParser.showPage(base: pageURL, data: data)
    }

    func fetchImageData(
        _ url: URL,
        auth: Session,
        quickTimeout: Bool = false
    ) async throws -> Data {
        let (data, _) = try await requestData(
            start: url,
            auth: auth,
            purpose: .image,
            timeout: quickTimeout ? 6.5 : 20.0
        )
        guard imageExtension(from: data) != nil else {
            throw CatError("图片服务器未返回有效图片，可能需要登录或更换线路。")
        }
        return data
    }

    func fetchCoverData(_ url: URL, auth: Session) async throws -> Data {
        let (data, _) = try await requestData(start: url, auth: auth, purpose: .cover)
        return data
    }

    private static func issuedPass(_ response: HTTPURLResponse) -> String? {
        guard let url = response.url, url.isCatSite, url.host?.lowercased() == Site.private.host else { return nil }
        let headerFields = response.allHeaderFields.reduce(into: [String: String]()) { acc, pair in
            if let k = pair.key as? String, let v = pair.value as? String {
                acc[k] = v
            }
        }
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headerFields, for: url)
        return cookies.first {
            $0.name == "igneous" && $0.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) == Site.private.host
        }?.value
    }

    func refreshPass(auth: Session) async throws -> Session {
        guard auth.connected else { throw CatError("请先登录。", issue: .loginRequired) }
        let url = URL(string: "https://exhentai.org/")!
        var stripped = auth
        stripped.pass = ""
        let (data, response) = try await requestData(start: url, auth: stripped, purpose: .privateGrant)
        guard let pass = Self.issuedPass(response) else {
            if let error = Self.accessFailure(data, privateSite: true) { throw error }
            throw CatError("站点未签发里站通行证。请检查网络和账号权限。", issue: .privateDenied)
        }
        guard !Self.isInvalidPass(pass) else { throw CatError.privateDenied }
        return try Session.fromCookies(
            "ipb_member_id=\(auth.member); ipb_pass_hash=\(auth.hash); igneous=\(pass); sk=\(auth.accessKey)"
        )
    }

    func probe(site: Site, auth: Session) async throws {
        #if os(macOS)
        // An account check must not change the user's favorite sort order.
        let url = URL(string: "https://\(site.host)/favorites.php")!
        let (data, response) = try await requestData(start: url, auth: auth)
        guard let final = response.url, final.isCatSite, final.host?.lowercased() == site.host,
              final.path == url.path else {
            throw CatError("站点未返回当前账号的云端收藏，请检查登录状态。")
        }
        let html = String(decoding: data, as: UTF8.self)
        #else
        let url = CatalogRequest(site: site, channel: .cloud).url()
        let html = try await fetchHTML(url, session: auth)
        #endif
        _ = try HTMLParser.catalog(base: url, html: html)
    }

    func fetchGitHubJSON(_ url: URL, userAgent: String) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await coverSession.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw CatError("无法连接 GitHub 检查更新，请检查网络或代理。")
        }
        guard (200...299).contains(http.statusCode) else {
            throw CatError("GitHub 更新服务返回状态 \(http.statusCode)，请稍后再试。")
        }
        return data
    }

    /// Fallback update check via `github.com/.../releases/latest` redirect (immune to api.github.com 60/hr IP rate limit).
    func resolveLatestReleaseRedirect(_ url: URL, userAgent: String) async throws -> URL {
        var req = URLRequest(url: url)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 15
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        let (_, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw CatError("无法连接 GitHub 检查更新，请检查网络或代理。")
        }
        if (300...399).contains(http.statusCode),
           let loc = http.value(forHTTPHeaderField: "Location"),
           let target = URL(string: loc, relativeTo: url)?.absoluteURL {
            return target
        }
        if let finalURL = http.url { return finalURL }
        throw CatError("GitHub 更新服务返回状态 \(http.statusCode)，请稍后再试。")
    }

    // MARK: - Redirect-Safe Core Request Loop

    private enum Purpose { case site, privateGrant, image, cover }

    static func canRetryRead(_ code: URLError.Code, url: URL, isRead: Bool) -> Bool {
        guard isRead, url.isCatSite else { return false }
        switch code {
        case .cannotFindHost, .dnsLookupFailed, .cannotConnectToHost, .networkConnectionLost, .timedOut:
            return true
        default:
            return false
        }
    }

    private static func isInvalidPass(_ pass: String) -> Bool {
        pass.isEmpty || pass.caseInsensitiveCompare("mystery") == .orderedSame || pass.caseInsensitiveCompare("expired") == .orderedSame
    }

    private static func accessFailure(_ data: Data, privateSite: Bool) -> CatError? {
        guard !data.isEmpty else { return nil }
        let doc = HTMLDocument.parse(String(decoding: data.prefix(64 * 1024), as: UTF8.self))
        return HTMLParser.accessFailure(doc: doc, privateSite: privateSite)
    }

    private static func redirectsToLogin(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
              url.port == nil || url.port == 443 else { return false }
        return url.host?.lowercased() == "forums.e-hentai.org" && url.path == "/index.php" &&
            url.queryValue(for: "act")?.lowercased() == "login"
    }

    private func requestData(
        start: URL,
        auth: Session,
        postBody: Data? = nil,
        contentType: String? = nil,
        purpose: Purpose = .site,
        pageAPIReferer: URL? = nil,
        timeout: TimeInterval = 15
    ) async throws -> (Data, HTTPURLResponse) {
        observePathIfNeeded()
        let originalProxy = configuredProxy
        var mayRetry = postBody == nil && purpose == .site
        var currentURL = start
        var body = postBody

        for _ in 0..<6 {
            let isAPI = pageAPIReferer != nil && currentURL == start && currentURL.path == "/api.php" && body != nil
            let isMedia = (purpose == .image || purpose == .cover) &&
                HTMLParser.safeImage(base: currentURL, value: currentURL.absoluteString) != nil
            if !isAPI && !currentURL.isCatSite && !isMedia {
                throw CatError("站点返回了无法使用的链接。")
            }

            var req = URLRequest(url: currentURL)
            req.timeoutInterval = timeout
            req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")

            var cookieTarget = isAPI ? (pageAPIReferer ?? currentURL) : currentURL
            if let origin = Self.thumbnailOrigin(for: currentURL) {
                req.setValue(origin, forHTTPHeaderField: "Referer")
                if purpose == .cover, currentURL.host?.lowercased() == "s.exhentai.org",
                   currentURL.port == nil || currentURL.port == 443, let originURL = URL(string: origin) {
                    cookieTarget = originURL
                }
            }

            if let cookie = auth.cookieHeader(for: cookieTarget) {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }

            if isAPI, let referer = pageAPIReferer, let host = referer.host {
                req.setValue("https://\(host)", forHTTPHeaderField: "Origin")
                req.setValue(referer.absoluteString, forHTTPHeaderField: "Referer")
            }

            if let payload = body, currentURL.host?.lowercased() == start.host?.lowercased() {
                req.httpMethod = "POST"
                if !isAPI, let host = start.host {
                    req.setValue("https://\(host)", forHTTPHeaderField: "Origin")
                    req.setValue(start.absoluteString, forHTTPHeaderField: "Referer")
                }
                req.httpBody = payload
                if let contentType {
                    req.setValue(contentType, forHTTPHeaderField: "Content-Type")
                }
            }

            let transport = purpose == .cover ? coverSession : session
            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await transport.data(for: req, delegate: redirectDelegate)
            } catch let error as URLError
                where Self.canRetryRead(error.code, url: currentURL, isRead: mayRetry)
            {
                try Task.checkCancellation()
                guard configuredProxy == originalProxy else { throw error }
                mayRetry = false
                // Share the replacement pool across a burst of concurrent failures.
                let now = ContinuousClock.now
                if session === transport, lastRecovery.map({ now - $0 >= .seconds(2) }) ?? true {
                    lastRecovery = now
                    refreshTransports()
                }
                try await Task.sleep(for: .milliseconds(250))
                guard configuredProxy == originalProxy else { throw error }
                req.timeoutInterval = 10
                (data, response) = try await session.data(for: req, delegate: redirectDelegate)
            }
            guard let http = response as? HTTPURLResponse else {
                throw CatError("网络请求失败，请检查连接和代理。", issue: .network)
            }
            if http.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" {
                throw CatError.challenge
            }
            let privateSite = currentURL.host?.lowercased() == Site.private.host
            if privateSite, purpose == .site, http.value(forHTTPHeaderField: "Set-Cookie") != nil,
               let pass = Self.issuedPass(http), Self.isInvalidPass(pass) {
                throw CatError.privateDenied
            }

            if (300...399).contains(http.statusCode) {
                if isAPI { throw CatError("站点暂时无法按页加载。") }
                // A grant may be issued on the redirect itself. The caller checks it against private favorites.
                if purpose == .privateGrant, Self.issuedPass(http) != nil { return (data, http) }
                guard let location = http.value(forHTTPHeaderField: "Location"),
                      let next = URL(string: location, relativeTo: currentURL)?.absoluteURL
                else {
                    throw CatError("站点返回了无效的重定向。")
                }
                if currentURL.isCatSite && Self.redirectsToLogin(next) {
                    throw privateSite ? CatError.privateDenied : CatError.loginRequired
                }
                currentURL = next
                body = nil
                continue
            }

            guard (200...299).contains(http.statusCode) else {
                // A generic 403 or a rejected CDN URL is not evidence of a revoked account.
                if currentURL.isCatSite, [401, 403, 503].contains(http.statusCode),
                   let error = Self.accessFailure(data, privateSite: privateSite) { throw error }
                switch http.statusCode {
                case 401 where currentURL.isCatSite: throw privateSite ? CatError.privateDenied : CatError.loginRequired
                case 401, 403: throw CatError("站点拒绝访问。请检查网络或稍后重试。")
                case 407: throw CatError("代理服务器要求身份验证，请检查代理设置。", issue: .network)
                case 404:
                    if galleryAddress(currentURL.absoluteString) != nil {
                        let site = currentURL.host == Site.private.host ? Site.private : Site.public
                        throw CatError("\(site.label)未找到该画廊（404）。链接可能已失效，或当前账号无法查看。")
                    }
                    throw CatError("站点找不到此内容。")
                case 429: throw CatError("请求过于频繁，请稍后重试。")
                case 509: throw CatError.quota
                default: throw CatError("站点返回 HTTP \(http.statusCode)。")
                }
            }

            return (data, http)
        }

        throw CatError("站点重定向次数过多。")
    }
}
