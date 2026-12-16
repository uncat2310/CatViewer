import Foundation
import SwiftUI

struct BrowseState: Equatable {
    var request: CatalogRequest
    var result: LoadState<Catalog> = LoadState()
    var pageIndex: Int = 1
    var pages: [Int: URL] = [:]
    var pageStarts: [PageBoundary] = []
    var appendingMore: Bool = false
    var appendError: String? = nil
    var activeVisiblePage: Int = 1
    var scrollResetToken: Int = 0

    func switching(to next: CatalogRequest) -> BrowseState {
        BrowseState(request: next, scrollResetToken: scrollResetToken)
    }

    /// Keep page offsets and the scroll token when loading or restoring the previous results.
    func replacingResult(_ result: LoadState<Catalog>) -> BrowseState {
        var next = self
        next.result = result
        next.appendingMore = false
        next.appendError = nil
        return next
    }

    /// Snapshots and network responses share the same page bookkeeping.
    func showing(_ catalog: Catalog, page: Int, busy: Bool = false, visited: [Int: URL]? = nil) -> BrowseState {
        var known = visited ?? pages
        if page > 0 { known[page] = catalog.url }
        return BrowseState(
            request: request, result: LoadState(value: catalog, busy: busy),
            pageIndex: page, pages: known, pageStarts: [PageBoundary(startIndex: 0, page: page)],
            activeVisiblePage: page, scrollResetToken: scrollResetToken &+ 1
        )
    }

    enum FavoriteSync: Equatable { case current, reload, pullToRefresh }

    /// Only apply confirmed writes. A note can affect a search, and a new favorite's
    /// position depends on the server's sort order. Don't guess or discard loaded pages.
    mutating func applyFavoriteChange(_ gallery: Gallery, previousSlot: Int?, slot: Int?) -> FavoriteSync {
        guard request.channel == .cloud, let catalog = result.value else { return .current }
        let belongs = slot != nil && (request.folder == nil || request.folder == slot)
        if belongs {
            let alreadyIncluded = previousSlot != nil && (request.folder == nil || request.folder == previousSlot)
            if alreadyIncluded && request.query.isEmpty { return .current }
            return pageIndex == 1 && pageStarts.count <= 1 && !result.busy && !appendingMore
                ? .reload : .pullToRefresh
        }
        guard let index = catalog.galleries.firstIndex(where: { $0.key == gallery.key }) else { return .current }

        var remaining = catalog.galleries
        remaining.remove(at: index)
        result.value = Catalog(
            galleries: remaining, url: catalog.url, first: catalog.first, previous: catalog.previous,
            next: catalog.next, last: catalog.last, folders: catalog.folders, resultCount: ""
        )
        pageStarts = pageStarts.adjustingForRemoval(at: index)
        if catalog.next == nil, !remaining.isEmpty {
            pageStarts.removeAll { $0.startIndex >= remaining.count }
        }
        if !pageStarts.contains(where: { $0.page == activeVisiblePage }) {
            activeVisiblePage = pageStarts.pageNumber(forItemIndex: min(index, remaining.count - 1), fallback: pageIndex)
        }
        // An empty page hides the pager, so fetch one replacement page if there are others.
        return remaining.isEmpty && (catalog.next != nil || catalog.previous != nil) ? .reload : .current
    }

    /// A delayed first-page response must never undo a jump, an append, or another mutation.
    func replacingCloudPage(_ catalog: Catalog, ifUnchangedFrom original: BrowseState) -> BrowseState? {
        guard request == original.request, scrollResetToken == original.scrollResetToken,
            !appendingMore, !result.busy, result.value == original.result.value,
            pageStarts.count <= 1
        else { return nil }
        var updated = showing(catalog, page: 1, visited: [:])
        updated.scrollResetToken = scrollResetToken
        return updated
    }

    var nextLoadingPage: Int {
        let lastPage = pageStarts.last?.page ?? pageIndex
        return lastPage > 0 ? lastPage + 1 : 0
    }
}

/// Typed navigation destinations inside Browse and Library NavigationStacks.
enum NavRoute: Hashable {
    case detail(Gallery, openArchive: Bool = false)
    case tagSearch(query: String, site: Site)
}

@MainActor
@Observable
final class AppState {
    private enum CatalogSlot: Hashable {
        case browse
        case cloud
    }

