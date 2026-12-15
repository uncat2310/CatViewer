import CoreGraphics
import Foundation
import os
#if os(macOS)
import Darwin
#endif

/// Cancellation-aware semaphore for the metadata and image transfer limits.
actor AsyncGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Void, Error>
    }

    private var permits: Int
    private var waiters: [Waiter] = []

    init(permits: Int) {
        self.permits = max(1, permits)
    }

    func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        try await acquire()
        defer { release() }
        try Task.checkCancellation()
        return try await operation()
    }

    private func acquire() async throws {
        try Task.checkCancellation()
        if permits > 0 {
            permits -= 1
            return
        }
        let waiterId = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                if Task.isCancelled {
                    cont.resume(throwing: CancellationError())
                    return
                }
                waiters.append(Waiter(id: waiterId, continuation: cont))
            }
        } onCancel: {
            Task { await self.cancelWaiter(id: waiterId) }
        }
    }

    private func cancelWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(throwing: CancellationError())
        }
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.continuation.resume()
        } else {
            permits += 1
        }
    }
}

enum PreparedDownload: Sendable {
    case cached(Int64)
    case transfer(@Sendable () async throws -> Int64)

    func finish() async throws -> Int64 {
        switch self {
        case .cached(let size): return size
        case .transfer(let download): return try await download()
        }
    }
}

/// Keep a bounded window of resolved URLs. No extra image buffers or unbounded task queue.
enum DownloadPipeline {
    static func workers(quality: PictureQuality, requested: Int) -> Int {
        switch quality {
        case .standard: min(8, max(1, requested))
        case .preferred: min(2, max(1, requested))
        case .original: 1
        }
    }

    @MainActor
    static func run(
        missing: IndexSet, quality: PictureQuality, requested: Int,
        prepare: @escaping @Sendable (Int) async throws -> PreparedDownload,
        completed: (Int64) throws -> Void
    ) async throws {
        let limit = workers(quality: quality, requested: requested)
        let overlap = quality == .standard && limit > 1
        let window = overlap ? limit + min(limit, 4) : limit
        let metadata = AsyncGate(permits: min(limit, 6))
        let images = AsyncGate(permits: limit)
        var pages = missing.makeIterator()

        // A cache hit doesn't publish a show key. Prime the first actual network page only.
        while let first = pages.next() {
            try Task.checkCancellation()
            let plan = try await prepare(first)
            try Task.checkCancellation()
            if case .cached(let bytes) = plan {
                try completed(bytes)
                continue
            }

            try await withThrowingTaskGroup(of: Int64.self) { group in
                func schedule() {
                    guard let page = pages.next() else { return }
                    group.addTask(priority: .utility) {
                        let next = try await metadata.withPermit { try await prepare(page) }
                        return try await images.withPermit { try await next.finish() }
                    }
                }
                group.addTask(priority: .utility) {
                    try await images.withPermit { try await plan.finish() }
                }
                // Original requests retain their conservative first-page pacing.
                if overlap { for _ in 1..<window { schedule() } }
                var primed = overlap
                while let bytes = try await group.next() {
                    try Task.checkCancellation()
                    try completed(bytes)
                    if !primed {
                        for _ in 1..<window { schedule() }
                        primed = true
                    }
                    schedule()
                }
            }
            return
        }
    }
}

