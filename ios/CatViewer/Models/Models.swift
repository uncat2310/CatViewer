import Foundation
import CryptoKit

// MARK: - Core Enums

enum Site: String, CaseIterable, Codable, Identifiable, Sendable {
    case `public` = "Public"
    case `private` = "Private"

    var id: String { rawValue }
    var host: String {
        switch self {
        case .public: return "e-hentai.org"
        case .private: return "exhentai.org"
        }
    }
    var label: String {
        switch self {
        case .public: return "表站"
        case .private: return "里站"
        }
    }
}

enum Channel: String, CaseIterable, Codable, Identifiable, Sendable {
    case latest = "Latest"
    case popular = "Popular"
    case watched = "Watched"
    case cloud = "Cloud"
    case top = "Top"

    var id: String { rawValue }
    var path: String {
        switch self {
        case .latest: return ""
        case .popular: return "popular"
        case .watched: return "watched"
        case .cloud: return "favorites.php"
        case .top: return "toplist.php"
        }
    }
    var label: String {
        switch self {
        case .latest: return "最新"
        case .popular: return "热门"
        case .watched: return "关注"
        case .cloud: return "云端收藏"
        case .top: return "排行榜"
        }
    }

    static let browseChannels: [Channel] = [.latest, .popular, .watched, .top]
}

enum AppSection: String, CaseIterable, Codable, Identifiable, Hashable, Sendable {
    case browse = "Browse"
    case library = "Library"
    case downloads = "Downloads"
    case settings = "Settings"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .browse: return "浏览"
        case .library: return "书库"
        case .downloads: return "下载"
        case .settings: return "设置"
        }
    }
    var symbol: String {
        switch self {
        case .browse: return "square.grid.2x2.fill"
        case .library: return "books.vertical.fill"
        case .downloads: return "arrow.down.circle.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

enum Shelf: String, CaseIterable, Codable, Identifiable, Sendable {
    case cloud = "Cloud"
    case local = "Local"
    case history = "History"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .cloud: return "云端收藏"
        case .local: return "本地收藏"
        case .history: return "阅读历史"
        }
    }
}

enum ReadingMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case single = "Single"
    case rightToLeft = "RightToLeft"
    case leftToRight = "LeftToRight"
    case scroll = "Scroll"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .single: return "单页翻页"
        case .rightToLeft: return "双页 · 右至左"
        case .leftToRight: return "双页 · 左至右"
        case .scroll: return "条漫滚动"
        }
    }
    var shortLabel: String {
        switch self {
        case .single: return "单页"
        case .rightToLeft: return "双页 RTL"
        case .leftToRight: return "双页 LTR"
        case .scroll: return "条漫"
        }
    }
    var isDoublePage: Bool { self == .rightToLeft || self == .leftToRight }
    var isRTL: Bool { self == .rightToLeft }
}

enum PictureQuality: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard = "Standard"
    case preferred = "Preferred"
    case original = "Original"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .standard: return "标准画质"
        case .preferred: return "优先原图"
        case .original: return "严格原图"
        }
    }
    var subtitle: String {
        switch self {
        case .standard: return "使用站点按账号设置返回的图片，实际尺寸取决于图源"
        case .preferred: return "优先加载原图，无原图时自动回退"
        case .original: return "仅加载未重采样原图，拒绝降级"
        }
    }
}

enum Appearance: String, CaseIterable, Codable, Identifiable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .system: return "跟随系统"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

enum PageTurnStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case slide = "Slide"
    case curl = "Curl"
    case cover = "Cover"
    case none = "None"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .slide: return "平移"
        case .curl: return "仿真"
        case .cover: return "覆盖"
        case .none: return "无动画"
        }
    }
}

enum FitMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case screen = "Screen"
    case width = "Width"
    case actual = "Actual"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .screen: return "适应屏幕"
        case .width: return "适应宽度"
        case .actual: return "原始比例"
        }
    }
}

// MARK: - Preferences