    // Core Services
    let sessionStore = KeychainSessionStore()
    let preferencesStore = PreferencesStore()
    let libraryStore = LibraryStore()
    let historySync = HistorySync()
    func syncHistory(_ delay: Int = 300) {
        historySync.schedule(libraryStore, delay: delay, update: updateHistory)
    }
    func updateHistory(_ latest: [String: LibraryEntry]) {
        library = latest
        let history = latest.values.filter { $0.page > 0 }.sorted { $0.timestamp > $1.timestamp }
        latestResumeEntry = history.first
        readingHistoryGalleries = history.map(\.gallery)
        localFavoriteGalleries = localFavoriteGalleries.map { latest[$0.key]?.gallery ?? $0 }
    }
    let downloadStore = DownloadStore()
    let imageCache = ImageCache()
    let network: NetworkClient
    let repository: GalleryRepository
    let tagPalette = AccountTagPalette()
    private(set) var downloadManager: DownloadManager!

    // Reactive App State
    var preferences: Preferences
    var session: Session
    var library: [String: LibraryEntry]
    private(set) var latestResumeEntry: LibraryEntry? = nil
    private(set) var localFavoriteGalleries: [Gallery] = []
    private(set) var readingHistoryGalleries: [Gallery] = []
    var downloads: [String: DownloadRecord]

    var selectedSection: AppSection = .browse
    var selectedShelf: Shelf
    var browsePath: [NavRoute] = []
    var libraryPath: [NavRoute] = []

    var browseState: BrowseState
    var cloudState: BrowseState
    var readerRequest: ReaderRequest? = nil
    var showLoginSheet: Bool = false

    // Account, Quota, Cache & Updates
    var accountBusy: Bool = false
    var accountError: String? = nil
    var quotaState: LoadState<ImageQuota> = LoadState()
    var updateState: LoadState<AppUpdateInfo> = LoadState()
    var cacheBytes: Int64? = nil
    var toastMessage: String? = nil

    // Internal coordination
    private var catalogTasks: [CatalogSlot: Task<Void, Never>] = [:]
    private var catalogAppendTasks: [CatalogSlot: Task<Void, Never>] = [:]
    private var catalogPrefetchTasks: [CatalogSlot: Task<Void, Never>] = [:]
    private var toastTask: Task<Void, Never>?
    private var started = false
    private var removingCloudKeys: Set<String> = []

    init() {
        let initialPrefs = preferencesStore.load()
        let initialSession = sessionStore.load()
        let initialDownloads = downloadStore.snapshot()

        self.preferences = initialPrefs
        self.session = initialSession
        self.library = [:]
        self.downloads = initialDownloads
        self.selectedShelf = initialPrefs.lastShelf

        let net = NetworkClient(initialProxy: initialPrefs.proxy)
        self.network = net
        self.repository = GalleryRepository(network: net, downloads: downloadStore, imageCache: imageCache)

        self.browseState = BrowseState(request: CatalogRequest(site: initialPrefs.site, channel: .latest))
        self.cloudState = BrowseState(request: CatalogRequest(site: initialPrefs.site, channel: .cloud))

        historySync.member = { [weak self] in self?.session.member ?? "" }
        self.downloadManager = DownloadManager(
            store: downloadStore,
            repository: repository,
            sessionProvider: { [weak self] in self?.session ?? Session() },
            preferencesProvider: { [weak self] in self?.preferences ?? Preferences() }
        )
    }

    // MARK: - Startup

    func onAppAppear() {
        guard !started else { return }
        started = true
        downloadManager.refreshInitialCounts(records: downloads)
        Task {
            let loaded = await libraryStore.loadAsync()
            let derived = await Self.computeDerivedLibrary(loaded)
            self.library = loaded
            self.latestResumeEntry = derived.latestResume
            self.localFavoriteGalleries = derived.favorites
            self.readingHistoryGalleries = derived.history
            syncHistory()
        }
        loadCatalog(browseState.request)
        if preferences.autoCheckUpdates {
            Task {
                try? await Task.sleep(for: .seconds(2.5))
                await checkUpdates(manual: false)
            }
        }
    }

    func flushPendingWrites() {
        libraryStore.flushNow()
    }

