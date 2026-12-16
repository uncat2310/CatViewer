import SwiftUI

private enum Destination: Hashable {
    case feed(Channel)
    case favorites, history, downloads, files
    var title: String {
        switch self {
        case .feed(let channel): channel.label
        case .favorites: "本地收藏"
        case .history: "阅读历史"
        case .downloads: "下载"
        case .files: "最近打开"
        }
    }

    var icon: String {
        switch self {
        case .feed(.latest): "clock"
        case .feed(.popular): "flame"
        case .feed(.watched): "eye"
        case .feed(.top): "chart.bar"
        case .feed(.cloud): "icloud"
        case .favorites: "heart"
        case .history: "clock.arrow.circlepath"
        case .downloads: "arrow.down.circle"
        case .files: "folder"
        }
    }
}

private struct FeedKey: Equatable {
    let destination: Destination
    let url: URL
    let revision: Int
    let network: Int
}

struct CatalogFailure {
    let message: String
    let issue: AccessIssue

    init(_ error: Error, site: Site, publicVerified: Bool) {
        if error.accessIssue == .loginRequired && site == .private && publicVerified {
            message = "账号已登录，但里站暂时无法访问。"
            issue = .privateDenied
        } else {
            message = error.userMessage
            issue = error.accessIssue
        }
    }
}

extension Channel {
    var requiresAccount: Bool { self == .cloud || self == .watched }
}

extension CatalogRequest {
    var requiresAccount: Bool { site == .private || channel.requiresAccount }
}

struct CatalogView: View {
    let model: MacModel
    #if DEBUG
        var onTileAppear: ((Gallery) -> Void)?
    #endif
    @Environment(\.openWindow) private var open
    @Environment(\.openSettings) private var openSettings
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var destination: Destination? = .history
    @State private var restoredShelf = false
    @AppStorage("catviewer.lastShelf") private var lastShelf: Shelf = .history
    @State private var search = ""
    @State private var request = CatalogRequest(site: .public)
    @State private var pages = CatalogPages()
    @State private var backStack: [Location] = []
    @State private var appendTask: Task<Void, Never>?
    @State private var appendError: CatalogFailure?
    @State private var scrollReset = 0
    @State private var scrolledPastTop = false
    @State private var clearingHistory = false
    @State private var editing: Gallery?
    @State private var removing: Gallery?
    @State private var archiving: Gallery?
    @State private var removingKeys = Set<String>()

    private struct Location {
        let place: Destination
        let search: String
        let request: CatalogRequest
        let page: Int
        let url: URL?
        let selected: Gallery?
    }

    private var catalog: Catalog? { pages.catalog }
    @State private var revision = 0
    @State private var forced = false
    @State private var displayedFreshKey: FeedKey?
    @State private var cursor: URL?
    @State private var targetPage = 1
    @State private var page = 1
    @State private var busy = false
    @State private var failure: CatalogFailure?
    @State private var webLogin = false
    @State private var afterLogin: (gallery: Gallery, member: String)?
    @State private var selected: Gallery?
    @State private var inspecting = false
    @State private var tableSelection: Gallery.ID?
    @State private var filter = false
    @State private var local = [Gallery]()
    @State private var layout = CatalogLayoutPreference()

    private var place: Destination { destination ?? .history }
    private var online: Bool { if case .feed = place { true } else { false } }
    private var key: FeedKey {
        FeedKey(
            destination: place, url: cursor ?? request.url(), revision: revision,
            network: model.networkRevision)
    }
    private var hasItems: Bool { online ? catalog?.galleries.isEmpty == false : !local.isEmpty }

    private var items: [Gallery] {
        if !online { return Array(local.dropFirst(max(0, page - 1) * 60).prefix(60)) }
        return catalog?.galleries ?? []
    }

    private var signedIn: Bool { model.session.connected && !model.loginExpired }
    private var needsLogin: Bool { online && request.requiresAccount && !signedIn }

    private var searchPrompt: String {
        switch place {
        case .favorites, .history: "搜索标题、分类或语言"
        case .files: "搜索文件名"
        case .downloads: "搜索下载"
        case .feed(.cloud): "搜索云端收藏或粘贴链接"
        case .feed: "搜索画廊或粘贴链接"
        }
    }

