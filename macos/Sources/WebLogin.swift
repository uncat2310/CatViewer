import SwiftUI
import WebKit

struct WebLogin: View {
    let model: MacModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openSettings) private var openSettings
    @State private var login = SiteLogin()
    @State private var requestID = UUID()
    @State private var networkIssue = false
    @State private var canSaveUnverified = false
    @State private var slow = false
    @State private var notice: String?
    @State private var verifying = false
    @State private var saving = false
    @State private var retry = 0
    @State private var showCookieImport = false

    private var status: String {
        if saving { return "正在加密保存会话…" }
        if verifying { return "正在验证登录…" }
        if let error = notice ?? login.failure { return error }
        if slow { return "页面长时间未响应，可重新载入、检查网络设置或直接导入 Cookie。" }
        if login.challenge { return "请在上方完成站点验证，随后在同一窗口登录。" }
        if login.candidate != nil { return "已检测到登录凭证，正在自动保存，也可点右侧确认。" }
        return "完成站点登录后会自动保存；也可点击右下角「确认使用此会话」或「导入 Cookie」。"
    }

    private var isErrorStatus: Bool {
        !saving && !verifying && (notice != nil || login.failure != nil)
    }

    private func finish() {
        login.stop()
        model.account.endLogin(requestID)
        dismiss()
    }

    private var autoCheckKey: AutoCheck {
        let identity = login.candidate.map { "\($0.member)|\($0.hash)" }
        return AutoCheck(identity: identity, retry: retry)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button("取消", role: .cancel) { finish() }
                    .keyboardShortcut(.cancelAction).disabled(saving)
                Spacer()
                Label(login.host, systemImage: "globe").foregroundStyle(.secondary)
                Spacer()
                Button("导入 Cookie…") {
                    showCookieImport = true
                }
                .disabled(saving)
                Button("重新载入", systemImage: "arrow.clockwise") {
                    notice = nil
                    slow = false
                    networkIssue = false
                    canSaveUnverified = false
                    login.reload()
                }.disabled(verifying || saving || login.view == nil)
            }.padding(12)
            Divider().overlay {
                if login.loading || verifying || saving { ProgressView().progressViewStyle(.linear) }
            }
            if let view = login.view {
                LoginPage(view: view)
            } else {
                Color.clear.overlay {
                    if login.loading { ProgressView() }
                }
            }
            Divider()
            HStack(spacing: 10) {
                Text(status)
                    .font(.callout)
                    .foregroundStyle(isErrorStatus ? Color.red : Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if (networkIssue || login.failure != nil || slow) && !verifying && !saving {
                    Button("网络设置…") {
                        model.settingsPane = .network
                        finish()
                        openSettings()
                    }
                }
                if canSaveUnverified, let candidate = login.candidate, !verifying, !saving {
                    Button("直接保存") {
                        Task { await saveDirectly(candidate) }
                    }
                }
                if notice != nil && login.candidate != nil {
                    Button("重试验证") { retry += 1 }.disabled(verifying || saving)
                }
                Button("确认使用此会话") {
                    Task { await confirmCurrentSession() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(verifying || saving || login.view == nil)
            }.padding(12)
        }
        .frame(minWidth: 620, idealWidth: 820, minHeight: 480, idealHeight: 620)
        .interactiveDismissDisabled(saving)
        .sheet(isPresented: $showCookieImport) {
            CookieImportSheet(model: model) {
                finish()
            }
        }
        .task {
            let account = model.account
            guard account.beginLogin(requestID) else {
                account.activeLogin?.view?.window?.makeKeyAndOrderFront(nil)
                dismiss()
                return
            }
            account.activeLogin = login
            await login.start(proxy: model.preferences.proxy)
        }
        .task(id: login.loading || login.challenge) {
            slow = false
            guard login.loading || login.challenge else { return }
            try? await Task.sleep(for: .seconds(35))
            if !Task.isCancelled && login.candidate == nil { slow = true }
        }
        .onDisappear {
            login.stop()
            model.account.endLogin(requestID)
        }
        .task(id: autoCheckKey) {
            guard !saving, autoCheckKey.identity != nil, let candidate = login.candidate else {
                verifying = false
                return
            }
            await verifyAndSave(candidate, debounce: true)
        }
    }

    private func confirmCurrentSession() async {
        guard !verifying, !saving else { return }
        notice = nil
        canSaveUnverified = false
        guard let extracted = await login.extractCookies() else {
            notice = "尚未检测到有效登录会话，请先在上方网页中完成登录，或点击右上角「导入 Cookie」。"
            return
        }
        await verifyAndSave(extracted, debounce: false)
    }

    private func verifyAndSave(_ candidate: Session, debounce: Bool) async {
        networkIssue = false
        canSaveUnverified = false
        notice = nil
        verifying = true
        defer {
            verifying = false
            saving = false
        }
        do {
            if debounce { try await Task.sleep(for: .milliseconds(450)) }
            let latest = login.candidate ?? candidate
            guard latest.member == candidate.member && latest.hash == candidate.hash else { return }
            try await model.account.signIn(latest) {
                guard model.account.loginWindow == requestID else { throw CancellationError() }
                saving = true
            }
            finish()
        } catch {
            if !Task.isCancelled {
                notice = error.userMessage
                let issue = error.accessIssue
                networkIssue = issue == .network
                canSaveUnverified = issue == .challenge || issue == .network || issue == .other
            }
        }
    }

    private func saveDirectly(_ candidate: Session) async {
        guard !saving else { return }
        notice = nil
        saving = true
        defer { saving = false }
        do {
            try await model.account.saveWithoutProbe(candidate) {
                guard model.account.loginWindow == requestID else { throw CancellationError() }
            }
            finish()
        } catch {
            if !Task.isCancelled { notice = error.userMessage }
        }
    }

    private struct AutoCheck: Equatable {
        let identity: String?
        let retry: Int
    }
}