struct Preferences: Codable, Equatable, Sendable {
    var site: Site = .public
    var mode: ReadingMode = .single
    var pageTurn: PageTurnStyle = .slide
    var quality: PictureQuality = .standard
    var fit: FitMode = .screen
    var appearance: Appearance = .system
    var prefetch: Int = 12
    var downloadParallelism: Int = 6
    var wifiOnlyDownload: Bool = false
    var cacheMb: Int = 1024
    var metaMinutes: Int = 15
    var proxy: String = ""
    var compactCatalog: Bool = false
    var continuousScroll: Bool = true
    var tapZoneFlip: Bool = true
    var autoCheckUpdates: Bool = true
    var lastShelf: Shelf = .cloud

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        site = try c.decodeIfPresent(Site.self, forKey: .site) ?? d.site
        mode = try c.decodeIfPresent(ReadingMode.self, forKey: .mode) ?? d.mode
        pageTurn = try c.decodeIfPresent(PageTurnStyle.self, forKey: .pageTurn) ?? d.pageTurn
        quality = try c.decodeIfPresent(PictureQuality.self, forKey: .quality) ?? d.quality
        fit = try c.decodeIfPresent(FitMode.self, forKey: .fit) ?? d.fit
        appearance = try c.decodeIfPresent(Appearance.self, forKey: .appearance) ?? d.appearance
        prefetch = try c.decodeIfPresent(Int.self, forKey: .prefetch) ?? d.prefetch
        downloadParallelism = try c.decodeIfPresent(Int.self, forKey: .downloadParallelism) ?? d.downloadParallelism
        wifiOnlyDownload = try c.decodeIfPresent(Bool.self, forKey: .wifiOnlyDownload) ?? d.wifiOnlyDownload
        cacheMb = try c.decodeIfPresent(Int.self, forKey: .cacheMb) ?? d.cacheMb
        metaMinutes = try c.decodeIfPresent(Int.self, forKey: .metaMinutes) ?? d.metaMinutes
        proxy = try c.decodeIfPresent(String.self, forKey: .proxy) ?? d.proxy
        compactCatalog = try c.decodeIfPresent(Bool.self, forKey: .compactCatalog) ?? d.compactCatalog
        continuousScroll = try c.decodeIfPresent(Bool.self, forKey: .continuousScroll) ?? d.continuousScroll
        tapZoneFlip = try c.decodeIfPresent(Bool.self, forKey: .tapZoneFlip) ?? d.tapZoneFlip
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? d.autoCheckUpdates
        lastShelf = try c.decodeIfPresent(Shelf.self, forKey: .lastShelf) ?? d.lastShelf
    }

    func resettingRecommended() -> Preferences {
        var next = Preferences()
        next.site = site
        next.proxy = proxy
        next.compactCatalog = compactCatalog
        next.lastShelf = lastShelf
        return next
    }
}

// MARK: - Categories & Quick Filters

struct GalleryCategory: Identifiable, Hashable, Sendable {
    let name: String
    let label: String
    let mask: Int
    var id: String { name }

    static let all: [GalleryCategory] = [
        GalleryCategory(name: "Doujinshi", label: "同人志", mask: 2),
        GalleryCategory(name: "Manga", label: "漫画", mask: 4),
        GalleryCategory(name: "Artist CG", label: "画师 CG", mask: 8),
        GalleryCategory(name: "Game CG", label: "游戏 CG", mask: 16),
        GalleryCategory(name: "Western", label: "西方", mask: 512),
        GalleryCategory(name: "Non-H", label: "非 H", mask: 256),
        GalleryCategory(name: "Image Set", label: "图集", mask: 32),
        GalleryCategory(name: "Cosplay", label: "Cosplay", mask: 64),
        GalleryCategory(name: "Asian Porn", label: "亚洲", mask: 128),
        GalleryCategory(name: "Misc", label: "杂项", mask: 1)
    ]

    static let labelByLower: [String: String] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.name.lowercased(), $0.label) }
    )

    static let allMask: Int = all.reduce(0) { $0 | $1.mask }
    static let mangaPresetExcludeMask: Int = all
        .filter { !["Doujinshi", "Manga", "Artist CG"].contains($0.name) }
        .reduce(0) { $0 | $1.mask }
}

struct ToplistPeriod: Identifiable, Hashable, Sendable {
    let code: String
    let label: String
    var id: String { code }

    static let all: [ToplistPeriod] = [
        ToplistPeriod(code: "15", label: "昨日"),
        ToplistPeriod(code: "13", label: "月榜"),
        ToplistPeriod(code: "12", label: "年榜"),
        ToplistPeriod(code: "11", label: "总榜")
    ]
}

struct QuickLanguage: Identifiable, Hashable, Sendable {
    let token: String?
    let label: String
    var id: String { token ?? "all" }

    static let all: [QuickLanguage] = [
        QuickLanguage(token: nil, label: "全部"),
        QuickLanguage(token: "chinese", label: "中文"),
        QuickLanguage(token: "japanese", label: "日语"),
        QuickLanguage(token: "english", label: "英语")
    ]
}

// MARK: - Gallery & Catalog Domain Models

struct Gallery: Codable, Hashable, Identifiable, Sendable {
    let url: String
    let title: String
    let cover: String
    let category: String
    let pages: Int
    let language: String
    let rating: String
    let posted: String
    var highlights: [UInt32]?
    var catalogTags: [CatalogTag]?
    var historyUploader: String?
    let gid: String
    let key: String