    var body: some View {
        NavigationSplitView {
            List(
                selection: Binding(
                    get: { destination },
                    set: { new in
                        if let new, new != place {
                            backStack.removeAll()
                            select(new)
                            if !signedIn, case .feed(let channel) = new, channel.requiresAccount { showLogin() }
                        }
                    })
            ) {
                Section("书库") {
                    row(.history)
                    row(.files)
                    row(.favorites)
                    row(.feed(.cloud))
                    row(.downloads, badge: model.queue.active)
                }
                Section("发现") {
                    ForEach(Channel.browseChannels) { channel in row(.feed(channel)) }
                }
            }
            .allowsWindowActivationEvents()
            .navigationSplitViewColumnWidth(min: 156, ideal: 188, max: 260)
            .safeAreaInset(edge: .top, spacing: 0) {
                if !usesToolbarSitePicker {
                    siteOptions.padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 4)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                AccountButton(
                    connected: signedIn,
                    privateReady: model.privateVerified || model.session.privateReady,
                    settings: { showSettings(.account) },
                    action: showAccount
                )
                .padding(.horizontal, 10).padding(.vertical, 6)
            }
        } detail: {
            catalogPage
                .navigationTitle(place.title)
                .searchable(
                    text: Binding(
                        get: { search },
                        set: { value in
                            if !online && search != value { page = 1 }
                            search = value
                        }
                    ), prompt: Text(searchPrompt)
                )
                .onSubmit(of: .search) { if online || galleryAddress(search) != nil { submit(search) } }
                .toolbar { tools }
                .stableInspector(isPresented: $inspecting) {
                    if let selected {
                        Inspector(
                            model: model,
                            gallery: online
                                ? selected
                                : selected.libraryDisplay(
                                    model.tagPalette.values(for: model.session)),
                            search: scopedSearch,
                            showDownloads: { select(.downloads) },
                            favoriteChanged: favoriteChanged,
                            loginToFavorite: { book in
                                afterLogin = (book, model.session.member)
                                showLogin()
                            }
                        )
                        .id(selected.key).inspectorColumnWidth(min: 280, ideal: 338, max: 480)
                    }
                }
        }
        .onAppear {
            request.site = model.preferences.site
            guard !restoredShelf else { return }
            restoredShelf = true
            switch lastShelf {
            case .history: break
            case .local: select(.favorites)
            case .cloud:
                if model.session.connected { select(.feed(.cloud)) }
            }
        }
        .onChange(of: destination) {
            switch place {
            case .history:
                lastShelf = .history
            case .favorites: lastShelf = .local
            case .feed(.cloud): lastShelf = .cloud
            default: break
            }
        }
        .task(id: destination) {
            if place == .feed(.cloud) { model.syncHistory() }
            guard place == .history else { return }
            model.syncHistory()
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { model.syncHistory() }
        }
        .onDisappear { cancelAppend() }
        .onChange(of: model.preferences.site) {
            guard online else { return }
            request.site = model.preferences.site
            request.folder = nil
            backStack.removeAll()
            if place == .feed(.top), !needsLogin, !busy, failure == nil, catalog != nil {
                cancelAppend()
                closeInspector()
                pages.rerouteRanking(to: request.site)
            } else {
                reset()
            }
        }
        .onChange(of: model.networkRevision) {
            backStack.removeAll()
            editing = nil
            removing = nil
            archiving = nil
            reset(showFirstPage: false)
        }
        .onChange(of: model.sessionRevision) {
            // A new login for the same account can resume the failed cursor
            // without dropping loaded pages, scroll position, or the inspector.
            guard online, signedIn, !busy else { return }
            if appendError != nil {
                appendNext(retry: true)
            } else if failure != nil || (catalog == nil && request.requiresAccount) {
                reload()
            }
        }
        .onChange(of: model.preferences.continuousScroll) {
            cancelAppend()
            if online && !model.preferences.continuousScroll && pages.boundaries.count > 1 {
                go(to: page)
            }
        }
        .onChange(of: search) {
            if online && search.isEmpty && !request.query.isEmpty {
                request.query = ""
                reset()
            }
        }
        .task(id: key) { [key] in await fetch(key) }
        .task(id: "\(place.title)-\(model.session.cacheKey)") {
            if place == .history || place == .favorites {
                await model.tagPalette.load(session: model.session, repository: model.repository)
            }
        }
        .task(id: localKey) { await updateLocal() }
        .task(id: place == .history ? items.filter { $0.cover.isEmpty || $0.category.isEmpty }.map(\.url) : []) {
            guard place == .history else { return }
            await model.historySync.repair(
                items, store: model.library, repository: model.repository,
                session: model.session, minutes: model.preferences.metaMinutes, update: model.updateHistory)
        }
        .sheet(isPresented: $webLogin, onDismiss: finishLogin) { WebLogin(model: model) }
        .sheet(item: $editing) { CloudEditor(model: model, gallery: $0, changed: favoriteChanged) }
        .sheet(item: $archiving) { ArchiveSheet(model: model, gallery: $0, archiveURL: nil) }
        .alert("清空阅读历史？", isPresented: $clearingHistory) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                model.clearHistory()
                reset()
            }
        } message: {
            Text("清空操作会同步到已连接的设备，保留收藏和离线下载。")
        }
        .alert(
            "移出云端收藏？",
            isPresented: Binding(
                get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { gallery in
            Button("移出", role: .destructive) { removeFavorite(gallery) }
            Button("取消", role: .cancel) {}
        } message: { gallery in
            Text("《\(gallery.title)》的云端收藏和备注将从所有设备移除。本地收藏和下载不受影响。")
        }
    }

    private var localKey: String {
        guard place == .favorites || place == .history else { return "" }
        return "\(place.title)|\(search)|\(model.libraryRevision)|\(model.tagPalette.revision)|\(model.session.member)"
    }

    private func updateLocal() async {
        guard place == .favorites || place == .history else { return }
        let entries = model.entries
        let colors = model.tagPalette.values(for: model.session)
        let history = place == .history
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let work = Task.detached(priority: .userInitiated) {
            var matches = [LibraryEntry]()
            for entry in entries.values where history ? entry.page > 0 : entry.favorite {
                if Task.isCancelled { return [Gallery]() }
                if term.isEmpty || entry.gallery.matchesLibrarySearch(term) { matches.append(entry) }
            }
            matches.sort { $0.timestamp > $1.timestamp }
            return matches.map { $0.gallery.libraryDisplay(colors) }
        }
        let result = await withTaskCancellationHandler {
            await work.value
        } onCancel: {
            work.cancel()
        }
        guard !Task.isCancelled else { return }
        local = result
        page = min(page, localPageCount)
    }

    private func row(_ value: Destination, badge: Int = 0) -> some View {
        // Applying a badge outside the tag can lose this row's selection value in a macOS List.
        Label(value.title, systemImage: value.icon)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .badge(badge)
            .tag(value)
    }

    private var catalogPage: some View {
        ZStack {
            content.transition(.opacity)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: place)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: scrollIdentity)
    }

    @ViewBuilder private var content: some View {
        if place == .downloads {
            DownloadsView(model: model, query: search, onDetail: inspect)
        } else if place == .files {
            recentFiles
        } else if needsLogin && !hasItems && failure == nil {
            ContentUnavailableView {
                Label(model.loginExpired ? "登录已过期" : "需要登录", systemImage: "person.crop.circle")
            } description: {
                Text(request.channel.requiresAccount ? "登录后可查看云端收藏和关注。" : "登录后可验证里站权限，也可以先浏览表站。")
            } actions: {
                Button(model.loginExpired ? "重新登录" : "登录", action: showLogin).buttonStyle(.borderedProminent)
                if request.site == .private && !request.channel.requiresAccount { switchSiteButton }
            }
        } else {
            VStack(spacing: 0) {
                if place == .feed(.cloud) {
                    cloudOptions
                } else if place == .feed(.top) {
                    if #unavailable(macOS 26) {
                        rankingOptions.controlSize(.large).frame(maxWidth: 276).padding(.vertical, 10)
                    }
                } else if place == .feed(.latest) && request.query.isEmpty && pages.basePage == 1 {
                    ResumeGallery(model: model) { read($0) }
                }
                if let failure { recovery(failure) }
                if !hasItems {
                    if busy {
                        ProgressView(loadingTitle).frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if failure == nil {
                        if place == .history && search.isEmpty {
                            startReading
                        } else {
                            ContentUnavailableView(search.isEmpty ? "暂无内容" : "没有找到匹配的画廊", systemImage: place.icon)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        Spacer()
                    }
                } else {
                    CatalogLayouts(layout: layout, grid: grid, table: table)
                        .id(scrollIdentity)
                }
                if let appendError { recovery(appendError, appending: true) }
            }
            .overlay(alignment: floatingPagerAlignment) {
                if shouldShowFloatingPager {
                    floatingPager
                        .padding(.horizontal, CatalogLayout.inset)
                        .padding(.bottom, 16)
                }
            }
        }
    }

    private var cloudOptions: some View {
        HStack(spacing: 12) {
            CloudFoldersBar(
                folders: catalog?.folders ?? [], selected: request.folder,
                select: { slot in
                    guard request.folder != slot else { return }
                    request.folder = slot
                    reset()
                }, repository: model.repository, session: model.session,
                orderChanged: { model.syncHistory(700) }, renamed: { pages.renameFolder($0) }
            ).id(model.session.cacheKey)
            Picker(
                "排序方式",
                selection: Binding(
                    get: { request.sortByPosted },
                    set: { posted in
                        request.sortByPosted = posted
                        reset()
                    })
            ) {
                Text("最近收藏").tag(false)
                Text("最新发布").tag(true)
            }.labelsHidden().fixedSize()
        }.padding(.horizontal, CatalogLayout.inset).padding(.vertical, 12)
    }

    // The tab picker keeps the site switch visible even when the window toolbar overflows.
    private var usesToolbarSitePicker: Bool {
        #if compiler(>=6.4)
            if #available(macOS 27, *) { return false }
        #endif
        if #available(macOS 26, *) { return true }
        return false
    }

    @ViewBuilder private var siteOptions: some View {
        @Bindable var model = model
        let sites = CatalogSegments(
            title: "站点", values: Site.allCases, selection: $model.preferences.site, label: \.label)
        #if compiler(>=6.4)
            if #available(macOS 27, *) {
                sites.pickerStyle(.tabs).controlSize(.extraLarge)
            } else {
                sites.pickerStyle(.segmented)
            }
        #else
            sites.pickerStyle(.segmented)
        #endif
    }

    private var loadingTitle: String {
        if place == .feed(.top), let period = ToplistPeriod.all.first(where: { $0.code == request.toplist }) {
            return "正在加载\(period.label)…"
        }
        return "正在加载\(place.title)…"
    }

    private var rankingOptions: some View {
        CatalogSegments(
            title: "榜单周期", values: ToplistPeriod.all.map(\.code),
            selection: Binding(
                get: { request.toplist },
                set: { code in
                    guard code != request.toplist else { return }
                    request.toplist = code
                    reset()
                }), label: { code in ToplistPeriod.all.first { $0.code == code }?.label ?? code }
        )
        .pickerStyle(.segmented)
    }

    private func showAccount() {
        if signedIn { showSettings(.account) } else { showLogin() }
    }

    private func finishLogin() {
        defer { afterLogin = nil }
        guard signedIn, let pending = afterLogin,
            pending.member.isEmpty || pending.member == model.session.member
        else { return }
        editing = pending.gallery
    }

    private func showLogin() {
        webLogin = true
    }

    private func showSettings(_ pane: SettingsPane) {
        model.settingsPane = pane
        openSettings()
    }

    private var switchSiteButton: some View {
        Button("切换到表站") { model.preferences.site = .public }
    }

    private func catalogFailure(_ error: Error) -> CatalogFailure {
        CatalogFailure(error, site: request.site, publicVerified: model.account.publicVerified)
    }

    private func recovery(_ problem: CatalogFailure, appending: Bool = false) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Label(problem.message, systemImage: "exclamationmark.triangle").fixedSize()
                recoveryButtons(problem, appending: appending)
            }
            VStack(spacing: 8) {
                Label(problem.message, systemImage: "exclamationmark.triangle")
                    .fixedSize(horizontal: false, vertical: true)
                recoveryButtons(problem, appending: appending)
            }
        }.padding(12)
    }

    private func recoveryButtons(_ problem: CatalogFailure, appending: Bool) -> some View {
        HStack {
            if problem.issue != .loginRequired {
                Button(appending ? "重试加载下一页" : "重试") {
                    if appending { appendNext(retry: true) } else { reload() }
                }
            }
            switch problem.issue {
            case .loginRequired:
                Button(model.session.connected ? "重新登录" : "登录", action: showLogin)
                    .buttonStyle(.borderedProminent)
            case .challenge:
                Button("登录验证…", action: showLogin)
            case .privateDenied:
                if request.site == .private { switchSiteButton }
                Button("账号设置") { showSettings(.account) }
            case .network:
                Button("网络设置") { showSettings(.network) }
            case .quota:
                if signedIn { Button("账号设置") { showSettings(.account) } }
            case .other:
                EmptyView()
            }
        }
    }

    private var startReading: some View {
        VStack(spacing: 20) {
            VStack(spacing: 8) {
                Image(nsImage: NSApplication.shared.applicationIconImage)
                    .resizable().frame(width: 88, height: 88).accessibilityHidden(true)
                Text("开始阅读").font(.title.bold())
            }
            VStack(spacing: 0) {
                if let file = model.recentFiles.first {
                    WelcomeAction(title: "继续阅读", icon: "book", detail: file.lastPathComponent) {
                        open(value: Book.file(file))
                    }
                    Divider()
                }
                WelcomeAction(title: "打开文件或文件夹…", icon: "folder", detail: "也可直接拖入图片、文件夹、CBZ 或 ZIP", shortcut: "⌘O") {
                    openFiles(open)
                }
                Divider()
                WelcomeAction(title: "浏览在线画廊", icon: "photo.on.rectangle", detail: "查看最新发布的作品") {
                    select(.feed(.latest))
                }
                if model.recentFiles.isEmpty {
                    Divider()
                    if signedIn {
                        WelcomeAction(title: "云端收藏", icon: "icloud", detail: "查看账号中的收藏夹") {
                            select(.feed(.cloud))
                        }
                    } else {
                        WelcomeAction(
                            title: "登录账号", icon: "person.crop.circle", detail: "登录后可查看云端收藏和关注", action: showAccount)
                    }
                }
            }
        }.frame(maxWidth: 360).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        if !backStack.isEmpty {
            ToolbarItem(placement: .navigation) {
                Button("返回", systemImage: "chevron.backward", action: goBack)
                    .keyboardShortcut("[").help("返回上一次搜索或书库 (⌘[)")
            }
        }
        // The toolbar supplies the glass and tracking lens for its segmented controls.
        if #available(macOS 26, *) {
            if place == .feed(.top) {
                ToolbarItem(placement: .principal) { rankingOptions }
            }
            if usesToolbarSitePicker { ToolbarItem { siteOptions } }
        }
        ToolbarItem {
            Button("打开", systemImage: "folder") { openFiles(open) }.help("打开文件或文件夹 (⌘O)")
        }
        if place == .history && !local.isEmpty {
            ToolbarItem {
                Button("清空阅读历史…", systemImage: "trash") { clearingHistory = true }
                    .help("清空所有画廊的阅读历史")
            }
        }
        if online {
            ToolbarItem {
                Button("刷新", systemImage: "arrow.clockwise", action: reload)
                    .keyboardShortcut("r").disabled(busy)
            }
            if place != .feed(.cloud) {
                ToolbarItem {
                    SavedSearchButton(current: SavedSearch(filterDraft.query, request.exclude)) { saved in
                        var next = request
                        if next.channel != .watched { next.channel = .latest }
                        next.query = saved.query
                        next.exclude = saved.exclude
                        select(.feed(next.channel), using: next)
                    }
                }
                ToolbarItem {
                    Button(
                        "筛选",
                        systemImage: request.hasFilters
                            ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease"
                    ) {
                        filter.toggle()
                    }.popover(isPresented: $filter) {
                        CatalogFilters(request: filterDraft) { value in
                            filter = false
                            select(.feed(value.channel), using: value)
                        }
                    }
                }
            }
        }
        if place != .downloads && place != .files && (online || hasItems || selected != nil) {
            ToolbarItem {
                CatalogLayoutButton(layout: layout)
            }
        }
        if selected != nil || online || ((place != .downloads && place != .files) && hasItems) {
            ToolbarItem {
                Button(inspecting ? "隐藏详情" : "显示详情", systemImage: "sidebar.right") { inspecting.toggle() }
                    .disabled(selected == nil).keyboardShortcut("i")
            }
        }
    }

    private var filterDraft: CatalogRequest {
        var draft = request
        if galleryAddress(search) == nil { draft.query = search }
        return draft
    }

    private var recentFiles: some View {
        let files = model.recentFiles.filter {
            search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search)
        }
        return List(files, id: \.self) { file in
            Button {
                open(value: Book.file(file))
            } label: {
                HStack(spacing: 12) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.path))
                        .resizable().frame(width: 36, height: 36)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(file.lastPathComponent).font(.headline).lineLimit(1)
                        Text(file.deletingLastPathComponent().path).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    let page = UserDefaults.standard.integer(forKey: "page." + sha256Hex(file.path))
                    if page > 0 { Text("第 \(page) 页").monospacedDigit().foregroundStyle(.secondary) }
                }.padding(.vertical, 6).contentShape(Rectangle())
            }.buttonStyle(.plain)
                .contextMenu {
                    Button("打开") { open(value: Book.file(file)) }
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                }
        }
        .overlay {
            if files.isEmpty {
                ContentUnavailableView {
                    Label("没有最近打开的文件", systemImage: "folder")
                } actions: {
                    Button("打开文件或文件夹…") { openFiles(open) }
                }
            }
        }
    }

    private var gridTopInset: CGFloat {
        if place == .feed(.cloud) { return 0 }
        if #unavailable(macOS 26), place == .feed(.top) { return 0 }
        return CatalogLayout.inset
    }

    private var grid: some View {
        let values = items
        return ScrollView {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 168, maximum: 224), spacing: 16)], alignment: .leading,
                spacing: 20
            ) {
                ForEach(values.indices.lazy.map { ($0, values[$0]) }, id: \.1.id) { index, gallery in
                    GalleryTile(
                        model: model,
                        gallery: gallery, selected: selected?.key == gallery.key
                    )
                    .equatable()
                    #if DEBUG
                        .onAppear { onTileAppear?(gallery) }
                    #endif
                    .galleryActivation(select: { inspect(gallery) }, read: { read(gallery) })
                    .contextMenu { actions(gallery) }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { inspect(gallery) }
                    .accessibilityAction(named: "阅读") { read(gallery) }
                    .id(index)
                }
            }.scrollTargetLayout()
                .padding(.horizontal, CatalogLayout.inset)
                .padding(.top, gridTopInset)
                .padding(.bottom, shouldShowFloatingPager ? 72 : CatalogLayout.inset)
        }
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.25) { indices in
            guard !layout.listMode, let first = indices.min(), let last = indices.max() else { return }
            visibleItems(first: first, last: last, count: values.count)
        }
        // A new feed gets new visibility targets even if the previous feed had the same row indices.
        .modifier(CatalogGridViewport(inspecting: inspecting))
    }

    private var scrollIdentity: String {
        let source = online ? catalog?.url.absoluteString ?? "" : "\(place.title)-\(page)"
        return "\(source)#\(scrollReset)"
    }

    private func visibleItems(first: Int, last: Int, count: Int) {
        if online, model.preferences.continuousScroll, count > 0, !busy {
            let visible = pages.page(at: first)
            if page != visible { page = visible }
            if last >= count - 5 { appendNext() }
        }
        if first >= 4 && !scrolledPastTop {
            scrolledPastTop = true
        } else if first <= 1 && scrolledPastTop && page <= 1 {
            scrolledPastTop = false
        }
    }

    private var table: some View {
        let values = items
        return Table(values, selection: $tableSelection) {
            TableColumn("画廊") { g in
                HStack {
                    Cover(model: model, gallery: g, pixels: 128).frame(width: 38, height: 50)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(g.title).lineLimit(2, reservesSpace: true).help(g.title)
                        if let tags = g.catalogTags, !tags.isEmpty {
                            ListTags(tags: tags)
                        } else {
                            GalleryHighlights(gallery: g).frame(minHeight: 17)
                        }
                    }
                }.frame(minHeight: 56).padding(.vertical, 4)
            }
            TableColumn("分类") { g in
                HStack(spacing: 5) {
                    CategoryDot(gallery: g)
                    Text(g.categoryLabel)
                }
            }.width(80)
            TableColumn("页数") { g in Text("\(g.pages)").monospacedDigit() }.width(56)
            TableColumn("进度") { g in
                let page = model.entries[g.key]?.page ?? 0
                Text(page > 0 ? "\(page)" : "—").monospacedDigit()
                    .accessibilityLabel(page > 0 ? "第 \(page) 页" : "未读")
            }.width(54)
        }
        .contentMargins(.bottom, shouldShowFloatingPager ? 64 : 0, for: .scrollContent)
        .onScrollGeometryChange(for: Range<Int>.self) { geometry in
            let count = values.count
            guard count > 0, geometry.contentSize.height > 0 else { return 0..<0 }
            let height = geometry.contentSize.height / CGFloat(count)
            let start = max(0, Int(geometry.visibleRect.minY / height))
            let end = max(start, Int((geometry.visibleRect.maxY / height).rounded(.up)))
            return start..<end
        } action: { _, range in
            if layout.listMode && !range.isEmpty {
                visibleItems(first: range.lowerBound, last: range.upperBound - 1, count: values.count)
            }
        }
        .onChange(of: tableSelection) {
            if layout.listMode, let g = values.first(where: { $0.key == tableSelection }) { inspect(g) }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let g = values.first(where: { ids.contains($0.key) }) { actions(g) }
        } primaryAction: { ids in
            if let g = values.first(where: { ids.contains($0.key) }) { read(g) }
        }
    }

    private var localPageCount: Int { max(1, (local.count + 59) / 60) }

    private var shouldShowFloatingPager: Bool {
        if online {
            return hasItems || page > 1 || catalog?.previous != nil || pages.next != nil
        }
        return local.count > 60 || page > 1 || scrolledPastTop
    }

    private var floatingPagerAlignment: Alignment {
        (online && model.preferences.continuousScroll) ? .bottomTrailing : .bottom
    }

    private var floatingPager: some View {
        let hasPrevious = online ? catalog?.previous != nil || (page > 1 && pages.known[page - 1] != nil) : page > 1
        let hasNext = online ? pages.next != nil || (page > 0 && pages.known[page + 1] != nil) : local.count > page * 60
        let hasLast = online ? catalog?.last != nil : local.count > 60
        let showHome = scrolledPastTop || page != 1
        return FloatingCatalogPager(
            page: page,
            count: online ? items.count : local.count,
            continuousScroll: model.preferences.continuousScroll,
            online: online,
            busy: busy || appendTask != nil,
            hasPrevious: hasPrevious,
            hasNext: hasNext,
            hasLast: hasLast,
            showReturnHome: showHome,
            maximumJumpPage: online ? nil : localPageCount,
            onMove: { step in navigate(step) },
            onGoHome: returnToFirstPageTop,
            onGoLast: { go(to: online ? 0 : localPageCount) },
            onJump: go,
            onLoadNext: online ? { appendNext(retry: true) } : nil,
            onToggleContinuous: online ? { model.preferences.continuousScroll = $0 } : nil
        )
    }

    private func returnToFirstPageTop() {
        scrolledPastTop = false
        if online && pages.basePage == 1 {
            page = 1
            scrollReset += 1
        } else if !online && page == 1 {
            scrollReset += 1
        } else {
            go(to: 1)
        }
    }

    @ViewBuilder private func actions(_ g: Gallery) -> some View {
        if g.pages > 0 {
            Button("阅读") { read(g) }
            if (model.entries[g.key]?.page ?? 0) > 1 {
                Button("从第 1 页开始读") { read(g, start: 1) }
            }
        }
        Button("显示详情") { inspect(g) }
        Button(model.entries[g.key]?.favorite == true ? "取消本地收藏" : "加入本地收藏") { model.toggle(g) }
        if place == .history { Button("清除阅读进度") { model.forget(g) } }
        if signedIn {
            Button(place == .feed(.cloud) ? "更改收藏夹与备注…" : "云端收藏…") { editing = g }
                .disabled(removingKeys.contains(g.key))
            if place == .feed(.cloud) {
                Button("移出云端收藏…", role: .destructive) { removing = g }
                    .disabled(removingKeys.contains(g.key))
            }
        }
        Divider()
        if g.pages > 0 && !model.queue.complete(g.key) {
            Button("离线下载") { model.enqueue(g) }
                .disabled(model.queue.busy(g.key) || model.queue.locked(g.key))
        }
        Button("官方归档…") { archiving = g }
        if let url = galleryAddress(g.url) {
            Divider()
            Button("复制链接") { g.copyLink() }
            ShareLink(item: url)
            Link("在浏览器中打开", destination: url)
        }
    }

    private func removeFavorite(_ gallery: Gallery) {
        let session = model.session
        guard session.connected, removingKeys.insert(gallery.key).inserted else { return }
        Task {
            defer { removingKeys.remove(gallery.key) }
            do {
                try await model.repository.updateFavorite(gallery: gallery, slot: nil, note: "", session: session)
                guard model.session.member == session.member else { return }
                favoriteChanged(gallery, nil)
            } catch {
                if model.session.member == session.member { model.message = error.userMessage }
            }
        }
    }

    private func favoriteChanged(_ gallery: Gallery, _ slot: Int?) {
        model.cloudRevision += 1
        guard place == .feed(.cloud) else { return }
        cancelAppend()
        if pages.remove(gallery, from: request.folder, newSlot: slot) {
            if selected?.key == gallery.key { closeInspector() }
            if catalog?.galleries.isEmpty == true && (pages.next != nil || page != 1) {
                reset()
                return
            }
        }
        if busy || !request.query.isEmpty { reload() }
    }

    private func read(_ g: Gallery, start: Int? = nil) {
        guard g.pages > 0 else {
            inspect(g)
            return
        }
        open(value: Book.gallery(g, offline: model.queue.complete(g.key), start: start))
    }

    private func inspect(_ g: Gallery) {
        if inspecting && selected == g { return }
        selected = g
        if !inspecting { inspecting = true }
        tableSelection = g.key
    }

    private func closeInspector() {
        inspecting = false
        selected = nil
        tableSelection = nil
    }

    private func reset(showFirstPage: Bool = true) {
        cancelAppend()
        busy = online && !needsLogin
        scrolledPastTop = false
        revision += 1
        cursor = nil
        page = 1
        targetPage = 1
        pages = CatalogPages()
        if showFirstPage, busy, request.channel != .cloud, request.channel != .watched,
            request.site == .public || model.privateVerified,
            let hit = model.repository.cachedCatalog(url: request.url(), session: model.session)
        {
            pages.show(hit, page: 1, site: request.site)
            displayedFreshKey = key
            busy = false
        }
        forced = false
        failure = nil
        closeInspector()
    }

    private func select(_ new: Destination, using next: CatalogRequest? = nil, showFirstPage: Bool = true) {
        destination = new
        local = []
        search = next?.query ?? ""
        if case .feed(let channel) = new {
            request = next ?? CatalogRequest(site: model.preferences.site, channel: channel)
        }
        reset(showFirstPage: showFirstPage)
    }

    private func scopedSearch(_ query: String) {
        backStack.append(
            Location(
                place: place, search: search, request: request, page: page,
                url: pages.known[page] ?? catalog?.url, selected: selected))
        let site = model.preferences.site
        select(.feed(.latest), using: CatalogRequest(site: site, query: query))
    }

    private func goBack() {
        guard let location = backStack.popLast() else { return }
        select(location.place, using: location.request, showFirstPage: location.page == 1)
        search = location.search
        if online {
            cursor = location.url
            targetPage = location.page
        } else {
            page = location.page
        }
        if let gallery = location.selected { inspect(gallery) }
    }

    private func submit(_ text: String) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = galleryAddress(value) {
            search = online ? request.query : ""
            inspect(Gallery(url: url.absoluteString, title: "画廊详情"))
        } else if place == .feed(.latest) || place == .feed(.cloud) || place == .feed(.watched) {
            request.query = value
            search = value
            reset()
        } else {
            select(.feed(.latest), using: CatalogRequest(site: model.preferences.site, query: value))
        }
    }

    private func navigate(_ step: Int) {
        if !online {
            go(to: page + step)
            return
        }
        if page > 0 && pages.known[page + step] != nil {
            go(to: page + step)
            return
        }
        guard let url = step > 0 ? pages.next : catalog?.previous else { return }
        load(url, page: page > 0 ? max(0, page + step) : 0)
    }

    private func go(to target: Int) {
        if !online {
            page = min(max(1, target), localPageCount)
            scrolledPastTop = false
            closeInspector()
        } else if target > 0 {
            load(target == 1 ? request.url() : pages.known[target], page: target)
        } else if let last = catalog?.last {
            load(last, page: 0)
        }
    }

    private func load(_ url: URL?, page: Int) {
        cancelAppend()
        scrolledPastTop = false
        cursor = url
        targetPage = page
        forced = false
        revision += 1
        closeInspector()
    }

    private func reload() {
        cancelAppend()
        if failure == nil, let catalog {
            cursor = pages.known[page] ?? catalog.url
            targetPage = page
        }
        forced = true
        revision += 1
    }

    private func cancelAppend() {
        appendTask?.cancel()
        appendTask = nil
        appendError = nil
    }

    private func appendNext(retry: Bool = false) {
        guard model.preferences.continuousScroll, online, !busy, failure == nil,
            appendTask == nil, retry || appendError == nil, let url = pages.next
        else { return }
        let token = key
        appendError = nil
        appendTask = Task {
            defer { if !Task.isCancelled { appendTask = nil } }
            do {
                // Overlapping pages can add no rows, so no new visibility event will fire.
                var cursor = url
                for _ in 0..<3 {
                    let target = cursor
                    let value = try await withCatalogSession(token) { session, renewed in
                        try await model.repository.catalog(
                            url: target, session: session, metaMinutes: model.preferences.metaMinutes,
                            fresh: retry || renewed)
                    }
                    guard !Task.isCancelled, token == key else { return }
                    let count = catalog?.galleries.count
                    guard pages.append(value), count == catalog?.galleries.count, let next = pages.next else { return }
                    cursor = next
                }
            } catch {
                if !Task.isCancelled, token == key { appendError = catalogFailure(error) }
            }
        }
    }

    /// A pass renewal can complete during a public request. Keep a valid response
    /// for this account and cursor, but never apply one from a different account.
    private func withCatalogSession<Value: Sendable>(
        _ token: FeedKey, operation: (Session, Bool) async throws -> Value
    ) async throws -> Value {
        try Task.checkCancellation()
        guard token == key else { throw CancellationError() }
        return try await model.readWithAccess(on: request.site) { session, renewed in
            guard token == key else { throw CancellationError() }
            return try await operation(session, renewed)
        }
    }

    private func fetch(_ token: FeedKey) async {
        guard !Task.isCancelled, token == key else { return }
        // reset() has already rendered this exact fresh snapshot. Do not publish it twice.
        if !forced, displayedFreshKey == token, catalog != nil { return }
        guard online, !needsLogin else {
            busy = false
            return
        }
        busy = true
        failure = nil
        defer {
            if !Task.isCancelled && token == key {
                busy = false
            }
        }
        do {
            let minutes = model.preferences.metaMinutes
            try await withCatalogSession(token) { session, renewed in
                let value: Catalog
                var visited: [Int: URL]?
                if cursor == nil && targetPage > 1 {
                    let path = try await pages.resolve(target: targetPage, base: request.url()) { url in
                        try await model.repository.catalog(
                            url: url, session: session, metaMinutes: minutes, fresh: renewed)
                    }
                    value = path.0
                    visited = path.1
                } else {
                    var revalidate = false
                    if !forced, !renewed,
                        let hit = await model.repository.catalogSnapshot(
                            url: token.url, session: session, metaMinutes: minutes
                        )
                    {
                        guard !Task.isCancelled, token == key, session.member == model.session.member else { return }
                        pages.show(hit.catalog, page: targetPage, site: request.site)
                        page = targetPage
                        revalidate = !hit.fresh
                        if !revalidate && place != .feed(.cloud) && place != .feed(.watched) { return }
                    }
                    value = try await model.repository.catalog(
                        url: token.url, session: session,
                        metaMinutes: minutes,
                        fresh: forced || renewed || revalidate || place == .feed(.cloud)
                            || (place == .feed(.watched) && targetPage == 1))
                }
                guard !Task.isCancelled, token == key, session.member == model.session.member else { return }
                pages.show(value, page: targetPage, visited: visited, site: request.site)
                page = targetPage
                forced = false
            }
        } catch {
            if !Task.isCancelled, token == key { failure = catalogFailure(error) }
        }
    }
}

