import SwiftUI
import WebKit

struct SettingsView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openURL) private var openURL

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
    @State private var resetQuotaArmed = false

    private var prefs: Preferences { appState.preferences }
    private var session: Session { appState.session }

    var body: some View {
        List {
            // 1. Account & Image Quota
            Section("账号与站点") {
                accountHeaderRow

                if let err = appState.accountError, !err.isEmpty {
                    Text(err)
                        .font(.footnote)
                        .foregroundStyle(CatTheme.destructive)
                }

                if !session.connected {
                    HStack(spacing: 10) {
                        Button {
                            appState.showLoginSheet = true
                        } label: {
                            Text("网页登录")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(appState.accountBusy)

                        Button {
                            cookieInput = ""
                            showCookieSheet = true
                        } label: {
                            Text("导入 Cookie")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 36)
                        }
                        .buttonStyle(.bordered)
                        .disabled(appState.accountBusy)
                    }
                    .padding(.vertical, 4)
                }

                quotaRow
            }

            // 2. Appearance & Layout
            Section("外观") {
                VStack(alignment: .leading, spacing: 8) {
                    Text("界面主题")
                        .font(.body)
                    Picker("界面主题", selection: Binding(
                        get: { prefs.appearance },
                        set: { next in appState.updatePreferences { $0.appearance = next } }
                    )) {
                        ForEach(Appearance.allCases) { item in
                            Text(item.label).tag(item)
                        }
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 4)

                VStack(alignment: .leading, spacing: 8) {
                    Text("画廊列表布局")
                        .font(.body)
                    Picker("画廊列表布局", selection: Binding(
                        get: { prefs.compactCatalog },
                        set: { compact in appState.updatePreferences { $0.compactCatalog = compact } }
                    )) {
                        Text("封面网格").tag(false)
                        Text("详细列表").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(.vertical, 4)
            }

            // 3. Reading & Quality
            Section("阅读与画质") {
                Picker("默认阅读模式", selection: Binding(
                    get: { prefs.mode },
                    set: { m in appState.updatePreferences { $0.mode = m } }
                )) {
                    ForEach(ReadingMode.allCases) { mode in
                        Text(mode == .single ? "\(mode.label)（推荐）" : mode.label).tag(mode)
                    }
                }

                Picker("图片画质策略", selection: Binding(
                    get: { prefs.quality },
                    set: { q in appState.updatePreferences { $0.quality = q } }
                )) {
                    ForEach(PictureQuality.allCases) { q in
                        Text(q == .standard ? "\(q.label)（推荐）" : q.label).tag(q)
                    }
                }

                Picker("画面适配方式", selection: Binding(
                    get: { prefs.fit },
                    set: { f in appState.updatePreferences { $0.fit = f } }
                )) {
                    ForEach(FitMode.allCases) { f in
                        Text(f == .screen ? "\(f.label)（推荐）" : f.label).tag(f)
                    }
                }

                Picker("智能预读页数", selection: Binding(
                    get: { prefs.prefetch },
                    set: { v in appState.updatePreferences { $0.prefetch = v } }
                )) {
                    ForEach([0, 4, 8, 12, 15], id: \.self) { count in
                        Text(count == 0 ? "关闭预读" : (count == 12 ? "预读 12 页（推荐）" : "预读 \(count) 页"))
                            .tag(count)
                    }
                }

                Toggle("点击屏幕左右边缘翻页", isOn: Binding(
                    get: { prefs.tapZoneFlip },
                    set: { on in appState.updatePreferences { $0.tapZoneFlip = on } }
                ))

                Toggle("沉浸模式显示角标页码", isOn: Binding(
                    get: { prefs.showReaderStatus },
                    set: { on in appState.updatePreferences { $0.showReaderStatus = on } }
                ))
            }

            // 4. Network & Storage
            Section("网络与缓存") {
                Button {
                    proxyInput = prefs.proxy
                    showProxyAlert = true
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("自定义代理")
                                .foregroundStyle(CatTheme.inkPrimary)
                            Text(prefs.proxy.isEmpty ? "当前跟随系统网络 / VPN" : prefs.proxy)
                                .font(.caption)
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
                        Spacer()
                        Text(prefs.proxy.isEmpty ? "系统默认" : "已开启")
                            .font(.subheadline)
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }

                Picker("离线下载并发数", selection: Binding(
                    get: { prefs.downloadParallelism },
                    set: { v in appState.updatePreferences { $0.downloadParallelism = v } }
                )) {
                    ForEach([2, 4, 6, 8], id: \.self) { n in
                        Text(n == 6 ? "6 线程（推荐）" : "\(n) 线程").tag(n)
                    }
                }

                Toggle("仅在 Wi-Fi 下离线下载", isOn: Binding(
                    get: { prefs.wifiOnlyDownload },
                    set: { on in appState.updatePreferences { $0.wifiOnlyDownload = on } }
                ))

                Picker("列表与详情缓存时长", selection: Binding(
                    get: { prefs.metaMinutes },
                    set: { v in appState.updatePreferences { $0.metaMinutes = v } }
                )) {
                    ForEach([0, 5, 15, 30, 60, 120], id: \.self) { m in
                        Text(m == 0 ? "不缓存" : (m == 15 ? "15 分钟（推荐）" : "\(m) 分钟")).tag(m)
                    }
                }

                Picker("图片缓存上限", selection: Binding(
                    get: { prefs.cacheMb },
                    set: { v in appState.updatePreferences { $0.cacheMb = v } }
                )) {
                    ForEach([128, 256, 512, 1024, 2048], id: \.self) { mb in
                        Text(mb == 1024 ? "1024 MB（推荐）" : "\(mb) MB").tag(mb)
                    }
                }

                cacheMeterRow
            }

            // 5. Software Updates
            Section("软件更新") {
                Toggle("启动时自动检测更新", isOn: Binding(
                    get: { prefs.autoCheckUpdates },
                    set: { on in appState.updatePreferences { $0.autoCheckUpdates = on } }
                ))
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

                Button("恢复推荐默认设置") {
                    appState.resetRecommendedPreferences()
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(CatTheme.canvas)
        .navigationTitle("设置")
        .navigationBarTitleDisplayMode(.large)
        .onAppear {
            Task {
                await appState.refreshCacheSize()
                if session.connected && appState.quotaState.value == nil && !appState.quotaState.busy {
                    await appState.fetchImageQuota()
                }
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
            cookieImportSheet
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

    private var accountHeaderRow: some View {
        Button {
            if session.connected && !appState.accountBusy {
                showAccountSheet = true
            }
        } label: {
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
                    Text(session.connected ? "ID \(session.member)" : "未登录账号")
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
            .padding(.vertical, 4)
        }
        .buttonStyle(.plain)
        .disabled(!session.connected || appState.accountBusy)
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
                    resetQuotaArmed = false
                    Task { await appState.fetchImageQuota() }
                } label: {
                    if qState.busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(qState.busy)
                .accessibilityLabel("刷新图片配额")
            }

            let summary: String = {
                if qState.busy && q == nil { return "正在查询配额…" }
                if let q { return q.summary }
                if let err = qState.error { return err }
                return "点击右侧刷新按钮查询原图与图片配额"
            }()

            Text(summary)
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(qState.error != nil && q == nil ? CatTheme.destructive : CatTheme.inkSecondary)

            if let q, q.mode == "account", q.limit > 0 {
                let ratio = min(1.0, max(0.0, Double(q.used) / Double(q.limit)))
                ProgressView(value: ratio)
                    .tint(ratio > 0.85 ? CatTheme.destructive : CatTheme.accent)

                if q.used > 0 && q.resetCost > 0 {
                    HStack {
                        Spacer()
                        Button {
                            if resetQuotaArmed {
                                resetQuotaArmed = false
                                Task { await appState.resetImageQuota() }
                            } else {
                                resetQuotaArmed = true
                            }
                        } label: {
                            Text(resetQuotaArmed ? "再次点击确认消耗 \(q.resetCost) GP 重置" : "重置配额 (\(q.resetCost) GP)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(resetQuotaArmed ? CatTheme.destructive : CatTheme.accent)
                        }
                        .disabled(qState.busy)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private var cacheMeterRow: some View {
        let bytes = appState.cacheBytes
        let ceiling = Double(max(1, prefs.cacheMb)) * 1024.0 * 1024.0
        let ratio = min(1.0, max(0.0, Double(bytes ?? 0) / ceiling))
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("已占用缓存")
                        .font(.body)
                    Text("\(bytes.map(formatBytes) ?? "计算中…") / \(prefs.cacheMb) MB")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                Spacer()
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
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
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
                Spacer()
                Button(state.busy ? "检查中" : "检查更新") {
                    Task { await appState.checkUpdates(manual: true) }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(state.busy)
            }

            if let info, info.hasUpdate {
                if !info.releaseNotes.isEmpty {
                    Text(String(info.releaseNotes.prefix(360)))
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                Button("前往 GitHub 发布页查看") {
                    openURL(info.releaseURL)
                }
                .font(.footnote.weight(.semibold))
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
                        HStack {
                            Text("刷新里站通行证")
                            Spacer()
                            Text(session.privateReady ? "已就绪" : "点击获取")
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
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
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $cookieInput)
                        .font(.footnote.monospaced())
                        .frame(minHeight: 110)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("粘贴 Cookie 字符串")
                } footer: {
                    Text("需包含 ipb_member_id 与 ipb_pass_hash；如需访问里站可一并附上 igneous 与 sk。数据将安全加密保存在系统钥匙串中。")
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
                    .disabled(cookieInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || appState.accountBusy)
                }
            }
        }
        .presentationDetents([.medium])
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
