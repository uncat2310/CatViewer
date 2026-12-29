import AppKit
import Compression

/// No archive filenames are ever written to disk. Read only the requested entry.
struct LocalBook: Sendable {
    let url: URL
    private let pages: [Page]
    var count: Int { pages.count }
    var names: [String] { pages.map(\.name) }

    private enum Page: Sendable {
        case file(URL)
        case compressed(ZipPage)

        var name: String {
            switch self {
            case .file(let file): file.lastPathComponent
            case .compressed(let entry): entry.name
            }
        }
    }

    static func isImage(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["jpg", "jpeg", "png", "webp", "gif", "bmp", "heic", "heif", "avif", "tif", "tiff", "jxl"].contains(ext)
    }

    init(url: URL) throws {
        self.url = url
        let items: [Page]
        if try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true {
            let files = try FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: .skipsHiddenFiles
            )
            items = files.filter { file in
                let info = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                return info?.isRegularFile == true && info?.isSymbolicLink == false
                    && Self.isImage(file.lastPathComponent)
            }.map(Page.file)
        } else if Self.isImage(url.lastPathComponent) {
            items = [.file(url)]
        } else {
            items = try ZipPage.index(url).map(Page.compressed)
        }
        guard !items.isEmpty else { throw CatError("没有找到可阅读的图片。请选择图片、图片文件夹或 CBZ / ZIP。") }
        pages = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func data(_ number: Int) throws -> (Data, String) {
        guard number > 0, number <= pages.count else { throw CatError("页码超出范围。") }
        let page = pages[number - 1]
        let data: Data
        switch page {
        case .file(let url): data = try Data(contentsOf: url, options: .mappedIfSafe)
        case .compressed(let entry): data = try entry.read(url)
        }
        return (data, (page.name as NSString).pathExtension)
    }

    func artwork(_ number: Int, pixels: CGFloat) throws -> ReaderArtwork {
        guard number > 0, number <= pages.count else { throw CatError("页码超出范围。") }
        let input: ReaderImageSource
        switch pages[number - 1] {
        case .file(let file): input = .file(file)
        case .compressed(let entry): input = .archive(try entry.read(url))
        }
        guard let artwork = ImageCache.readerArtwork(input, maxPixelSize: pixels)
        else { throw CatError("无法解码第 \(number) 页图片。") }
        return artwork
    }

    func image(_ number: Int, pixels: CGFloat) throws -> NSImage {
        try artwork(number, pixels: pixels).image
    }
}

extension Data {
    fileprivate func word(_ offset: Int) -> Int {
        Int(self[offset]) | (Int(self[offset + 1]) << 8)
    }

    fileprivate func dword(_ offset: Int) -> Int {
        word(offset) | (word(offset + 2) << 16)
    }
}

private struct ZipPage: Sendable {
    let name: String
    let offset: Int
    let packed: Int
    let size: Int
    let method: Int
    let crc: Int
    static let invalid = CatError("压缩包损坏或格式不支持。请使用未加密的标准 ZIP 或 CBZ。")

    static func bytes(_ file: FileHandle, at offset: Int, count: Int) throws -> Data {
        try file.seek(toOffset: UInt64(offset))
        guard let data = try file.read(upToCount: count), data.count == count else { throw invalid }
        return data
    }