@MainActor @Observable
private final class CatalogLayoutPreference {
    var listMode = UserDefaults.standard.bool(forKey: "listMode") {
        didSet { UserDefaults.standard.set(listMode, forKey: "listMode") }
    }
}

private struct CatalogLayoutButton: View {
    let layout: CatalogLayoutPreference

    var body: some View {
        let label = layout.listMode ? "切换为封面网格" : "切换为详细列表"
        Button(label, systemImage: layout.listMode ? "square.grid.2x2" : "list.bullet") {
            layout.listMode.toggle()
        }
        .help(label)
    }
}

// Observe the preference here, so toggling it doesn't rebuild the split view and its toolbar.
// Preserve each scroll position only for the current feed, and only after both have been used.
private struct CatalogLayouts<Grid: View, Rows: View>: View {
    let layout: CatalogLayoutPreference
    let grid: Grid
    let table: Rows
    @State private var seenGrid = false
    @State private var seenTable = false

    var body: some View {
        let list = layout.listMode
        GeometryReader { viewport in
            // Keep the scroll views attached. A zero opacity view is detached by AppKit,
            // which can force the entire table to be laid out again on the next switch.
            ZStack {
                if !list || seenGrid {
                    grid.offset(x: list ? -viewport.size.width : 0)
                        .allowsHitTesting(!list).accessibilityHidden(list)
                        .onAppear { seenGrid = true }
                }
                if list || seenTable {
                    table.offset(x: list ? 0 : viewport.size.width)
                        .allowsHitTesting(list).accessibilityHidden(!list)
                        .onAppear { seenTable = true }
                }
            }
            .animation(nil, value: list)
        }
        .clipped()
    }
}