    private nonisolated static func computeDerivedLibrary(
        _ entries: [String: LibraryEntry]
    ) async -> (latestResume: LibraryEntry?, favorites: [Gallery], history: [Gallery]) {
        await Task.detached(priority: .userInitiated) {
            var favEntries: [LibraryEntry] = []
            var histEntries: [LibraryEntry] = []
            for entry in entries.values {
                if entry.favorite { favEntries.append(entry) }
                if entry.page > 0 { histEntries.append(entry) }
            }
            favEntries.sort { $0.timestamp > $1.timestamp }
            histEntries.sort { $0.timestamp > $1.timestamp }
            return (histEntries.first, favEntries.map(\.gallery), histEntries.map(\.gallery))
        }.value
    }

    // MARK: - Preferences

    func updatePreferences(_ mutate: (inout Preferences) -> Void) {
        let previous = preferences
        var next = preferences
        mutate(&next)
        preferences = next
        preferencesStore.save(next)
        if previous.continuousScroll && !next.continuousScroll {
            normalizeCatalogForClassicPaging(isCloud: false)
            normalizeCatalogForClassicPaging(isCloud: true)
        }
    }

    private func normalizeCatalogForClassicPaging(isCloud: Bool) {
        let slot: CatalogSlot = isCloud ? .cloud : .browse
        let current = catalogState(for: slot)
        guard current.pageStarts.count > 1 else { return }
        let target = max(1, current.activeVisiblePage)
        jumpCatalog(isCloud: isCloud, targetPage: target)
    }

    func preferenceBinding<T>(_ keyPath: WritableKeyPath<Preferences, T>) -> Binding<T> {
        Binding(
            get: { self.preferences[keyPath: keyPath] },
            set: { next in self.updatePreferences { $0[keyPath: keyPath] = next } }
        )
    }

    func resetRecommendedPreferences() {
        let next = preferences.resettingRecommended()
        preferences = next
        preferencesStore.save(next)
        showToast("已恢复推荐默认设置")
    }

    func selectShelf(_ shelf: Shelf) {
        selectedShelf = shelf
        if preferences.lastShelf != shelf {
            updatePreferences { $0.lastShelf = shelf }
        }
        if shelf == .cloud && session.connected {
            ensureCloudLoaded()
        }
    }

    func ensureCloudLoaded() {
        if session.connected && cloudState.result.value == nil && !cloudState.result.busy && cloudState.result.error == nil {
            loadCatalog(cloudState.request)
        }
    }

    // MARK: - Site, Channel, Search & Filters

    func setSite(_ site: Site) {
        guard preferences.site != site else { return }
        updatePreferences { $0.site = site }
        var nextBrowse = browseState.request
        nextBrowse.site = site
        // Toplists use the same public feed on both sites. Tiles route detail links at display time.
        if nextBrowse.channel == .top, browseState.result.value != nil, !browseState.result.busy,
           !browseState.appendingMore, browseState.result.error == nil {
            browseState.request = nextBrowse
        } else {
            loadCatalog(nextBrowse)
        }

        var nextCloud = cloudState.request
        nextCloud.site = site
        if selectedShelf == .cloud && session.connected {
            loadCatalog(nextCloud)
        } else {
            cloudState = BrowseState(request: nextCloud)
        }
    }

    func selectChannel(_ channel: Channel) {
        if browseState.request.channel == channel && browseState.result.error == nil { return }
        var next = browseState.request
        next.channel = channel
        if channel != .latest && channel != .watched {
            next.query = ""
        }
        loadCatalog(next)
    }

    func selectToplist(_ period: String) {
        var next = browseState.request
        next.toplist = period
        loadCatalog(next)
    }

    func selectCloudSort(byPosted: Bool) {
        var next = cloudState.request
        guard next.sortByPosted != byPosted else { return }
        next.sortByPosted = byPosted
        loadCatalog(next, fresh: true)
    }

    func selectCloudFolder(_ slot: Int?) {
        guard cloudState.request.folder != slot || cloudState.result.error != nil else { return }
        var next = cloudState.request
        next.folder = slot
        loadCatalog(next)
    }

    func applyFilter(excludeMask: Int, updatedQuery: String?) {
        var next = browseState.request
        if next.channel != .latest && next.channel != .watched {
            next.channel = .latest
        }
        next.exclude = excludeMask
        if let updatedQuery {
            next.query = updatedQuery
        }
        loadCatalog(next)
    }

