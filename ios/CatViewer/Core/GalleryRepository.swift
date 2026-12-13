import Foundation
import UIKit

/// Async semaphore for pacing E-Hentai `showpage` JSON API calls so bursts never trip flood limits.
actor AsyncGate {
    private var permits: Int
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(permits: Int) {
        self.permits = max(1, permits)
    }

    func withPermit<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
        await acquire()
        defer { release() }
        return try await operation()
    }

    private func acquire() async {
        if permits > 0 {
            permits -= 1
            return
        }
        await withCheckedContinuation { cont in
            waiters.append(cont)
        }
    }

    private func release() {
        if !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
        } else {
            permits += 1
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
    }
    private struct TimedPage {
        let value: ImagePage
        let expires: Date
    }
    private struct RouteKey {
        let showKey: String?
        let retryAt: Date
    }

    private struct TimedCatalog {
        let value: Catalog
        let expires: Date
    }

    private var catalogMemoryCache: [String: TimedCatalog] = [:]
    private var inflightCatalogs: [String: Task<Catalog, Error>] = [:]
    private var detailsCache: [String: TimedDetail] = [:]
    private var routesCache: [String: RouteKey] = [:]
    private var pageMetaCache: [String: TimedPage] = [:]
    private var slowHosts: [String: Date] = [:]
    private var recentReads: [String: Date] = [:]
    private var inflightPages: [String: Task<URL, Error>] = [:]
    private var inflightDetails: [String: Task<GalleryDetail, Error>] = [:]
    private var inflightSheets: [String: Task<URL, Error>] = [:]
    private var lastTrim = Date.distantPast
    private let showPageGate = AsyncGate(permits: 2)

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

    // MARK: - Catalog & SWR Snapshots

    func catalogSnapshot(url: URL, session: Session, metaMinutes: Int) -> (catalog: Catalog, fresh: Bool)? {
        let key = sha256Hex("\(session.cacheKey)|\(url.absoluteString)")
        let file = snapshotsDir.appendingPathComponent("\(key).json")
        guard let data = try? Data(contentsOf: file),
              let snap = try? JSONDecoder().decode(CatalogSnapshot.self, from: data)
        else { return nil }
        let fresh = isSnapshotFresh(savedAt: snap.savedAt, metaMinutes: metaMinutes)
        return (snap.catalog, fresh)
    }

    func catalog(url: URL, session: Session, metaMinutes: Int, fresh: Bool = false) async throws -> Catalog {
        let key = "\(session.cacheKey)|\(url.absoluteString)"
        let now = Date()
        if !fresh, let mem = catalogMemoryCache[key], mem.expires > now {
            return mem.value
        }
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
        catalogMemoryCache[key] = TimedCatalog(value: result, expires: Date().addingTimeInterval(ttl))
        if catalogMemoryCache.count > 36 {
            if let oldest = catalogMemoryCache.min(by: { $0.value.expires < $1.value.expires })?.key {
                catalogMemoryCache.removeValue(forKey: oldest)
            }
        }
        return result
    }

    /// Quietly prefetches a catalog URL into memory/disk cache if not already fresh or in-flight.
    func prefetchCatalog(url: URL, session: Session, metaMinutes: Int) async -> Catalog? {
        let key = "\(session.cacheKey)|\(url.absoluteString)"
        if let mem = catalogMemoryCache[key], mem.expires > Date() {
            return mem.value
        }
        return try? await catalog(url: url, session: session, metaMinutes: metaMinutes, fresh: false)
    }

    private func writeSnapshot(scopeKey: String, url: URL, catalog: Catalog) {
        let key = sha256Hex("\(scopeKey)|\(url.absoluteString)")
        let file = snapshotsDir.appendingPathComponent("\(key).json")
        let snap = CatalogSnapshot(savedAt: Date().timeIntervalSince1970, catalog: catalog)
        if let data = try? JSONEncoder().encode(snap) {
            try? data.write(to: file, options: .atomic)
        }
    }

    // MARK: - Detail & Overview Index

    func cachedDetail(gallery: Gallery, overview: Int = 0, session: Session, metaMinutes: Int) -> (detail: GalleryDetail, fresh: Bool)? {
        guard let root = galleryAddress(gallery.url) else { return nil }
        let key = "\(session.cacheKey)|\(root.absoluteString)|\(overview)"
        let now = Date()
        if let mem = detailsCache[key] {
            return (mem.value, mem.expires > now)
        }
        let url = overview > 0 ? root.appendingQueryItem(name: "p", value: String(overview)) : root
        let file = metadataDir.appendingPathComponent("\(sha256Hex("\(session.cacheKey)|\(url.absoluteString)")).html")
        guard FileManager.default.fileExists(atPath: file.path),
              let html = try? String(contentsOf: file, encoding: .utf8),
              let parsed = try? HTMLParser.detail(base: url, html: html)
        else { return nil }
        let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        let ttl = TimeInterval(metaMinutes * 60)
        let isFresh = ttl > 0 && now.timeIntervalSince(mtime) >= 0 && now.timeIntervalSince(mtime) < ttl
        if isFresh {
            detailsCache[key] = TimedDetail(value: parsed, expires: now.addingTimeInterval(max(ttl, 30)))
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
        if !fresh, let cached = detailsCache[key], cached.expires > Date() {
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
        if detailsCache.count > 48 { detailsCache.removeAll() }
        detailsCache[key] = TimedDetail(value: value, expires: Date().addingTimeInterval(max(ttl, 30)))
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

    private func fetchMetadata<T>(
        url: URL,
        session: Session,
        metaMinutes: Int,
        fresh: Bool,
        parse: (URL, String) throws -> T
    ) async throws -> T {
        let key = sha256Hex("\(session.cacheKey)|\(url.absoluteString)")
        let file = metadataDir.appendingPathComponent("\(key).html")
        let ttl = TimeInterval(metaMinutes * 60)
        if !fresh, FileManager.default.fileExists(atPath: file.path) {
            let mtime = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let age = Date().timeIntervalSince(mtime)
            if ttl > 0 && age >= 0 && age < ttl, let html = try? String(contentsOf: file, encoding: .utf8) {
                if let parsed = try? parse(url, html) {
                    return parsed
                }
                try? FileManager.default.removeItem(at: file)
            }
        }
        let html = try await network.fetchHTML(url, session: session)
        let parsed = try parse(url, html)
        if ttl > 0 {
            try? Data(html.utf8).write(to: file, options: .atomic)
        }
        return parsed
    }

    // MARK: - Page Image Resolution & H@H Failover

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

        let key = sha256Hex("\(session.member)|\(session.hash)|\(session.pass)|\(gallery.key)|\(gallery.url)|\(number)|\(quality.rawValue)")
        let target = imagesDir.appendingPathComponent("\(key).image")

        if !reload && FileManager.default.fileExists(atPath: target.path) {
            recentReads[target.path] = Date()
            return target
        }

        if !reload, let existing = inflightPages[key] {
            return try await existing.value
        }

        let task = Task<URL, Error> {
            let initialURL = try await self.pageAddress(gallery: gallery, number: number, session: session, metaMinutes: metaMinutes)
            let imagePage = try await self.resolveImage(pageURL: initialURL, gallery: gallery, number: number, session: session, reload: reload)
            let data: Data
            do {
                data = try await self.fetchWithFailover(
                    pageURL: initialURL,
                    initial: imagePage,
                    quality: quality,
                    session: session,
                    forceSwitch: reload
                )
            } catch {
                self.evictPageMeta(gallery: gallery, number: number, session: session)
                throw error
            }
            try data.write(to: target, options: .atomic)
            self.recentReads[target.path] = Date()
            self.trimCacheIfNeeded(cacheMb: cacheMb)
            return target
        }

        inflightPages[key] = task
        defer { inflightPages.removeValue(forKey: key) }
        return try await task.value
    }

    func downloadPageTo(
        gallery: Gallery,
        number: Int,
        quality: PictureQuality,
        target: URL,
        session: Session,
        metaMinutes: Int
    ) async throws -> Int64 {
        let fm = FileManager.default
        if fm.fileExists(atPath: target.path) {
            let size = (try? target.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 0 { return 0 }
        }
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)

        let key = sha256Hex("\(session.member)|\(session.hash)|\(session.pass)|\(gallery.key)|\(gallery.url)|\(number)|\(quality.rawValue)")
        let cached = imagesDir.appendingPathComponent("\(key).image")
        if fm.fileExists(atPath: cached.path), let data = try? Data(contentsOf: cached), !data.isEmpty {
            try data.write(to: target, options: .atomic)
            return Int64(data.count)
        }

        let initialURL = try await pageAddress(gallery: gallery, number: number, session: session, metaMinutes: metaMinutes)
        let imagePage = try await resolveImage(pageURL: initialURL, gallery: gallery, number: number, session: session, reload: false)
        let data: Data
        do {
            data = try await fetchWithFailover(
                pageURL: initialURL,
                initial: imagePage,
                quality: quality,
                session: session,
                forceSwitch: false
            )
        } catch {
            evictPageMeta(gallery: gallery, number: number, session: session)
            throw error
        }
        try data.write(to: target, options: .atomic)
        return Int64(data.count)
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
            current = try HTMLParser.image(base: currentURL, html: html)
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
                currentURL = currentURL.appendingQueryItem(name: "nl", value: nextNl)
                let html = try await network.fetchHTML(currentURL, session: session)
                current = try HTMLParser.image(base: currentURL, html: html)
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
                if quality == .original { throw error }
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
        if !reload, let cached = pageMetaCache[metaKey], cached.expires > now {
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
                if error.userMessage.contains("配额") { throw error }
                routesCache[route] = RouteKey(showKey: key, retryAt: Date().addingTimeInterval(30))
            }
        }
        let htmlPage = try await readImageHTML(url: pageURL, session: session, route: route)
        storePageMeta(metaKey, htmlPage)
        return htmlPage
    }

    private func readImageHTML(url: URL, session: Session, route: String) async throws -> ImagePage {
        let html = try await network.fetchHTML(url, session: session)
        let page = try HTMLParser.image(base: url, html: html)
        if routesCache[route] == nil || (page.showKey != nil && routesCache[route]?.showKey != page.showKey) {
            if routesCache.count > 32 { routesCache.removeAll() }
            routesCache[route] = RouteKey(showKey: page.showKey, retryAt: .distantPast)
        }
        return page
    }

    private func storePageMeta(_ key: String, _ value: ImagePage) {
        if pageMetaCache.count > 200 { pageMetaCache.removeAll() }
        pageMetaCache[key] = TimedPage(value: value, expires: Date().addingTimeInterval(480))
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
        let msg = error.userMessage
        return msg.contains("配额") || msg.contains("原图链接")
    }

    // MARK: - Preview Sprite Thumbnail

    func thumbnailImage(preview: GalleryPreview, session: Session) async -> UIImage? {
        guard !preview.image.isEmpty, let url = URL(string: preview.image) else { return nil }
        guard let sprite = preview.sprite else {
            return await imageCache.loadCover(urlString: preview.image, maxPixelSize: 320, network: network, session: session)
        }

        let memKey = "sprite:\(preview.image):\(sprite.x):\(sprite.y):\(sprite.width):\(sprite.height)"
        if let hit = imageCache.memoryImage(for: memKey) {
            return hit
        }

        let sheetKey = sha256Hex("sheet|\(preview.image)")
        let sheetURL = imagesDir.appendingPathComponent("\(sheetKey).image")

        do {
            let readySheet: URL
            if FileManager.default.fileExists(atPath: sheetURL.path) {
                readySheet = sheetURL
            } else if let existing = inflightSheets[sheetKey] {
                readySheet = try await existing.value
            } else {
                let task = Task<URL, Error> {
                    let data = try await self.network.fetchImageData(url, auth: session)
                    try data.write(to: sheetURL, options: .atomic)
                    return sheetURL
                }
                inflightSheets[sheetKey] = task
                defer { inflightSheets.removeValue(forKey: sheetKey) }
                readySheet = try await task.value
            }
            recentReads[readySheet.path] = Date()
            if let cropped = ImageCache.cropSprite(sheetURL: readySheet, sprite: sprite) {
                imageCache.storeMemory(cropped, for: memKey)
                return cropped
            }
        } catch {
            return nil
        }
        return nil
    }

    // MARK: - Cloud Favorites, Quota, Official Archive & Export

    func favoriteOptions(gallery: Gallery, session: Session) async throws -> FavoriteOptions {
        guard let endpoint = favoriteEndpoint(for: gallery) else {
            throw CatError("画廊链接无效。")
        }
        let html = try await network.fetchHTML(endpoint, session: session)
        return try HTMLParser.favoriteOptions(html: html)
    }

    func updateFavorite(gallery: Gallery, slot: Int?, note: String, session: Session) async throws {
        guard let endpoint = favoriteEndpoint(for: gallery) else {
            throw CatError("画廊链接无效。")
        }
        let form: [(String, String)] = [
            ("favcat", slot.map(String.init) ?? "favdel"),
            ("favnote", String(note.prefix(200))),
            ("apply", slot != nil ? "Add to Favorites" : "Apply Changes"),
            ("update", "1")
        ]
        let html = try await network.fetchHTML(endpoint, form: form, session: session)
        let lower = html.lowercased()
        if html.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            lower.contains("log on") || lower.contains("logged in") || lower.contains("invalid gallery") {
            throw CatError("云端收藏更新失败，请检查会话。")
        }
        let saved = try await favoriteOptions(gallery: gallery, session: session)
        if saved.selected != slot {
            throw CatError("站点未确认收藏更新，请重试。")
        }
    }

    func quota(session: Session) async throws -> ImageQuota {
        let html = try await network.fetchHTML(URL(string: "https://e-hentai.org/home.php")!, session: session)
        return try HTMLParser.parseImageQuota(html: html)
    }

    func resetQuota(session: Session) async throws -> ImageQuota {
        let html = try await network.fetchHTML(
            URL(string: "https://e-hentai.org/home.php")!,
            form: [("reset_imagelimit", "Reset Limit")],
            session: session
        )
        return try HTMLParser.parseImageQuota(html: html)
    }

    func archiveOptions(url: URL, session: Session) async throws -> ArchiveOptions {
        let html = try await network.fetchHTML(url, session: session)
        return try HTMLParser.archiveOptions(base: url, html: html)
    }

    func resolveArchiveDownloadURL(
        optionsURL: URL,
        option: ArchiveOption,
        session: Session
    ) async throws -> URL {
        let html = try await network.fetchHTML(
            optionsURL,
            form: [("dltype", option.type), ("dlcheck", option.description)],
            session: session
        )
        return try HTMLParser.archiveDownloadURL(base: optionsURL, html: html)
    }

    func downloadArchiveToTemp(
        optionsURL: URL,
        option: ArchiveOption,
        galleryTitle: String,
        session: Session
    ) async throws -> URL {
        let downloadURL = try await resolveArchiveDownloadURL(optionsURL: optionsURL, option: option, session: session)
        let data = try await network.fetchBinary(downloadURL, auth: session, timeout: 300)
        guard data.count >= 4, [UInt8](data.prefix(4)) == [0x50, 0x4B, 0x03, 0x04] else {
            throw CatError("服务器未返回有效的 ZIP 文件。")
        }
        let suffix = option.type == "org" ? "Original" : "Resample"
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeFileName(galleryTitle)) - \(suffix).zip")
        try data.write(to: dest, options: .atomic)
        return dest
    }

    func exportOfflineArchive(record: DownloadRecord, fileExtension ext: String) throws -> URL {
        let gallery = record.gallery
        guard gallery.pages > 0, downloads.downloadedCount(for: record) >= gallery.pages else {
            throw CatError("下载完成后才可导出。")
        }
        var entries: [ZipWriter.EntryInput] = []
        for idx in 1...gallery.pages {
            let fileURL = downloads.pageFileURL(gallery: gallery, page: idx, quality: record.quality)
            guard let imgExt = imageExtension(at: fileURL) else {
                throw CatError("第 \(idx) 页损坏，请重新下载。")
            }
            entries.append(ZipWriter.EntryInput(filename: String(format: "%05d.%@", idx, imgExt), fileURL: fileURL))
        }
        let dest = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeFileName(gallery.title)).\(ext)")
        try ZipWriter.write(entries: entries, to: dest)
        return dest
    }

    // MARK: - Cache Size & Cleanup

    func cacheBytes() -> Int64 {
        let dirs = [metadataDir, snapshotsDir, imagesDir]
        let repoBytes = dirs.reduce(Int64(0)) { total, dir in
            guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
                return total
            }
            return total + files.reduce(Int64(0)) { sub, url in
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                return sub + Int64(size)
            }
        }
        return repoBytes + imageCache.coverBytes()
    }

    func clearCatalogCache() {
        catalogMemoryCache.removeAll()
        detailsCache.removeAll()
        routesCache.removeAll()
        pageMetaCache.removeAll()
        slowHosts.removeAll()
        removeFiles(in: metadataDir, ext: "html")
        removeFiles(in: snapshotsDir, ext: "json")
    }

    func clearAllCache() {
        clearCatalogCache()
        recentReads.removeAll()
        removeFiles(in: imagesDir, ext: "image")
        imageCache.clearCovers()
    }

    private func removeFiles(in dir: URL, ext: String) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { return }
        for f in files where f.pathExtension == ext {
            try? FileManager.default.removeItem(at: f)
        }
    }

    private func trimCacheIfNeeded(cacheMb: Int) {
        let now = Date()
        guard now.timeIntervalSince(lastTrim) >= 4.0 else { return }
        lastTrim = now
        let ceiling = Int64(max(64, cacheMb)) * 1024 * 1024
        let fm = FileManager.default
        var items: [(url: URL, size: Int64, touched: Date)] = []
        var total: Int64 = 0
        for dir in [metadataDir, snapshotsDir, imagesDir] {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { continue }
            for url in files {
                let vals = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(vals?.fileSize ?? 0)
                let touched = recentReads[url.path] ?? vals?.contentModificationDate ?? .distantPast
                items.append((url, size, touched))
                total += size
            }
        }
        guard total > ceiling else { return }
        items.sort { $0.touched < $1.touched }
        for item in items {
            guard total > ceiling else { break }
            if (try? fm.removeItem(at: item.url)) != nil {
                total -= item.size
                recentReads.removeValue(forKey: item.url.path)
            }
        }
    }
}