/// A native inspector animates the split view by proposing a different width
/// every frame. Keep the scroll view alive and clip it at the moving divider;
/// only give the adaptive grid the final width, never the intermediate columns.
struct CatalogGridViewport: ViewModifier {
    let inspecting: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var settled: Sample?
    @State private var expandedWidth: CGFloat?

    private struct Sample: Equatable {
        let inspecting: Bool
        let width: CGFloat
    }

    func body(content: Content) -> some View {
        GeometryReader { viewport in
            let sample = Sample(inspecting: inspecting, width: viewport.size.width)
            let closing = !inspecting && settled?.inspecting == true
            let stable = closing ? expandedWidth ?? settled?.width : settled?.width
            content
                .frame(width: reduceMotion ? sample.width : stable ?? sample.width)
                .task(id: sample) {
                    guard sample.width > 0 else { return }
                    if let settled, !reduceMotion {
                        // A toggle can arrive before the first resize notification.
                        if sample.width == settled.width && sample.inspecting != settled.inspecting { return }
                        try? await Task.sleep(for: .milliseconds(65))
                    }
                    guard !Task.isCancelled else { return }
                    if !inspecting { expandedWidth = sample.width }
                    settled = sample
                }
        }
        .clipped()
    }
}

private struct ResumeGallery: View {
    let model: MacModel
    @State private var latest: Gallery?
    let resume: (Gallery) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let latest, let entry = model.entries[latest.key], entry.page > 0 {
                Button {
                    resume(latest)
                } label: {
                    HStack(spacing: 8) {
                        Label("继续阅读", systemImage: "book").foregroundStyle(.tint).fixedSize()
                        Text(latest.title).lineLimit(1)
                        Spacer(minLength: 0)
                        Text("第 \(entry.page) 页").monospacedDigit().foregroundStyle(.secondary).fixedSize()
                    }.padding(.horizontal, CatalogLayout.inset).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .task(id: model.libraryRevision) {
            let entries = model.entries
            let gallery = await Task.detached {
                entries.values.lazy.filter { $0.page > 0 }.max { $0.timestamp < $1.timestamp }?.gallery
            }.value
            if !Task.isCancelled { latest = gallery }
        }
    }
}

extension View {
    /// Keep single selection off the system double-click timeout.
    func galleryActivation(select: @escaping () -> Void, read: @escaping () -> Void) -> some View {
        onTapGesture(perform: select)
            .simultaneousGesture(TapGesture(count: 2).onEnded { read() })
    }
}

struct CategoryDot: View {
    let gallery: Gallery

