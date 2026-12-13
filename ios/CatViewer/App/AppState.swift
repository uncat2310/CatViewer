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
    let downloadStore = DownloadStore()
    let imageCache = ImageCache()
    let network: NetworkClient
    let repository: GalleryRepository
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
            var latest: LibraryEntry?
            var favEntries: [LibraryEntry] = []
            var histEntries: [LibraryEntry] = []
            for entry in entries.values {
                if entry.favorite { favEntries.append(entry) }
                if entry.page > 0 {
                    histEntries.append(entry)
                    if latest == nil || entry.timestamp > latest!.timestamp {
                        latest = entry
                    }
                }
            }
            favEntries.sort { $0.timestamp > $1.timestamp }
            histEntries.sort { $0.timestamp > $1.timestamp }
            return (latest, favEntries.map(\.gallery), histEntries.map(\.gallery))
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
        loadCatalog(nextBrowse)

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
        let sameRequest = current.request == request
        let base = sameRequest ? current : BrowseState(request: request)
        let retained = sameRequest ? current.result.value : nil
        let targetURL = sameRequest ? (base.result.value?.url ?? request.url()) : request.url()
        return fetchCatalog(slot: slot, base: base, url: targetURL, pageIndex: base.pageIndex, fresh: fresh, retained: retained)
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
        fetchCatalog(slot: slot, base: current, url: url, pageIndex: target.1, fresh: false, retained: catalog)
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
        let lastLoadedPage = current.pageStarts.last?.page ?? current.pageIndex
        let nextPageNumber = lastLoadedPage > 0 ? lastLoadedPage + 1 : 0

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
                self.scheduleNextPagePrefetch(slot: slot, nextURL: nextCat.next)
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
            fetchCatalog(slot: slot, base: current, url: dest, pageIndex: targetPage, fresh: false, retained: current.result.value)
            return
        }
        let knownStart = current.pages.keys.filter { $0 > 0 && $0 < targetPage }.max() ?? 1
        guard knownStart < targetPage else { return }
        if targetPage - knownStart > 25 {
            showToast("离已访问页太远，请先通过下一页接近目标。")
            return
        }

        cancelSlotTasks(slot)
        setCatalogState(
            BrowseState(
                request: current.request,
                result: LoadState(value: current.result.value, busy: true),
                pageIndex: current.pageIndex,
                pages: current.pages,
                pageStarts: current.pageStarts,
                appendingMore: false,
                appendError: nil,
                activeVisiblePage: current.activeVisiblePage,
                scrollResetToken: current.scrollResetToken
            ),
            for: slot
        )

        catalogTasks[slot] = Task {
            do {
                var cursor = try await repository.catalog(
                    url: current.pages[knownStart] ?? current.request.url(),
                    session: session,
                    metaMinutes: preferences.metaMinutes
                )
                var foundPages = current.pages
                for idx in (knownStart + 1)...targetPage {
                    try Task.checkCancellation()
                    guard let nextURL = cursor.next else {
                        throw CatError("第 \(targetPage) 页超出列表范围。")
                    }
                    cursor = try await repository.catalog(url: nextURL, session: session, metaMinutes: preferences.metaMinutes)
                    foundPages[idx] = cursor.url
                }
                imageCache.prewarmCovers(cursor.galleries, network: network, session: session, maxPixelSize: 520)
                setCatalogState(
                    BrowseState(
                        request: current.request,
                        result: LoadState(value: cursor),
                        pageIndex: targetPage,
                        pages: foundPages,
                        pageStarts: [PageBoundary(startIndex: 0, page: targetPage)],
                        appendingMore: false,
                        appendError: nil,
                        activeVisiblePage: targetPage,
                        scrollResetToken: current.scrollResetToken &+ 1
                    ),
                    for: slot
                )
                scheduleNextPagePrefetch(slot: slot, nextURL: cursor.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                setCatalogState(
                    BrowseState(
                        request: current.request,
                        result: LoadState(value: current.result.value, error: error.userMessage),
                        pageIndex: current.pageIndex,
                        pages: current.pages,
                        pageStarts: current.pageStarts,
                        appendingMore: false,
                        appendError: nil,
                        activeVisiblePage: current.activeVisiblePage,
                        scrollResetToken: current.scrollResetToken
                    ),
                    for: slot
                )
            }
        }
    }

    @discardableResult
    private func fetchCatalog(
        slot: CatalogSlot,
        base: BrowseState,
        url: URL,
        pageIndex: Int,
        fresh: Bool,
        retained: Catalog?
    ) -> Task<Void, Never> {
        cancelSlotTasks(slot)
        let baseResetToken = base.scrollResetToken
        setCatalogState(
            BrowseState(
                request: base.request,
                result: LoadState(value: retained, busy: true),
                pageIndex: base.pageIndex,
                pages: base.pages,
                pageStarts: base.pageStarts,
                appendingMore: false,
                appendError: nil,
                activeVisiblePage: base.activeVisiblePage,
                scrollResetToken: baseResetToken
            ),
            for: slot
        )

        let task = Task {
            if base.request.channel == .watched && !session.connected {
                setCatalogState(
                    BrowseState(
                        request: base.request,
                        result: LoadState(error: "登录账号后即可查看关注列表。"),
                        scrollResetToken: baseResetToken &+ 1
                    ),
                    for: slot
                )
                return
            }

            // Tier 1 & 2: Instant memory LRU hit or disk JSON snapshot (Stale-While-Revalidate)
            var shownSnapshot: Catalog?
            let nextResetToken = baseResetToken &+ 1
            if !fresh {
                if let snap = await repository.catalogSnapshot(url: url, session: session, metaMinutes: preferences.metaMinutes) {
                    try? Task.checkCancellation()
                    if Task.isCancelled { return }
                    shownSnapshot = snap.catalog
                    imageCache.prewarmCovers(snap.catalog.galleries, network: network, session: session, maxPixelSize: 520)
                    var nextPages = base.pages
                    if pageIndex > 0 { nextPages[pageIndex] = snap.catalog.url }
                    let hydrated = BrowseState(
                        request: base.request,
                        result: LoadState(value: snap.catalog, busy: !snap.fresh),
                        pageIndex: pageIndex,
                        pages: nextPages,
                        pageStarts: [PageBoundary(startIndex: 0, page: pageIndex)],
                        appendingMore: false,
                        appendError: nil,
                        activeVisiblePage: pageIndex,
                        scrollResetToken: nextResetToken
                    )
                    setCatalogState(hydrated, for: slot)
                    if snap.fresh {
                        scheduleNextPagePrefetch(slot: slot, nextURL: snap.catalog.next)
                        return
                    }
                }
            }

            do {
                if base.request.site == .private && session.connected && !session.privateReady {
                    if let upgraded = try? await network.refreshPass(auth: session) {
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
                imageCache.prewarmCovers(result.galleries, network: network, session: session, maxPixelSize: 520)
                var nextPages = base.pages
                if pageIndex > 0 { nextPages[pageIndex] = result.url }
                setCatalogState(
                    BrowseState(
                        request: base.request,
                        result: LoadState(value: result),
                        pageIndex: pageIndex,
                        pages: nextPages,
                        pageStarts: [PageBoundary(startIndex: 0, page: pageIndex)],
                        appendingMore: false,
                        appendError: nil,
                        activeVisiblePage: pageIndex,
                        scrollResetToken: shownSnapshot == nil ? nextResetToken : catalogState(for: slot).scrollResetToken
                    ),
                    for: slot
                )
                scheduleNextPagePrefetch(slot: slot, nextURL: result.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                if let snap = shownSnapshot {
                    var nextPages = base.pages
                    if pageIndex > 0 { nextPages[pageIndex] = snap.url }
                    setCatalogState(
                        BrowseState(
                            request: base.request,
                            result: LoadState(value: snap),
                            pageIndex: pageIndex,
                            pages: nextPages,
                            pageStarts: [PageBoundary(startIndex: 0, page: pageIndex)],
                            appendingMore: false,
                            appendError: nil,
                            activeVisiblePage: pageIndex,
                            scrollResetToken: catalogState(for: slot).scrollResetToken
                        ),
                        for: slot
                    )
                    showToast("当前显示缓存内容，\(error.userMessage)")
                } else {
                    setCatalogState(
                        BrowseState(
                            request: base.request,
                            result: LoadState(value: base.result.value, error: error.userMessage),
                            pageIndex: base.pageIndex,
                            pages: base.pages,
                            pageStarts: base.pageStarts,
                            appendingMore: false,
                            appendError: nil,
                            activeVisiblePage: base.activeVisiblePage,
                            scrollResetToken: baseResetToken
                        ),
                        for: slot
                    )
                }
            }
        }
        catalogTasks[slot] = task
        return task
    }

    private func scheduleNextPagePrefetch(slot: CatalogSlot, nextURL: URL?) {
        catalogPrefetchTasks[slot]?.cancel()
        catalogPrefetchTasks[slot] = nil
        guard let nextURL else { return }
        let activeSession = session
        let metaMinutes = preferences.metaMinutes
        catalogPrefetchTasks[slot] = Task { [weak self] in
            // Brief 80ms head-start for visible covers, then prefetch 2 pages ahead for instant consecutive flips
            try? await Task.sleep(for: .milliseconds(80))
            guard let self, !Task.isCancelled else { return }
            if let nextCatalog = await self.repository.prefetchCatalog(
                url: nextURL,
                session: activeSession,
                metaMinutes: metaMinutes
            ), !Task.isCancelled {
                self.imageCache.prewarmCovers(
                    nextCatalog.galleries,
                    network: self.network,
                    session: activeSession,
                    limit: 20,
                    maxPixelSize: 520
                )
                if let secondNextURL = nextCatalog.next, !Task.isCancelled {
                    if let secondCatalog = await self.repository.prefetchCatalog(
                        url: secondNextURL,
                        session: activeSession,
                        metaMinutes: metaMinutes
                    ), !Task.isCancelled {
                        self.imageCache.prewarmCovers(
                            secondCatalog.galleries,
                            network: self.network,
                            session: activeSession,
                            limit: 12,
                            maxPixelSize: 520
                        )
                    }
                }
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

    func invalidateCloudCatalog() {
        cancelSlotTasks(.cloud)
        if selectedShelf == .cloud || cloudState.result.value != nil {
            loadCatalog(cloudState.request, fresh: true)
        }
    }

    func removeCloudFavorite(_ gallery: Gallery) {
        guard session.connected else {
            showToast("请先登录账号")
            return
        }
        let previousState = cloudState
        catalogPrefetchTasks[.cloud]?.cancel()
        catalogPrefetchTasks[.cloud] = nil
        if let cat = cloudState.result.value,
           let removedIndex = cat.galleries.firstIndex(where: { $0.key == gallery.key }) {
            var remaining = cat.galleries
            remaining.remove(at: removedIndex)
            let updated = Catalog(
                galleries: remaining,
                url: cat.url,
                first: cat.first,
                previous: cat.previous,
                next: cat.next,
                last: cat.last,
                folders: cat.folders,
                resultCount: cat.resultCount
            )
            cloudState = BrowseState(
                request: cloudState.request,
                result: LoadState(value: updated, busy: cloudState.result.busy),
                pageIndex: cloudState.pageIndex,
                pages: cloudState.pages,
                pageStarts: cloudState.pageStarts.adjustingForRemoval(at: removedIndex),
                appendingMore: cloudState.appendingMore,
                appendError: cloudState.appendError,
                activeVisiblePage: cloudState.activeVisiblePage,
                scrollResetToken: cloudState.scrollResetToken
            )
        }
        let activeSession = session
        let optimistic = cloudState
        Task {
            do {
                try await repository.updateFavorite(gallery: gallery, slot: nil, note: "", session: activeSession)
                guard activeSession == session else { return }
                if cloudState != optimistic { invalidateCloudCatalog() }
                showToast("已移出云端收藏")
            } catch {
                guard activeSession == session else { return }
                if cloudState == optimistic {
                    cloudState = previousState
                } else {
                    invalidateCloudCatalog()
                }
                showToast(error.userMessage)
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
        library[gallery.key] = updated
        if latestResumeEntry == nil || updated.timestamp >= latestResumeEntry!.timestamp {
            latestResumeEntry = updated
        }
        readingHistoryGalleries.removeAll { $0.key == gallery.key }
        readingHistoryGalleries.insert(gallery, at: 0)
    }

    func toggleLocalFavorite(gallery: Gallery) {
        let updated = libraryStore.toggleFavorite(gallery: gallery)
        if !updated.favorite && updated.page == 0 {
            library.removeValue(forKey: gallery.key)
        } else {
            library[gallery.key] = updated
        }
        localFavoriteGalleries.removeAll { $0.key == gallery.key }
        if updated.favorite {
            localFavoriteGalleries.insert(gallery, at: 0)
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
            let snapshot = library
            Task {
                let derived = await Self.computeDerivedLibrary(snapshot)
                self.latestResumeEntry = derived.latestResume
            }
        }
        showToast("已清除阅读进度")
    }

    func clearHistory() {
        library = libraryStore.clearHistory()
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

    func importSession(_ rawCookies: String) async {
        await runAccountAction {
            let incoming = try Session.fromCookies(rawCookies)
            sessionStore.save(incoming)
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
            session = Session()
            await repository.clearAllCache()
            cancelSlotTasks(.cloud)
            cloudState = BrowseState(request: CatalogRequest(site: preferences.site, channel: .cloud))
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
