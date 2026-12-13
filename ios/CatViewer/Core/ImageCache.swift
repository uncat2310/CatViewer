import Foundation
import ImageIO
import UIKit

func directoryBytes(_ dir: URL) -> Int64 {
    guard let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
        return 0
    }
    return files.reduce(Int64(0)) { sum, url in
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return sum + Int64(size)
    }
}

/// High-performance two-tier image cache (RAM NSCache + Disk) with CGImageSource hardware downsampling.
final class ImageCache: @unchecked Sendable {
    private static let coverSizeTiers: [Int] = [520, 560, 640]

    let coverDirectory: URL
    private let memory = NSCache<NSString, UIImage>()
    private let spriteSheets = NSCache<NSString, CGImage>()
    private let inflightLock = NSLock()
    private var inflightCovers: [String: Task<UIImage?, Never>] = [:]
    private var inflightData: [String: Task<Data?, Never>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.coverDirectory = caches.appendingPathComponent("CatViewer/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        memory.countLimit = 280
        memory.totalCostLimit = 128 * 1024 * 1024 // 128 MB RAM budget
        spriteSheets.countLimit = 8
        spriteSheets.totalCostLimit = 32 * 1024 * 1024
    }

    func memoryImage(for key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func cachedCover(urlString: String, maxPixelSize: CGFloat) -> UIImage? {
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

    func storeMemory(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }

    func clearMemory() {
        memory.removeAllObjects()
        spriteSheets.removeAllObjects()
    }

    func clearCovers() {
        clearMemory()
        if let files = try? FileManager.default.contentsOfDirectory(at: coverDirectory, includingPropertiesForKeys: nil) {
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
    ) async -> UIImage? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        if let hit = cachedCover(urlString: urlString, maxPixelSize: maxPixelSize) {
            return hit
        }

        let targetSize = Int(maxPixelSize)
        let memKey = "cover:\(urlString):\(targetSize)"
        // Prewarming and visible cells share disk reads and ImageIO work at the same resolution.
        let task = inflightLock.withLock {
            if let pending = inflightCovers[memKey] { return pending }
            let created = Task<UIImage?, Never>.detached(priority: priority) { [self] in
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
    ) async -> UIImage? {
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
        let targets = galleries.prefix(limit).map(\.cover).filter { !$0.isEmpty }
        guard !targets.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            var iterator = targets.makeIterator()
            await withTaskGroup(of: Void.self) { group in
                func enqueueNext() {
                    guard let cover = iterator.next() else { return }
                    group.addTask(priority: .utility) {
                        _ = await self.loadCover(urlString: cover, maxPixelSize: maxPixelSize, network: network, session: session, priority: .utility)
                    }
                }
                for _ in 0..<min(6, targets.count) { enqueueNext() }
                while await group.next() != nil { enqueueNext() }
            }
        }
    }

    // MARK: - ImageIO Decoding & Sprite Cropping

    static func downsample(fileURL: URL, maxPixelSize: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, opts as CFDictionary) else {
            return nil
        }
        return decode(source: source, maxPixelSize: maxPixelSize)
    }

    static func downsample(data: Data, maxPixelSize: CGFloat) -> UIImage? {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithData(data as CFData, opts as CFDictionary) else {
            return nil
        }
        return decode(source: source, maxPixelSize: maxPixelSize)
    }

    func cropSprite(sheetURL: URL, sheetKey: String, sprite: SpriteRect) -> UIImage? {
        guard sprite.width > 0, sprite.height > 0 else { return nil }
        let cacheKey = sheetKey as NSString
        let full: CGImage
        if let cached = spriteSheets.object(forKey: cacheKey) {
            full = cached
        } else {
            let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
            guard let source = CGImageSourceCreateWithURL(sheetURL as CFURL, opts as CFDictionary),
                  let decoded = CGImageSourceCreateImageAtIndex(source, 0, opts as CFDictionary)
            else { return nil }
            let cost = max(1, decoded.bytesPerRow * decoded.height)
            spriteSheets.setObject(decoded, forKey: cacheKey, cost: cost)
            full = decoded
        }
        let rect = CGRect(x: sprite.x, y: sprite.y, width: sprite.width, height: sprite.height)
        let bounds = CGRect(x: 0, y: 0, width: full.width, height: full.height)
        guard bounds.contains(rect), let cropped = full.cropping(to: rect) else { return nil }
        return UIImage(cgImage: cropped)
    }

    private static func decode(source: CGImageSource, maxPixelSize: CGFloat) -> UIImage? {
        let clamped = max(64, maxPixelSize)
        let thumbOpts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(clamped)
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOpts as CFDictionary) {
            return UIImage(cgImage: cg)
        }
        if let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            return UIImage(cgImage: cg)
        }
        return nil
    }
}
