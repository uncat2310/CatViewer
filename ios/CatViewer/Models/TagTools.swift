import SwiftUI

enum TagTools {
    // Load once on the detail parser's worker, not during application startup.
    private static let translations: [String: String] = {
        guard let url = Bundle.main.url(forResource: "TagTranslations", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    static func translation(_ namespace: String, _ tag: String) -> String? {
        let key = tag.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
        return translations["\(namespace):\(key)".lowercased()]
    }

    private static let paint = try! NSRegularExpression(
        pattern: #"(?i)(?:^|;)\s*(?:background(?:-color|-image)?|color|border-color)\s*:\s*"#
            + #"(?:(?:radial|linear)-gradient\([^#;]*?)?#([a-f0-9]{6}|[a-f0-9]{3})\b"#
    )

    static func color(_ style: String) -> UInt32? {
        guard !style.isEmpty else { return nil }
        let text = style as NSString
        guard let match = paint.firstMatch(in: style, range: NSRange(location: 0, length: text.length)) else {
            return nil
        }
        let hex = text.substring(with: match.range(at: 1))
        return UInt32(hex.count == 3 ? hex.map { "\($0)\($0)" }.joined() : hex, radix: 16)
    }
}

private struct TagPaint {
    let background: Color
    let foreground: Color

    init(_ rgb: UInt32) {
        let r = Double(rgb >> 16) / 255
        let g = Double((rgb >> 8) & 255) / 255
        let b = Double(rgb & 255) / 255
        background = Color(red: r, green: g, blue: b)
        func linear(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
        foreground = luminance > 0.179 ? .black : .white
    }
}

struct GalleryHighlights: View {
    let gallery: Gallery

    var body: some View {
        if let highlights = gallery.highlights {
            HStack(spacing: 3) {
                ForEach(highlights, id: \.self) { rgb in
                    Circle().fill(TagPaint(rgb).background)
                        .overlay(Circle().stroke(.primary.opacity(0.3), lineWidth: 1))
                        .frame(width: 11, height: 11)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("已标记的标签")
        }
    }
}

struct TagLabel: View {
    let group: TagGroup
    let tag: String

    var body: some View {
        let title = group.translations[tag] ?? tag
        Group {
            if let rgb = group.colors[tag] {
                let paint = TagPaint(rgb)
                Text(title).foregroundStyle(paint.foreground)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .background(paint.background, in: RoundedRectangle(cornerRadius: 8))
            } else {
                #if os(macOS)
                    Text(title)
                #else
                    Text(title).foregroundStyle(CatTheme.inkPrimary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(CatTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8))
                #endif
            }
        }
        .accessibilityLabel(group.translations[tag].map { "\($0)，\(tag)" } ?? tag)
        .help(tag)
    }
}

struct SavedSearch: Hashable, Codable {
    let query: String
    let exclude: Int

    init(_ query: String, _ exclude: Int) {
        self.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        self.exclude = exclude
    }

    var valid: Bool {
        (exclude != 0 || !query.isEmpty) && exclude >= 0 && exclude < GalleryCategory.allMask
    }

    var title: String {
        guard exclude != 0 else { return query }
        let included = GalleryCategory.all.filter { exclude & $0.mask == 0 }
        let excluded = GalleryCategory.all.filter { exclude & $0.mask != 0 }
        let compact = excluded.count <= included.count
        let categories =
            (compact ? "排除" : "仅看")
            + (compact ? excluded : included).map(\.label).joined(separator: "、")
        return query.isEmpty ? categories : "\(query) · \(categories)"
    }

    static func read(_ data: Data) -> [Self] {
        ((try? JSONDecoder().decode([Self].self, from: data)) ?? []).filter(\.valid)
    }
}

#if os(iOS)
    struct ScopedBookmark: View {
        @AppStorage("catalog.savedSearches.v1") private var data = Data()
        let query: String

        var body: some View {
            let current = SavedSearch(query, 0)
            let saved = SavedSearch.read(data)
            let exists = saved.contains(current)
            Button(exists ? "移出常用搜索" : "保存当前搜索", systemImage: exists ? "bookmark.fill" : "bookmark") {
                let next = exists ? saved.filter { $0 != current } : [current] + saved
                if let encoded = try? JSONEncoder().encode(next) { data = encoded }
            }
        }
    }
#endif

struct SavedSearchMenu: View {
    @AppStorage("catalog.savedSearches.v1") private var data = Data()
    let current: SavedSearch
    let apply: (SavedSearch) -> Void

    var body: some View {
        let saved = SavedSearch.read(data)
        let exists = saved.contains(current)
        Menu {
            Button(exists ? "已保存当前搜索" : "保存当前搜索", systemImage: "bookmark") {
                store([current] + saved)
            }.disabled(exists || !current.valid)
            if !saved.isEmpty {
                Divider()
                ForEach(saved, id: \.self) { item in
                    Button(item.title) { apply(item) }
                }
                Divider()
                Menu("删除已存搜索", systemImage: "trash") {
                    ForEach(saved, id: \.self) { item in
                        Button(item.title, role: .destructive) { store(saved.filter { $0 != item }) }
                    }
                }
            }
        } label: {
            Label("常用搜索", systemImage: exists ? "bookmark.fill" : "bookmark")
        }
    }

    private func store(_ next: [SavedSearch]) {
        if let encoded = try? JSONEncoder().encode(next) { data = encoded }
    }
}
