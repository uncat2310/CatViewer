import Foundation
import SwiftUI

struct BrowseState: Equatable {
    var request: CatalogRequest
    var result: LoadState<Catalog> = LoadState()
    var pageIndex: Int = 1
    var pages: [Int: URL] = [:]
}

/// Typed navigation destinations inside Browse and Library NavigationStacks.
enum NavRoute: Hashable {
    case detail(Gallery, openArchive: Bool = false)
    case tagSearch(query: String, site: Site)
}

@MainActor
@Observable
final class AppState {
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
    private var catalogCache: [CatalogRequest: (Date, BrowseState)] = [:]
    private var browseTask: Task<Void, Never>?
    private var cloudTask: Task<Void, Never>?
    private var browsePrefetchTask: Task<Void, Never>?
    private var cloudPrefetchTask: Task<Void, Never>?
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
        self.downloadManager.refreshInitialCounts(records: initialDownloads)
    }

    // MARK: - Startup

    func onAppAppear() {
        guard !started else { return }
        started = true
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
        var next = preferences
        mutate(&next)
        preferences = next
        preferencesStore.save(next)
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
            let seed = Gallery(url: url.absoluteString, title: "画廊")
            openDetail(seed)
            return
        }
        var next = isCloud ? cloudState.request : browseState.request
        next.query = trimmed
        if !isCloud && next.channel != .latest && next.channel != .watched {
            next.channel = .latest
        }
        loadCatalog(next)
    }

    func openDetail(_ gallery: Gallery, openArchive: Bool = false) {
        let route = NavRoute.detail(gallery, openArchive: openArchive)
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

    func openTagSearch(_ query: String) {
        let route = NavRoute.tagSearch(query: query, site: preferences.site)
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

    // MARK: - Catalog Loading (Memory LRU + Disk SWR Snapshot + Network)

    func loadCatalog(_ request: CatalogRequest, fresh: Bool = false) {
        let isCloud = request.channel == .cloud
        if !fresh, let (savedAt, cached) = catalogCache[request] {
            if cached.result.value != nil,
               isSnapshotFresh(savedAt: savedAt.timeIntervalSince1970, metaMinutes: preferences.metaMinutes) {
                if isCloud {
                    cloudTask?.cancel()
                    cloudState = cached
                } else {
                    browseTask?.cancel()
                    browseState = cached
                }
                return
            } else {
                catalogCache.removeValue(forKey: request)
            }
        }

        let current = isCloud ? cloudState : browseState
        let sameRequest = current.request == request
        let base = sameRequest ? current : BrowseState(request: request)
        let retained = sameRequest ? current.result.value : nil
        let targetURL = sameRequest ? (base.result.value?.url ?? request.url()) : request.url()
        fetchCatalog(isCloud: isCloud, base: base, url: targetURL, pageIndex: base.pageIndex, fresh: fresh, retained: retained)
    }

    func moveCatalog(isCloud: Bool, direction: String) {
        let current = isCloud ? cloudState : browseState
        guard let catalog = current.result.value else { return }
        let target: (URL?, Int) = {
            switch direction {
            case "first": return (catalog.first ?? current.request.url(), 1)
            case "previous": return (catalog.previous, current.pageIndex > 1 ? current.pageIndex - 1 : 0)
            case "next": return (catalog.next, current.pageIndex > 0 ? current.pageIndex + 1 : 0)
            case "last": return (catalog.last, 0)
            default: return (nil, current.pageIndex)
            }
        }()
        guard let url = target.0 else { return }
        fetchCatalog(isCloud: isCloud, base: current, url: url, pageIndex: target.1, fresh: false, retained: catalog)
    }

    func jumpCatalog(isCloud: Bool, targetPage: Int) {
        guard targetPage >= 1 else { return }
        let current = isCloud ? cloudState : browseState
        if targetPage == 1 || current.pages[targetPage] != nil {
            let dest = current.pages[targetPage] ?? current.request.url()
            fetchCatalog(isCloud: isCloud, base: current, url: dest, pageIndex: targetPage, fresh: false, retained: current.result.value)
            return
        }
        let knownStart = current.pages.keys.filter { $0 > 0 && $0 < targetPage }.max() ?? 1
        guard knownStart < targetPage else { return }
        if targetPage - knownStart > 25 {
            showToast("离已访问页太远，请先通过下一页接近目标。")
            return
        }

        if isCloud {
            cloudTask?.cancel()
            cloudPrefetchTask?.cancel()
        } else {
            browseTask?.cancel()
            browsePrefetchTask?.cancel()
        }
        let loadingState = BrowseState(
            request: current.request,
            result: LoadState(value: current.result.value, busy: true),
            pageIndex: current.pageIndex,
            pages: current.pages
        )
        if isCloud { cloudState = loadingState } else { browseState = loadingState }

        let task = Task {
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
                let committed = BrowseState(request: current.request, result: LoadState(value: cursor), pageIndex: targetPage, pages: foundPages)
                commitCatalog(isCloud: isCloud, value: committed)
                scheduleNextPagePrefetch(isCloud: isCloud, nextURL: cursor.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                let failed = BrowseState(
                    request: current.request,
                    result: LoadState(value: current.result.value, error: error.userMessage),
                    pageIndex: current.pageIndex,
                    pages: current.pages
                )
                if isCloud { cloudState = failed } else { browseState = failed }
            }
        }
        if isCloud { cloudTask = task } else { browseTask = task }
    }

    private func fetchCatalog(
        isCloud: Bool,
        base: BrowseState,
        url: URL,
        pageIndex: Int,
        fresh: Bool,
        retained: Catalog?
    ) {
        if isCloud {
            cloudTask?.cancel()
            cloudPrefetchTask?.cancel()
        } else {
            browseTask?.cancel()
            browsePrefetchTask?.cancel()
        }

        let busyState = BrowseState(
            request: base.request,
            result: LoadState(value: retained, busy: true),
            pageIndex: base.pageIndex,
            pages: base.pages
        )
        if isCloud { cloudState = busyState } else { browseState = busyState }

        let task = Task {
            if base.request.channel == .watched && !session.connected {
                let errState = BrowseState(request: base.request, result: LoadState(error: "登录账号后即可查看关注列表。"))
                if isCloud { cloudState = errState } else { browseState = errState }
                return
            }

            // Tier 2: Instant disk JSON snapshot (Stale-While-Revalidate)
            var shownSnapshot: Catalog?
            if !fresh && pageIndex == 1 && url == base.request.url() {
                if let snap = await repository.catalogSnapshot(url: url, session: session, metaMinutes: preferences.metaMinutes) {
                    shownSnapshot = snap.catalog
                    imageCache.prewarmCovers(snap.catalog.galleries, network: network, session: session)
                    var nextPages = base.pages
                    if pageIndex > 0 { nextPages[pageIndex] = snap.catalog.url }
                    let hydrated = BrowseState(
                        request: base.request,
                        result: LoadState(value: snap.catalog, busy: !snap.fresh),
                        pageIndex: pageIndex,
                        pages: nextPages
                    )
                    if snap.fresh {
                        commitCatalog(isCloud: isCloud, value: hydrated)
                        scheduleNextPagePrefetch(isCloud: isCloud, nextURL: snap.catalog.next)
                        return
                    } else {
                        if isCloud { cloudState = hydrated } else { browseState = hydrated }
                    }
                }
            }

            do {
                // Auto-fetch ExHentai igneous pass once when switching to ExHentai while logged in
                if base.request.site == .private && base.request.channel != .top && session.connected && !session.privateReady {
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
                imageCache.prewarmCovers(result.galleries, network: network, session: session)
                var nextPages = base.pages
                if pageIndex > 0 { nextPages[pageIndex] = result.url }
                let committed = BrowseState(
                    request: base.request,
                    result: LoadState(value: result),
                    pageIndex: pageIndex,
                    pages: nextPages
                )
                commitCatalog(isCloud: isCloud, value: committed)
                scheduleNextPagePrefetch(isCloud: isCloud, nextURL: result.next)
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                if let snap = shownSnapshot {
                    var nextPages = base.pages
                    if pageIndex > 0 { nextPages[pageIndex] = snap.url }
                    let fallback = BrowseState(
                        request: base.request,
                        result: LoadState(value: snap),
                        pageIndex: pageIndex,
                        pages: nextPages
                    )
                    if isCloud { cloudState = fallback } else { browseState = fallback }
                    showToast("当前显示缓存内容，\(error.userMessage)")
                } else {
                    let failed = BrowseState(
                        request: base.request,
                        result: LoadState(value: base.result.value, error: error.userMessage),
                        pageIndex: base.pageIndex,
                        pages: base.pages
                    )
                    if isCloud { cloudState = failed } else { browseState = failed }
                }
            }
        }
        if isCloud { cloudTask = task } else { browseTask = task }
    }

    private func commitCatalog(isCloud: Bool, value: BrowseState) {
        catalogCache[value.request] = (Date(), value)
        if catalogCache.count > 18 {
            if let oldest = catalogCache.min(by: { $0.value.0 < $1.value.0 })?.key {
                catalogCache.removeValue(forKey: oldest)
            }
        }
        if isCloud { cloudState = value } else { browseState = value }
    }

    private func scheduleNextPagePrefetch(isCloud: Bool, nextURL: URL?) {
        if isCloud {
            cloudPrefetchTask?.cancel()
            cloudPrefetchTask = nil
        } else {
            browsePrefetchTask?.cancel()
            browsePrefetchTask = nil
        }
        guard let nextURL else { return }
        let activeSession = session
        let metaMinutes = preferences.metaMinutes
        let task = Task { [weak self] in
            // Let current page's covers finish first so prefetch never competes for bandwidth
            try? await Task.sleep(for: .milliseconds(320))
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
                    limit: 16,
                    maxPixelSize: 520
                )
            }
        }
        if isCloud { cloudPrefetchTask = task } else { browsePrefetchTask = task }
    }

    func invalidateCatalogs() {
        browsePrefetchTask?.cancel()
        cloudPrefetchTask?.cancel()
        catalogCache.removeAll()
        loadCatalog(browseState.request, fresh: true)
        if selectedShelf == .cloud && session.connected {
            loadCatalog(cloudState.request, fresh: true)
        }
    }

    func invalidateCloudCatalog() {
        catalogCache = catalogCache.filter { $0.key.channel != .cloud }
        if selectedShelf == .cloud || cloudState.result.value != nil {
            loadCatalog(cloudState.request, fresh: true)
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

    func importSession(_ rawCookies: String) async {
        guard !accountBusy else { return }
        accountBusy = true
        accountError = nil
        defer { accountBusy = false }

        do {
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
        } catch {
            accountError = error.userMessage
        }
    }

    func probeSession() async {
        guard !accountBusy else { return }
        accountBusy = true
        accountError = nil
        defer { accountBusy = false }

        do {
            guard session.connected else { throw CatError("请先登录或导入 Cookie。") }
            try await network.probe(site: preferences.site, auth: session)
            showToast("\(preferences.site.label)会话已验证")
        } catch {
            accountError = error.userMessage
        }
    }

    func refreshPrivatePass() async {
        guard !accountBusy else { return }
        accountBusy = true
        accountError = nil
        defer { accountBusy = false }

        do {
            let upgraded = try await network.refreshPass(auth: session)
            try await network.probe(site: .private, auth: upgraded)
            sessionStore.save(upgraded)
            session = upgraded
            showToast("里站通行证已刷新")
            invalidateCatalogs()
        } catch {
            accountError = error.userMessage
        }
    }

    func signOut() async {
        guard !accountBusy else { return }
        accountBusy = true
        accountError = nil
        defer { accountBusy = false }

        sessionStore.save(Session())
        session = Session()
        await repository.clearAllCache()
        cloudTask?.cancel()
        cloudState = BrowseState(request: CatalogRequest(site: preferences.site, channel: .cloud))
        quotaState = LoadState()
        invalidateCatalogs()
        await refreshCacheSize()
        showToast("已退出登录")
    }

    func fetchImageQuota() async {
        guard !quotaState.busy else { return }
        quotaState = LoadState(value: quotaState.value, busy: true)
        do {
            let q = try await repository.quota(session: session)
            quotaState = LoadState(value: q)
        } catch {
            quotaState = LoadState(value: quotaState.value, error: error.userMessage)
        }
    }

    func resetImageQuota() async {
        guard !quotaState.busy else { return }
        quotaState = LoadState(value: quotaState.value, busy: true)
        do {
            let q = try await repository.resetQuota(session: session)
            quotaState = LoadState(value: q)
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
        catalogCache.removeAll()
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