actor GalleryRepository {
    private let network: NetworkClient
    private let downloads: DownloadStore
    private let imageCache: ImageCache
    private let metadataDir: URL
    private let snapshotsDir: URL
    private let imagesDir: URL

    private struct TimedDetail {
        let value: GalleryDetail
        let expires: Date
        var lastUsed: Date
    }
    private struct TimedPage {
        let value: ImagePage
        let expires: Date
        var lastUsed: Date
    }
    private struct RouteKey {
        let showKey: String?
        let retryAt: Date
        var lastUsed: Date
    }
    private struct TimedCatalog {
        let value: Catalog
        let expires: Date
        var lastUsed: Date
    }

    // Allow navigation to read a warm page in the selection transaction. No I/O under the lock.
    private nonisolated let catalogMemoryCache = OSAllocatedUnfairLock(initialState: [String: TimedCatalog]())
    private var inflightCatalogs: [String: Task<Catalog, Error>] = [:]
    private var detailsCache: [String: TimedDetail] = [:]
    private var routesCache: [String: RouteKey] = [:]
    private var pageMetaCache: [String: TimedPage] = [:]
    private var slowHosts: [String: Date] = [:]
    private var recentReads: [String: Date] = [:]
    private var inflightPages: [String: Task<URL, Error>] = [:]
    private var inflightDetails: [String: Task<GalleryDetail, Error>] = [:]
    private var inflightSheets: [String: Task<CGImage?, Never>] = [:]
    private var lastTrim = Date.distantPast
    private var isTrimming = false
    private let showPageGate = AsyncGate(permits: 6)

    init(network: NetworkClient, downloads: DownloadStore, imageCache: ImageCache) {
        self.network = network
        self.downloads = downloads
        self.imageCache = imageCache
        let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("CatViewer", isDirectory: true)
        self.metadataDir = root.appendingPathComponent("catalog", isDirectory: true)
        self.snapshotsDir = root.appendingPathComponent("catalog_snap", isDirectory: true)
        self.imagesDir = root.appendingPathComponent("images", isDirectory: true)
        let fm = FileManager.default
        try? fm.createDirectory(at: metadataDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: snapshotsDir, withIntermediateDirectories: true)
        try? fm.createDirectory(at: imagesDir, withIntermediateDirectories: true)
    }

    private func offActor<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await Task.detached(priority: priority, operation: work).value
    }

    private func offActorValue<T: Sendable>(priority: TaskPriority = .userInitiated, _ work: @escaping @Sendable () -> T) async -> T {
        await Task.detached(priority: priority, operation: work).value
    }

    // MARK: - Catalog & SWR Snapshots

    private nonisolated func memorySnapshot(_ key: String) -> (catalog: Catalog, fresh: Bool)? {
        catalogMemoryCache.withLock { entries in
            guard var entry = entries[key] else { return nil }
            entry.lastUsed = Date()
            entries[key] = entry
            return (entry.value, entry.expires > entry.lastUsed)
        }
    }

    nonisolated func cachedCatalog(url: URL, session: Session) -> Catalog? {
        guard let hit = memorySnapshot("\(session.cacheKey)|\(url.absoluteString)"), hit.fresh else { return nil }
        return hit.catalog
    }

    func rememberCatalog(_ catalog: Catalog, for url: URL, session: Session, expires: Date) {
        let key = "\(session.cacheKey)|\(url.absoluteString)"
        catalogMemoryCache.withLock { entries in
            entries[key] = TimedCatalog(value: catalog, expires: expires, lastUsed: Date())
            trimDictionary(&entries, maxCount: 36, sortKey: \.lastUsed)
        }
    }

    func catalogSnapshot(url: URL, session: Session, metaMinutes: Int) async -> (catalog: Catalog, fresh: Bool)? {
        let key = "\(session.cacheKey)|\(url.absoluteString)"
        if let hit = memorySnapshot(key) { return hit }
        let file = snapshotsDir.appendingPathComponent("\(sha256Hex(key)).json")
        let snapshot = await Task.detached(priority: .userInitiated) { () -> CatalogSnapshot? in
            guard let data = try? Data(contentsOf: file) else { return nil }
            return try? JSONDecoder().decode(CatalogSnapshot.self, from: data)
        }.value
        // A concurrent refresh takes precedence over an older disk read.
        if let hit = memorySnapshot(key) { return hit }
        guard let snapshot else { return nil }
        let checkProfile = session.connected && url.path == "/" && url.query == nil
        let fresh = !checkProfile && isSnapshotFresh(savedAt: snapshot.savedAt, metaMinutes: metaMinutes)
        if fresh {
            let expires = Date(timeIntervalSince1970: snapshot.savedAt + TimeInterval(metaMinutes * 60))
            rememberCatalog(snapshot.catalog, for: url, session: session, expires: expires)
        }
        return (snapshot.catalog, fresh)
    }

    func catalog(url: URL, session: Session, metaMinutes: Int, fresh: Bool = false) async throws -> Catalog {
        let key = "\(session.cacheKey)|\(url.absoluteString)"
        if !fresh, let hit = cachedCatalog(url: url, session: session) { return hit }
        if !fresh, let existing = inflightCatalogs[key] {
            return try await existing.value
        }
        let task = Task<Catalog, Error> {
            let result = try await self.fetchMetadata(url: url, session: session, metaMinutes: metaMinutes, fresh: fresh) { u, html in
                try HTMLParser.catalog(base: u, html: html)
            }
            self.writeSnapshot(scopeKey: session.cacheKey, url: url, catalog: result)
            return result
        }
        inflightCatalogs[key] = task
        defer { inflightCatalogs.removeValue(forKey: key) }
        let result = try await task.value
        let ttl = TimeInterval(max(metaMinutes, 1) * 60)
        rememberCatalog(result, for: url, session: session, expires: Date().addingTimeInterval(ttl))
        return result
    }

    /// Quietly prefetches a catalog URL into memory/disk cache if not already fresh or in-flight.
    func prefetchCatalog(url: URL, session: Session, metaMinutes: Int) async -> Catalog? {
        if let hit = cachedCatalog(url: url, session: session) {
            return hit
        }
        return try? await catalog(url: url, session: session, metaMinutes: metaMinutes, fresh: false)
    }

    private func writeSnapshot(scopeKey: String, url: URL, catalog: Catalog) {
        let file = snapshotsDir.appendingPathComponent("\(sha256Hex("\(scopeKey)|\(url.absoluteString)")).json")
        Task.detached(priority: .utility) {
            let snap = CatalogSnapshot(savedAt: Date().timeIntervalSince1970, catalog: catalog)
            if let data = try? JSONEncoder().encode(snap) {
                try? data.write(to: file, options: .atomic)
            }
        }
    }

    // MARK: - Detail & Overview Index

    func cachedDetail(gallery: Gallery, overview: Int = 0, session: Session, metaMinutes: Int) async -> (detail: GalleryDetail, fresh: Bool)? {
        guard let root = galleryAddress(gallery.url) else { return nil }
        let key = "\(session.cacheKey)|\(root.absoluteString)|\(overview)"
        let now = Date()
        if var mem = detailsCache[key] {
            mem.lastUsed = now
            detailsCache[key] = mem
            return (mem.value, mem.expires > now)
        }
        let url = overview > 0 ? root.appendingQueryItem(name: "p", value: String(overview)) : root
        let file = metadataDir.appendingPathComponent("\(sha256Hex("\(session.cacheKey)|\(url.absoluteString)")).html")
        let ttl = TimeInterval(metaMinutes * 60)
        let loaded: (GalleryDetail, Bool)? = await Task.detached(priority: .userInitiated) {
            guard FileManager.default.fileExists(atPath: file.path),
                  let html = try? String(contentsOf: file, encoding: .utf8),
                  let parsed = try? HTMLParser.detail(base: url, html: html)
            else { return nil }
            let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let age = Date().timeIntervalSince(mtime)
            let isFresh = ttl > 0 && age >= 0 && age < ttl
            return (parsed, isFresh)
        }.value
        guard let (parsed, isFresh) = loaded else { return nil }
        if isFresh {
            let stamp = Date()
            detailsCache[key] = TimedDetail(value: parsed, expires: stamp.addingTimeInterval(max(ttl, 30)), lastUsed: stamp)
            trimDictionary(&detailsCache, maxCount: 48, sortKey: \.lastUsed)
        }
        return (parsed, isFresh)
    }

    func detail(
        gallery: Gallery,
        overview: Int = 0,
        session: Session,
        metaMinutes: Int,
        fresh: Bool = false
    ) async throws -> GalleryDetail {
        guard let root = galleryAddress(gallery.url) else {
            throw CatError("画廊链接无效。")
        }
        let key = "\(session.cacheKey)|\(root.absoluteString)|\(overview)"
        let now = Date()
        if !fresh, var cached = detailsCache[key], cached.expires > now {
            cached.lastUsed = now
            detailsCache[key] = cached
            return cached.value
        }
        if !fresh, let existing = inflightDetails[key] {
            return try await existing.value
        }
        let task = Task<GalleryDetail, Error> {
            let url = overview > 0 ? root.appendingQueryItem(name: "p", value: String(overview)) : root
            return try await self.fetchMetadata(url: url, session: session, metaMinutes: metaMinutes, fresh: fresh) {
                try HTMLParser.detail(base: $0, html: $1)
            }
        }
        inflightDetails[key] = task
        defer { inflightDetails.removeValue(forKey: key) }
        let value = try await task.value
        let ttl = TimeInterval(metaMinutes * 60)
        let stamp = Date()
        detailsCache[key] = TimedDetail(value: value, expires: stamp.addingTimeInterval(max(ttl, 30)), lastUsed: stamp)
        trimDictionary(&detailsCache, maxCount: 48, sortKey: \.lastUsed)
        return value
    }

    func warmPageIndex(gallery: Gallery, currentPage: Int, session: Session, metaMinutes: Int) async {
        guard gallery.pages > 1 else { return }
        guard let first = try? await detail(gallery: gallery, overview: 0, session: session, metaMinutes: metaMinutes),
              let chunkSize = first.previews.keys.max(), chunkSize > 0
        else { return }
        let currentChunk = (currentPage - 1) / chunkSize
        let chunkEnd = (currentChunk + 1) * chunkSize
        if currentPage >= chunkEnd - 8 && chunkEnd < gallery.pages {
            _ = try? await detail(gallery: gallery, overview: currentChunk + 1, session: session, metaMinutes: metaMinutes)
        }
    }

    private func fetchMetadata<T: Sendable>(
        url: URL,
        session: Session,
        metaMinutes: Int,
        fresh: Bool,
        parse: @escaping @Sendable (URL, String) throws -> T
    ) async throws -> T {
        let file = metadataDir.appendingPathComponent("\(sha256Hex("\(session.cacheKey)|\(url.absoluteString)")).html")
        let ttl = TimeInterval(metaMinutes * 60)
        if !fresh && ttl > 0 {
            let diskHit: T? = await Task.detached(priority: .userInitiated) {
                let fm = FileManager.default
                guard fm.fileExists(atPath: file.path) else { return nil }
                let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let age = Date().timeIntervalSince(mtime)
                guard age >= 0 && age < ttl, let html = try? String(contentsOf: file, encoding: .utf8) else {
                    return nil
                }
                if let parsed = try? parse(url, html) {
                    return parsed
                }
                try? fm.removeItem(at: file)
                return nil
            }.value
            if let diskHit { return diskHit }
        }

        let html = try await network.fetchHTML(url, session: session)
        let parsed: T = try await Task.detached(priority: .userInitiated) {
            try parse(url, html)
        }.value
        if ttl > 0 {
            Task.detached(priority: .utility) {
                try? Data(html.utf8).write(to: file, options: .atomic)
            }
        }
        return parsed
    }

    // MARK: - Page Image Resolution & H@H Failover

    private func pageDiskKey(gallery: Gallery, number: Int, quality: PictureQuality, session: Session) -> String {
        // Excludes `session.pass` (igneous) so refreshing ExHentai pass never orphans cached page images.
        sha256Hex("\(session.member)|\(session.hash)|\(gallery.key)|\(gallery.url)|\(number)|\(quality.rawValue)")
    }

    func page(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        session: Session,
        metaMinutes: Int,
        cacheMb: Int,
        offline: Bool = false,
        reload: Bool = false
    ) async throws -> URL {
        if !reload, let record = downloads.record(for: gallery.key), (offline || record.quality == quality) {
            let offlineFile = downloads.pageFileURL(gallery: gallery, page: number, quality: record.quality)
            if FileManager.default.fileExists(atPath: offlineFile.path) {
                return offlineFile
            }
        }
        if offline {
            throw CatError("这一页尚未下载。联网后可继续下载。")
        }

        let key = pageDiskKey(gallery: gallery, number: number, quality: quality, session: session)
        let target = imagesDir.appendingPathComponent("\(key).image")

        if !reload && FileManager.default.fileExists(atPath: target.path) {
            recentReads[target.path] = Date()
            return target
        }

        if !reload, let existing = inflightPages[key] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            let transfer = try await self.preparePageTransfer(
                gallery: gallery,
                number: number,
                quality: quality,
                session: session,
                metaMinutes: metaMinutes,
                reload: reload
            )
            let data = try await transfer()
            try await Task.detached(priority: .userInitiated) {
                try data.write(to: target, options: .atomic)
            }.value
            self.recentReads[target.path] = Date()
            self.trimCacheIfNeeded(cacheMb: cacheMb)
            return target
        }

        inflightPages[key] = task
        defer { inflightPages.removeValue(forKey: key) }
        return try await task.value
    }

    func prepareDownload(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        target: URL,
        session: Session,
        metaMinutes: Int
    ) async throws -> PreparedDownload {
        try Task.checkCancellation()
        let key = pageDiskKey(gallery: gallery, number: number, quality: quality, session: session)
        let cached = imagesDir.appendingPathComponent("\(key).image")

        let existingOrCopied: Int64? = try await Task.detached(priority: .utility) {
            let fm = FileManager.default
            if fm.fileExists(atPath: target.path) {
                let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                if size > 0 { return 0 }
            }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let size = try? cached.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 0 else { return nil }
            #if os(macOS)
            // APFS clones share storage until either file changes. Never depend on the cache after promotion.
            if clonefile(cached.path, target.path, 0) == 0 { return Int64(size) }
            #endif
            guard let data = try? Data(contentsOf: cached, options: .mappedIfSafe), !data.isEmpty else { return nil }
            try data.write(to: target, options: .atomic)
            return Int64(data.count)
        }.value
        if let bytes = existingOrCopied { return .cached(bytes) }

        try Task.checkCancellation()
        let transfer = try await preparePageTransfer(
            gallery: gallery, number: number, quality: quality, session: session,
            metaMinutes: metaMinutes, reload: false)
        return .transfer {
            let data = try await transfer()
            try Task.checkCancellation()
            try data.write(to: target, options: .atomic)
            return Int64(data.count)
        }
    }

    private func preparePageTransfer(
        gallery: Gallery, number: Int, quality: PictureQuality, session: Session, metaMinutes: Int, reload: Bool
    ) async throws -> @Sendable () async throws -> Data {
        let url = try await pageAddress(gallery: gallery, number: number, session: session, metaMinutes: metaMinutes)
        try Task.checkCancellation()
        let image = try await resolveImage(pageURL: url, gallery: gallery, number: number, session: session, reload: reload)
        return {
            try Task.checkCancellation()
            return try await self.fetchPageData(
                initialURL: url, imagePage: image, gallery: gallery, number: number,
                quality: quality, session: session, reload: reload)
        }
    }

    private func fetchPageData(
        initialURL: URL, imagePage: ImagePage, gallery: Gallery, number: Int,
        quality: PictureQuality, session: Session, reload: Bool
    ) async throws -> Data {
        do {
            return try await fetchWithFailover(
                pageURL: initialURL,
                initial: imagePage,
                quality: quality,
                session: session,
                forceSwitch: reload
            )
        } catch {
            evictPageMeta(gallery: gallery, number: number, session: session)
            throw error
        }
    }

    private func parseImageOffActor(base: URL, html: String) async throws -> ImagePage {
        try await offActor { try HTMLParser.image(base: base, html: html) }
    }

    private func fetchWithFailover(
        pageURL: URL,
        initial: ImagePage,
        quality: PictureQuality,
        session: Session,
        forceSwitch: Bool
    ) async throws -> Data {
        var currentURL = pageURL
        var current = initial
        let host = current.image.host?.lowercased() ?? ""
        if (forceSwitch || isHostSlow(host)), let nl = current.retryKey {
            currentURL = currentURL.appendingQueryItem(name: "nl", value: nl)
            let html = try await network.fetchHTML(currentURL, session: session)
            current = try await parseImageOffActor(base: currentURL, html: html)
        }

        var lastError: Error?
        let maxAttempts = current.retryKey != nil ? 3 : 1
        for attempt in 0..<maxAttempts {
            let hasNextHop = attempt < maxAttempts - 1 && current.retryKey != nil
            let quick = hasNextHop && quality != .original
            do {
                let data = try await fetchQuality(data: current, quality: quality, session: session, quick: quick)
                if let h = current.image.host?.lowercased() { slowHosts.removeValue(forKey: h) }
                return data
            } catch {
                lastError = error
                if shouldAbortFailover(error) || !hasNextHop { throw error }
                if let h = current.image.host?.lowercased() { markHostSlow(h) }
                guard let nextNl = current.retryKey else { throw error }
                currentURL = pageURL.appendingQueryItem(name: "nl", value: nextNl)
                let html = try await network.fetchHTML(currentURL, session: session)
                current = try await parseImageOffActor(base: currentURL, html: html)
            }
        }
        throw lastError ?? CatError("本页图片加载失败，请重试。")
    }

    private func fetchQuality(
        data: ImagePage,
        quality: PictureQuality,
        session: Session,
        quick: Bool
    ) async throws -> Data {
        if quality != .standard, let original = data.original {
            do {
                return try await network.fetchImageData(original, auth: session, quickTimeout: false)
            } catch {
                if quality == .original || shouldAbortFailover(error) { throw error }
            }
        } else if quality == .original {
            throw CatError("站点没有提供可用的原图链接。可在设置更改图片质量。")
        }
        return try await network.fetchImageData(data.image, auth: session, quickTimeout: quick)
    }

    private func resolveImage(
        pageURL: URL,
        gallery: Gallery,
        number: Int,
        session: Session,
        reload: Bool
    ) async throws -> ImagePage {
        let route = "\(session.cacheKey)|\(gallery.url)"
        let metaKey = "\(route)|\(number)"
        let now = Date()
        if !reload, var cached = pageMetaCache[metaKey], cached.expires > now {
            cached.lastUsed = now
            pageMetaCache[metaKey] = cached
            return cached.value
        }
        if reload {
            pageMetaCache.removeValue(forKey: metaKey)
            let fresh = try await readImageHTML(url: pageURL, session: session, route: route)
            storePageMeta(metaKey, fresh)
            return fresh
        }
        if let saved = routesCache[route], let key = saved.showKey, saved.retryAt <= now {
            do {
                let resolved = try await showPageGate.withPermit {
                    try await self.network.fetchShowPage(
                        pageURL: pageURL,
                        gallery: gallery,
                        number: number,
                        showKey: key,
                        auth: session
                    )
                }
                storePageMeta(metaKey, resolved)
                return resolved
            } catch {
                if shouldAbortFailover(error) { throw error }
                routesCache[route] = RouteKey(showKey: key, retryAt: Date().addingTimeInterval(30), lastUsed: Date())
            }
        }
        let htmlPage = try await readImageHTML(url: pageURL, session: session, route: route)
        storePageMeta(metaKey, htmlPage)
        return htmlPage
    }

    private func readImageHTML(url: URL, session: Session, route: String) async throws -> ImagePage {
        let html = try await network.fetchHTML(url, session: session)
        let page = try await parseImageOffActor(base: url, html: html)
        if routesCache[route] == nil || (page.showKey != nil && routesCache[route]?.showKey != page.showKey) {
            routesCache[route] = RouteKey(showKey: page.showKey, retryAt: .distantPast, lastUsed: Date())
            trimDictionary(&routesCache, maxCount: 32, sortKey: \.lastUsed)
        }
        return page
    }

    private func storePageMeta(_ key: String, _ value: ImagePage) {
        let now = Date()
        pageMetaCache[key] = TimedPage(value: value, expires: now.addingTimeInterval(480), lastUsed: now)
        trimDictionary(&pageMetaCache, maxCount: 240, sortKey: \.lastUsed)
    }

    private func evictPageMeta(gallery: Gallery, number: Int, session: Session) {
        pageMetaCache.removeValue(forKey: "\(session.cacheKey)|\(gallery.url)|\(number)")
    }

    private func pageAddress(gallery: Gallery, number: Int, session: Session, metaMinutes: Int) async throws -> URL {
        let first = try await detail(gallery: gallery, overview: 0, session: session, metaMinutes: metaMinutes)
        if let direct = first.previews[number]?.url { return direct }
        guard let chunkSize = first.previews.keys.max(), chunkSize > 0 else {
            throw CatError("站点没有提供页图索引。")
        }
        let chunkIndex = (number - 1) / chunkSize
        let chunk = try await detail(gallery: gallery, overview: chunkIndex, session: session, metaMinutes: metaMinutes)
        guard let target = chunk.previews[number]?.url else {
            throw CatError("找不到第 \(number) 页。")
        }
        return target
    }

    private func isHostSlow(_ host: String) -> Bool {
        guard let until = slowHosts[host] else { return false }
        if until <= Date() {
            slowHosts.removeValue(forKey: host)
            return false
        }
        return true
    }

    private func markHostSlow(_ host: String) {
        guard !host.isEmpty, !Site.allCases.contains(where: { $0.host == host }) else { return }
        slowHosts[host] = Date().addingTimeInterval(180)
    }

    private func shouldAbortFailover(_ error: Error) -> Bool {
        if error.isCancellationError || Task.isCancelled { return true }
        if let issue = (error as? CatError)?.issue {
            switch issue {
            case .challenge, .loginRequired, .privateDenied, .quota: return true
            default: break
            }
        }
        let msg = error.userMessage
        return msg.contains("配额") || msg.contains("原图链接") || msg.contains("过于频繁")
    }

    private nonisolated func trimDictionary<K, V>(_ dict: inout [K: V], maxCount: Int, sortKey: (V) -> Date) {
        guard dict.count > maxCount else { return }
        let toRemove = dict.count - (maxCount / 2)
        let victims = dict.sorted { sortKey($0.value) < sortKey($1.value) }.prefix(toRemove)
        for (k, _) in victims {
            dict.removeValue(forKey: k)
        }
    }

    // MARK: - Preview Sprite Thumbnail

    func thumbnailImage(preview: GalleryPreview, session: Session) async -> PlatformImage? {
        guard !preview.image.isEmpty, let url = URL(string: preview.image) else { return nil }
        guard let sprite = preview.sprite else {
            return await imageCache.loadCover(urlString: preview.image, maxPixelSize: 320, network: network, session: session)
        }

        let memKey = "sprite:\(preview.image):\(sprite.x):\(sprite.y):\(sprite.width):\(sprite.height)"
        if let hit = imageCache.memoryImage(for: memKey) {
            return hit
        }

        guard let sheet = await previewSheet(url: url, key: preview.image, session: session),
              !Task.isCancelled, let cropped = ImageCache.cropSprite(sheet, sprite: sprite) else { return nil }
        imageCache.storeMemory(cropped, for: memKey)
        return cropped
    }

    private func previewSheet(url: URL, key: String, session: Session) async -> CGImage? {
        if let cached = imageCache.spriteSheet(for: key) { return cached }
        if let pending = inflightSheets[key] { return await pending.value }
        let path = imagesDir.appendingPathComponent("\(sha256Hex("sheet|\(key)")).image")
        let task = Task<CGImage?, Never>.detached(priority: .userInitiated) { [network, imageCache] in
            if let data = try? Data(contentsOf: path, options: .mappedIfSafe),
               let sheet = imageCache.decodeSheet(data, for: key) { return sheet }
            guard let data = try? await network.fetchCoverData(url, auth: session),
                  let sheet = imageCache.decodeSheet(data, for: key) else { return nil }
            try? data.write(to: path, options: .atomic)
            return sheet
        }
        inflightSheets[key] = task
        defer { inflightSheets[key] = nil }
        let sheet = await task.value
        if sheet != nil { recentReads[path.path] = Date() }
        return sheet
    }

    // MARK: - Cloud Favorites, Quota, Official Archive & Export

    func favoriteOptions(gallery: Gallery, session: Session) async throws -> FavoriteOptions {
        guard let endpoint = favoriteEndpoint(for: gallery) else { throw CatError("画廊链接无效。") }
        let html = try await network.fetchHTML(endpoint, session: session)
        return try await offActor { try HTMLParser.favoriteOptions(html: html) }
    }

    func updateFavorite(gallery: Gallery, slot: Int?, note: String, session: Session) async throws {
        guard let endpoint = favoriteEndpoint(for: gallery) else { throw CatError("画廊链接无效。") }
        try await Self.submitFavorite(slot: slot, note: note) { form in
            let html = try await self.network.fetchHTML(endpoint, form: form, session: session)
            if form != nil {
                await self.invalidateCloudFavoriteCaches(for: gallery, session: session)
            }
            return html
        }
    }

    /// The POST can return a close-window page containing an unrelated form.
    /// Read the popup once via GET to verify server state. Never retry the write.
    static func submitFavorite(
        slot: Int?, note: String,
        fetch: ([(String, String)]?) async throws -> String
    ) async throws {
        let sentNote = slot == nil ? "" : String(note.prefix(200))
        _ = try await fetch([
            ("favcat", slot.map(String.init) ?? "favdel"),
            ("favnote", sentNote),
            ("apply", slot != nil ? "Add to Favorites" : "Apply Changes"),
            ("update", "1")
        ])

        let confirmed: FavoriteOptions
        do {
            let html = try await fetch(nil)
            confirmed = try HTMLParser.favoriteOptions(html: html)
        } catch {
            if error.isCancellationError { throw error }
            throw CatError("已提交，暂时无法确认结果。请刷新云端收藏核对，无需重复提交。")
        }
        guard confirmed.selected == slot else {
            throw CatError("站点返回的收藏状态与所选操作不一致，请刷新云端收藏核对。")
        }
        if slot != nil && confirmed.note != HTMLParser.normalizedFavoriteNote(sentNote) {
            throw CatError("收藏分类已确认，但备注与提交内容不一致，请重新打开查看。")
        }
    }

    func invalidateCloudFavoriteCaches(for gallery: Gallery?, session: Session) async {
        catalogMemoryCache.withLock { entries in entries = entries.filter { !$0.key.contains("favorites.php") } }
        let snapDir = snapshotsDir
        let metaDir = metadataDir
        let scope = session.cacheKey
        let favBases = [
            "https://e-hentai.org/favorites.php",
            "https://exhentai.org/favorites.php"
        ]
        var keysToRemove: [String] = []
        if let gallery, let root = galleryAddress(gallery.url) {
            let detailKey = "\(scope)|\(root.absoluteString)"
            detailsCache = detailsCache.filter { !$0.key.hasPrefix(detailKey + "|") }
            keysToRemove.append(detailKey)
        }
        for base in favBases {
            for url in [base] + (0...9).map({ "\(base)?favcat=\($0)" }) {
                let prefix = "\(scope)|\(url)"
                let separator = url == base ? "?" : "&"
                keysToRemove.append(prefix)
                keysToRemove.append(prefix + separator + "inline_set=fs_f")
                keysToRemove.append(prefix + separator + "inline_set=fs_p")
            }
        }
        let hashedKeys = keysToRemove.map(sha256Hex)
        await offActorValue(priority: .utility) {
            let fm = FileManager.default
            for hash in hashedKeys {
                try? fm.removeItem(at: snapDir.appendingPathComponent("\(hash).json"))
                try? fm.removeItem(at: metaDir.appendingPathComponent("\(hash).html"))
            }
        }
    }

    func tagPalette(session: Session) async throws -> [String: UInt32] {
        let html = try await network.fetchHTML(URL(string: "https://e-hentai.org/mytags")!, session: session)
        return try await offActor { try AccountTagPalette.parse(html) }
    }

    func quota(session: Session) async throws -> ImageQuota {
        let html = try await network.fetchHTML(URL(string: "https://e-hentai.org/home.php")!, session: session)
        return try await offActor { try HTMLParser.parseImageQuota(html: html) }
    }

    func resetQuota(session: Session) async throws -> ImageQuota {
        let html = try await network.fetchHTML(URL(string: "https://e-hentai.org/home.php")!, form: [("reset_imagelimit", "Reset Limit")], session: session)
        return try await offActor { try HTMLParser.parseImageQuota(html: html) }
    }

    func archiveOptions(url: URL, session: Session) async throws -> ArchiveOptions {
        let html = try await network.fetchHTML(url, session: session)
        return try await offActor { try HTMLParser.archiveOptions(base: url, html: html) }
    }

    func resolveArchiveDownloadURL(optionsURL: URL, option: ArchiveOption, session: Session) async throws -> URL {
        let html = try await network.fetchHTML(optionsURL, form: [("dltype", option.type), ("dlcheck", option.description)], session: session)
        return try await offActor { try HTMLParser.archiveDownloadURL(base: optionsURL, html: html) }
    }

    func exportOfflineArchive(record: DownloadRecord, fileExtension ext: String) async throws -> URL {
        let store = downloads
        return try await offActor {
            let gallery = record.gallery
            guard gallery.pages > 0, store.downloadedCount(for: record) >= gallery.pages else {
                throw CatError("下载完成后才可导出。")
            }
            var entries: [ZipWriter.EntryInput] = []
            entries.reserveCapacity(gallery.pages)
            for idx in 1...gallery.pages {
                let fileURL = store.pageFileURL(gallery: gallery, page: idx, quality: record.quality)
                guard let imgExt = imageExtension(at: fileURL) else { throw CatError("第 \(idx) 页损坏，请重新下载。") }
                entries.append(ZipWriter.EntryInput(filename: String(format: "%05d.%@", idx, imgExt), fileURL: fileURL))
            }
            #if os(macOS)
            guard ["cbz", "zip"].contains(ext) else { throw CatError("不支持此导出格式。") }
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).\(ext)")
            #else
            let dest = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeFileName(gallery.title)).\(ext)")
            #endif
            do {
                try ZipWriter.write(entries: entries, to: dest)
            } catch {
                try? FileManager.default.removeItem(at: dest)
                throw error
            }
            return dest
        }
    }

    // MARK: - Cache Size & Cleanup

    func cacheBytes() async -> Int64 {
        let dirs = [metadataDir, snapshotsDir, imagesDir, imageCache.coverDirectory]
        return await offActorValue(priority: .utility) { dirs.reduce(Int64(0)) { $0 + directoryBytes($1) } }
    }

    func clearCatalogCache() async {
        catalogMemoryCache.withLock { $0.removeAll() }
        detailsCache.removeAll()
        routesCache.removeAll()
        pageMetaCache.removeAll()
        slowHosts.removeAll()
        let mDir = metadataDir, sDir = snapshotsDir
        await offActorValue(priority: .utility) {
            Self.removeFiles(in: mDir, ext: "html")
            Self.removeFiles(in: sDir, ext: "json")
        }
    }

    func clearAllCache() async {
        await clearCatalogCache()
        recentReads.removeAll()
        let iDir = imagesDir, cache = imageCache
        await offActorValue(priority: .utility) {
            Self.removeFiles(in: iDir, ext: "image")
            cache.clearCovers()
        }
    }

    private nonisolated static func removeFiles(in dir: URL, ext: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == ext {
            try? FileManager.default.removeItem(at: f)
        }
    }

    private func trimCacheIfNeeded(cacheMb: Int) {
        let now = Date()
        guard !isTrimming, now.timeIntervalSince(lastTrim) >= 4.0 else { return }
        lastTrim = now
        isTrimming = true
        let ceiling = Int64(max(64, cacheMb)) * 1024 * 1024
        let dirs = [metadataDir, snapshotsDir, imagesDir, imageCache.coverDirectory]
        let readsSnapshot = recentReads
        Task.detached(priority: .utility) { [weak self] in
            let fm = FileManager.default
            var items: [(url: URL, size: Int64, touched: Date)] = []
            var total: Int64 = 0
            for dir in dirs {
                guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
                for url in files {
                    let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                    let size = Int64(vals?.fileSize ?? 0)
                    let touched = readsSnapshot[url.path] ?? vals?.contentModificationDate ?? .distantPast
                    items.append((url, size, touched))
                    total += size
                }
            }
            var removedPaths: [String] = []
            if total > ceiling {
                items.sort { $0.touched < $1.touched }
                for item in items {
                    guard total > ceiling else { break }
                    if (try? fm.removeItem(at: item.url)) != nil {
                        total -= item.size
                        removedPaths.append(item.url.path)
                    }
                }
            }
            await self?.finishTrim(removedPaths: removedPaths)
        }
    }

    private func finishTrim(removedPaths: [String]) {
        for path in removedPaths {
            recentReads.removeValue(forKey: path)
        }
        isTrimming = false
    }
}

