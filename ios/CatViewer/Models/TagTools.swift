import SwiftUI

enum TagTools {
    // Load lazily on a parser worker when a translated label is first needed.
    private static let translations: [String: String] = {
        guard let url = Bundle.main.url(forResource: "TagTranslations", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()

    static func key(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces).lowercased()
    }

    static func translation(_ namespace: String, _ tag: String) -> String? {
        translations["\(namespace.lowercased()):\(key(tag))"]
    }

    private static let paint = try! NSRegularExpression(
        // My Tags writes foreground, darker border and then a gradient ending in the configured color.
        pattern: #"(?i)(?:^|;)\s*background(?:-color|-image)?\s*:\s*"#
            + #"(?:(?:radial|linear)-gradient\([^#;]*(?:#[a-f0-9]{3,6}\s*,\s*)?)?"#
            + #"#([a-f0-9]{6}|[a-f0-9]{3})\b"#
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

extension TagGroup {
    func fillingMissingColors(from catalog: [CatalogTag]?, palette: [String: UInt32] = [:]) -> TagGroup {
        guard catalog?.isEmpty == false || !palette.isEmpty else { return self }
        var result = self
        for tag in tags where colors[tag] == nil {
            let key = TagTools.key("\(namespace):\(tag)")
            result.colors[tag] = palette[key] ?? catalog?.first { $0.key == key }?.color
        }
        return result
    }
}

extension Gallery {
    /// Prefer detail metadata. A tag's identity is always its original namespace and name.
    func withTags(from source: Gallery) -> Gallery {
        guard source.key == key else { return self }
        var copy = self
        let seed = source.catalogTags ?? []
        var tags = catalogTags ?? []
        if tags.isEmpty {
            tags = seed
        } else if !seed.isEmpty {
            let colors = Dictionary(
                seed.compactMap { tag in tag.color.map { (tag.key, $0) } },
                uniquingKeysWith: { first, _ in first })
            for i in tags.indices where tags[i].color == nil { tags[i].color = colors[tags[i].key] }
        }
        copy.catalogTags = tags.isEmpty ? nil : tags
        copy.highlights = copy.tagHighlights ?? source.highlights
        return copy
    }

    private var tagHighlights: [UInt32]? {
        var result: [UInt32] = []
        for tag in catalogTags ?? [] {
            if let color = tag.color, !result.contains(color) { result.append(color) }
            if result.count == 4 { break }
        }
        return result.isEmpty ? nil : result
    }

    func libraryDisplay(_ palette: [String: UInt32]) -> Gallery {
        var result = self
        var tags = catalogTags ?? []
        // Old history rows only have language metadata. Avoid opening the translation database on the UI thread.
        if tags.isEmpty, !languageLabel.isEmpty,
            let tag = CatalogTag(
                "language:" + language, color: nil, label: languageLabel == "中文" ? "汉语" : languageLabel)
        {
            tags.append(tag)
        }
        for i in tags.indices { tags[i].color = palette[tags[i].key] }
        result.catalogTags = tags.filter { $0.color != nil } + tags.filter { $0.color == nil }
        result.highlights = result.tagHighlights
        return result
    }
}

@Observable @MainActor
final class AccountTagPalette {
    private var owner = ""
    private var colors: [String: UInt32] = [:]
    private var checked = Date.distantPast
    private(set) var revision = 0

    func values(for session: Session) -> [String: UInt32] {
        session.connected && owner == session.cacheKey ? colors : [:]
    }

    func load(session: Session, repository: GalleryRepository) async {
        if owner != session.cacheKey {
            owner = session.cacheKey
            colors = [:]
            revision += 1
            checked = .distantPast
        }
        guard session.connected, Date().timeIntervalSince(checked) > 120 else { return }
        checked = Date()
        do {
            let next = try await repository.tagPalette(session: session)
            guard owner == session.cacheKey else { return }
            if colors != next {
                colors = next
                revision += 1
            }
        } catch {
            if owner == session.cacheKey { checked = .distantPast }
        }
    }

    nonisolated static func parse(_ html: String) throws -> [String: UInt32] {
        let doc = HTMLDocument.parse(html)
        guard let enabled = doc.byId("tagset_enable") else { throw CatError("无法读取标签配色") }
        guard enabled.hasAttr("checked") else { return [:] }
        var result = [String: UInt32]()
        let fallback = doc.byId("tagcolor")?.attr("value") ?? ""
        for row in doc.all(where: { $0.id.hasPrefix("usertag_") }) {
            guard let tag = row.first(where: { $0.id.hasPrefix("tagpreview_") }) else { continue }
            let key = TagTools.key(tag.attr("title"))
            guard key.contains(":") else { continue }
            let value = row.first(where: { $0.id.hasPrefix("tagcolor_") })?.attr("value") ?? ""
            result[key] =
                TagTools.color("background:" + (value.isEmpty ? fallback : value))
                ?? TagTools.color(tag.attr("style"))
        }
        return result
    }
}

struct TagPaint {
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
        if let highlights = gallery.highlights, !highlights.isEmpty {
            HStack(spacing: 3) {
                ForEach(highlights, id: \.self) { rgb in
                    Circle().fill(TagPaint(rgb).background)
                        .overlay(Circle().stroke(.primary.opacity(0.3), lineWidth: 1))
                        .frame(width: 11, height: 11)
                }
            }
            #if os(iOS)
                .padding(4)
                .background(.regularMaterial, in: Capsule())
            #endif
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("已标记的标签")
            .accessibilityValue(
                (gallery.catalogTags ?? []).compactMap { $0.color == nil ? nil : $0.label }.joined(separator: "、"))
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
                    Text(title).foregroundStyle(.primary)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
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

#if os(macOS)
struct SavedSearchButton: View {
    @State private var showing = false
    let current: SavedSearch
    let apply: (SavedSearch) -> Void

    var body: some View {
        Button("常用搜索", systemImage: "bookmark") { showing = true }
            .help("常用搜索")
            .popover(isPresented: $showing) {
                SavedSearchPanel(current: current) { item in
                    showing = false
                    apply(item)
                }
            }
    }
}

struct SavedSearchPanel: View {
    @AppStorage("catalog.savedSearches.v1") private var data = Data()
    let current: SavedSearch
    let apply: (SavedSearch) -> Void

    var body: some View {
        let saved = SavedSearch.read(data)
        let exists = saved.contains(current)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("常用搜索").font(.headline)
                Spacer()
                Button(exists ? "已保存" : "保存当前搜索") {
                    store([current] + saved)
                }.disabled(exists || !current.valid)
            }
            if saved.isEmpty {
                Text(current.valid ? current.title : "输入关键词或应用分类筛选后，在这里保存。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Divider()
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(saved, id: \.self) { item in
                            HStack {
                                Button {
                                    apply(item)
                                } label: {
                                    Text(item.title).multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button(role: .destructive) {
                                    store(saved.filter { $0 != item })
                                } label: {
                                    Image(systemName: "trash")
                                        .frame(width: rowHeight, height: rowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("删除 \(item.title)")
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .padding()
        .frame(width: 350, height: saved.isEmpty ? nil : min(408, 92 + CGFloat(saved.count) * 54))
    }

    private let rowHeight: CGFloat = 30

    private func store(_ next: [SavedSearch]) {
        if let encoded = try? JSONEncoder().encode(next) { data = encoded }
    }
}

#else
extension SavedSearch: Identifiable {
    var id: Self { self }
}

struct SavedSearchPanel: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("catalog.savedSearches.v1") private var data = Data()
    @State private var query: String
    @FocusState private var editing: Bool
    let exclude: Int
    let apply: (SavedSearch) -> Void

    init(current: SavedSearch, apply: @escaping (SavedSearch) -> Void) {
        _query = State(initialValue: current.query)
        exclude = current.exclude
        self.apply = apply
    }

    var body: some View {
        let saved = SavedSearch.read(data)
        let item = SavedSearch(query, exclude)
        let exists = saved.contains(item)
        let canSave = item.valid && !exists && galleryAddress(item.query) == nil
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("输入关键词或标签", text: $query)
                            .focused($editing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit {
                                if canSave { store([item] + saved) }
                            }
                        Button(exists ? "已保存" : "保存") {
                            editing = false
                            store([item] + saved)
                        }
                        .buttonStyle(.borderless)
                        .disabled(!canSave)
                    }
                } footer: {
                    if exclude != 0 {
                        Text("同时保存分类筛选 · \(SavedSearch("", exclude).title)")
                    } else if saved.isEmpty {
                        Text("可以直接添加关键词，点已保存的条目即可搜索。")
                    }
                }
                if !saved.isEmpty {
                    Section("已保存的搜索") {
                        ForEach(saved) { savedItem in
                            Button {
                                dismiss()
                                apply(savedItem)
                            } label: {
                                Label(savedItem.title, systemImage: "magnifyingglass")
                                    .foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .onDelete { offsets in
                            var next = saved
                            next.remove(atOffsets: offsets)
                            store(next)
                        }
                    }
                }
            }
            .navigationTitle("常用搜索")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
                if !saved.isEmpty {
                    ToolbarItem(placement: .primaryAction) { EditButton() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func store(_ next: [SavedSearch]) {
        if let encoded = try? JSONEncoder().encode(next) { data = encoded }
    }
}
#endif

struct TagSettingsLink: View {
    var body: some View {
        Link(destination: URL(string: "https://e-hentai.org/mytags")!) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("标签配色").foregroundStyle(.primary)
                    Text("在网页 My Tags 启用标签组，选好颜色后保存。")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "arrow.up.right.square").foregroundStyle(.tint)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("在浏览器打开 E-Hentai 的 My Tags")
    }
}

extension FavoriteFolder {
    var displayName: String {
        label.isEmpty || label == "Favorites \(slot)" ? "收藏夹 \(slot + 1)" : label
    }
}

struct CloudFoldersBar: View {
    let folders: [FavoriteFolder]
    let selected: Int?
    let select: (Int?) -> Void
    let repository: GalleryRepository
    let session: Session
    let refresh: () -> Void
    @State private var remembered: [Int: String] = [:]
    @State private var editing: FavoriteFolder?

    private func label(_ slot: Int) -> String {
        let raw = remembered[slot] ?? folders.first { $0.slot == slot }?.label
        return FavoriteFolder(slot: slot, label: raw ?? "").displayName
    }

    private func chip(_ slot: Int?) -> some View {
        let active = selected == slot
        return Button { select(slot) } label: {
            HStack(spacing: 6) {
                if let slot {
                    #if os(macOS)
                    let palette: [Color] = [.gray, .red, .orange, .yellow, .green, .mint, .cyan, .blue, .purple, .pink]
                    Circle().fill(palette[slot]).frame(width: 8, height: 8)
                    #else
                    CategoryDot(color: CatTheme.favoriteSlotColor(slot), size: 8)
                    #endif
                }
                Text(slot.map(label) ?? "全部").lineLimit(1).frame(maxWidth: slot == nil ? nil : 160)
            }
            .font(.callout.weight(active ? .semibold : .regular))
            #if os(macOS)
            .padding(.horizontal, 4)
            #endif
            #if os(iOS)
            .frame(minHeight: 30)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .tint(active ? Color.accentColor : .secondary)
        .accessibilityAddTraits(active ? .isSelected : [])
        .contextMenu {
            if let slot { Button("重命名…") { editing = FavoriteFolder(slot: slot, label: label(slot)) } }
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            chip(nil)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(0..<10, id: \.self) { slot in chip(slot).id(slot) }
                    }.padding(.vertical, 4)
                }
                .onChange(of: selected, initial: true) { _, value in
                    if let value { proxy.scrollTo(value) } else { proxy.scrollTo(0, anchor: .leading) }
                }
            }
            Menu {
                ForEach(0..<10, id: \.self) { slot in
                    Button { select(slot) } label: {
                        if selected == slot { Label(label(slot), systemImage: "checkmark") }
                        else { Text(label(slot)) }
                    }
                }
                Divider()
                Button("重命名收藏夹…") {
                    let slot = selected ?? 0
                    editing = FavoriteFolder(slot: slot, label: label(slot))
                }
            } label: { Label("管理收藏夹", systemImage: "folder").labelStyle(.iconOnly) }
        }
        .onChange(of: folders, initial: true) { _, loaded in
            for folder in loaded { remembered[folder.slot] = folder.label }
        }
        .sheet(item: $editing) { folder in
            CloudInputSheet(folder: folder, labels: (0..<10).map(label)) { slot, name in
                try await repository.renameFolder(slot: slot, name: name, session: session)
                remembered[slot] = name
                refresh()
            }
        }
    }
}

struct CloudInputSheet: View {
    @Environment(\.dismiss) private var dismiss
    var folder: FavoriteFolder? = nil
    var labels: [String] = []
    let submit: (Int, String) async throws -> Void
    @State private var slot = 0
    @State private var text = ""
    @State private var busy = false
    @State private var failure: String?
    private var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(folder == nil ? "发表评论" : "重命名收藏夹").font(.headline)
            if folder != nil {
                Picker("收藏夹", selection: $slot) {
                    ForEach(labels.indices, id: \.self) { i in Text(labels[i]).tag(i) }
                }.onChange(of: slot) { _, i in text = labels[i]; failure = nil }
                TextField("新名称", text: $text)
                Text("同步到站点 · \(text.utf16.count)/20").foregroundStyle(.secondary)
            } else {
                TextField("写下你的评论", text: $text, axis: .vertical).lineLimit(4...9)
                Text("评论会以当前账号公开发表。").foregroundStyle(.secondary)
            }
            if let failure { Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(folder == nil ? "发表" : "保存") {
                    guard !busy else { return }
                    busy = true
                    failure = nil
                    Task {
                        defer { busy = false }
                        do { try await submit(slot, cleaned); dismiss() }
                        catch { failure = error.userMessage }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(cleaned.isEmpty || (folder != nil && (cleaned.utf16.count > 20 || labels[slot] == cleaned)))
            }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .overlay { if busy { ProgressView() } }
        .textFieldStyle(.roundedBorder).padding(20)
        #if os(macOS)
        .frame(width: 420)
        #else
        .presentationDetents([.medium, .large])
        #endif
        .onAppear { if let folder { slot = folder.slot; text = folder.label } }
    }
}
