import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private enum PendingAccountAction {
        case relogin
        case importCookies
        case logout
    }

    @State private var showAccountSheet = false
    @State private var showCookieSheet = false
    @State private var pendingAccountAction: PendingAccountAction? = nil
    @State private var cookieInput = ""
    @State private var showProxyAlert = false
    @State private var proxyInput = ""
    @State private var showClearCacheAlert = false
    @State private var showLogoutAlert = false
    @State private var showRestoreAlert = false
    @State private var pendingReset: (session: Session, cost: Int)?

    private var prefs: Preferences { appState.preferences }
    private var session: Session { appState.session }

    var body: some View {
        List {
            // 1. Account & Image Quota
            Section("账号与站点") {
                VStack(alignment: .leading, spacing: 12) {
                    if session.connected {
                        Button { showAccountSheet = true } label: { accountHeaderRow }
                            .buttonStyle(.plain)
                            .disabled(appState.accountBusy)
                    } else {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 20) {
                                accountHeaderRow.fixedSize(horizontal: true, vertical: false)
                                Spacer(minLength: 0)
                                loginActions.fixedSize(horizontal: true, vertical: false)
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                accountHeaderRow
                                loginActions
                            }
                        }
                    }
                    if let err = appState.accountError, !err.isEmpty {
                        Text(err)
                            .font(.footnote)
                            .foregroundStyle(CatTheme.destructive)
                    }
                }
                .padding(.vertical, 6)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
                TagSettingsLink()
                NavigationLink {
                    HistorySyncForm(sync: appState.historySync, store: appState.libraryStore, update: appState.updateHistory)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("阅读记录同步")
                        Text(appState.historySync.message)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }

                quotaRow
            }

            // 2. Appearance & Layout
            Section("外观") {
                Picker("界面主题", selection: appState.preferenceBinding(\.appearance)) {
                    ForEach(Appearance.allCases) { item in
                        Text(item.label).tag(item)
                    }
                }

                Picker("画廊列表布局", selection: appState.preferenceBinding(\.compactCatalog)) {
                    Text("封面网格").tag(false)
                    Text("详细列表").tag(true)
                }

                Picker("列表浏览方式", selection: appState.preferenceBinding(\.continuousScroll)) {
                    Text("连续滚动").tag(true)
                    Text("传统分页").tag(false)
                }
            }

            // 3. Reading & Quality
            Section("阅读与画质") {
                Picker("默认阅读模式", selection: appState.preferenceBinding(\.mode)) {
                    ForEach(ReadingMode.allCases) { mode in
                        Text(mode == .single ? "\(mode.label)（推荐）" : mode.label).tag(mode)
                    }
                }

                Picker("图片画质", selection: appState.preferenceBinding(\.quality)) {
                    ForEach(PictureQuality.allCases) { q in
                        Text(q == .standard ? "\(q.label)（推荐）" : q.label).tag(q)
                    }
                }

                if prefs.mode != .scroll {
                    Picker("画面适配方式", selection: appState.preferenceBinding(\.fit)) {
                        ForEach(FitMode.allCases) { f in
                            Text(f == .screen ? "\(f.label)（推荐）" : f.label).tag(f)
                        }
                    }
                }

                Picker("预读页数", selection: appState.preferenceBinding(\.prefetch)) {
                    ForEach([0, 4, 8, 12, 15], id: \.self) { count in
                        Text(count == 0 ? "关闭预读" : (count == 12 ? "预读 12 页（推荐）" : "预读 \(count) 页"))
                            .tag(count)
                    }
                }

                if prefs.mode != .scroll {
                    Toggle("轻点左右边缘翻页", isOn: appState.preferenceBinding(\.tapZoneFlip))
                }
            }

            // 4. Network & Storage
            Section("网络与缓存") {
                Button {
                    proxyInput = prefs.proxy
                    showProxyAlert = true
                } label: {
                    LabeledContent {
                        Text(prefs.proxy.isEmpty ? "系统默认" : "已开启")
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自定义代理")
                                .foregroundStyle(CatTheme.inkPrimary)
                            Text(prefs.proxy.isEmpty ? "当前跟随系统网络 / VPN" : prefs.proxy)
                                .lineLimit(2).truncationMode(.middle)
                                .font(.caption)
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
                    }
                }

                Picker("同时下载数", selection: appState.preferenceBinding(\.downloadParallelism)) {
                    ForEach([2, 4, 6, 8], id: \.self) { n in
                        Text(n == 6 ? "6 线程（推荐）" : "\(n) 线程").tag(n)
                    }
                }

                Toggle("仅在 Wi-Fi 下离线下载", isOn: appState.preferenceBinding(\.wifiOnlyDownload))

                Picker("列表与详情缓存时长", selection: appState.preferenceBinding(\.metaMinutes)) {
                    ForEach([0, 5, 15, 30, 60, 120], id: \.self) { m in
                        Text(m == 0 ? "不缓存" : (m == 15 ? "15 分钟（推荐）" : "\(m) 分钟")).tag(m)
                    }
                }

                Picker("图片缓存上限", selection: appState.preferenceBinding(\.cacheMb)) {
                    ForEach([128, 256, 512, 1024, 2048], id: \.self) { mb in
                        Text(mb == 1024 ? "1024 MB（推荐）" : "\(mb) MB").tag(mb)
                    }
                }

                cacheMeterRow
            }

            // 5. Software Updates
            Section("软件更新") {
                Toggle("启动时检查更新", isOn: appState.preferenceBinding(\.autoCheckUpdates))
                updateRow
            }

            // 6. About
            Section("关于") {
                HStack(spacing: 12) {
                    BrandCatAvatar(size: 40, cornerRadius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CatViewer for iOS & iPadOS")
                            .font(.subheadline.weight(.semibold))
                        Text("v\(AppUpdater.currentVersion) · 纯 SwiftUI 原生客户端")
                            .font(.caption)
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }
                .padding(.vertical, 2)
                .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }

                Button("恢复推荐默认设置", role: .destructive) {
                    showRestoreAlert = true
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.defaultMinListRowHeight, 48)
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .scrollContentBackground(.hidden)
        .background(CatTheme.canvas)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .task {
            await appState.refreshCacheSize()
            if !Task.isCancelled && session.connected && appState.quotaState.value == nil && !appState.quotaState.busy {
                await appState.fetchImageQuota()
            }
        }
        .sheet(isPresented: $showAccountSheet, onDismiss: {
            guard let action = pendingAccountAction else { return }
            pendingAccountAction = nil
            switch action {
            case .relogin:
                Task {
                    await clearWebKitCookies()
                    appState.showLoginSheet = true
                }
            case .importCookies:
                cookieInput = ""
                showCookieSheet = true
            case .logout:
                showLogoutAlert = true
            }
        }) {
            accountManagementSheet
        }
        .sheet(isPresented: $showCookieSheet) {
            cookieImportSheet.onDisappear { cookieInput = "" }
        }
        .alert("恢复推荐默认设置？", isPresented: $showRestoreAlert) {
            Button("取消", role: .cancel) {}
            Button("恢复默认设置", role: .destructive) {
                appState.resetRecommendedPreferences()
            }
        } message: {
            Text("将重置阅读、画质、下载等偏好设置。当前站点、代理、画廊布局和书库位置会保留。")
        }
        .alert("自定义网络代理", isPresented: $showProxyAlert) {
            TextField("http://127.0.0.1:7890", text: $proxyInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("取消", role: .cancel) {}
            Button("保存") {
                Task { _ = await appState.saveProxy(proxyInput) }
            }
        } message: {
            Text("支持 http://主机:端口 或 socks5://主机:端口，留空则跟随系统代理或 VPN。")
        }
        .alert("清理临时缓存？", isPresented: $showClearCacheAlert) {
            Button("取消", role: .cancel) {}
            Button("清理", role: .destructive) {
                Task { await appState.clearCache() }
            }
        } message: {
            Text("将清理图片与列表缓存，不影响离线下载与本地收藏。")
        }
        .alert("退出当前账号？", isPresented: $showLogoutAlert) {
            Button("取消", role: .cancel) {}
            Button("退出登录", role: .destructive) {
                Task {
                    await clearWebKitCookies()
                    await appState.signOut()
                }
            }
        } message: {
            Text("将清除本机会话与列表缓存，已下载画廊与本地收藏不受影响。")
        }
    }

    // MARK: - Subviews

    private var loginActions: some View {
        let layout =
            dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(spacing: 10))
            : AnyLayout(HStackLayout(spacing: 10))
        return layout {
            Button {
                appState.showLoginSheet = true
            } label: {
                Text("网页登录")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)

            Button {
                cookieInput = ""
                showCookieSheet = true
            } label: {
                Text("导入 Cookie")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered)
        }
        .controlSize(.large)
        .disabled(appState.accountBusy)
    }

    private var accountHeaderRow: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                BrandCatAvatar(size: 46, cornerRadius: 12)
                if session.connected {
                    Circle()
                        .fill(session.privateReady ? CatTheme.success : CatTheme.warning)
                        .frame(width: 12, height: 12)
                        .overlay(Circle().strokeBorder(CatTheme.surface, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(session.connected ? "已登录" : "未登录账号")
                    .font(.headline)
                    .monospacedDigit()
                    .foregroundStyle(CatTheme.inkPrimary)
                Text(accountSubtitle)
                    .font(.caption)
                    .foregroundStyle(session.connected && !session.privateReady && !appState.accountBusy ? CatTheme.warning : CatTheme.inkSecondary)
            }
            Spacer()
            if appState.accountBusy {
                ProgressView()
            } else if session.connected {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CatTheme.inkSecondary)
            }
        }
        .contentShape(Rectangle())
    }

    private var accountSubtitle: String {
        if appState.accountBusy { return "正在验证站点会话…" }
        if !session.connected { return "登录后可访问里站与云端收藏" }
        return session.privateReady ? "表站 · 里站已解锁" : "表站已登录 · 里站未就绪"
    }

    private var quotaRow: some View {
        let qState = appState.quotaState
        let q = qState.value
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("图片配额")
                    .font(.body)
                if let q, q.mode != "account" {
                    StatusPill(
                        text: q.mode == "ip_unrestricted" ? "IP 无限制" : "IP 受限",
                        background: q.mode == "ip_unrestricted" ? CatTheme.successSoft : CatTheme.warningSoft,
                        foreground: q.mode == "ip_unrestricted" ? CatTheme.success : CatTheme.warning
                    )
                }
                Spacer()
                Button {
                    Task { await appState.fetchImageQuota() }
                } label: {
                    Group {
                        if qState.busy {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(qState.busy || appState.accountBusy)
                .accessibilityLabel("刷新图片配额")
            }

            let summary: String = {
                if qState.busy && q == nil { return "正在查询配额…" }
                if let q { return q.summary }
                return "点击刷新按钮查询图片配额"
            }()

            if let error = qState.error {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(CatTheme.destructive)
            } else {
                Text(summary)
                    .font(.subheadline)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            if let q, qState.error == nil, q.mode == "account", q.limit > 0 {
                let ratio = min(1.0, max(0.0, Double(q.used) / Double(q.limit)))
                ProgressView(value: ratio)
                    .tint(ratio > 0.85 ? CatTheme.destructive : CatTheme.accent)

                if q.used > 0 && q.resetCost > 0 {
                    Button("重置配额（\(q.resetCost) GP）") {
                        pendingReset = (session, q.resetCost)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .disabled(qState.busy || appState.accountBusy || !session.connected)
                }
            }
        }
        .padding(.vertical, 4)
        .alert(
            "重置图片配额？",
            isPresented: Binding(
                get: { pendingReset != nil },
                set: { if !$0 { pendingReset = nil } }
            ), presenting: pendingReset
        ) { quote in
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) {
                Task {
                    guard session == quote.session, !appState.accountBusy, !appState.quotaState.busy else { return }
                    await appState.fetchImageQuota()
                    guard session == quote.session, !appState.accountBusy, appState.quotaState.error == nil,
                        let latest = appState.quotaState.value, latest.mode == "account",
                        latest.used > 0, latest.resetCost == quote.cost
                    else {
                        appState.showToast("配额或费用已变化，或无法核实费用。未重置配额。")
                        return
                    }
                    await appState.resetImageQuota()
                }
            }
        } message: { quote in
            Text("将从当前账号扣除 \(quote.cost) GP，清零已用图片配额。")
        }
    }

    private var statusLayout: AnyLayout {
        dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
    }

    private var cacheMeterRow: some View {
        let bytes = appState.cacheBytes
        let ceiling = Double(max(1, prefs.cacheMb)) * 1024.0 * 1024.0
        let ratio = min(1.0, max(0.0, Double(bytes ?? 0) / ceiling))
        return VStack(alignment: .leading, spacing: 8) {
            statusLayout {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已占用缓存")
                        .font(.body)
                    Text("\(bytes.map(formatBytes) ?? "计算中…") / \(prefs.cacheMb) MB")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button("清理缓存") {
                    showClearCacheAlert = true
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            ProgressView(value: ratio)
                .tint(CatTheme.accent)
        }
        .padding(.vertical, 4)
    }

    private var updateRow: some View {
        let state = appState.updateState
        let info = state.value
        return VStack(alignment: .leading, spacing: 8) {
            statusLayout {
                VStack(alignment: .leading, spacing: 4) {
                    statusLayout {
                        Text("当前版本 v\(AppUpdater.currentVersion)")
                            .font(.body)
                            .monospacedDigit()
                        if let info, info.hasUpdate {
                            StatusPill(text: "新版 v\(info.latestVersion)", background: CatTheme.accentSoft, foreground: CatTheme.accent)
                        } else if info != nil && state.error == nil {
                            StatusPill(text: "已是最新", background: CatTheme.successSoft, foreground: CatTheme.success)
                        }
                    }

                    let desc: String = {
                        if state.busy { return "正在连接 GitHub 检查更新…" }
                        if let err = state.error { return err }
                        if let info, info.hasUpdate {
                            return info.ipaSize > 0
                                ? "发现新版本 v\(info.latestVersion) · \(formatBytes(info.ipaSize))"
                                : "发现新版本 v\(info.latestVersion)"
                        }
                        if info != nil { return "当前已是 GitHub 最新发布版本" }
                        return "支持自动检测 GitHub 新版本"
                    }()

                    Text(desc)
                        .font(.caption)
                        .foregroundStyle(state.error != nil ? CatTheme.destructive : CatTheme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(state.busy ? "检查中" : "检查更新") {
                    Task { await appState.checkUpdates(manual: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.busy)
            }

            if let info, info.hasUpdate {
                if !info.releaseNotes.isEmpty {
                    Text(verbatim: info.releaseNotes)
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                Link("前往 GitHub 发布页查看", destination: info.releaseURL)
                    .buttonStyle(.borderless)
            }
        }
        .padding(.vertical, 4)
    }

    private var accountManagementSheet: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 12) {
                        BrandCatAvatar(size: 44, cornerRadius: 12)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ID \(session.member)")
                                .font(.title3.weight(.semibold))
                                .monospacedDigit()
                            HStack(spacing: 6) {
                                StatusPill(text: "表站已登录", background: CatTheme.successSoft, foreground: CatTheme.success)
                                StatusPill(
                                    text: session.privateReady ? "里站已解锁" : "里站未就绪",
                                    background: session.privateReady ? CatTheme.successSoft : CatTheme.warningSoft,
                                    foreground: session.privateReady ? CatTheme.success : CatTheme.warning
                                )
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }

                Section {
                    Button {
                        showAccountSheet = false
                        Task { await appState.refreshPrivatePass() }
                    } label: {
                        LabeledContent("刷新里站通行证", value: session.privateReady ? "已就绪" : "点击获取")
                    }
                    Button("验证当前会话") {
                        showAccountSheet = false
                        Task { await appState.probeSession() }
                    }
                    Button("切换 / 重新登录") {
                        pendingAccountAction = .relogin
                        showAccountSheet = false
                    }
                    Button("导入 Cookie") {
                        pendingAccountAction = .importCookies
                        showAccountSheet = false
                    }
                }

                Section {
                    Button("退出当前账号", role: .destructive) {
                        pendingAccountAction = .logout
                        showAccountSheet = false
                    }
                }
            }
            .navigationTitle("账号管理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showAccountSheet = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var cookieImportSheet: some View {
        let status = Session.pasteStatus(cookieInput)
        return NavigationStack {
            Form {
                Section {
                    TextEditor(text: $cookieInput)
                        .privacySensitive()
                        .font(.footnote.monospaced())
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("粘贴整串 Cookie")
                } footer: {
                    Text(status.message)
                }
            }
            .navigationTitle("导入 Cookie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showCookieSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存并验证") {
                        let raw = cookieInput
                        showCookieSheet = false
                        Task { await appState.importSession(raw) }
                    }
                    .disabled(!status.valid || appState.accountBusy)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    @MainActor
    private func clearWebKitCookies() async {
        let store = WKWebsiteDataStore.default()
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        let ehRecords = records.filter {
            $0.displayName.contains("e-hentai") || $0.displayName.contains("exhentai")
        }
        if !ehRecords.isEmpty {
            await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: ehRecords)
        }
    }
}
