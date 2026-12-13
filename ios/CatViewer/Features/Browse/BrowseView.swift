import SwiftUI

struct BrowseView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var searchText = ""
    @State private var showFilterSheet = false
    @State private var scrolledPastTop = false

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
                        appendingMore: browse.appendingMore,
                        appendError: browse.appendError,
                        nextLoadingPage: browse.nextLoadingPage,
                        showFooterError: true,
                        onItemAppear: { index in
                            appState.updateVisiblePage(isCloud: false, itemIndex: index)
                            if index >= 6 && !scrolledPastTop {
                                scrolledPastTop = true
                            } else if index <= 1 && scrolledPastTop {
                                scrolledPastTop = false
                            }
                        },
                        onLoadMore: {
                            appState.appendNextCatalog(isCloud: false)
                        },
                        onRetryAppend: {
                            appState.appendNextCatalog(isCloud: false, retry: true)
                        },
                        onRetry: { appState.loadCatalog(browse.request, fresh: true) }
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
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let catalog = browse.result.value, !catalog.galleries.isEmpty {
                    let continuous = appState.preferences.continuousScroll
                    FloatingCatalogPager(
                        catalog: catalog,
                        activePage: continuous ? browse.activeVisiblePage : browse.pageIndex,
                        continuousScroll: continuous,
                        busy: browse.result.busy,
                        appendingMore: browse.appendingMore,
                        showScrollToTop: scrolledPastTop || browse.activeVisiblePage > 1,
                        onMove: { appState.moveCatalog(isCloud: false, direction: $0) },
                        onJump: { appState.jumpCatalog(isCloud: false, targetPage: $0) },
                        onScrollToTop: {
                            scrolledPastTop = false
                            scrollToTop(proxy)
                        },
                        onToggleContinuousScroll: { enabled in
                            appState.updatePreferences { $0.continuousScroll = enabled }
                        }
                    )
                }
            }
            .onChange(of: browse.scrollResetToken) { _, _ in
                scrolledPastTop = false
                proxy.scrollTo("browse-top", anchor: .top)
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

    private func scrollToTop(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("browse-top", anchor: .top)
        } else {
            withAnimation(.easeOut(duration: 0.24)) {
                proxy.scrollTo("browse-top", anchor: .top)
            }
        }
    }
}

// MARK: - Pushed Scoped Tag / Uploader Search View (Supports Multi-Step Back Stack!)

