import SwiftUI

enum SettingsPane: Hashable {
    case general, reading, account, network, historySync
}

struct MacSettings: View {
    let model: MacModel

    var body: some View {
        @Bindable var model = model
        TabView(selection: $model.settingsPane) {
            GeneralSettings(model: model)
                .tabItem { Label("通用", systemImage: "gearshape") }
                .tag(SettingsPane.general)
            ReadingSettings(model: model)
                .tabItem { Label("阅读", systemImage: "book") }
                .tag(SettingsPane.reading)
            AccountSettings(model: model)
                .tabItem { Label("账号", systemImage: "person.crop.circle") }
                .tag(SettingsPane.account)
            NetworkSettings(model: model, proxy: model.preferences.proxy)
                .tabItem { Label("网络", systemImage: "network").help("网络与缓存") }
                .tag(SettingsPane.network)
            HistorySyncForm(sync: model.historySync, store: model.library, update: model.updateHistory)
                .tabItem { Label("同步", systemImage: "arrow.triangle.2.circlepath") }
                .tag(SettingsPane.historySync)
        }
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private enum SettingsMetrics {
    static let rowInset: CGFloat = 14
    static let pageInset: CGFloat = 20
}

struct SettingsContent<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            content
        }
        .labeledContentStyle(SettingsRowStyle())
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, SettingsMetrics.pageInset)
        .padding(.vertical, 16)
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Native macOS System Settings-style grouped card container with hairline border
/// and deterministic intrinsic height so the Settings window resizes cleanly per tab.
struct SettingsSection<Content: View>: View {
    var title: String? = nil
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, SettingsMetrics.rowInset)
            }
            VStack(alignment: .leading, spacing: 0) {
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.55 : 0.72),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        Color(nsColor: .separatorColor).opacity(contrast == .increased ? 0.8 : 0.45),
                        lineWidth: 0.5
                    )
            }
        }
    }
}

struct SettingsRow<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            .padding(.horizontal, SettingsMetrics.rowInset)
            .padding(.vertical, 9)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Divider().padding(.horizontal, SettingsMetrics.rowInset)
    }
}

private struct SettingsRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 12) {
            configuration.label
            Spacer(minLength: 0)
            configuration.content
        }
    }
}

/// A SwiftUI menu picker can shrink to the longest title even inside a
/// wider frame. Size the actual system button so both edges and hit areas match.
struct SettingsMenu: NSViewRepresentable {
    let title: String
    let options: [String]
    let selected: Binding<Int>
    static let width: CGFloat = 158

    init<Value: CaseIterable & Equatable>(_ title: String, selection: Binding<Value>, label: KeyPath<Value, String>) {
        self.init(title, values: Array(Value.allCases), selection: selection) { $0[keyPath: label] }
    }

    init<Value: Equatable>(_ title: String, values: [Value], selection: Binding<Value>, label: (Value) -> String) {
        self.title = title
        options = values.map(label)
        selected = Binding(
            get: { values.firstIndex(of: selection.wrappedValue) ?? 0 },
            set: { if values.indices.contains($0) { selection.wrappedValue = values[$0] } })
    }

    func makeCoordinator() -> Coordinator { Coordinator(selected) }
    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.addItems(withTitles: options)
        button.setAccessibilityLabel(title)
        button.target = context.coordinator
        button.action = #selector(Coordinator.choose(_:))
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.selection = selected
        button.selectItem(at: selected.wrappedValue)
        button.isEnabled = context.environment.isEnabled
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSPopUpButton, context: Context) -> CGSize? {
        CGSize(width: Self.width, height: nsView.fittingSize.height)
    }

    @MainActor final class Coordinator: NSObject {
        var selection: Binding<Int>
        init(_ selection: Binding<Int>) { self.selection = selection }
        @objc func choose(_ sender: NSPopUpButton) { selection.wrappedValue = sender.indexOfSelectedItem }
    }
}