extension GalleryRepository {
    static func renameFields(html: String, slot: Int, name: String) throws -> [(String, String)] {
        let bad = CatError("未能读取完整的账号设置，已取消改名。")
        guard (0...9).contains(slot), !name.isEmpty, name.utf16.count <= 20 else {
            throw CatError("收藏夹名称须为 1–20 个字符。")
        }
        let doc = HTMLDocument.parse(html)
        guard let form = doc.all(tag: "form").first(where: {
            $0.all(tag: "input").contains { $0.attr("name") == "favorite_0" }
        }), form.attr("method").lowercased() == "post" else { throw bad }
        var fields: [(String, String)] = []
        for input in form.all(where: { ["input", "select", "textarea"].contains($0.tag) }) {
            let key = input.attr("name")
            if key.isEmpty || input.hasAttr("disabled") { continue }
            let type = input.attr("type").lowercased()
            if ["radio", "checkbox"].contains(type) && !input.hasAttr("checked") { continue }
            var value = input.attr("value")
            if input.tag == "select" {
                let options = input.all(tag: "option").filter { !$0.hasAttr("disabled") }
                guard let option = options.first(where: { $0.hasAttr("selected") }) ?? options.first else { throw bad }
                value = option.hasAttr("value") ? option.attr("value") : option.text
            } else if input.tag == "textarea" {
                value = input.children.map(\.textContent).joined()
            } else if ["radio", "checkbox"].contains(type) && !input.hasAttr("value") {
                value = "on"
            } else if type == "submit" && key != "apply" { continue }
            fields.append((key, key == "favorite_\(slot)" ? name : value))
        }
        for key in (0...9).map({ "favorite_\($0)" }) + ["apply", "xu", "co"] {
            guard fields.filter({ $0.0 == key }).count == 1 else { throw bad }
        }
        return fields
    }