    func submitSearch(_ input: String, isCloud: Bool = false) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = galleryAddress(trimmed) {
            openDetail(Gallery(url: url.absoluteString, title: "画廊"))
            return
        }
        var next = (isCloud ? cloudState : browseState).request
        next.query = trimmed
        if !isCloud && next.channel != .latest && next.channel != .watched {
            next.channel = .latest
        }
        loadCatalog(next)
    }

    func openDetail(_ gallery: Gallery, openArchive: Bool = false) {
        push(.detail(gallery, openArchive: openArchive))
    }

    func openTagSearch(_ query: String) {
        push(.tagSearch(query: query, site: preferences.site))
    }

    private func push(_ route: NavRoute) {
        switch selectedSection {
        case .browse:
            browsePath.append(route)
        case .library:
            libraryPath.append(route)
        case .downloads, .settings:
            selectedSection = .browse
            browsePath.append(route)
        }
    }

    // MARK: - Unified Catalog Loading (Repository Memory LRU + Disk SWR Snapshot + Network)

    private func catalogState(for slot: CatalogSlot) -> BrowseState {
        slot == .cloud ? cloudState : browseState
    }

    private func setCatalogState(_ value: BrowseState, for slot: CatalogSlot) {
        if slot == .cloud { cloudState = value } else { browseState = value }
    }

    private func cancelSlotTasks(_ slot: CatalogSlot) {
        catalogTasks[slot]?.cancel()
        catalogAppendTasks[slot]?.cancel()
        catalogAppendTasks[slot] = nil
        catalogPrefetchTasks[slot]?.cancel()
        catalogPrefetchTasks[slot] = nil
    }

    @discardableResult
    func loadCatalog(_ request: CatalogRequest, fresh: Bool = false) -> Task<Void, Never> {
        let slot: CatalogSlot = request.channel == .cloud ? .cloud : .browse
        let current = catalogState(for: slot)
        let base = current.request == request ? current : current.switching(to: request)
        let targetURL = base.result.value?.url ?? request.url()
        if current.request != request, !fresh, request.channel != .watched, request.channel != .cloud,
            let hit = repository.cachedCatalog(url: targetURL, session: session)
        {
            cancelSlotTasks(slot)
            setCatalogState(base.showing(hit, page: 1), for: slot)
            imageCache.prewarmCovers(hit.galleries, network: network, session: session)
            scheduleNextPagePrefetch(slot: slot, nextURL: hit.next)
            return Task {}
        }
        return fetchCatalog(slot: slot, base: base, url: targetURL, pageIndex: base.pageIndex, fresh: fresh)
    }

    func refreshCatalog(_ request: CatalogRequest) async {
        await loadCatalog(request, fresh: true).value
    }

    func moveCatalog(isCloud: Bool, direction: String) {
        let slot: CatalogSlot = isCloud ? .cloud : .browse
        let current = catalogState(for: slot)
        guard let catalog = current.result.value else { return }
        let target = catalog.navigationTarget(direction: direction, baseURL: current.request.url(), currentPage: current.pageIndex)
        guard let url = target.0 else { return }
        fetchCatalog(slot: slot, base: current, url: url, pageIndex: target.1, fresh: false)
    }

    func updateVisiblePage(isCloud: Bool, itemIndex: Int) {
        let slot: CatalogSlot = isCloud ? .cloud : .browse
        let current = catalogState(for: slot)
        guard !current.pageStarts.isEmpty else { return }
        let resolved = current.pageStarts.pageNumber(forItemIndex: itemIndex, fallback: current.pageIndex)
        guard resolved != current.activeVisiblePage else { return }
        var updated = current
        updated.activeVisiblePage = resolved
        setCatalogState(updated, for: slot)
    }

    func appendNextCatalog(isCloud: Bool, retry: Bool = false) {
        guard preferences.continuousScroll else { return }
        let slot: CatalogSlot = isCloud ? .cloud : .browse
        let current = catalogState(for: slot)
        guard !current.appendingMore,
              !current.result.busy,
              (retry || current.appendError == nil),
              let catalog = current.result.value,
              let nextURL = catalog.next
        else { return }

        let expectedRequest = current.request
        let expectedBaseURL = catalog.url
        let expectedNextURL = nextURL
        let nextPageNumber = current.nextLoadingPage

        var loadingState = current
        loadingState.appendingMore = true
        loadingState.appendError = nil
        setCatalogState(loadingState, for: slot)

        catalogAppendTasks[slot]?.cancel()
        let activeSession = session
        let metaMinutes = preferences.metaMinutes
        catalogAppendTasks[slot] = Task { [weak self] in
            guard let self else { return }
            do {
                let nextCat = try await self.repository.catalog(
                    url: nextURL,
                    session: activeSession,
                    metaMinutes: metaMinutes,
                    fresh: false
                )
                try Task.checkCancellation()

                let latest = self.catalogState(for: slot)
                guard latest.request == expectedRequest,
                      let latestCatalog = latest.result.value,
                      latestCatalog.url == expectedBaseURL,
                      latestCatalog.next == expectedNextURL
                else { return }

                let merged = latestCatalog.mergingNext(nextCat)
                var nextPages = latest.pages
                if nextPageNumber > 0 {
                    nextPages[nextPageNumber] = nextCat.url
                }
                var nextBoundaries = latest.pageStarts.isEmpty
                    ? [PageBoundary(startIndex: 0, page: latest.pageIndex)]
                    : latest.pageStarts
                if !merged.added.isEmpty && nextPageNumber > 0 {
                    nextBoundaries.append(PageBoundary(startIndex: merged.startIndex, page: nextPageNumber))
                }

                var updated = latest
                updated.result = LoadState(value: merged.catalog)
                updated.pages = nextPages
                updated.pageStarts = nextBoundaries
                updated.appendingMore = false
                updated.appendError = nil
                self.setCatalogState(updated, for: slot)

                if !merged.added.isEmpty {
                    self.imageCache.prewarmCovers(merged.added, network: self.network, session: activeSession, maxPixelSize: 520)
                }
                self.scheduleNextPagePrefetch(slot: slot, nextURL: merged.catalog.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                let latest = self.catalogState(for: slot)
                guard latest.request == expectedRequest,
                      latest.result.value?.url == expectedBaseURL
                else { return }
                var failed = latest
                failed.appendingMore = false
                failed.appendError = error.userMessage
                self.setCatalogState(failed, for: slot)
            }
        }
    }

    func jumpCatalog(isCloud: Bool, targetPage: Int) {
        guard targetPage >= 1 else { return }
        let slot: CatalogSlot = isCloud ? .cloud : .browse
        let current = catalogState(for: slot)
        if targetPage == 1 || current.pages[targetPage] != nil {
            let dest = current.pages[targetPage] ?? current.request.url()
            fetchCatalog(slot: slot, base: current, url: dest, pageIndex: targetPage, fresh: false)
            return
        }
        let knownStart = current.pages.keys.filter { $0 > 0 && $0 < targetPage }.max() ?? 1
        guard knownStart < targetPage else { return }
        if targetPage - knownStart > 25 {
            showToast("离已访问页太远，请先通过下一页接近目标。")
            return
        }

        cancelSlotTasks(slot)
        setCatalogState(current.replacingResult(LoadState(value: current.result.value, busy: true)), for: slot)
        catalogTasks[slot] = Task {
            do {
                let (catalog, pages) = try await catalogPath(
                    request: current.request, pages: current.pages, from: knownStart, to: targetPage
                )
                try Task.checkCancellation()
                imageCache.prewarmCovers(catalog.galleries, network: network, session: session)
                setCatalogState(current.showing(catalog, page: targetPage, visited: pages), for: slot)
                scheduleNextPagePrefetch(slot: slot, nextURL: catalog.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                let failed = current.replacingResult(LoadState(value: current.result.value, error: error.userMessage))
                setCatalogState(failed, for: slot)
            }
        }
    }

    /// Resolve unknown cursor URLs for both top-level lists and scoped searches.
    func catalogPath(
        request: CatalogRequest, pages: [Int: URL], from start: Int, to target: Int,
        isCurrent: () -> Bool = { true }
    ) async throws -> (Catalog, [Int: URL]) {
        var visited = pages
        var url = pages[start] ?? request.url()
        let activeSession = session
        for index in start...target {
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            let catalog = try await repository.catalog(url: url, session: activeSession, metaMinutes: preferences.metaMinutes)
            try Task.checkCancellation()
            guard isCurrent() else { throw CancellationError() }
            if index > start { visited[index] = catalog.url }
            if index == target { return (catalog, visited) }
            guard let next = catalog.next else { break }
            url = next
        }
        throw CatError("第 \(target) 页超出列表范围。")
    }

    @discardableResult
    private func fetchCatalog(
        slot: CatalogSlot,
        base: BrowseState,
        url: URL,
        pageIndex: Int,
        fresh: Bool
    ) -> Task<Void, Never> {
        cancelSlotTasks(slot)
        setCatalogState(base.replacingResult(LoadState(value: base.result.value, busy: true)), for: slot)

        let task = Task {
            guard !Task.isCancelled else { return }
            if base.request.channel == .watched && !session.connected {
                setCatalogState(
                    BrowseState(
                        request: base.request,
                        result: LoadState(error: "登录账号后即可查看关注列表。"),
                        scrollResetToken: base.scrollResetToken &+ 1
                    ),
                    for: slot
                )
                return
            }

            // Tier 1 & 2: Instant memory LRU hit or disk JSON snapshot (Stale-While-Revalidate)
            var shownSnapshot: Catalog?
            if !fresh, let snap = await repository.catalogSnapshot(
                url: url, session: session, metaMinutes: preferences.metaMinutes
            ) {
                guard !Task.isCancelled else { return }
                shownSnapshot = snap.catalog
                imageCache.prewarmCovers(snap.catalog.galleries, network: network, session: session)
                let revalidate = !snap.fresh || base.request.channel == .watched
                setCatalogState(base.showing(snap.catalog, page: pageIndex, busy: revalidate), for: slot)
                if !revalidate {
                    scheduleNextPagePrefetch(slot: slot, nextURL: snap.catalog.next)
                    return
                }
            }

            do {
                try Task.checkCancellation()
                if base.request.site == .private && session.connected && !session.privateReady {
                    let activeSession = session
                    let upgraded = try? await network.refreshPass(auth: activeSession)
                    try Task.checkCancellation()
                    if let upgraded, session == activeSession {
                        sessionStore.save(upgraded)
                        session = upgraded
                    }
                }
                let result = try await repository.catalog(
                    url: url,
                    session: session,
                    metaMinutes: preferences.metaMinutes,
                    fresh: fresh || shownSnapshot != nil
                )
                try Task.checkCancellation()
                imageCache.prewarmCovers(result.galleries, network: network, session: session)
                setCatalogState(base.showing(result, page: pageIndex), for: slot)
                scheduleNextPagePrefetch(slot: slot, nextURL: result.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                if let snap = shownSnapshot {
                    setCatalogState(base.showing(snap, page: pageIndex), for: slot)
                    showToast("当前显示缓存内容，\(error.userMessage)")
                } else {
                    let failed = base.replacingResult(LoadState(value: base.result.value, error: error.userMessage))
                    setCatalogState(failed, for: slot)
                }
            }
        }
        catalogTasks[slot] = task
        return task
    }

    private func scheduleNextPagePrefetch(slot: CatalogSlot, nextURL: URL?) {
        catalogPrefetchTasks[slot]?.cancel()
        catalogPrefetchTasks[slot] = prefetchPages(nextURL, delay: .milliseconds(80), coverLimits: [20, 12])
    }

    func prefetchPages(_ nextURL: URL?, delay: Duration, coverLimits: [Int]) -> Task<Void, Never>? {
        guard let nextURL else { return nil }
        let auth = session
        let minutes = preferences.metaMinutes
        return Task { [repository, imageCache, network] in
            try? await Task.sleep(for: delay)
            var cursor: URL? = nextURL
            for limit in coverLimits {
                guard !Task.isCancelled, let url = cursor,
                      let catalog = await repository.prefetchCatalog(url: url, session: auth, metaMinutes: minutes),
                      !Task.isCancelled else { return }
                imageCache.prewarmCovers(catalog.galleries, network: network, session: auth, limit: limit)
                cursor = catalog.next
            }
        }
    }

    func invalidateCatalogs() {
        cancelSlotTasks(.browse)
        cancelSlotTasks(.cloud)
        loadCatalog(browseState.request, fresh: true)
        if selectedShelf == .cloud && session.connected {
            loadCatalog(cloudState.request, fresh: true)
        }
    }

    func cloudFavoriteConfirmed(_ gallery: Gallery, previousSlot: Int?, slot: Int?) {
        let auth = session
        let pendingLoad = catalogTasks[.cloud]
        let pendingAppend = catalogAppendTasks[.cloud]
        // Complete an in-flight page load first so it cannot reinstate a just-removed item.
        Task {
            await pendingLoad?.value
            await pendingAppend?.value
            guard session == auth else { return }
            let message = slot == nil ? "已移出云端收藏" : "云端收藏已保存"
            var latest = cloudState
            let sync = latest.applyFavoriteChange(gallery, previousSlot: previousSlot, slot: slot)
            if latest != cloudState { cloudState = latest }
            switch sync {
            case .current:
                showToast(message)
            case .pullToRefresh:
                showToast("\(message)，下拉刷新查看最新列表")
            case .reload:
                showToast(message)
                let url = latest.request.url()
                catalogTasks[.cloud]?.cancel()
                catalogTasks[.cloud] = Task {
                    do {
                        let catalog = try await repository.catalog(
                            url: url, session: auth, metaMinutes: preferences.metaMinutes, fresh: true
                        )
                        guard !Task.isCancelled, session == auth,
                            let updated = cloudState.replacingCloudPage(catalog, ifUnchangedFrom: latest)
                        else { return }
                        cloudState = updated
                    } catch {
                        if !Task.isCancelled && session == auth { showToast("\(message)，请下拉刷新列表") }
                    }
                }
            }
        }
    }

    func removeCloudFavorite(_ gallery: Gallery) {
        guard session.connected else {
            showToast("请先登录账号")
            return
        }
        guard removingCloudKeys.insert(gallery.key).inserted else { return }
        let auth = session
        Task {
            defer { removingCloudKeys.remove(gallery.key) }
            do {
                try await repository.updateFavorite(gallery: gallery, slot: nil, note: "", session: auth)
                guard session == auth else { return }
                cloudFavoriteConfirmed(gallery, previousSlot: nil, slot: nil)
            } catch {
                if session == auth { showToast(error.userMessage) }
            }
        }
    }

    // MARK: - Library & Reader

    func openReader(gallery: Gallery, page: Int? = nil, offline: Bool = false) {
        guard gallery.pages > 0 else { return }
        let savedPage = library[gallery.key]?.page ?? 1
        let start = min(max(1, page ?? (savedPage > 0 ? savedPage : 1)), gallery.pages)
        readerRequest = ReaderRequest(gallery: gallery, start: start, offline: offline)
    }

    func recordProgress(gallery: Gallery, page: Int) {
        guard let updated = libraryStore.recordProgress(gallery: gallery, page: page) else { return }
        historySync.progress(libraryStore, update: updateHistory)
        library[gallery.key] = updated
        if latestResumeEntry == nil || updated.timestamp >= latestResumeEntry!.timestamp {
            latestResumeEntry = updated
        }
        if let reordered = readingHistoryGalleries.promoting(gallery) {
            readingHistoryGalleries = reordered
        }
    }

    func toggleLocalFavorite(gallery: Gallery) {
        let updated = libraryStore.toggleFavorite(gallery: gallery)
        if !updated.favorite && updated.page == 0 {
            library.removeValue(forKey: gallery.key)
        } else {
            library[gallery.key] = updated
        }
        if !updated.favorite {
            localFavoriteGalleries.removeAll { $0.key == gallery.key }
        } else if let reordered = localFavoriteGalleries.promoting(gallery) {
            localFavoriteGalleries = reordered
        }
    }

    func removeProgress(gallery: Gallery) {
        guard let updated = libraryStore.removeProgress(gallery: gallery) else { return }
        if !updated.favorite && updated.page == 0 {
            library.removeValue(forKey: gallery.key)
        } else {
            library[gallery.key] = updated
        }
        readingHistoryGalleries.removeAll { $0.key == gallery.key }
        if latestResumeEntry?.gallery.key == gallery.key {
            latestResumeEntry = readingHistoryGalleries.first.flatMap { library[$0.key] }
        }
        historySync.deleted(gallery.url)
        syncHistory()
        showToast("已清除阅读进度")
    }

    func clearHistory() {
        historySync.deleted("*")
        library = libraryStore.clearHistory()
        syncHistory()
        latestResumeEntry = nil
        readingHistoryGalleries = []
        showToast("已清空阅读历史")
    }

    // MARK: - Downloads

    func enqueueDownload(gallery: Gallery) {
        guard gallery.pages > 0 else { return }
        let record = downloads[gallery.key] ?? DownloadRecord(gallery: gallery, quality: preferences.quality)
        downloads = downloadStore.add(record)
        downloadManager.enqueue(record)
        showToast("已加入下载队列")
    }

    func deleteDownload(_ record: DownloadRecord) {
        downloadManager.remove(record: record)
        downloads = downloadStore.remove(record)
        showToast("已移除下载")
    }

    // MARK: - Account, Quota, Proxy & Cache

    private func runAccountAction(_ operation: () async throws -> Void) async {
        guard !accountBusy else { return }
        accountBusy = true
        accountError = nil
        defer { accountBusy = false }
        do {
            try await operation()
        } catch {
            accountError = error.userMessage
        }
    }

    private func resetAccountFeeds() {
        cancelSlotTasks(.browse)
        cancelSlotTasks(.cloud)
        browseState = BrowseState(request: browseState.request)
        cloudState = BrowseState(request: CatalogRequest(site: preferences.site, channel: .cloud))
    }

    func importSession(_ rawCookies: String, pasted: Bool = true) async {
        await runAccountAction {
            let incoming = try Session.fromCookies(rawCookies, pasted: pasted)
            sessionStore.save(incoming)
            resetAccountFeeds()
            session = incoming
            showLoginSheet = false
            do {
                try await network.probe(site: .public, auth: incoming)
                showToast("表站会话已验证")
                await fetchImageQuota()
            } catch {
                accountError = "Cookie 已保存，站点暂时无法验证会话，请重试。"
            }
            invalidateCatalogs()
        }
    }

    func probeSession() async {
        await runAccountAction {
            guard session.connected else { throw CatError("请先登录或导入 Cookie。") }
            try await network.probe(site: preferences.site, auth: session)
            showToast("\(preferences.site.label)会话已验证")
        }
    }

    func refreshPrivatePass() async {
        await runAccountAction {
            let upgraded = try await network.refreshPass(auth: session)
            try await network.probe(site: .private, auth: upgraded)
            sessionStore.save(upgraded)
            session = upgraded
            showToast("里站通行证已刷新")
            invalidateCatalogs()
        }
    }

    func signOut() async {
        await runAccountAction {
            sessionStore.save(Session())
            resetAccountFeeds()
            session = Session()
            await repository.clearAllCache()
            quotaState = LoadState()
            invalidateCatalogs()
            await refreshCacheSize()
            showToast("已退出登录")
        }
    }

    func fetchImageQuota() async {
        guard !quotaState.busy else { return }
        quotaState = LoadState(value: quotaState.value, busy: true)
        do {
            quotaState = LoadState(value: try await repository.quota(session: session))
        } catch {
            quotaState = LoadState(value: quotaState.value, error: error.userMessage)
        }
    }

    func resetImageQuota() async {
        guard !quotaState.busy else { return }
        quotaState = LoadState(value: quotaState.value, busy: true)
        do {
            quotaState = LoadState(value: try await repository.resetQuota(session: session))
            showToast("图片配额已重置")
        } catch {
            quotaState = LoadState(value: quotaState.value, error: error.userMessage)
        }
    }

    func saveProxy(_ raw: String) async -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try await network.applyProxy(trimmed)
            updatePreferences { $0.proxy = trimmed }
            invalidateCatalogs()
            showToast("代理设置已保存")
            return true
        } catch {
            showToast(error.userMessage)
            return false
        }
    }

    func refreshCacheSize() async {
        cacheBytes = await repository.cacheBytes()
    }

    func clearCache() async {
        await repository.clearAllCache()
        await refreshCacheSize()
        showToast("已清理缓存")
    }

    func checkUpdates(manual: Bool) async {
        guard !updateState.busy else { return }
        updateState = LoadState(value: updateState.value, busy: true)
        do {
            let info = try await AppUpdater.checkLatestRelease(network: network)
            updateState = LoadState(value: info)
            if manual && !info.hasUpdate {
                showToast("当前已是最新版本 v\(info.currentVersion)")
            }
        } catch {
            updateState = LoadState(
                value: updateState.value,
                error: manual ? error.userMessage : nil
            )
        }
    }

    // MARK: - Toast

    func showToast(_ text: String) {
        toastTask?.cancel()
        toastMessage = text
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.4))
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.2)) {
                    toastMessage = nil
                }
            }
        }
    }
}