extension SettingsMenu {
    var row: some View {
        SettingsRow {
            LabeledContent(title) { self }
        }
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var enabled: Bool

    var body: some View {
        LabeledContent(title) {
            Toggle(title, isOn: $enabled)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}

private struct ReadingSettings: View {
    let model: MacModel

    var body: some View {
        @Bindable var model = model
        SettingsContent {
            SettingsSection(title: "阅读与翻页") {
                SettingsMenu("默认阅读方式", selection: $model.preferences.mode, label: \.label).row
                SettingsDivider()
                SettingsMenu("分页显示", selection: $model.preferences.fit, label: \.label).row
                SettingsDivider()
                SettingsMenu("翻页效果", selection: $model.preferences.pageTurn, label: \.label).row
                SettingsDivider()
                SettingsRow {
                    SettingsSwitch(title: "点按页面左右边缘翻页", enabled: $model.preferences.tapZoneFlip)
                }
            }

            SettingsSection(title: "画质与预载") {
                SettingsRow {
                    LabeledContent {
                        SettingsMenu("在线画质", selection: $model.preferences.quality, label: \.label)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("在线画质")
                            Text(model.preferences.quality.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                SettingsDivider()
                NumberSetting(title: "预读页数", unit: "页", value: $model.preferences.prefetch, range: 0...15)
                SettingsDivider()
                NumberSetting(
                    title: "每个任务同时下载", unit: "页", value: $model.preferences.downloadParallelism, range: 1...8)
                SettingsDivider()
                SettingsRow {
                    SettingsSwitch(title: "仅通过 Wi-Fi 或有线网络下载", enabled: $model.preferences.wifiOnlyDownload)
                }
            }
        }
    }
}

private struct NumberSetting: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step = 1

    var body: some View {
        SettingsRow {
            LabeledContent(title) {
                HStack(spacing: 8) {
                    Text("\(value) \(unit)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Stepper(title, value: $value, in: range, step: step)
                        .labelsHidden()
                        .accessibilityValue("\(value) \(unit)")
                }
            }
        }
    }
}

private struct NetworkSettings: View {
    let model: MacModel
    @State var proxy: String
    @State private var status: String?
    @State private var statusIsError = false
    @State private var cache: Int64?
    @State private var clearing = false
    @State private var applying = false

    var body: some View {
        @Bindable var model = model
        SettingsContent {
            SettingsSection(title: "网络代理") {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            TextField("代理地址", text: $proxy, prompt: Text("http://127.0.0.1:7890"))
                                .labelsHidden()
                                .textFieldStyle(.roundedBorder)
                                .onSubmit(applyProxy)
                                .onChange(of: proxy) {
                                    status = nil
                                    statusIsError = false
                                }
                            Button("应用", action: applyProxy)
                                .disabled(!canApply)
                        }
                        .disabled(applying)
                        Text(
                            status ?? "登录、阅读与归档下载共用此代理。支持 HTTP / SOCKS5，留空使用系统网络。"
                        )
                        .font(.caption)
                        .foregroundStyle(statusIsError ? Color.red : Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            SettingsSection(title: "缓存策略") {
                NumberSetting(
                    title: "页面缓存上限", unit: "MB", value: $model.preferences.cacheMb, range: 64...2048, step: 64)
                SettingsDivider()
                NumberSetting(
                    title: "画廊缓存时间", unit: "分钟", value: $model.preferences.metaMinutes, range: 0...120, step: 5)
                SettingsDivider()
                SettingsRow {
                    LabeledContent {
                        HStack(spacing: 10) {
                            Text(
                                cache.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "计算中…"
                            )
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            Button(clearing ? "清理中…" : "清理缓存") {
                                clearing = true
                                Task {
                                    await model.repository.clearAllCache()
                                    cache = await model.repository.cacheBytes()
                                    clearing = false
                                }
                            }.disabled(clearing || cache == nil || cache == 0)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("缓存占用")
                            Text("清理时保留离线下载、阅读进度和收藏。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .onChange(of: model.preferences.proxy) { _, newValue in
            if !applying && proxy != newValue { proxy = newValue }
        }
        .task {
            let size = await model.repository.cacheBytes()
            if !Task.isCancelled && !clearing { cache = size }
        }
    }

    private var canApply: Bool {
        !applying && proxy.trimmingCharacters(in: .whitespacesAndNewlines) != model.preferences.proxy
    }

    private func applyProxy() {
        guard canApply else { return }
        let value = proxy.trimmingCharacters(in: .whitespacesAndNewlines)
        applying = true
        Task {
            defer { applying = false }
            do {
                try await model.network.applyProxy(value)
                model.preferences.proxy = value
                model.queue.archives.updateProxy(value)
                model.account.invalidateAccess()
                model.networkRevision += 1
                statusIsError = false
                status = "已更新网络设置"
            } catch {
                statusIsError = true
                status = error.userMessage
            }
        }
    }
}

struct AccountSettings: View {
    let model: MacModel
    @State private var busy = false
    @State private var confirm = false
    @State private var quota: ImageQuota?
    @State private var quotaError: String?
    @State private var checkingQuota = false
    @State private var quotaRetry = 0
    @State private var confirmReset = false
    @State private var webLogin = false
    @State private var cookieImport = false
    @State private var message: String?
    @State private var messageIsError = false
    @State private var expanded = false
    private var account: MacAccount { model.account }
    private var signedIn: Bool { model.session.connected && !account.loginExpired }
    private var privateReady: Bool { account.privateVerified || model.session.privateReady }
    private var visibleAccount: String? {
        guard model.settingsPane == .account, signedIn, model.ready else { return nil }
        return "\(model.networkRevision):\(model.sessionRevision):\(quotaRetry)"
    }

    var body: some View {
        SettingsContent {
            SettingsSection {
                SettingsRow {
                    HStack(spacing: 10) {
                        ZStack(alignment: .bottomTrailing) {
                            Image(systemName: signedIn ? "person.crop.circle.fill" : "person.crop.circle")
                                .font(.system(size: 30))
                                .foregroundStyle(signedIn ? Color.accentColor : Color.secondary)
                                .accessibilityHidden(true)
                            if model.session.connected {
                                Circle()
                                    .fill(account.loginExpired ? Color.red : privateReady ? Color.green : Color.orange)
                                    .frame(width: 9, height: 9)
                                    .overlay {
                                        Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                    }
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(
                                signedIn
                                    ? "ID \(model.session.member)"
                                    : account.loginExpired ? "登录已过期" : "登录账号"
                            )
                            .font(.headline)
                            .monospacedDigit()
                            if signedIn {
                                Text(privateReady ? "表站 · 里站已就绪" : "表站已登录 · 里站未就绪")
                                    .font(.caption)
                                    .foregroundStyle(privateReady ? Color.secondary : Color.orange)
                            } else {
                                Text(account.loginExpired ? "请重新登录以继续访问云端内容。" : "登录后可访问云端收藏与里站")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                        HStack(spacing: 8) {
                            if signedIn {
                                Button("切换账号…", action: showLogin)
                                    .disabled(account.saving || !model.ready)
                            } else {
                                Button(account.loginExpired ? "重新登录" : "网页登录", action: showLogin)
                                    .buttonStyle(.borderedProminent)
                                    .disabled(account.saving || !model.ready)
                                if !model.session.connected {
                                    Button("导入 Cookie…", action: openCookieImport)
                                        .disabled(account.saving || !model.ready)
                                }
                            }
                            if model.session.connected {
                                Button("退出登录…", role: .destructive) { confirm = true }
                                    .disabled(account.saving || !model.ready)
                            }
                        }
                    }
                }
                if !signedIn
                    && (account.restoreFailure != nil || account.offersPreviousLogin || model.session.connected)
                {
                    SettingsDivider()
                    signedOutFooterRow
                }
                SettingsDivider()
                SettingsRow { TagSettingsLink() }
            }

            if signedIn {
                accountDetails
            }

            if busy || message != nil {
                HStack(spacing: 8) {
                    if busy { ProgressView().controlSize(.small) }
                    if let message {
                        Text(message)
                            .font(.callout)
                            .foregroundStyle(messageIsError ? Color.red : Color.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.horizontal, SettingsMetrics.rowInset)
            }
        }
        .task(id: visibleAccount) { await loadQuota() }
        .sheet(isPresented: $webLogin) { WebLogin(model: model) }
        .sheet(isPresented: $cookieImport) { CookieImportSheet(model: model) }
        .alert("重置图片配额？", isPresented: $confirmReset, presenting: quota) { quote in
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                let account = model.session
                perform("已重置图片配额。") {
                    let latest = try await model.repository.quota(session: account)
                    quota = latest
                    guard account == model.session, Self.mayReset(quote, latest: latest) else {
                        throw CatError("配额或费用已变化，请核对后再试。")
                    }
                    quota = try await model.repository.resetQuota(session: account)
                }
            }
        } message: { quote in
            Text("将从当前账号扣除 \(quote.resetCost) GP，清零已用图片配额。")
        }
        .onChange(of: model.session.member) {
            quota = nil
            confirmReset = false
            message = nil
            messageIsError = false
        }
        .confirmationDialog("退出后会删除本机登录会话、暂停下载并清理在线缓存。", isPresented: $confirm) {
            Button("退出登录", role: .destructive) {
                perform("已退出登录") {
                    try await account.signOut()
                    quota = nil
                }
            }
        }
    }

    @ViewBuilder private var signedOutFooterRow: some View {
        if let failure = account.restoreFailure {
            SettingsRow {
                VStack(alignment: .leading, spacing: 8) {
                    Text(failure).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button("重试恢复") { perform(nil) { await account.restore(retry: true) } }
                            .disabled(busy || account.saving || !model.ready)
                        Spacer(minLength: 0)
                        if model.session.connected {
                            Button("导入 Cookie…", action: openCookieImport)
                                .disabled(account.saving || !model.ready)
                        }
                    }
                }
            }
        } else if account.offersPreviousLogin {
            SettingsRow {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("恢复旧版…") { perform("已恢复登录。") { try await account.restorePreviousLogin() } }
                            .disabled(busy || account.saving || !model.ready)
                        if model.session.connected {
                            Button("导入 Cookie…", action: openCookieImport)
                                .disabled(account.saving || !model.ready)
                        }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已有旧版或浏览器会话？")
                        Text("恢复旧版可能需要一次钥匙串授权。").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } else {
            SettingsRow {
                LabeledContent {
                    Button("导入 Cookie…") { openCookieImport() }
                        .disabled(account.saving || !model.ready)
                } label: {
                    Text("会话在本机加密保存并自动恢复")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func showLogin() {
        message = nil
        messageIsError = false
        webLogin = true
    }

    private func openCookieImport() {
        message = nil
        messageIsError = false
        cookieImport = true
    }

    @ViewBuilder private var accountDetails: some View {
        SettingsSection(title: "站点状态") {
            SettingsRow {
                LabeledContent("表站") {
                    let ok = account.publicVerified || quota?.mode == "account"
                    Text(ok ? "已验证" : "已保存登录")
                        .foregroundStyle(ok ? Color.green : Color.secondary)
                }
            }
            SettingsDivider()
            SettingsRow {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("里站") {
                        if account.checkingPrivate {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text("检查中…").foregroundStyle(.secondary)
                            }
                        } else if account.privateVerified {
                            Text("已验证").foregroundStyle(.green)
                        } else {
                            HStack(spacing: 8) {
                                if model.session.privateReady && account.privateFailure == nil {
                                    Text("已保存通行证").foregroundStyle(.secondary)
                                }
                                Button(account.privateFailure == nil ? "检查权限" : "重试") {
                                    checkPrivate(force: false)
                                }.disabled(busy || account.saving)
                            }
                        }
                    }
                    if let failure = account.privateFailure {
                        Text(failure)
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        SettingsSection(title: "图片配额") {
            SettingsRow {
                VStack(alignment: .leading, spacing: 8) {
                    LabeledContent("当前配额") {
                        HStack(spacing: 8) {
                            if checkingQuota { ProgressView().controlSize(.small) }
                            if let quota {
                                Text(
                                    quota.mode == "account" && quota.limit > 0
                                        ? "剩余 \(max(0, quota.limit - quota.used).formatted())"
                                        : quota.mode == "ip_unrestricted" ? "IP 配额不限" : quota.summary
                                )
                                .monospacedDigit()
                                .multilineTextAlignment(.trailing)
                                .foregroundStyle(.secondary)
                                .help(quota.summary)
                            }
                            Button("刷新图片配额", systemImage: "arrow.clockwise") { quotaRetry += 1 }
                                .labelStyle(.iconOnly)
                                .help("刷新图片配额")
                                .disabled(checkingQuota)
                        }
                    }
                    if let quota, quota.mode == "account", quota.limit > 0 {
                        ProgressView(value: min(max(Double(quota.used) / Double(quota.limit), 0), 1)) {
                            HStack {
                                Text("已使用 \(quota.used) / \(quota.limit)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if quota.used > 0 && quota.resetCost > 0 {
                                    Button("重置配额（\(quota.resetCost) GP）…") { confirmReset = true }
                                        .controlSize(.small)
                                        .disabled(checkingQuota || busy || account.saving)
                                }
                            }
                        }
                    }
                    if let quotaError {
                        Text(quotaError)
                            .font(.caption)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }

        SettingsSection {
            SettingsRow {
                DisclosureGroup("高级选项", isExpanded: $expanded) {
                    HStack(spacing: 8) {
                        Button("验证会话") {
                            perform(nil) {
                                try await account.verifyManually()
                                messageIsError = false
                                message = account.privateVerified ? "表站与里站会话均有效。" : "表站登录有效，里站暂时无法访问。"
                            }
                        }
                        Button("刷新里站通行证") { checkPrivate(force: true) }
                        Spacer(minLength: 0)
                        Button("导入 Cookie…") { openCookieImport() }
                    }
                    .padding(.top, 4)
                    .disabled(busy || account.checkingPrivate || account.saving)
                }.disclosureGroupStyle(FullRowDisclosureStyle())
            }
        }
    }

    private func checkPrivate(force: Bool) {
        perform(nil) { try await account.ensurePrivateAccess(force: force) }
    }

    private func loadQuota() async {
        guard visibleAccount != nil else {
            checkingQuota = false
            return
        }
        let attempted = model.session
        quotaError = nil
        checkingQuota = true
        defer { if !Task.isCancelled { checkingQuota = false } }
        do {
            let result = try await model.repository.quota(session: attempted)
            guard !Task.isCancelled, attempted.member == model.session.member else { return }
            quota = result
        } catch {
            guard !Task.isCancelled, !error.isCancellationError, attempted.member == model.session.member else {
                return
            }
            _ = await account.recover(error, site: .public, attempted: attempted)
            quotaError = error.userMessage
        }
    }

    static func mayReset(_ quote: ImageQuota, latest: ImageQuota) -> Bool {
        quote == latest && quote.mode == "account" && quote.limit > 0 && quote.used > 0 && quote.resetCost > 0
    }

    private func perform(_ success: String?, action: @escaping () async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        messageIsError = false
        Task {
            defer { busy = false }
            do {
                try await action()
                if let success { message = success }
            } catch {
                messageIsError = true
                message = error.userMessage
            }
        }
    }
}