    var id: String { key }

    init(
        url: String,
        title: String,
        cover: String = "",
        category: String = "",
        pages: Int = 0,
        language: String = "",
        rating: String = "",
        posted: String = ""
    ) {
        self.init(link: GalleryLink(raw: url), title: title, cover: cover, category: category,
                  pages: pages, language: language, rating: rating, posted: posted)
    }

    init(link: GalleryLink, title: String, cover: String, category: String,
         pages: Int, language: String, rating: String, posted: String) {
        self.url = link.address
        self.title = title
        self.cover = cover
        self.category = category
        self.pages = pages
        self.language = language
        self.rating = rating
        self.posted = posted
        self.gid = link.gid
        self.key = "\(link.host)_\(link.gid)"
    }

    var categoryLabel: String {
        GalleryCategory.labelByLower[category.lowercased()] ?? category
    }

    var languageLabel: String {
        switch language.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "chinese": return "中文"
        case "japanese": return "日语"
        case "english": return "英语"
        case "korean": return "韩语"
        case "russian": return "俄语"
        case "spanish": return "西语"
        case "french": return "法语"
        case "german": return "德语"
        case "portuguese": return "葡语"
        case "italian": return "意语"
        case "vietnamese": return "越语"
        case "thai": return "泰语"
        case "speechless", "textless": return "无字"
        case "text cleaned": return "去字"
        case "not applicable", "other", "n/a": return ""
        default: return language
        }
    }

    /// Toplists come from the public site even when the user is browsing the private site.
    func forRanking(on site: Site?) -> Gallery {
        guard let site, !key.hasPrefix(site.host + "_"), let address = galleryAddress(url),
            var parts = URLComponents(url: address, resolvingAgainstBaseURL: false)
        else { return self }
        parts.host = site.host
        guard let target = parts.url else { return self }
        var result = Gallery(
            url: target.absoluteString, title: title, cover: cover, category: category,
            pages: pages, language: language, rating: rating, posted: posted
        )
        result.highlights = highlights
        result.catalogTags = catalogTags
        return result
    }

}

extension Array where Element == Gallery {
    /// Consecutive page turns do not change the history list or invalidate its observers.
    func promoting(_ gallery: Gallery) -> [Gallery]? {
        guard first != gallery else { return nil }
        var updated: [Gallery] = []
        updated.reserveCapacity(count + 1)
        updated.append(gallery)
        for other in self where other.key != gallery.key { updated.append(other) }
        return updated
    }
}

struct LibraryEntry: Codable, Hashable, Identifiable, Sendable {
    var gallery: Gallery
    var page: Int = 0
    var timestamp: TimeInterval = 0
    var favorite: Bool = false

    var id: String { gallery.key }
}

struct FavoriteFolder: Codable, Hashable, Identifiable, Sendable {
    let slot: Int
    let label: String
    var id: Int { slot }
}

struct CatalogTag: Codable, Hashable, Sendable {
    let key: String
    let label: String
    var color: UInt32?

    init?(_ raw: String, color: UInt32?, label: String? = nil) {
        let parts = raw.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let namespace = String(parts[0]).trimmingCharacters(in: .whitespaces)
        let name = String(parts[1]).trimmingCharacters(in: .whitespaces)
        guard !namespace.isEmpty, !name.isEmpty else { return nil }
        self.key = TagTools.key(namespace + ":" + name)
        self.label = label ?? TagTools.translation(namespace, name) ?? name
        self.color = color
    }
}

struct Catalog: Codable, Hashable, Sendable {
    private(set) var galleries: [Gallery]
    let url: URL
    let first: URL?
    let previous: URL?
    private(set) var next: URL?
    private(set) var last: URL?
    private(set) var folders: [FavoriteFolder]
    private(set) var resultCount: String

    mutating func renameFolder(_ folder: FavoriteFolder) {
        if let index = folders.firstIndex(where: { $0.slot == folder.slot }) {
            folders[index] = folder
        } else {
            folders.append(folder)
        }
    }

    func navigationTarget(direction: String, baseURL: URL, currentPage: Int) -> (URL?, Int) {
        switch direction {
        case "first": return (first ?? baseURL, 1)
        case "previous": return (previous, currentPage > 1 ? currentPage - 1 : 0)
        case "next": return (next, currentPage > 0 ? currentPage + 1 : 0)
        case "last": return (last, 0)
        default: return (nil, currentPage)
        }
    }