struct CookieImportSheet: View {
    let model: MacModel
    @Environment(\.dismiss) private var dismiss
    var onSuccess: (() -> Void)? = nil
    @State private var raw = ""
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var parsedFallback: Session?

    private var trimmed: String { raw.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            let status = Session.pasteStatus(raw)
            Text("导入 Cookie").font(.headline)
            Text(status.message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $raw)
                .privacySensitive()
                .autocorrectionDisabled()
                .font(.system(.callout, design: .monospaced))
                .frame(height: 112)
                .padding(4)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Color(nsColor: .separatorColor)) }
                .disabled(busy)
                .onChange(of: raw) {
                    errorMessage = nil
                    parsedFallback = nil
                }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(busy)
                if let fallback = parsedFallback {
                    Button("直接保存") {
                        Task { await saveDirect(fallback) }
                    }
                    .disabled(busy)
                }
                Button("保存并验证") {
                    Task { await submit() }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !status.valid)
            }
        }
        .padding(20)
        .frame(width: 440)
        .interactiveDismissDisabled(busy)
    }

    private func submit() async {
        guard !busy else { return }
        errorMessage = nil
        parsedFallback = nil
        let parsed: Session
        do {
            parsed = try Session.fromCookies(trimmed)
        } catch {
            errorMessage = error.userMessage
            return
        }
        busy = true
        defer { busy = false }
        do {
            try await model.account.signIn(parsed)
            dismiss()
            onSuccess?()
        } catch {
            errorMessage = error.userMessage
            let issue = error.accessIssue
            if issue == .challenge || issue == .network || issue == .other {
                parsedFallback = parsed
            }
        }
    }

    private func saveDirect(_ session: Session) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            try await model.account.saveWithoutProbe(session)
            dismiss()
            onSuccess?()
        } catch {
            errorMessage = error.userMessage
        }
    }
}

private struct LoginPage: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
