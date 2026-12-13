import Foundation
import ImageIO
import UIKit

/// High-performance two-tier image cache (RAM NSCache + Disk) with CGImageSource hardware downsampling.
final class ImageCache: @unchecked Sendable {
    let coverDirectory: URL
    private let memory = NSCache<NSString, UIImage>()
    private let inflightLock = NSLock()
    private var inflight: [String: Task<UIImage?, Never>] = [:]

    init() {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        self.coverDirectory = caches.appendingPathComponent("CatViewer/covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: coverDirectory, withIntermediateDirectories: true)
        memory.countLimit = 280
        memory.totalCostLimit = 128 * 1024 * 1024 // 128 MB RAM budget
    }

    func memoryImage(for key: String) -> UIImage? {
        memory.object(forKey: key as NSString)
    }

    func storeMemory(_ image: UIImage, for key: String) {
        let cost = Int(image.size.width * image.size.height * image.scale * image.scale * 4)
        memory.setObject(image, forKey: key as NSString, cost: max(cost, 1))
    }

    func clearMemory() {
        memory.removeAllObjects()
    }

    func clearCovers() {
        clearMemory()
        if let files = try? FileManager.default.contentsOfDirectory(at: coverDirectory, includingPropertiesForKeys: nil) {
            for f in files { try? FileManager.default.removeItem(at: f) }
        }
    }

    func coverBytes() -> Int64 {
        guard let files = try? FileManager.default.contentsOfDirectory(at: coverDirectory, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return files.reduce(Int64(0)) { sum, url in
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return sum + Int64(size)
        }
    }

    /// Loads a remote cover image with deduplicated in-flight fetching, disk persistence, and downsampling.
    func loadCover(
        urlString: String,
        maxPixelSize: CGFloat = 560,
        network: NetworkClient,
        session: Session
    ) async -> UIImage? {
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        let memKey = "cover:\(urlString):\(Int(maxPixelSize))"
        if let cached = memoryImage(for: memKey) {
            return cached
        }

        let task: Task<UIImage?, Never> = inflightLock.withLock {
            if let existing = inflight[memKey] { return existing }
            let created = Task<UIImage?, Never>(priority: .utility) { [weak self] in
                guard let self else { return nil }
                defer {
                    _ = self.inflightLock.withLock { self.inflight.removeValue(forKey: memKey) }
                }
                let diskURL = self.coverDirectory.appendingPathComponent("\(sha256Hex(urlString)).img")
                if FileManager.default.fileExists(atPath: diskURL.path),
                   let img = Self.downsample(fileURL: diskURL, maxPixelSize: maxPixelSize) {
                    self.storeMemory(img, for: memKey)
                    return img
                }
                guard let data = try? await network.fetchCoverData(url, auth: session) else {
                    return nil
                }
                try? data.write(to: diskURL, options: .atomic)
                guard let img = Self.downsample(data: data, maxPixelSize: maxPixelSize) else {
                    return nil
                }
                self.storeMemory(img, for: memKey)
                return img
            }
            inflight[memKey] = created
            return created
        }
        return await task.value
    }

    func prewarmCovers(_ galleries: [Gallery], network: NetworkClient, session: Session, limit: Int = 25, maxPixelSize: CGFloat = 520) {
        let targets = galleries.prefix(limit).map(\.cover).filter { !$0.isEmpty }
        guard !targets.isEmpty else { return }
        Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                for cover in targets {
                    group.addTask {
                        _ = await self.loadCover(urlString: cover, maxPixelSize: maxPixelSize, network: network, session: session)
                    }
                }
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

    static func imageAspectRatio(at fileURL: URL) -> CGFloat {
        let opts: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(fileURL as CFURL, opts as CFDictionary),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? CGFloat,
              let h = props[kCGImagePropertyPixelHeight] as? CGFloat,
              w > 0, h > 0
        else { return 0.72 }
        return w / h
    }

    static func cropSprite(sheetURL: URL, sprite: SpriteRect) -> UIImage? {
        guard sprite.width > 0, sprite.height > 0,
              let source = CGImageSourceCreateWithURL(sheetURL as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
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