    /// Appends unique galleries from `nextCatalog` while keeping base `url`, `first`, and `previous`.
    func mergingNext(_ nextCatalog: Catalog) -> (catalog: Catalog, added: [Gallery], startIndex: Int) {
        var seen = Set(galleries.lazy.map(\.key))
        var merged = self
        merged.appendPage(nextCatalog, seen: &seen)
        return (merged, Array(merged.galleries.dropFirst(galleries.count)), galleries.count)
    }

    /// A continuous catalog can reuse its index instead of rebuilding it for every page.
    mutating func appendPage(_ incoming: Catalog, seen: inout Set<String>) {
        for gallery in incoming.galleries where seen.insert(gallery.key).inserted {
            galleries.append(gallery)
        }
        let current = next
        next = incoming.next.flatMap { $0 == incoming.url || $0 == url || $0 == current ? nil : $0 }
        last = incoming.last ?? last
        if folders.isEmpty { folders = incoming.folders }
        if resultCount.isEmpty { resultCount = incoming.resultCount }
    }
}

struct CatalogSnapshot: Codable, Sendable {
    let savedAt: TimeInterval
    let catalog: Catalog
}

struct PageBoundary: Codable, Hashable, Sendable {
    let startIndex: Int
    let page: Int
}

extension Array where Element == PageBoundary {
    /// Resolves the page number containing `itemIndex`, falling back to `fallbackPage`.
    func pageNumber(forItemIndex itemIndex: Int, fallback fallbackPage: Int) -> Int {
        guard !isEmpty else { return fallbackPage }
        // Boundaries are appended in index order. Find the last start at or before this item.
        var low = 0
        var high = count
        while low < high {
            let mid = low + (high - low) / 2
            if self[mid].startIndex <= itemIndex { low = mid + 1 }
            else { high = mid }
        }
        return self[Swift.max(0, low - 1)].page
    }

    /// Adjusts boundary offsets after removing a single item at `removedIndex`.
    func adjustingForRemoval(at removedIndex: Int) -> [PageBoundary] {
        guard !isEmpty else { return self }
        var adjusted: [PageBoundary] = []
        adjusted.reserveCapacity(count)
        for boundary in self {
            let nextStart = boundary.startIndex > removedIndex ? Swift.max(0, boundary.startIndex - 1) : boundary.startIndex
            if let last = adjusted.last, last.startIndex == nextStart {
                adjusted[adjusted.count - 1] = PageBoundary(startIndex: nextStart, page: boundary.page)
            } else {
                adjusted.append(PageBoundary(startIndex: nextStart, page: boundary.page))
            }
        }
        return adjusted
    }
}

struct SpriteRect: Codable, Hashable, Sendable {
    let x: Int
    let y: Int
    let width: Int
    let height: Int
}

struct GalleryPreview: Hashable, Identifiable, Sendable {
    let page: Int
    let url: URL
    let image: String
    let sprite: SpriteRect?
    var id: Int { page }
}

struct GalleryComment: Hashable, Identifiable, Sendable {
    let id: String
    let author: String
    let posted: String
    let text: String

    init(author: String, posted: String, text: String, index: Int = 0) {
        self.id = "\(index)_\(author)_\(posted)"
        self.author = author
        self.posted = posted
        self.text = text
    }
}

struct TagGroup: Hashable, Identifiable, Sendable {
    let namespace: String
    let tags: [String]
    var translations: [String: String] = [:]
    var colors: [String: UInt32] = [:]

    func query(for tag: String) -> String {
        namespace.isEmpty ? tag : "\(namespace):\"\(tag)$\""
    }

    var id: String { namespace }
}

struct GalleryDetail: Hashable, Sendable {
    var gallery: Gallery
    let originalTitle: String
    let uploader: String
    let size: String
    let favoritedCount: String
    let isCloudFavorite: Bool
    let ratingCount: String
    let tags: [TagGroup]
    let previews: [Int: GalleryPreview]
    let comments: [GalleryComment]
    let archive: URL?
}

struct ImagePage: Hashable, Sendable {
    let image: URL
    let original: URL?
    let retryKey: String?
    let showKey: String?
}

struct ImageQuota: Hashable, Sendable {
    let mode: String // "account" | "ip_unrestricted" | "ip_restricted"
    let used: Int
    let limit: Int
    let resetCost: Int
    let summary: String
}

struct ArchiveOption: Hashable, Identifiable, Sendable {
    let type: String // "org" | "res"
    let description: String
    let size: String
    let cost: String
    var id: String { type }
}

struct ArchiveOptions: Hashable, Sendable {
    let url: URL
    let options: [ArchiveOption]
    let balance: String
}

