import SwiftUI

struct BrowseView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var searchText = ""
    @State private var showFilterSheet = false

    private var browse: BrowseState { appState.browseState }

    private var activeFilterCount: Int {
        let excluded = GalleryCategory.all.filter { (browse.request.exclude & $0.mask) != 0 }.count
        let hasLang = extractLanguageToken(from: browse.request.query) != nil ? 1 : 0
        return excluded + hasLang
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    Color.clear.frame(height: 0).id("browse-top")

                    // Channel Segmented Picker + Optional Toplist Period
                    VStack(spacing: 8) {
                        Picker("频道", selection: Binding(
                            get: { browse.request.channel },
                            set: { appState.selectChannel($0) }
                        )) {
                            ForEach(Channel.browseChannels) { ch in
                                Text(ch.label).tag(ch)
                            }
                        }
                        .pickerStyle(.segmented)

                        if browse.request.channel == .top {
                            Picker("榜单周期", selection: Binding(
                                get: { browse.request.toplist },
                                set: { appState.selectToplist($0) }
                            )) {
                                ForEach(ToplistPeriod.all) { period in
                                    Text(period.label).tag(period.code)
                                }
                            }
                            .pickerStyle(.segmented)
                            .transition(.opacity)
                        }
                    }

                    // Active Query Indicator Chip
                    if !browse.request.query.isEmpty {
                        HStack(spacing: 8) {
                            Label(browse.request.query, systemImage: "magnifyingglass")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(CatTheme.accent)
                                .lineLimit(1)
                            Spacer()
                            Button("清除") {
                                searchText = ""
                                appState.submitSearch("")
                            }
                            .font(.footnote.weight(.semibold))
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(CatTheme.accentSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }

                    // Continue Reading Card
                    if let resume = appState.latestResumeEntry,
                       browse.request.channel == .latest,
                       browse.request.query.isEmpty {
                        ResumeReadingCard(entry: resume) {
                            appState.openReader(gallery: resume.gallery, page: resume.page)
                        }
                    }

                    // Subtle Busy Bar when refreshing existing content
                    if browse.result.busy && browse.result.value != nil {
                        ProgressView()
                            .controlSize(.small)
                            .padding(.vertical, 2)
                    }

                    CatalogContentView(
                        result: browse.result,
                        pageIndex: browse.pageIndex,
                        showFooterError: true,
                        onRetry: { appState.loadCatalog(browse.request, fresh: true) },
                        onMove: { appState.moveCatalog(isCloud: false, direction: $0) },
                        onJump: { appState.jumpCatalog(isCloud: false, targetPage: $0) }
                    ) {
                        if browse.request.site == .private || browse.request.channel == .watched {
                            Button(browse.request.channel == .watched ? "前往登录账号" : "检查里站会话与代理") {
                                appState.selectedSection = .settings
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                .padding(.vertical, 10)
            }
            .background(CatTheme.canvas)
            .refreshable {
                await appState.refreshCatalog(browse.request)
            }
            .onChange(of: browse.result.value?.url) { _, _ in
                withAnimation(.easeOut(duration: 0.2)) {
                    proxy.scrollTo("browse-top", anchor: .top)
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: $searchText,
            placement: .navigationBarDrawer(displayMode: .automatic),
            prompt: "搜索标题、标签或粘贴画廊链接"
        )
        .onSubmit(of: .search) {
            appState.submitSearch(searchText)
        }
        .onChange(of: browse.request.query) { _, newVal in
            if searchText != newVal { searchText = newVal }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                BrandCatAvatar(size: 28, cornerRadius: 8)
            }
            ToolbarItem(placement: .principal) {
                Picker("站点", selection: Binding(
                    get: { appState.preferences.site },
                    set: { appState.setSite($0) }
                )) {
                    ForEach(Site.allCases) { site in
                        if site == .private {
                            Text("\(Image(systemName: "lock.fill")) \(site.label)").tag(site)
                        } else {
                            Text(site.label).tag(site)
                        }
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 158)
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                CatalogLayoutToggleButton()

                Button {
                    showFilterSheet = true
                } label: {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: activeFilterCount > 0 ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                        if activeFilterCount > 0 {
                            Circle()
                                .fill(CatTheme.accent)
                                .frame(width: 7, height: 7)
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .accessibilityLabel(activeFilterCount > 0 ? "分类筛选，已启用 \(activeFilterCount) 项条件" : "分类筛选")
            }
        }
        .sheet(isPresented: $showFilterSheet) {
            FilterSheet(
                initialMask: browse.request.exclude,
                initialQuery: browse.request.query,
                switchesToLatest: browse.request.channel != .latest && browse.request.channel != .watched
            ) { mask, nextQuery in
                searchText = nextQuery
                appState.applyFilter(excludeMask: mask, updatedQuery: nextQuery)
            }
        }
    }
}

// MARK: - Pushed Scoped Tag / Uploader Search View (Supports Multi-Step Back Stack!)

struct ScopedSearchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let query: String
    let site: Site

    @State private var result: LoadState<Catalog> = LoadState(busy: true)
    @State private var pageIndex: Int = 1
    @State private var pages: [Int: URL] = [:]
    @State private var loadGeneration: Int = 0
    @State private var prefetchTask: Task<Void, Never>? = nil

    private var baseRequest: CatalogRequest {
        CatalogRequest(site: site, channel: .latest, query: query)
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                CatalogContentView(
                    result: result,
                    pageIndex: pageIndex,
                    emptyTitle: "没有匹配画廊",
                    emptyIcon: "tag",
                    emptyDescription: query,
                    onRetry: { Task { await load(url: baseRequest.url(), page: 1, fresh: true) } },
                    onMove: { dir in
                        guard let catalog = result.value else { return }
                        let target = catalog.navigationTarget(direction: dir, baseURL: baseRequest.url(), currentPage: pageIndex)
                        if let u = target.0 {
                            Task { await load(url: u, page: target.1, fresh: false) }
                        }
                    },
                    onJump: { targetPage in
                        if targetPage == 1 || pages[targetPage] != nil {
                            Task { await load(url: pages[targetPage] ?? baseRequest.url(), page: targetPage, fresh: false) }
                        } else {
                            appState.showToast("请先通过下一页接近目标页码。")
                        }
                    }
                )
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
            .padding(.vertical, 12)
        }
        .background(CatTheme.canvas)
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
        .refreshable {
            await load(url: result.value?.url ?? baseRequest.url(), page: pageIndex, fresh: true)
        }
        .task(id: "\(site.rawValue)|\(query)") {
            if result.value == nil {
                await load(url: baseRequest.url(), page: 1, fresh: false)
            }
        }
        .onDisappear {
            prefetchTask?.cancel()
            prefetchTask = nil
        }
    }

    private func load(url: URL, page: Int, fresh: Bool) async {
        prefetchTask?.cancel()
        loadGeneration &+= 1
        let gen = loadGeneration
        result = LoadState(value: result.value, busy: true)
        do {
            let catalog = try await appState.repository.catalog(
                url: url,
                session: appState.session,
                metaMinutes: appState.preferences.metaMinutes,
                fresh: fresh
            )
            guard gen == loadGeneration else { return }
            appState.imageCache.prewarmCovers(catalog.galleries, network: appState.network, session: appState.session, maxPixelSize: 520)
            if page > 0 { pages[page] = catalog.url }
            pageIndex = page
            result = LoadState(value: catalog)
            if let nextURL = catalog.next {
                let activeSession = appState.session
                let metaMinutes = appState.preferences.metaMinutes
                prefetchTask = Task {
                    try? await Task.sleep(for: .milliseconds(320))
                    guard !Task.isCancelled else { return }
                    if let nextCat = await appState.repository.prefetchCatalog(
                        url: nextURL,
                        session: activeSession,
                        metaMinutes: metaMinutes
                    ), !Task.isCancelled {
                        appState.imageCache.prewarmCovers(nextCat.galleries, network: appState.network, session: activeSession, limit: 16, maxPixelSize: 520)
                    }
                }
            }
        } catch {
            guard gen == loadGeneration else { return }
            result = LoadState(value: result.value, error: error.userMessage)
        }
    }
}