struct ScopedSearchView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let query: String
    let site: Site

    @State private var result: LoadState<Catalog> = LoadState(busy: true)
    @State private var pageIndex: Int = 1
    @State private var pages: [Int: URL] = [:]
    @State private var pageStarts: [PageBoundary] = []
    @State private var activeVisiblePage: Int = 1
    @State private var appendingMore: Bool = false
    @State private var appendError: String? = nil
    @State private var scrolledPastTop: Bool = false
    @State private var scrollResetToken: Int = 0
    @State private var loadGeneration: Int = 0
    @State private var prefetchTask: Task<Void, Never>? = nil
    @State private var appendTask: Task<Void, Never>? = nil

    private var baseRequest: CatalogRequest {
        CatalogRequest(site: site, channel: .latest, query: query)
    }

    private var nextLoadingPage: Int {
        let lastPage = pageStarts.last?.page ?? pageIndex
        return lastPage > 0 ? lastPage + 1 : 0
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 12) {
                    Color.clear.frame(height: 0).id("scoped-top")

                    CatalogContentView(
                        result: result,
                        appendingMore: appendingMore,
                        appendError: appendError,
                        nextLoadingPage: nextLoadingPage,
                        emptyTitle: "没有匹配画廊",
                        emptyIcon: "tag",
                        emptyDescription: query,
                        onItemAppear: { index in
                            let resolved = pageStarts.pageNumber(forItemIndex: index, fallback: pageIndex)
                            if resolved != activeVisiblePage {
                                activeVisiblePage = resolved
                            }
                            if index >= 6 && !scrolledPastTop {
                                scrolledPastTop = true
                            } else if index <= 1 && scrolledPastTop {
                                scrolledPastTop = false
                            }
                        },
                        onLoadMore: {
                            triggerAppendNext(retry: false)
                        },
                        onRetryAppend: {
                            triggerAppendNext(retry: true)
                        },
                        onRetry: { Task { await load(url: baseRequest.url(), page: 1, fresh: true) } }
                    )
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                .padding(.vertical, 12)
            }
            .background(CatTheme.canvas)
            .refreshable {
                await load(url: result.value?.url ?? baseRequest.url(), page: pageIndex, fresh: true)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let catalog = result.value, !catalog.galleries.isEmpty {
                    let continuous = appState.preferences.continuousScroll
                    FloatingCatalogPager(
                        catalog: catalog,
                        activePage: continuous ? activeVisiblePage : pageIndex,
                        continuousScroll: continuous,
                        busy: result.busy,
                        appendingMore: appendingMore,
                        showScrollToTop: scrolledPastTop || activeVisiblePage > 1,
                        onMove: { dir in
                            guard let currentCatalog = result.value else { return }
                            let target = currentCatalog.navigationTarget(
                                direction: dir,
                                baseURL: baseRequest.url(),
                                currentPage: pageIndex
                            )
                            if let url = target.0 {
                                Task { await load(url: url, page: target.1, fresh: false) }
                            }
                        },
                        onJump: { targetPage in
                            Task { await jumpToPage(targetPage) }
                        },
                        onScrollToTop: {
                            scrolledPastTop = false
                            scrollToTop(proxy)
                        },
                        onToggleContinuousScroll: { enabled in
                            appState.updatePreferences { $0.continuousScroll = enabled }
                        }
                    )
                }
            }
            .onChange(of: scrollResetToken) { _, _ in
                scrolledPastTop = false
                proxy.scrollTo("scoped-top", anchor: .top)
            }
        }
        .navigationTitle(query)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: "\(site.rawValue)|\(query)") {
            if result.value == nil {
                await load(url: baseRequest.url(), page: 1, fresh: false)
            }
        }
        .onChange(of: appState.preferences.continuousScroll) { wasContinuous, isContinuous in
            if wasContinuous && !isContinuous && pageStarts.count > 1 {
                let target = max(1, activeVisiblePage)
                Task { await jumpToPage(target) }
            }
        }
        .onDisappear {
            prefetchTask?.cancel()
            prefetchTask = nil
            appendTask?.cancel()
            appendTask = nil
        }
    }

    private func scrollToTop(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("scoped-top", anchor: .top)
        } else {
            withAnimation(.easeOut(duration: 0.24)) {
                proxy.scrollTo("scoped-top", anchor: .top)
            }
        }
    }

    private func load(url: URL, page: Int, fresh: Bool) async {
        prefetchTask?.cancel()
        prefetchTask = nil
        appendTask?.cancel()
        appendTask = nil
        appendingMore = false
        appendError = nil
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
            pageStarts = [PageBoundary(startIndex: 0, page: page)]
            activeVisiblePage = page
            result = LoadState(value: catalog)
            scrollResetToken &+= 1
            schedulePrefetch(nextURL: catalog.next)
        } catch {
            guard gen == loadGeneration else { return }
            result = LoadState(value: result.value, error: error.userMessage)
        }
    }

    private func jumpToPage(_ targetPage: Int) async {
        guard targetPage >= 1 else { return }
        if targetPage == 1 || pages[targetPage] != nil {
            await load(url: pages[targetPage] ?? baseRequest.url(), page: targetPage, fresh: false)
            return
        }
        let knownStart = pages.keys.filter { $0 > 0 && $0 < targetPage }.max() ?? 1
        guard knownStart < targetPage else { return }
        if targetPage - knownStart > 25 {
            appState.showToast("离已访问页太远，请先通过下一页接近目标。")
            return
        }

        prefetchTask?.cancel()
        prefetchTask = nil
        appendTask?.cancel()
        appendTask = nil
        appendingMore = false
        appendError = nil
        loadGeneration &+= 1
        let gen = loadGeneration
        result = LoadState(value: result.value, busy: true)

        do {
            var cursor = try await appState.repository.catalog(
                url: pages[knownStart] ?? baseRequest.url(),
                session: appState.session,
                metaMinutes: appState.preferences.metaMinutes
            )
            var foundPages = pages
            for idx in (knownStart + 1)...targetPage {
                try Task.checkCancellation()
                guard gen == loadGeneration else { return }
                guard let nextURL = cursor.next else {
                    throw CatError("第 \(targetPage) 页超出列表范围。")
                }
                cursor = try await appState.repository.catalog(
                    url: nextURL,
                    session: appState.session,
                    metaMinutes: appState.preferences.metaMinutes
                )
                foundPages[idx] = cursor.url
            }
            guard gen == loadGeneration else { return }
            appState.imageCache.prewarmCovers(cursor.galleries, network: appState.network, session: appState.session, maxPixelSize: 520)
            pages = foundPages
            pageIndex = targetPage
            pageStarts = [PageBoundary(startIndex: 0, page: targetPage)]
            activeVisiblePage = targetPage
            result = LoadState(value: cursor)
            scrollResetToken &+= 1
            schedulePrefetch(nextURL: cursor.next)
        } catch {
            guard gen == loadGeneration, !error.isCancellationError else { return }
            result = LoadState(value: result.value, error: error.userMessage)
        }
    }

    private func triggerAppendNext(retry: Bool) {
        guard appState.preferences.continuousScroll,
              !appendingMore,
              !result.busy,
              (retry || appendError == nil),
              let catalog = result.value,
              let nextURL = catalog.next
        else { return }

        let gen = loadGeneration
        let expectedBaseURL = catalog.url
        let expectedNextURL = nextURL
        let lastLoadedPage = pageStarts.last?.page ?? pageIndex
        let nextPageNumber = lastLoadedPage > 0 ? lastLoadedPage + 1 : 0

        appendingMore = true
        appendError = nil
        appendTask?.cancel()
        let activeSession = appState.session
        let metaMinutes = appState.preferences.metaMinutes

        appendTask = Task {
            do {
                let nextCat = try await appState.repository.catalog(
                    url: nextURL,
                    session: activeSession,
                    metaMinutes: metaMinutes,
                    fresh: false
                )
                try Task.checkCancellation()
                guard gen == loadGeneration,
                      let latestCatalog = result.value,
                      latestCatalog.url == expectedBaseURL,
                      latestCatalog.next == expectedNextURL
                else { return }

                let merged = latestCatalog.mergingNext(nextCat)
                if nextPageNumber > 0 {
                    pages[nextPageNumber] = nextCat.url
                }
                if pageStarts.isEmpty {
                    pageStarts = [PageBoundary(startIndex: 0, page: pageIndex)]
                }
                if !merged.added.isEmpty && nextPageNumber > 0 {
                    pageStarts.append(PageBoundary(startIndex: merged.startIndex, page: nextPageNumber))
                }
                result = LoadState(value: merged.catalog)
                appendingMore = false
                appendError = nil

                if !merged.added.isEmpty {
                    appState.imageCache.prewarmCovers(merged.added, network: appState.network, session: activeSession, maxPixelSize: 520)
                }
                schedulePrefetch(nextURL: nextCat.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                guard gen == loadGeneration else { return }
                appendingMore = false
                appendError = error.userMessage
            }
        }
    }

    private func schedulePrefetch(nextURL: URL?) {
        prefetchTask?.cancel()
        prefetchTask = nil
        guard let nextURL else { return }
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
}