struct FavoriteOptions: Hashable, Sendable {
    let folders: [FavoriteFolder]
    let selected: Int?
    let note: String
}

struct DownloadRecord: Codable, Hashable, Identifiable, Sendable {
    let gallery: Gallery
    let quality: PictureQuality
    var addedAt: TimeInterval = Date().timeIntervalSince1970
    var id: String { gallery.key }
}

struct ReaderRequest: Hashable, Identifiable, Sendable {
    let gallery: Gallery
    let start: Int
    let offline: Bool
    var id: String { "\(gallery.key)_\(start)_\(offline)" }
}

struct CatalogRequest: Hashable, Sendable {
    var site: Site
    var channel: Channel = .latest
    var query: String = ""
    var exclude: Int = 0
    var folder: Int? = nil
    var toplist: String = "15"
    var sortByPosted = false

    func url() -> URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = (channel == .top) ? Site.public.host : site.host
        components.path = channel.path.isEmpty ? "/" : "/\(channel.path)"
        var items: [URLQueryItem] = []
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            items.append(URLQueryItem(name: "f_search", value: trimmed))
        }
        if exclude != 0 && (channel == .latest || channel == .watched) {
            items.append(URLQueryItem(name: "f_cats", value: String(exclude)))
        }
        if let folder {
            items.append(URLQueryItem(name: "favcat", value: String(folder)))
        }
        if channel == .cloud {
            items.append(URLQueryItem(name: "inline_set", value: sortByPosted ? "fs_p" : "fs_f"))
        }
        if channel == .top {
            items.append(URLQueryItem(name: "tl", value: toplist))
        }
        if !items.isEmpty {
            components.queryItems = items
        }
        return components.url!
    }
}

struct LoadState<T: Equatable>: Equatable {
    var value: T? = nil
    var busy: Bool = false
    var error: String? = nil
}

// MARK: - Session Model

struct Session: Codable, Equatable, Sendable, CustomStringConvertible {
    var member: String = "" { didSet { updateScope() } }
    var hash: String = "" { didSet { updateScope() } }
    var pass: String = "" { didSet { updateScope() } }
    var accessKey: String = "" { didSet { updateScope() } }

    private mutating func updateScope() {
        cacheKey = sha256Hex("\(member)|\(hash)|\(pass)|\(accessKey)")
    }
    private(set) var cacheKey: String

    private enum CodingKeys: String, CodingKey { case member, hash, pass, accessKey }

