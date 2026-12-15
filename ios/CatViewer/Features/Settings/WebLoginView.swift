import SwiftUI
import WebKit

struct WebLoginView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss

    @State private var extractError = false
    @State private var isLoadingPage = true

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .foregroundStyle(CatTheme.accent)
                    Text("在下方页面完成登录后，点击底部「确认使用此会话」即可自动同步。")
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(CatTheme.canvas)

                if isLoadingPage {
                    ProgressView()
                        .progressViewStyle(.linear)
                        .tint(CatTheme.accent)
                }

                RestrictedLoginWebView(isLoading: $isLoadingPage)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if extractError {
                    Text("尚未检测到有效登录会话，请先在网页中完成登录。")
                        .font(.footnote)
                        .foregroundStyle(CatTheme.destructive)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                }

                Divider()

                Button {
                    extractAndImportCookies()
                } label: {
                    Text(appState.accountBusy ? "正在验证会话…" : "确认使用此会话")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .frame(height: 46)
                }
                .buttonStyle(.borderedProminent)
                .disabled(appState.accountBusy)
                .padding(14)
                .background(CatTheme.surface)
            }
            .navigationTitle("站点登录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func extractAndImportCookies() {
        extractError = false
        WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
            let allowedDomains = ["e-hentai.org", "exhentai.org"]
            let relevant = cookies.filter { cookie in
                let domain = cookie.domain.lowercased()
                return allowedDomains.contains { domain == $0 || domain.hasSuffix(".\($0)") }
            }
            let pairs = relevant.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
            Task { @MainActor in
                if (try? Session.fromCookies(pairs, pasted: false)) == nil {
                    extractError = true
                } else {
                    await appState.importSession(pairs, pasted: false)
                }
            }
        }
    }
}

private struct RestrictedLoginWebView: UIViewRepresentable {
    @Binding var isLoading: Bool

    private static let loginURL = URL(string: "https://forums.e-hentai.org/index.php?act=Login&CODE=00")!
    private static let allowedHosts: Set<String> = ["e-hentai.org", "forums.e-hentai.org", "exhentai.org"]

    func makeCoordinator() -> Coordinator {
        Coordinator(isLoading: $isLoading)
    }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.load(URLRequest(url: Self.loginURL))
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        @Binding var isLoading: Bool

        init(isLoading: Binding<Bool>) {
            _isLoading = isLoading
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
        ) {
            guard navigationAction.targetFrame?.isMainFrame ?? true else {
                decisionHandler(.allow)
                return
            }
            if let url = navigationAction.request.url, Self.isAllowed(url) {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            isLoading = true
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            isLoading = false
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            isLoading = false
        }

        private static func isAllowed(_ url: URL) -> Bool {
            guard url.scheme?.lowercased() == "https",
                  (url.port == nil || url.port == 443),
                  url.user == nil, url.password == nil,
                  let host = url.host?.lowercased()
            else { return false }
            return RestrictedLoginWebView.allowedHosts.contains(host)
        }
    }
}
