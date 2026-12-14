import SwiftUI

/// The site uses opaque cursors, not numeric page URLs. A new query or account gets a new ledger.
struct CatalogPages {
    // Never use the outgoing feed to resolve navigation or append the next page.
    var outgoing: Catalog?

    init(outgoing: Catalog? = nil) { self.outgoing = outgoing }

    mutating func rerouteRanking(to site: Site) {
        guard let catalog, catalog.url.path == "/toplist.php" else { return }
        self.site = site
        self.catalog = catalog.displayed(on: site)
        galleryKeys = Set(self.catalog?.galleries.map(\.key) ?? [])
    }

    private(set) var catalog: Catalog?
    private(set) var known: [Int: URL] = [:]
    private(set) var boundaries: [PageBoundary] = []
    private(set) var basePage = 1
    private(set) var lastPage = 1
    private var loaded = Set<URL>()
    private var galleryKeys = Set<String>()
    private var site: Site = .public

    var next: URL? {
        guard let url = catalog?.next, !loaded.contains(url) else { return nil }
        return url
    }

    var scrubLimit: Int {
        max(known.keys.max() ?? 0, lastPage + (next == nil ? 0 : 1))
    }

    func page(at index: Int) -> Int {
        boundaries.pageNumber(forItemIndex: index, fallback: basePage)
    }

    mutating func show(_ value: Catalog, page: Int, visited: [Int: URL]? = nil, site: Site = .public) {
        self.site = site
        outgoing = nil
        let displayed = value.displayed(on: site)
        catalog = displayed
        galleryKeys = Set(displayed.galleries.lazy.map(\.key))
        if let visited { known = visited }
        if page > 0 { known[page] = value.url }
        loaded = [value.url]
        boundaries = [PageBoundary(startIndex: 0, page: page)]
        basePage = page
        lastPage = page
    }

    @discardableResult
    mutating func append(_ value: Catalog) -> Bool {
        guard value.url == next, let start = catalog?.galleries.count else { return false }
        catalog?.appendPage(value.displayed(on: site), seen: &galleryKeys)
        loaded.insert(value.url)
        if lastPage > 0 {
            lastPage += 1
            known[lastPage] = value.url
            if catalog?.galleries.count != start {
                boundaries.append(PageBoundary(startIndex: start, page: lastPage))
            }
        }
        return true
    }

    /// Apply only a confirmed removal. Keep the other loaded pages and their scroll positions.
    @discardableResult
    mutating func remove(_ gallery: Gallery, from folder: Int?, newSlot: Int?) -> Bool {
        guard newSlot == nil || (folder != nil && folder != newSlot),
            let catalog, let index = catalog.galleries.firstIndex(where: { $0.key == gallery.key })
        else { return false }
        var items = catalog.galleries
        items.remove(at: index)
        galleryKeys.remove(gallery.key)
        boundaries = boundaries.adjustingForRemoval(at: index)
        boundaries.removeAll { $0.startIndex >= items.count }
        self.catalog = catalog.withGalleries(items, resultCount: "")
        return true
    }

    func resolve(
        target: Int, base: URL, fetch: (URL) async throws -> Catalog
    ) async throws -> (Catalog, [Int: URL]) {
        guard target > 0 else { throw CatError("请输入大于 0 的页码。") }
        var visited = known
        let start = known.keys.filter { $0 <= target }.max() ?? 1
        guard target - start <= 25 else { throw CatError("离已访问页太远，请先通过下一页接近目标。") }
        var url = known[start] ?? base
        var seen = Set<URL>()
        for page in start...target {
            try Task.checkCancellation()
            guard seen.insert(url).inserted else { break }
            let value = try await fetch(url)
            try Task.checkCancellation()
            visited[page] = value.url
            if page == target { return (value, visited) }
            guard let next = value.next else { break }
            url = next
        }
        throw CatError("第 \(target) 页超出列表范围。")
    }
}

extension Catalog {
    /// Rankings are served from the public host. Convert only newly loaded rows,
    /// preserving the original navigation cursors for the following requests.
    fileprivate func displayed(on site: Site) -> Catalog {
        guard url.path == "/toplist.php" else { return self }
        return withGalleries(galleries.map { $0.forRanking(on: site) }, resultCount: resultCount)
    }

    fileprivate func withGalleries(_ items: [Gallery], resultCount: String) -> Catalog {
        Catalog(
            galleries: items, url: url, first: first, previous: previous, next: next, last: last,
            folders: folders, resultCount: resultCount)
    }
}

extension Gallery {
    func matchesLibrarySearch(_ query: String) -> Bool {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return term.isEmpty
            || [title, categoryLabel, languageLabel, category, language].contains {
                $0.localizedCaseInsensitiveContains(term)
            }
    }

    @MainActor
    func copyLink() {
        guard let address = galleryAddress(url) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(address.absoluteString, forType: .string)
    }
}

extension CatalogRequest {
    var hasFilters: Bool {
        exclude != 0 || extractLanguageToken(from: query) != nil
    }

    mutating func resetFilters() {
        exclude = 0
        query = applyLanguageToken(to: query, language: nil)
    }
}

struct CatalogFilters: View {
    @State var request: CatalogRequest
    let apply: (CatalogRequest) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("包含分类").font(.headline)
                Spacer()
                Menu("快速选择") {
                    Button("常用漫画") { request.exclude = GalleryCategory.mangaPresetExcludeMask }
                    Button("反选分类") { request.exclude ^= GalleryCategory.allMask }
                }.fixedSize()
            }
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 8) {
                ForEach(GalleryCategory.all) { item in
                    Toggle(
                        isOn: Binding(
                            get: { request.exclude & item.mask == 0 },
                            set: { flag in
                                if flag { request.exclude &= ~item.mask } else { request.exclude |= item.mask }
                            })
                    ) {
                        Text(item.label).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                }
            }
            Picker(
                "语言",
                selection: Binding(
                    get: { extractLanguageToken(from: request.query) },
                    set: { request.query = applyLanguageToken(to: request.query, language: $0) })
            ) {
                ForEach(QuickLanguage.all) { Text($0.label).tag($0.token) }
            }
            if request.channel != .latest && request.channel != .watched {
                Text("应用后会切换到「最新」。").foregroundStyle(.secondary)
            }
            HStack {
                Button("重置") { request.resetFilters() }
                Spacer()
                Button("应用", action: applySearch).keyboardShortcut(.defaultAction)
            }
        }.padding(20).frame(width: 304)
    }

    private func applySearch() {
        if request.channel != .watched { request.channel = .latest }
        apply(request)
    }
}

struct CatalogJump: View {
    @Environment(\.dismiss) private var dismiss
    @State private var page = ""
    @FocusState private var focused: Bool
    let maximum: Int?
    let jump: (Int) -> Void

    private var target: Int? {
        guard let value = Int(page.trimmingCharacters(in: .whitespaces)), value > 0,
            value <= (maximum ?? Int.max)
        else { return nil }
        return value
    }

    var body: some View {
        HStack {
            TextField(maximum.map { "1–\($0)" } ?? "页码", text: $page)
                .textFieldStyle(.roundedBorder).frame(width: 80).focused($focused)
            Button("前往") {
                if let target {
                    dismiss()
                    jump(target)
                }
            }.keyboardShortcut(.defaultAction).disabled(target == nil)
        }.padding(16).onAppear { focused = true }
    }
}

enum CatalogLayout {
    static let inset: CGFloat = 20
}