    init(member: String = "", hash: String = "", pass: String = "", accessKey: String = "") {
        self.member = member
        self.hash = hash
        self.pass = pass
        self.accessKey = accessKey
        self.cacheKey = sha256Hex("\(member)|\(hash)|\(pass)|\(accessKey)")
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            member: try c.decodeIfPresent(String.self, forKey: .member) ?? "",
            hash: try c.decodeIfPresent(String.self, forKey: .hash) ?? "",
            pass: try c.decodeIfPresent(String.self, forKey: .pass) ?? "",
            accessKey: try c.decodeIfPresent(String.self, forKey: .accessKey) ?? ""
        )
    }

    var connected: Bool {
        !member.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !hash.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var privateReady: Bool {
        let p = pass.trimmingCharacters(in: .whitespacesAndNewlines)
        return connected && !p.isEmpty &&
            p.caseInsensitiveCompare("mystery") != .orderedSame &&
            p.caseInsensitiveCompare("expired") != .orderedSame
    }

    func cookieHeader(for url: URL) -> String? {
        guard connected, url.isCatSite else { return nil }
        var parts = ["ipb_member_id=\(member)", "ipb_pass_hash=\(hash)"]
        if url.host?.lowercased() == Site.private.host && privateReady {
            parts.append("igneous=\(pass)")
        }
        if !accessKey.isEmpty {
            parts.append("sk=\(accessKey)")
        }
        return parts.joined(separator: "; ")
    }

    var description: String {
        "Session(connected=\(connected), privateReady=\(privateReady))"
    }

    static let pasteHint = "直接粘贴整串 Cookie，无需删减或分行。只会导入登录和站点设置所需的字段，请勿分享原文。"

    static func pasteStatus(_ raw: String) -> (valid: Bool, message: String) {
        if raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return (false, pasteHint) }
        do {
            let session = try fromCookies(raw)
            var parts = ["已识别账号和登录密钥"]
            if session.privateReady { parts.append("里站权限") }
            if !session.accessKey.isEmpty { parts.append("站点设置") }
            return (true, parts.joined(separator: " · "))
        } catch {
            return (false, error.localizedDescription)
        }
    }

    static func fromCookies(_ raw: String, pasted: Bool = true) throws -> Session {
        let whitespace = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{feff}"))
        var fields: [String: String] = [:]
        for piece in raw.components(separatedBy: CharacterSet(charactersIn: ";；\n\r")) {
            var field = piece.trimmingCharacters(in: whitespace)
            if let colon = field.firstIndex(where: { $0 == ":" || $0 == "：" }),
                field[..<colon].trimmingCharacters(in: whitespace).lowercased() == "cookie"
            {
                field = String(field[field.index(after: colon)...])
            }
            guard let eq = field.firstIndex(where: { $0 == "=" || $0 == ":" || $0 == "：" }) else { continue }
            let k = field[..<eq].trimmingCharacters(in: whitespace).lowercased()
            guard ["ipb_member_id", "ipb_pass_hash", "igneous", "sk"].contains(k) else { continue }
            var v = field[field.index(after: eq)...].trimmingCharacters(in: whitespace)
            if v.count >= 2, v.first == "\"", v.last == "\"" { v = String(v.dropFirst().dropLast()) }
            if v.isEmpty { continue }
            if pasted, let previous = fields[k], previous != v {
                throw CatError("\(k) 有多个不同的值，请只粘贴同一次登录的 Cookie。")
            }
            fields[k] = v
        }
        let member = fields["ipb_member_id"] ?? ""
        let hash = fields["ipb_pass_hash"] ?? ""
        let pass = fields["igneous"] ?? ""
        let accessKey = fields["sk"] ?? ""

        let memberOk = member.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil
        let hashOk = hash.range(of: #"^[a-zA-Z0-9_-]{8,256}$"#, options: .regularExpression) != nil
        let passOk = pass.isEmpty || pass.range(of: #"^[a-zA-Z0-9_-]{1,256}$"#, options: .regularExpression) != nil
        let skOk = accessKey.isEmpty || accessKey.range(of: #"^[a-zA-Z0-9_-]{1,256}$"#, options: .regularExpression) != nil

        guard memberOk && member != "0" else { throw CatError("未识别有效账号，请检查 ipb_member_id。") }
        guard hashOk else { throw CatError("未识别完整登录密钥，请检查 ipb_pass_hash。") }
        guard passOk else { throw CatError("请检查 igneous 的格式。") }
        guard skOk else { throw CatError("请检查 sk 的格式。") }
        return Session(member: member, hash: hash, pass: pass, accessKey: accessKey)
    }
}

// MARK: - Error & Helpers

enum AccessIssue: Sendable, Equatable {
    case loginRequired, challenge, privateDenied, network, quota, other
}

struct CatError: LocalizedError, Sendable {
    let message: String
    let issue: AccessIssue

    init(_ message: String) { self.init(message, issue: .other) }
    init(_ message: String, issue: AccessIssue) {
        self.message = message
        self.issue = issue
    }

    static let challenge = CatError("站点要求完成人机验证，请在登录页继续。", issue: .challenge)
    static let quota = CatError("图片配额已用完，请等待恢复。", issue: .quota)
    static let loginRequired = CatError("站点要求登录，请重新登录。", issue: .loginRequired)
    static let privateDenied = CatError("里站授权已失效或暂不可用。", issue: .privateDenied)
    var errorDescription: String? { message }
}

extension Error {
    var accessIssue: AccessIssue {
        if let error = self as? CatError { return error.issue }
        let error = self as NSError
        guard error.domain == NSURLErrorDomain else { return .other }
        switch URLError.Code(rawValue: error.code) {
        case .timedOut, .cannotFindHost, .cannotConnectToHost, .networkConnectionLost, .dnsLookupFailed,
             .notConnectedToInternet, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed:
            return .network
        default: return .other
        }
    }

    var isCancellationError: Bool {
        if self is CancellationError { return true }
        if let urlErr = self as? URLError, urlErr.code == .cancelled { return true }
        return (self as NSError).code == NSURLErrorCancelled
    }

    var userMessage: String {
        if let cat = self as? CatError { return cat.message }
        if isCancellationError { return "请求已取消。" }
        let error = self as NSError
        if error.domain == NSURLErrorDomain {
            switch URLError.Code(rawValue: error.code) {
            case .cannotFindHost, .dnsLookupFailed: return "域名解析失败，请检查 DNS 或代理设置。"
            case .cannotConnectToHost: return "无法建立连接，请检查代理地址和端口或更换网络。"
            case .networkConnectionLost: return "网络连接中断，请检查网络或 VPN 后重试。"
            case .notConnectedToInternet: return "当前网络不可用，请联网后重试。"
            case .timedOut: return "请求超时，请检查代理分流或更换节点。"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                return "安全连接失败，请检查系统时间和代理证书。"
            default: break
            }
        }
        return "操作未完成，请检查网络或代理后重试。"
    }
}

extension URL {
    var isCatSite: Bool {
        guard scheme?.lowercased() == "https",
              (port == nil || port == 443),
              user == nil,
              password == nil,
              let host = host?.lowercased()
        else { return false }
        return Site.allCases.contains { $0.host == host }
    }

    func queryValue(for name: String) -> String? {
        URLComponents(url: self, resolvingAgainstBaseURL: true)?
            .queryItems?
            .first(where: { $0.name == name })?
            .value
    }

    func appendingQueryItem(name: String, value: String) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else {
            return self
        }
        var items = components.queryItems ?? []
        items.append(URLQueryItem(name: name, value: value))
        components.queryItems = items
        return components.url ?? self
    }

    func settingQueryItem(name: String, value: String) -> URL {
        guard var components = URLComponents(url: self, resolvingAgainstBaseURL: true) else {
            return self
        }
        var items = (components.queryItems ?? []).filter { $0.name != name }
        items.append(URLQueryItem(name: name, value: value))
        components.queryItems = items
        return components.url ?? self
    }
}

@inline(__always)
private func isTenHexASCII(_ value: String) -> Bool {
    let utf8 = value.utf8
    guard utf8.count == 10 else { return false }
    for b in utf8 {
        let isHex = (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x46) || (b >= 0x61 && b <= 0x66)
        if !isHex { return false }
    }
    return true
}

/// One validation pass for catalog rows, detail previews and cloud actions.
struct GalleryLink {
    let address: String
    let host: String
    let gid: String
    let token: String

    init?(_ url: URL) {
        guard url.isCatSite, let host = url.host?.lowercased() else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        guard parts.count == 3, parts[0] == "g",
              let gid = Int64(parts[1]), gid > 0, isTenHexASCII(parts[2]) else { return nil }
        self.host = host
        self.gid = parts[1]
        token = parts[2]
        address = "https://\(host)/g/\(parts[1])/\(parts[2])/"
    }

    init(raw: String) {
        if let url = URL(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)), let link = GalleryLink(url) {
            self = link
        } else {
            // Preserve unrecognized local entries, but never use them for network requests.
            address = raw
            host = Site.public.host
            gid = ""
            token = ""
        }
    }
}

