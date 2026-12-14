import WebKit

enum LoginOrigin {
    static let url = URL(string: "https://forums.e-hentai.org/index.php?act=Login&CODE=00")!

    static func allows(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", url.user == nil, url.password == nil,
            url.port == nil || url.port == 443, let host = url.host?.lowercased()
        else { return false }
        return [Site.public.host, Site.private.host, LoginOrigin.url.host].contains(host)
    }

    private static func isPlaceholder(_ value: String, for name: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "0" || trimmed.caseInsensitiveCompare("deleted") == .orderedSame {
            return true
        }
        if name == "igneous" {
            return trimmed.caseInsensitiveCompare("mystery") == .orderedSame
                || trimmed.caseInsensitiveCompare("expired") == .orderedSame
        }
        return false
    }

    static func session(_ cookies: [HTTPCookie], now: Date = .now) -> Session? {
        var fields = [String: String]()
        var skFromPublicSite = false
        for cookie in cookies where cookie.expiresDate.map({ $0 > now }) ?? true {
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            switch cookie.name {
            case "ipb_member_id", "ipb_pass_hash", "sk":
                guard domain == Site.public.host || domain == LoginOrigin.url.host else { continue }
            case "igneous":
                guard domain == Site.private.host else { continue }
            default: continue
            }
            guard cookie.value.rangeOfCharacter(from: CharacterSet(charactersIn: ";\n\r")) == nil else { return nil }
            if isPlaceholder(cookie.value, for: cookie.name) { continue }
            if cookie.name == "sk" {
                // Prefer e-hentai.org's sk over forums.e-hentai.org without rejecting a valid login.
                if domain == Site.public.host || !skFromPublicSite {
                    fields["sk"] = cookie.value
                    if domain == Site.public.host { skFromPublicSite = true }
                }
                continue
            }
            if let previous = fields[cookie.name], previous != cookie.value { return nil }
            fields[cookie.name] = cookie.value
        }
        return try? Session.fromCookies(fields.map { "\($0.key)=\($0.value)" }.joined(separator: "; "))
    }
}

/// Use a normal WebKit profile dedicated to this app's sign-in sheet.
/// Reloads keep verification state. A fresh sign-in never inherits an earlier account.
@MainActor
enum LoginProfile {
    nonisolated private static let id = UUID(uuidString: "12B479B3-5C75-4435-AFA8-30AB9D85AA09")!
    private static var cleanup: Task<Void, Never>?

    static func prepare(proxy: String, identifier: UUID = id) async throws -> WKWebsiteDataStore {
        let route = try NetworkClient.parseProxy(proxy)
        await cleanup?.value
        try Task.checkCancellation()
        let store = WKWebsiteDataStore(forIdentifier: identifier)
        store.proxyConfigurations = route.map(NetworkClient.proxyConfigurations(for:)) ?? []
        // Also covers a previous login interrupted by force-quit.
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        try Task.checkCancellation()
        return store
    }

    static func clear(_ store: WKWebsiteDataStore) {
        cleanup = Task {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        }
    }
}

@MainActor @Observable
final class SiteLogin: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    private(set) var view: WKWebView?
    private(set) var host = LoginOrigin.url.host ?? ""
    private(set) var candidate: Session?
    private(set) var loading = true
    private(set) var challenge = false
    private(set) var failure: String?
    private var revision = 0

    func start(proxy: String) async {
        do {
            let store = try await LoginProfile.prepare(proxy: proxy)
            attach(store).load(URLRequest(url: LoginOrigin.url))
        } catch {
            if !Task.isCancelled {
                loading = false
                failure = error.userMessage
            }
        }
    }

    func attach(_ store: WKWebsiteDataStore) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = store
        let page = WKWebView(frame: .zero, configuration: config)
        view = page
        page.navigationDelegate = self
        page.uiDelegate = self
        store.httpCookieStore.add(self)
        return page
    }

    func reload() {
        guard let view else { return }
        failure = nil
        loading = true
        challenge = false
        candidate = nil
        revision += 1
        view.load(URLRequest(url: LoginOrigin.url, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    /// Manually snapshot cookies from the login webview when WebKit delays observer callbacks.
    func extractCookies() async -> Session? {
        guard let view else { return nil }
        let cookies = await view.configuration.websiteDataStore.httpCookieStore.allCookies()
        let parsed = LoginOrigin.session(cookies)
        if let parsed { candidate = parsed }
        return parsed
    }

    func stop() {
        guard let view else { return }
        revision += 1
        let store = view.configuration.websiteDataStore
        store.httpCookieStore.remove(self)
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.stopLoading()
        self.view = nil
        candidate = nil
        LoginProfile.clear(store)
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        guard let view, cookieStore === view.configuration.websiteDataStore.httpCookieStore else { return }
        revision += 1
        let current = revision
        cookieStore.getAllCookies { [weak self] cookies in
            guard let self, self.view != nil, current == self.revision else { return }
            self.candidate = LoginOrigin.session(cookies)
        }
    }

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil,
            let url = navigationAction.request.url, LoginOrigin.allows(url)
        {
            webView.load(navigationAction.request)
        }
        return nil
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        // Let WebKit handle the site's own verification subframes and blank form frames.
        if action.targetFrame?.isMainFrame == false { return decisionHandler(.allow) }
        if action.request.url?.absoluteString == "about:blank" { return decisionHandler(.allow) }
        decisionHandler(action.request.url.map(LoginOrigin.allows) == true ? .allow : .cancel)
    }

    func webView(
        _ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        guard response.isForMainFrame else { return decisionHandler(.allow) }
        if response.response.url?.absoluteString == "about:blank" { return decisionHandler(.allow) }
        guard let url = response.response.url, LoginOrigin.allows(url) else {
            fail("登录页跳转到了其他网站，已停止加载。")
            return decisionHandler(.cancel)
        }
        host = url.host ?? ""
        let http = response.response as? HTTPURLResponse
        challenge =
            http?.value(forHTTPHeaderField: "cf-mitigated")?.lowercased() == "challenge" || http?.statusCode == 403
        decisionHandler(.allow)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loading = true
        failure = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loading = false
        cookiesDidChange(in: webView.configuration.websiteDataStore.httpCookieStore)
    }

    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) {
        if !error.isCancellationError { fail("登录页加载失败，请检查网络或代理设置。") }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if !error.isCancellationError { fail("网页加载中断，请重新载入。") }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        fail("网页已关闭，请重新载入。")
    }

    private func fail(_ message: String) {
        loading = false
        challenge = false
        failure = message
    }
}