    func renameFolder(slot: Int, name: String, session: Session) async throws {
        guard session.connected else { throw CatError.loginRequired }
        let url = URL(string: "https://e-hentai.org/uconfig.php")!
        let html = try await network.fetchHTML(url, session: session)
        let fields = try Self.renameFields(html: html, slot: slot, name: name)
        try Task.checkCancellation()
        _ = try await network.fetchHTML(url, form: fields, session: session)
        let check = try await network.fetchHTML(url, session: session)
        guard HTMLDocument.parse(check).all(tag: "input").contains(where: {
            $0.attr("name") == "favorite_\(slot)" && $0.attr("value") == name
        }) else { throw CatError("未能确认改名，请刷新云端收藏核对。") }
        await invalidateCloudFavoriteCaches(for: nil, session: session)
    }

    func postComment(gallery: Gallery, text: String, session: Session) async throws {
        guard session.connected, let base = galleryAddress(gallery.url) else { throw CatError.loginRequired }
        let url = base.appendingQueryItem(name: "hc", value: "1")
        try await Self.submitComment(text: text) { form in
            try await network.fetchHTML(url, form: form, session: session)
        }
    }

    static func submitComment(
        text: String, fetch: ([(String, String)]?) async throws -> String
    ) async throws {
        let before = HTMLDocument.parse(try await fetch(nil))
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              before.all(tag: "textarea").contains(where: { $0.attr("name") == "commenttext_new" })
        else { throw CatError("当前页面不允许评论，请检查登录状态。") }
        let old = before.all(class: "c6").map(\.text)
        try Task.checkCancellation()
        let response = try await fetch([("commenttext_new", text)])
        let query = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        func confirmed(_ html: String) -> Bool {
            HTMLDocument.parse(html).all(class: "c6").contains { !old.contains($0.text) && $0.text.contains(query) }
        }
        if !confirmed(response) {
            let check = try await fetch(nil)
            guard confirmed(check) else { throw CatError("未能确认发表，请刷新评论核对，避免重复提交。") }
        }
    }
}