func galleryAddress(_ raw: String) -> URL? {
    let link = GalleryLink(raw: raw)
    return link.gid.isEmpty ? nil : URL(string: link.address)
}

func favoriteEndpoint(for gallery: Gallery) -> URL? {
    let link = GalleryLink(raw: gallery.url)
    guard !link.gid.isEmpty else { return nil }
    var components = URLComponents()
    components.scheme = "https"
    components.host = link.host
    components.path = "/gallerypopups.php"
    components.queryItems = [
        URLQueryItem(name: "gid", value: link.gid),
        URLQueryItem(name: "t", value: link.token),
        URLQueryItem(name: "act", value: "addfav")
    ]
    return components.url
}

func isPublicIPLiteral(_ host: String) -> Bool {
    let trimmed = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    var v4 = in_addr()
    if inet_pton(AF_INET, trimmed, &v4) == 1 {
        let ip = UInt32(bigEndian: v4.s_addr)
        let b0 = (ip >> 24) & 0xFF
        let b1 = (ip >> 16) & 0xFF
        if b0 == 0 || b0 == 10 || b0 == 127 || b0 >= 224 { return false }
        if b0 == 100 && (b1 >= 64 && b1 <= 127) { return false } // CGNAT
        if b0 == 169 && b1 == 254 { return false } // link-local
        if b0 == 172 && (b1 >= 16 && b1 <= 31) { return false } // private
        if b0 == 192 && b1 == 168 { return false } // private
        return true
    }
    var v6 = in6_addr()
    if inet_pton(AF_INET6, trimmed, &v6) == 1 {
        let bytes = withUnsafeBytes(of: &v6) { Array($0) }
        guard bytes.count == 16 else { return false }
        let allZero = bytes.allSatisfy { $0 == 0 }
        let isLoopback = bytes[0..<15].allSatisfy { $0 == 0 } && bytes[15] == 1
        let isULA = (bytes[0] & 0xFE) == 0xFC
        let isLinkLocal = bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80
        let isMulticast = bytes[0] == 0xFF
        return !allZero && !isLoopback && !isULA && !isLinkLocal && !isMulticast
    }
    return false
}

private let hexASCIIBytes: [UInt8] = Array("0123456789abcdef".utf8)