    private var tint: Color {
        switch gallery.category.lowercased() {
        case "doujinshi": .red
        case "manga": .orange
        case "artist cg": .yellow
        case "game cg": .green
        case "western": .mint
        case "non-h": .cyan
        case "image set": .blue
        case "cosplay": .purple
        case "asian porn": .pink
        default: .gray
        }
    }

    var body: some View {
        if !gallery.category.isEmpty {
            Circle().fill(tint).frame(width: 7, height: 7)
                .help("画廊分类 · \(gallery.categoryLabel)")
                .accessibilityHidden(true)
        }
    }
}

private struct ListTags: View {
    let tags: [CatalogTag]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tags.prefix(4), id: \.key) { item in
                let paint = item.color.map(TagPaint.init)
                Text(item.label)
                    .lineLimit(1)
                    .foregroundStyle(paint?.foreground ?? .primary)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(paint?.background ?? Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
                    .layoutPriority(paint == nil ? 0 : 1)
            }
            if tags.count > 4 {
                Text("+\(tags.count - 4)").foregroundStyle(.secondary).fixedSize()
            }
        }
        .font(.caption)
        .help(tags.map { "\($0.label) · \($0.key)" }.joined(separator: "\n"))
    }
}

private struct GalleryTile: View, Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.model === rhs.model && lhs.selected == rhs.selected && lhs.gallery == rhs.gallery
    }

    let model: MacModel
    let gallery: Gallery
    let selected: Bool
    private var matches: [CatalogTag] { gallery.catalogTags ?? [] }
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Cover(model: model, gallery: gallery)
                .aspectRatio(0.73, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    if gallery.highlights?.isEmpty == false {
                        GalleryHighlights(gallery: gallery)
                            .padding(4)
                            .background(.regularMaterial, in: Capsule())
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(
                            Color.accentColor.opacity(selected ? 1 : hovering ? 0.55 : 0), lineWidth: selected ? 3 : 1.5
                        )
                }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(gallery.title).font(.headline).lineLimit(2, reservesSpace: true)
                Spacer(minLength: 0)
                if model.entries[gallery.key]?.favorite == true {
                    Image(systemName: "heart.fill").foregroundStyle(.tint).accessibilityLabel("已收藏")
                }
                if model.queue.complete(gallery.key) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.secondary).accessibilityLabel("已下载")
                }
            }
            HStack(spacing: 5) {
                CategoryDot(gallery: gallery)
                Text(metadata(gallery)).lineLimit(1).font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .help(
            ([gallery.title] + matches.filter { $0.color != nil }.map { "\($0.label) · \($0.key)" })
                .joined(separator: "\n")
        )
        .onHover { active in
            hovering = active
        }
    }

    private func metadata(_ g: Gallery) -> String {
        let page = model.entries[g.key]?.page ?? 0
        return [
            g.categoryLabel, g.languageLabel, g.rating.isEmpty ? "" : "★ " + g.rating,
            g.pages == 0 ? "" : (page > 0 ? "\(page) / \(g.pages) 页" : "\(g.pages) 页"),
        ]
        .filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

struct Cover: View {
    let model: MacModel
    let gallery: Gallery
    var pixels: CGFloat = 520
    var localOnly = false
    var allowRetry = false
    @State private var failed = false
    @State private var retry = 0
    @State private var loaded: (key: String, image: NSImage)?

    var body: some View {
        let key = "\(gallery.key)|\(gallery.cover)|\(pixels)"
        let display =
            (loaded?.key == key ? loaded?.image : nil)
            ?? model.covers.cachedCover(urlString: gallery.cover, maxPixelSize: pixels)
        Rectangle().fill(.quaternary).overlay {
            if let image = display {
                Image(nsImage: image).resizable().scaledToFill()
            } else if failed && allowRetry {
                Button("重试封面", systemImage: "arrow.clockwise") { retry += 1 }.labelStyle(.iconOnly)
            } else {
                Image(systemName: "book.closed").font(.title).foregroundStyle(.secondary)
            }
        }.clipShape(RoundedRectangle(cornerRadius: pixels <= 160 ? 6 : 12))
            .contentShape(Rectangle())
            .allowsHitTesting(allowRetry && failed)
            .onChange(of: model.sessionRevision) { if failed { retry += 1 } }
            .background {
                if display == nil {
                    Color.clear.task(id: "\(key)|\(model.networkRevision)|\(retry)") {
                        await load(key: key)
                    }
                }
            }
    }

    private func load(key: String) async {
        failed = false
        if let record = model.queue.records[gallery.key] {
            let file = model.files.pageFileURL(gallery: gallery, page: 1, quality: record.quality)
            let size = pixels
            let offlineKey = "offline:\(record.id):\(record.addedAt):\(Int(size))"
            if let cached = model.covers.memoryImage(for: offlineKey) {
                loaded = (key, cached)
                return
            }
            let result = await Task.detached { ImageCache.downsample(fileURL: file, maxPixelSize: size) }.value
            guard !Task.isCancelled else { return }
            if let result {
                model.covers.storeMemory(result, for: offlineKey)
                loaded = (key, result)
                return
            }
        }
        if !localOnly && !gallery.cover.isEmpty {
            let result = await model.covers.loadCover(
                urlString: gallery.cover, maxPixelSize: pixels, network: model.network, session: model.session)
            if !Task.isCancelled {
                if let result { loaded = (key, result) } else { failed = true }
            }
        }
    }
}

private struct WelcomeAction: View {
    let title: String
    let icon: String
    let detail: String
    var shortcut: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.title2).foregroundStyle(.tint).frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline)
                    Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut).foregroundStyle(.secondary)
                } else {
                    Image(systemName: "chevron.right").font(.callout).foregroundStyle(.secondary)
                }
            }.padding(12).contentShape(Rectangle())
        }.buttonStyle(SidebarActionStyle())
    }
}

