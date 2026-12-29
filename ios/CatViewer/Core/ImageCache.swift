import Foundation
import ImageIO

#if os(macOS)
    import AppKit
    typealias PlatformImage = NSImage
#else
    import UIKit
    typealias PlatformImage = UIImage
#endif

private func makePlatformImage(_ cg: CGImage) -> PlatformImage {
    #if os(macOS)
        return NSImage(cgImage: cg, size: .zero)
    #else
        return UIImage(cgImage: cg)
    #endif
}

func directoryBytes(_ dir: URL) -> Int64 {
    guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])
    else {
        return 0
    }
    return files.reduce(Int64(0)) { sum, url in
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return sum + Int64(size)
    }
}

/// High-performance two-tier image cache (RAM NSCache + Disk) with CGImageSource hardware downsampling.
final class ImageCache: @unchecked Sendable {
    #if os(macOS)
        private static let coverSizeTiers: [Int] = [128, 160, 224, 520]
    #else
        private static let coverSizeTiers: [Int] = [520, 560, 640]
    #endif

    let coverDirectory: URL
    private let memory = NSCache<NSString, PlatformImage>()
    private let spriteSheets = NSCache<NSString, CGImage>()
    private let inflightLock = NSLock()
    private var inflightCovers: [String: Task<PlatformImage?, Never>] = [:]
    private var inflightData: [String: Task<Data?, Never>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.coverDirectory = caches.appendingPathComponent("CatViewer/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        memory.countLimit = 280
        memory.totalCostLimit = 128 * 1024 * 1024  // 128 MB RAM budget
        spriteSheets.countLimit = 8
        spriteSheets.totalCostLimit = 32 * 1024 * 1024
    }

    func memoryImage(for key: String) -> PlatformImage? {
        memory.object(forKey: key as NSString)
    }

    func cachedCover(urlString: String, maxPixelSize: CGFloat) -> PlatformImage? {
        guard !urlString.isEmpty else { return nil }
        let target = Int(maxPixelSize)
        if let exact = memoryImage(for: "cover:\(urlString):\(target)") {
            return exact
        }
        for tier in Self.coverSizeTiers where tier > target {
            if let larger = memoryImage(for: "cover:\(urlString):\(tier)") {
                return larger
            }
        }
        return nil
    }

    func storeMemory(_ image: PlatformImage, for key: String) {
        #if os(macOS)
            let cost = Int(image.size.width * image.size.height * 4)
        #else
            let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        #endif
        memory.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }

    func clearMemory() {
        memory.removeAllObjects()
        spriteSheets.removeAllObjects()
    }

    func clearCovers() {
        clearMemory()
        if let files = try? FileManager.default.contentsOfDirectory(at: coverDirectory, includingPropertiesForKeys: nil)
        {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    func coverBytes() -> Int64 {
        directoryBytes(coverDirectory)
    }

    /// Loads a remote cover image with URL-level network deduplication, larger-tier RAM hits, disk persistence, and downsampling.
    func loadCover(
        urlString: String,
        maxPixelSize: CGFloat = 520,
        network: NetworkClient,
        session: Session,
        priority: TaskPriority = .userInitiated
    ) async -> PlatformImage? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        if let hit = cachedCover(urlString: urlString, maxPixelSize: maxPixelSize) {
            return hit
        }

        let targetSize = Int(maxPixelSize)
        let memKey = "cover:\(urlString):\(targetSize)"
        // Prewarming and visible cells share disk reads and ImageIO work at the same resolution.
        let task = inflightLock.withLock {
            if let pending = inflightCovers[memKey] { return pending }
            let created = Task<PlatformImage?, Never>.detached(priority: priority) { [self] in
                defer { _ = inflightLock.withLock { inflightCovers.removeValue(forKey: memKey) } }
                if let hit = cachedCover(urlString: urlString, maxPixelSize: maxPixelSize) { return hit }
                return await decodeCover(
                    url, urlString: urlString, key: memKey, maxPixelSize: maxPixelSize,
                    network: network, session: session, priority: priority
                )
            }
            inflightCovers[memKey] = created
            return created
        }
        return await task.value
    }

    private func decodeCover(
        _ url: URL, urlString: String, key memKey: String, maxPixelSize: CGFloat,
        network: NetworkClient, session: Session, priority: TaskPriority
    ) async -> PlatformImage? {
        let diskURL = coverDirectory.appendingPathComponent("\(sha256Hex(urlString)).img")
        if FileManager.default.fileExists(atPath: diskURL.path),
            let hit = Self.downsample(fileURL: diskURL, maxPixelSize: maxPixelSize)
        {
            storeMemory(hit, for: memKey)
            return hit
        }

        // Coalesce network download per URL regardless of requested maxPixelSize
        let dataTask: Task<Data?, Never> = inflightLock.withLock {
            if let existing = inflightData[urlString] { return existing }
            let created = Task<Data?, Never>(priority: priority) { [weak self] in
                guard let self else { return nil }
                defer {
                    _ = self.inflightLock.withLock { self.inflightData.removeValue(forKey: urlString) }
                }
                guard let data = try? await network.fetchCoverData(url, auth: session) else {
                    return nil
                }
                try? data.write(to: diskURL, options: .atomic)
                return data
            }
            inflightData[urlString] = created
            return created
        }

        guard let data = await dataTask.value else { return nil }
        if let hit = cachedCover(urlString: urlString, maxPixelSize: maxPixelSize) {
            return hit
        }
        let img = Self.downsample(data: data, maxPixelSize: maxPixelSize)
        if let img {
            storeMemory(img, for: memKey)
        }
        return img
    }

    func prewarmCovers(
        _ galleries: [Gallery],
        network: NetworkClient,
        session: Session,
        limit: Int = 25,
        maxPixelSize: CGFloat = 520
    ) {
        let candidates = galleries.prefix(limit)
        guard !candidates.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            var seen = Set<String>()
            let targets = candidates.map(\.cover).filter {
                !$0.isEmpty && seen.insert($0).inserted
                    && self.cachedCover(urlString: $0, maxPixelSize: maxPixelSize) == nil
            }
            guard !targets.isEmpty else { return }
            var iterator = targets.makeIterator()
            await withTaskGroup(of: Void.self) { group in
                func enqueueNext() {
                    guard let cover = iterator.next() else { return }
                    group.addTask(priority: .utility) {
                        _ = await self.loadCover(
                            urlString: cover, maxPixelSize: maxPixelSize, network: network, session: session,
                            priority: .utility)
                    }
                }
                for _ in 0..<min(6, targets.count) { enqueueNext() }
                while await group.next() != nil { enqueueNext() }
            }
        }
    }

    // MARK: - ImageIO Decoding & Sprite Cropping

    static func readerArtwork(_ input: ReaderImageSource, maxPixelSize: CGFloat) -> ReaderArtwork? {
        guard let source = input.open(), CGImageSourceGetCount(source) > 0 else { return nil }
        let animation = ReaderAnimation(input: input, source: source, maxPixelSize: maxPixelSize)
        let pixels = animation.map { CGFloat($0.maxPixels) } ?? maxPixelSize
        guard let image = decode(source: source, maxPixelSize: pixels) else { return nil }
        return ReaderArtwork(image: image, animation: animation)
    }

    static func downsample(fileURL: URL, maxPixelSize: CGFloat) -> PlatformImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, opts as CFDictionary) else {
            return nil
        }
        return decode(source: source, maxPixelSize: maxPixelSize)
    }

    static func downsample(data: Data, maxPixelSize: CGFloat) -> PlatformImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            return nil
        }
        return decode(source: source, maxPixelSize: maxPixelSize)
    }

    func spriteSheet(for image: String) -> CGImage? {
        spriteSheets.object(forKey: image as NSString)
    }

    /// Decode one sheet eagerly on a background task so all tiles share its pixel buffer.
    func decodeSheet(_ data: Data, for image: String) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let w = info[kCGImagePropertyPixelWidth] as? Int, let h = info[kCGImagePropertyPixelHeight] as? Int,
            w > 0, h > 0, w <= 16_777_216 / h,
            let sheet = CGImageSourceCreateImageAtIndex(
                source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
        else { return nil }
        spriteSheets.setObject(sheet, forKey: image as NSString, cost: sheet.bytesPerRow * sheet.height)
        return sheet
    }

    static func cropSprite(_ sheet: CGImage, sprite: SpriteRect) -> PlatformImage? {
        guard sprite.width > 0, sprite.height > 0, sprite.x >= 0, sprite.y >= 0,
            sprite.x <= sheet.width - sprite.width, sprite.y <= sheet.height - sprite.height
        else { return nil }
        let rect = CGRect(x: sprite.x, y: sprite.y, width: sprite.width, height: sprite.height)
        return sheet.cropping(to: rect).map(makePlatformImage)
    }

    private static func decode(source: CGImageSource, maxPixelSize: CGFloat) -> PlatformImage? {
        let clamped = max(64, maxPixelSize)
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(clamped),
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return makePlatformImage(cg)
        }
        if let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return makePlatformImage(cg)
        }
        return nil
    }
}