func sha256Hex(_ value: String) -> String {
    let digest = SHA256.hash(data: Data(value.utf8))
    var out = [UInt8]()
    out.reserveCapacity(64)
    for byte in digest {
        out.append(hexASCIIBytes[Int(byte >> 4)])
        out.append(hexASCIIBytes[Int(byte & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
}

func imageExtension(from bytes: Data) -> String? {
    let b = [UInt8](bytes.prefix(16))
    if b.count >= 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF { return "jpg" }
    if b.count >= 8 && Array(b[0..<8]) == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return "png" }
    if b.count >= 6, let head = String(bytes: b[0..<6], encoding: .ascii), head == "GIF87a" || head == "GIF89a" {
        return "gif"
    }
    if b.count >= 12,
       let riff = String(bytes: b[0..<4], encoding: .ascii), riff == "RIFF",
       let webp = String(bytes: b[8..<12], encoding: .ascii), webp == "WEBP" {
        return "webp"
    }
    if b.count >= 12,
       let ftyp = String(bytes: b[4..<12], encoding: .ascii),
       ftyp == "ftypavif" || ftyp == "ftypavis" {
        return "avif"
    }
    return nil
}

func imageExtension(at fileURL: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: fileURL) else { return nil }
    defer { try? handle.close() }
    let prefix = (try? handle.read(upToCount: 16)) ?? Data()
    return imageExtension(from: prefix)
}

func isSnapshotFresh(savedAt: TimeInterval, now: TimeInterval = Date().timeIntervalSince1970, metaMinutes: Int) -> Bool {
    guard metaMinutes > 0 else { return false }
    let age = now - savedAt
    return age >= 0 && age < TimeInterval(metaMinutes * 60)
}

func safeFileName(_ title: String) -> String {
    let forbidden = CharacterSet.controlCharacters.union(CharacterSet(charactersIn: "\\/:*?\"<>|"))
    let cleaned = title.trimmingCharacters(in: .whitespacesAndNewlines)
        .components(separatedBy: forbidden)
        .joined(separator: "_")
        .trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    let prefix = String(cleaned.prefix(92))
    return prefix.isEmpty ? "CatViewer" : prefix
}

func formatBytes(_ bytes: Int64) -> String {
    let clamped = max(0, bytes)
    let kb: Double = 1024
    let mb = kb * 1024
    let gb = mb * 1024
    let d = Double(clamped)
    if d >= gb { return String(format: "%.2f GB", d / gb) }
    if d >= mb { return String(format: "%.1f MB", d / mb) }
    if d >= kb { return String(format: "%.0f KB", d / kb) }
    return "\(clamped) B"
}

func formatTransferRate(_ bytesPerSec: Int64) -> String {
    guard bytesPerSec > 0 else { return "" }
    let kb: Double = 1024
    let mb = kb * 1024
    let d = Double(bytesPerSec)
    if d >= mb { return String(format: "%.1f MB/s", d / mb) }
    if d >= kb { return String(format: "%.0f KB/s", d / kb) }
    return "\(bytesPerSec) B/s"
}

func namespaceLabel(_ namespace: String) -> String {
    switch namespace.lowercased() {
    case "language": return "语言"
    case "artist": return "画师"
    case "group": return "社团"
    case "parody": return "原作"
    case "character": return "角色"
    case "female": return "女性"
    case "male": return "男性"
    case "mixed": return "混合"
    case "cosplayer": return "扮演者"
    case "reclass": return "重分类"
    case "other", "": return "其他"
    default: return namespace
    }
}

private let languageTokenRegex = try! NSRegularExpression(pattern: #"\blanguage:(?:"[^"]+"|\S+)"#, options: [.caseInsensitive])

func extractLanguageToken(from query: String) -> String? {
    let ns = query as NSString
    guard let match = languageTokenRegex.firstMatch(in: query, range: NSRange(location: 0, length: ns.length)) else {
        return nil
    }
    let token = ns.substring(with: match.range)
    guard let colon = token.firstIndex(of: ":") else { return nil }
    let value = token[token.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: "\"")).lowercased()
    return ["chinese", "japanese", "english"].contains(value) ? value : nil
}

func applyLanguageToken(to query: String, language: String?) -> String {
    let ns = query as NSString
    let stripped = languageTokenRegex
        .stringByReplacingMatches(in: query, range: NSRange(location: 0, length: ns.length), withTemplate: "")
        .replacingOccurrences(of: #"\s{2,}"#, with: " ", options: .regularExpression)
        .trimmingCharacters(in: .whitespacesAndNewlines)
    guard let language else { return stripped }
    return stripped.isEmpty ? "language:\(language)" : "\(stripped) language:\(language)"
}