    static func index(_ url: URL) throws -> [Self] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        guard length >= 22, length <= UInt32.max else { throw invalid }
        let tailSize = min(Int(length), 65535 + 22)
        let tail = try bytes(file, at: Int(length) - tailSize, count: tailSize)
        guard
            let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: {
                tail.dword($0) == 0x0605_4b50 && $0 + 22 + tail.word($0 + 20) == tail.count
            }), tail.dword(end + 4) == 0, tail.word(end + 8) == tail.word(end + 10)
        else { throw invalid }
        let start = tail.dword(end + 16)
        let size = tail.dword(end + 12)
        guard size <= 32 * 1024 * 1024, start + size <= Int(length) - tailSize + end else { throw invalid }
        if size == 0 { return [] }
        let directory = try bytes(file, at: start, count: size)
        var cursor = 0
        var result = [Self]()
        for _ in 0..<tail.word(end + 10) {
            guard cursor + 46 <= size, directory.dword(cursor) == 0x0201_4b50 else { throw invalid }
            let nameEnd = cursor + 46 + directory.word(cursor + 28)
            let next = nameEnd + directory.word(cursor + 30) + directory.word(cursor + 32)
            guard next <= size else { throw invalid }
            defer { cursor = next }
            let name = String(decoding: directory[(cursor + 46)..<nameEnd], as: UTF8.self)
            guard LocalBook.isImage(name), !name.hasSuffix("/"),
                !name.split(separator: "/").contains(where: { $0.hasPrefix(".") || $0 == "__MACOSX" })
            else { continue }
            let method = directory.word(cursor + 10)
            let packed = directory.dword(cursor + 20)
            let expanded = directory.dword(cursor + 24)
            let offset = directory.dword(cursor + 42)
            guard directory.word(cursor + 8) & 1 == 0, [0, 8].contains(method),
                (1...67_108_864).contains(expanded), (1...67_108_864).contains(packed),
                offset + 30 + packed <= start
            else { throw invalid }
            result.append(
                Self(
                    name: name, offset: offset, packed: packed, size: expanded,
                    method: method, crc: directory.dword(cursor + 16)))
        }
        return result
    }

    func read(_ url: URL) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let header = try Self.bytes(file, at: offset, count: 30)
        guard header.dword(0) == 0x0403_4b50, header.word(8) == method else { throw Self.invalid }
        let start = offset + 30 + header.word(26) + header.word(28)
        let data = try Self.bytes(file, at: start, count: packed)
        let result: Data
        if method == 0 {
            result = data
        } else {
            var output = Data(count: size + 1)
            let written = output.withUnsafeMutableBytes { dst in
                data.withUnsafeBytes { src in
                    compression_decode_buffer(
                        dst.bindMemory(to: UInt8.self).baseAddress!, size + 1,
                        src.bindMemory(to: UInt8.self).baseAddress!, packed, nil, COMPRESSION_ZLIB)
                }
            }
            guard written == size else { throw Self.invalid }
            output.removeLast()
            result = output
        }
        guard result.count == size, Int(ZipWriter.crc32(result)) == crc else { throw Self.invalid }
        return result
    }
}

/// Keep decoded images within one reader. A page can be reused when changing zoom,
/// layout or direction, even while a sharper version is being decoded.
@MainActor
final class LocalImagePool {
    private final class Entry {
        let artwork: ReaderArtwork
        let resolution: Int
        init(_ artwork: ReaderArtwork, pixels: Int) {
            self.artwork = artwork
            resolution = pixels
        }
    }

    private let cache = NSCache<NSNumber, Entry>()
    private let gate = AsyncGate(permits: 3)

    init() {
        cache.totalCostLimit = 112 * 1024 * 1024
        cache.countLimit = 8
    }

    func cachedArtwork(_ page: Int) -> ReaderArtwork? { cache.object(forKey: NSNumber(value: page))?.artwork }
    func cached(_ page: Int) -> NSImage? { cachedArtwork(page)?.image }

    func load(_ page: Int, from book: LocalBook, pixels: Int, urgent: Bool) async throws -> NSImage {
        try await loadArtwork(page, from: book, pixels: pixels, urgent: urgent).image
    }

    func loadArtwork(_ page: Int, from book: LocalBook, pixels: Int, urgent: Bool) async throws -> ReaderArtwork {
        let key = NSNumber(value: page)
        if let hit = cache.object(forKey: key), hit.resolution >= pixels { return hit.artwork }
        let gate = gate
        let decode = Task.detached(priority: urgent ? .userInitiated : .utility) {
            try await gate.withPermit {
                try Task.checkCancellation()
                return try book.artwork(page, pixels: CGFloat(pixels))
            }
        }
        let result = try await withTaskCancellationHandler {
            try await decode.value
        } onCancel: {
            decode.cancel()
        }
        try Task.checkCancellation()
        if let hit = cache.object(forKey: key), hit.resolution >= pixels { return hit.artwork }
        let cost =
            Int(result.image.size.width * result.image.size.height * 4) + (result.animation?.input.retainedBytes ?? 0)
        cache.setObject(Entry(result, pixels: pixels), forKey: key, cost: cost)
        return result
    }
}