private struct SidebarActionStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                .quaternary.opacity(configuration.isPressed ? 1 : hovering ? 0.6 : 0),
                in: RoundedRectangle(cornerRadius: 8)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct AccountButton: View {
    let connected: Bool
    var privateReady: Bool = false
    var settings: (() -> Void)? = nil
    let action: () -> Void

    private var title: String {
        guard connected else { return "登录账号" }
        return "已登录"
    }

    var body: some View {
        HStack(spacing: 0) {
            Button(action: action) {
                HStack(spacing: 8) {
                    ZStack(alignment: .bottomTrailing) {
                        Image(systemName: connected ? "person.crop.circle.fill" : "person.crop.circle")
                            .font(.title2).foregroundStyle(.tint)
                        if connected {
                            Circle()
                                .fill(privateReady ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                                .overlay {
                                    Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.5)
                                }
                        }
                    }
                    Text(title).monospacedDigit().lineLimit(1)
                    Spacer(minLength: 0)
                    if connected { Image(systemName: "gearshape").foregroundStyle(.secondary) }
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            .help(connected ? "管理登录会话和图片配额" : "登录账号")
            .accessibilityLabel(connected ? "账号设置" : "登录账号")
            if !connected, let settings {
                Button(action: settings) {
                    Image(systemName: "gearshape").foregroundStyle(.secondary)
                        .frame(width: 36, height: 44).contentShape(Rectangle())
                }
                .help("账号设置")
                .accessibilityLabel("账号设置")
            }
        }
        .buttonStyle(SidebarActionStyle())
        .allowsWindowActivationEvents()
    }
}
