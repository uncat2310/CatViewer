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

// Display order is a permutation of site slots. Never use a row index in a server request.
struct CloudFolderOrder {
    let member: String
    var defaults: UserDefaults = .standard
    private var key: String { "cloudFolderOrder.v1." + member }

    static let received = Notification.Name("CatViewer.folderOrderReceived")
    private var clock: String { key + ".at" }
    var synced: SyncedFolderOrder? {
        let at = Int64(defaults.integer(forKey: clock))
        guard at > 0, let saved else { return nil }
        return SyncedFolderOrder(at: at, slots: saved)
    }

    func receive(_ value: SyncedFolderOrder) {
        guard value.slots.sorted() == Array(0..<10), !member.isEmpty else { return }
        defaults.set(value.slots, forKey: key)
        defaults.set(value.at, forKey: clock)
        NotificationCenter.default.post(name: Self.received, object: member)
    }

    var saved: [Int]? {
        guard !member.isEmpty, let order = defaults.array(forKey: key) as? [Int],
            order.sorted() == Array(0..<10)
        else { return nil }
        return order
    }

    func save(_ slots: [Int]) {
        guard !member.isEmpty, slots.sorted() == Array(0..<10) else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        receive(SyncedFolderOrder(at: max(now, (synced?.at ?? 0) + 1), slots: slots))
    }

    func ordered(_ folders: [FavoriteFolder]) -> [FavoriteFolder] {
        guard let saved else { return folders.sorted(by: FavoriteFolder.namedFirst) }
        let bySlot = Dictionary(folders.map { ($0.slot, $0) }, uniquingKeysWith: { first, _ in first })
        return saved.compactMap { bySlot[$0] }
    }

    // v3.1.10 saved both automatic and dragged orders without a timestamp.
    @discardableResult
    func pinInitialOrder(_ folders: [FavoriteFolder]) -> Bool {
        guard !member.isEmpty, defaults.object(forKey: clock) == nil || saved == nil else { return false }
        let initial = folders.sorted(by: FavoriteFolder.namedFirst).map(\.slot)
        guard initial.sorted() == Array(0..<10) else { return false }
        let legacy = saved.map { $0 != initial } ?? false
        if saved == nil { defaults.set(initial, forKey: key) }
        defaults.set(legacy ? 1 : 0, forKey: clock)
        return legacy
    }
}

extension FavoriteFolder {
    private var isDefault: Bool {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty || name == "Favorites \(slot)" || name == "收藏夹 \(slot + 1)"
    }

    static func namedFirst(_ lhs: Self, _ rhs: Self) -> Bool {
        if lhs.isDefault != rhs.isDefault { return !lhs.isDefault }
        return lhs.slot < rhs.slot
    }

    var displayName: String {
        isDefault ? "收藏夹 \(slot + 1)" : label
    }
}

#if os(iOS)
// Keep the filter independent from the gallery's vertical scroll and pull-to-refresh.
// The viewport holds an integral number of slots, including after rotating or resizing.
struct FolderStripLayout {
    let width: CGFloat
    let count: Int
    let visible: Int
    let gap: CGFloat = 8
    var stride: CGFloat { (width + gap) / CGFloat(visible) }
    var slotWidth: CGFloat { stride - gap }
    var maximum: Int { count - visible }

    init(width: CGFloat, count: Int, minimum: CGFloat) {
        self.width = width
        self.count = count
        visible = min(count, max(1, Int((width + 8) / (minimum + 8))))
    }

    func origin(near x: CGFloat, revealing selection: Int? = nil) -> Int {
        var index = min(max(0, Int((x / stride).rounded())), maximum)
        if let selection {
            index = min(index, selection)
            index = max(index, selection - visible + 1)
        }
        return min(max(0, index), maximum)
    }
}

final class FolderStripScrollView: UIScrollView, UIScrollViewDelegate {
    var chips: [UIView & UIContentView] = []
    var minimum: CGFloat = 100
    var selection: Int? { didSet { if oldValue != selection { reveal = true } } }
    private var reveal = true
    private var slots: FolderStripLayout?

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, !chips.isEmpty else { return }
        let layout = FolderStripLayout(width: bounds.width, count: chips.count, minimum: minimum)
        let resized = slots?.width != bounds.width || slots?.visible != layout.visible
        let first = slots?.origin(near: contentOffset.x) ?? 0
        slots = layout
        let size = CGSize(width: max(bounds.width, CGFloat(layout.maximum) * layout.stride + bounds.width),
                          height: bounds.height)
        if contentSize != size { contentSize = size }
        for (index, chip) in chips.enumerated() {
            chip.frame = CGRect(x: CGFloat(index) * layout.stride, y: 0, width: layout.slotWidth, height: bounds.height)
        }
        if resized || reveal {
            let x = reveal && selection == nil ? 0 : CGFloat(first) * layout.stride
            reveal = false
            let start = layout.origin(near: x, revealing: selection)
            let animate = !resized && !isTracking && !UIAccessibility.isReduceMotionEnabled
            setContentOffset(CGPoint(x: CGFloat(start) * layout.stride, y: 0), animated: animate)
        }
    }

    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset target: UnsafeMutablePointer<CGPoint>) {
        guard let slots else { return }
        target.pointee = CGPoint(x: CGFloat(slots.origin(near: target.pointee.x)) * slots.stride, y: 0)
    }
}

private struct FolderStrip<Chip: View>: UIViewRepresentable {
    let selection: Int?
    let chip: (Int) -> Chip
    @ScaledMetric(relativeTo: .callout) private var minimum: CGFloat = 100

    func makeUIView(context: Context) -> FolderStripScrollView {
        let view = FolderStripScrollView()
        view.delegate = view
        view.bounces = false
        view.isDirectionalLockEnabled = true
        view.decelerationRate = .fast
        view.scrollsToTop = false
        view.showsHorizontalScrollIndicator = false
        view.showsVerticalScrollIndicator = false
        view.contentInsetAdjustmentBehavior = .never
        return view
    }

    func updateUIView(_ view: FolderStripScrollView, context: Context) {
        for index in 0..<10 {
            let config = UIHostingConfiguration { chip(index) }.margins(.all, 0)
            if view.chips.indices.contains(index) {
                view.chips[index].configuration = config
            } else {
                let cell = config.makeContentView()
                view.chips.append(cell)
                view.addSubview(cell)
            }
        }
        view.minimum = minimum
        view.selection = selection
        view.setNeedsLayout()
    }
}
#endif

#if os(macOS)
struct DesktopFolders {
    let visible: [Int]
    let overflow: [Int]

    init(width: CGFloat, selected: Int?) {
        let count = min(10, max(0, Int((width + 8) / 112)))
        let capacity = count == 10 ? count : max(0, Int((width - 32) / 112))
        var shown = Array(0..<capacity)
        if let selected, !shown.isEmpty, !shown.contains(selected) {
            shown[shown.count - 1] = selected
        }
        visible = shown
        overflow = (0..<10).filter { !shown.contains($0) }
    }
}
#endif

#if os(macOS)
    private let desktopFolderColors: [Color] = [
        .gray, .red, .orange, .yellow, .green, .mint, .cyan, .blue, .purple, .pink,
    ]
#endif

struct CloudFoldersBar: View {
    let folders: [FavoriteFolder]
    let selected: Int?
    let select: (Int?) -> Void
    let repository: GalleryRepository
    let session: Session
    let orderChanged: () -> Void
    let renamed: (FavoriteFolder) -> Void
    @State private var remembered: [Int: String] = [:]
    @State private var managing = false
    @State private var manualOrder: [Int]?
    private var preferences: CloudFolderOrder { CloudFolderOrder(member: session.member) }
    private var order: [Int] {
        if let manualOrder { return manualOrder }
        return preferences.ordered((0..<10).map { FavoriteFolder(slot: $0, label: label($0)) }).map(\.slot)
    }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: FavoriteFolder?
    #if os(iOS)
    @ScaledMetric(relativeTo: .callout) private var stripHeight: CGFloat = 46
    #endif

    private func label(_ slot: Int) -> String {
        let raw = remembered[slot] ?? folders.first { $0.slot == slot }?.label
        return FavoriteFolder(slot: slot, label: raw ?? "").displayName
    }

    private func reorder(_ slots: [Int]) {
        guard slots != order else { return }
        preferences.save(slots)
        manualOrder = slots
        orderChanged()
    }

    private func rename(_ slot: Int, _ name: String) async throws {
        let before = order
        try await repository.renameFolder(slot: slot, name: name, session: session)
        if preferences.saved == nil {
            preferences.receive(SyncedFolderOrder(at: 0, slots: before))
        }
        remembered[slot] = name
        renamed(FavoriteFolder(slot: slot, label: name))
    }

    private func chip(_ slot: Int?) -> some View {
        let active = selected == slot
        return Button { select(slot) } label: {
            HStack(spacing: 6) {
                if let slot {
                    #if os(macOS)
                        Circle().fill(desktopFolderColors[slot]).frame(width: 8, height: 8)
                    #else
                    CategoryDot(color: CatTheme.favoriteSlotColor(slot), size: 8)
                    #endif
                }
                Text(slot.map(label) ?? "全部").lineLimit(1).frame(maxWidth: slot == nil ? nil : 160)
            }
            .font(.callout.weight(active ? .semibold : .regular))
            #if os(macOS)
            .frame(width: slot == nil ? nil : 78)
            .padding(.horizontal, 4)
            #endif
            #if os(iOS)
            .frame(maxWidth: slot == nil ? nil : .infinity, minHeight: 30)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered).buttonBorderShape(.capsule)
        .tint(active ? Color.accentColor : .secondary)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: active)
        .accessibilityAddTraits(active ? .isSelected : [])
        .contextMenu {
            if let slot { Button("重命名…") { editing = FavoriteFolder(slot: slot, label: label(slot)) } }
        }
    }

    var body: some View {
        let order = self.order
        let position = selected.flatMap { order.firstIndex(of: $0) }
        HStack(spacing: 8) {
            #if os(iOS)
            chip(nil).fixedSize()
            FolderStrip(selection: position) { index in chip(order[index]) }
                .frame(maxWidth: .infinity)
                .frame(height: max(46, stripHeight))
            #else
            chip(nil)
            GeometryReader { bounds in
                let layout = DesktopFolders(width: bounds.size.width, selected: position)
                HStack(spacing: 8) {
                    ForEach(layout.visible.map { order[$0] }, id: \.self) { slot in
                        chip(slot).frame(width: 104).help(label(slot))
                    }
                    if !layout.overflow.isEmpty {
                        Menu {
                            ForEach(layout.overflow.map { order[$0] }, id: \.self) { slot in
                                Button { select(slot) } label: {
                                    if selected == slot { Label(label(slot), systemImage: "checkmark") }
                                    else { Text(label(slot)) }
                                }
                            }
                        } label: {
                            Image(systemName: "chevron.right.2").frame(width: 28, height: 24)
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden)
                        .frame(width: 32).help("更多收藏夹").accessibilityLabel("更多收藏夹")
                    }
                }
                .frame(height: bounds.size.height)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selected)
            }
            .frame(minWidth: 32, maxWidth: .infinity, minHeight: 26, maxHeight: 26)
            #endif
            Button {
                managing = true
            } label: {
                #if os(iOS)
                Label("管理收藏夹", systemImage: "folder").labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                #else
                    Label("管理收藏夹", systemImage: "slider.horizontal.3").labelStyle(.iconOnly)
                        .frame(width: 26, height: 26)
                #endif
            }
            .fixedSize().help("管理收藏夹")
        }
        .onChange(of: folders, initial: true) { _, loaded in
            if preferences.pinInitialOrder(loaded) { orderChanged() }
            for folder in loaded { remembered[folder.slot] = folder.label }
        }
        .onReceive(NotificationCenter.default.publisher(for: CloudFolderOrder.received)) { event in
            if !managing, event.object as? String == session.member { manualOrder = preferences.saved }
        }
        .onChange(of: managing) { _, _ in
            manualOrder = preferences.saved
        }
        .sheet(item: $editing) { folder in
            CloudInputSheet(folder: folder, submit: rename)
        }
        .sheet(isPresented: $managing) {
            CloudFolderManager(
                folders: order.map { FavoriteFolder(slot: $0, label: label($0)) },
                selected: selected, select: select, reorder: reorder, rename: rename)
        }
    }
}

private struct CloudFolderManager: View {
    let folders: [FavoriteFolder]
    let selected: Int?
    let select: (Int?) -> Void
    let reorder: ([Int]) -> Void
    let rename: (Int, String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editing: FavoriteFolder?
    #if os(macOS)
        @GestureState private var drag: FolderDrag?
        private let rowHeight: CGFloat = 38

        private struct FolderDrag {
            let from: Int
            let offset: CGFloat
            let to: Int

            init(_ from: Int, by translation: CGFloat, height: CGFloat, count: Int) {
                self.from = from
                offset = min(max(translation, -CGFloat(from) * height), CGFloat(count - 1 - from) * height)
                to = from + Int((offset / height).rounded())
            }

            func displacement(at index: Int, height: CGFloat) -> CGFloat {
                if index == from { return offset }
                if from < index && index <= to { return -height }
                if to <= index && index < from { return height }
                return 0
            }
        }

        private func moveRow(_ from: Int, to: Int) {
            guard folders.indices.contains(to), from != to else { return }
            move(IndexSet(integer: from), to > from ? to + 1 : to)
        }

        private func handle(_ index: Int, _ name: String) -> some View {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.secondary)
                .frame(width: 30, height: rowHeight)
                .contentShape(Rectangle())
                .help("按住拖动排序")
                .accessibilityLabel("调整\(name)的位置")
                .accessibilityAdjustableAction { direction in
                    moveRow(index, to: index + (direction == .increment ? 1 : -1))
                }
                .gesture(
                    DragGesture(minimumDistance: 2, coordinateSpace: .global)
                        .updating($drag) { value, state, transaction in
                            transaction.animation = nil
                            state = FolderDrag(
                                index, by: value.translation.height, height: rowHeight, count: folders.count)
                        }
                        .onEnded { value in
                            let end = FolderDrag(
                                index, by: value.translation.height, height: rowHeight, count: folders.count)
                            moveRow(index, to: end.to)
                        }
                )
        }
    #endif

    private func move(_ source: IndexSet, _ destination: Int) {
        var slots = folders.map(\.slot)
        slots.move(fromOffsets: source, toOffset: destination)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) { reorder(slots) }
    }

    private func row(_ folder: FavoriteFolder?) -> some View {
        let slot = folder?.slot
        let name = folder?.displayName ?? "全部"
        return HStack(spacing: 10) {
            Button {
                dismiss()
                if selected != slot { select(slot) }
            } label: {
                HStack(spacing: 10) {
                    if let slot {
                        #if os(iOS)
                            CategoryDot(color: CatTheme.favoriteSlotColor(slot), size: 9)
                        #else
                            Circle().fill(desktopFolderColors[slot]).frame(width: 9, height: 9)
                        #endif
                    }
                    Text(name).lineLimit(2).multilineTextAlignment(.leading)
                    Spacer()
                    if selected == slot { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(selected == slot ? .isSelected : [])
            if let folder {
                Button {
                    editing = folder
                } label: {
                    Image(systemName: "pencil")
                        #if os(iOS)
                            .frame(width: 44, height: 44)
                        #else
                            .frame(width: 28, height: 28)
                        #endif
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless).accessibilityLabel("重命名\(name)").help("重命名")
                #if os(macOS)
                    if let index = folders.firstIndex(of: folder) { handle(index, name) }
                #endif
            }
        }
        .frame(minHeight: 32)
    }

    var body: some View {
        Group {
            #if os(iOS)
                NavigationStack {
                    List {
                        row(nil).moveDisabled(true)
                        ForEach(folders) { folder in row(folder) }
                            .onMove(perform: move)
                    }
                    .environment(\.editMode, .constant(.active))
                    .navigationTitle("管理收藏夹")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    }
                }
            #else
                VStack(spacing: 12) {
                    HStack {
                        Text("管理收藏夹").font(.headline)
                        Spacer()
                        Button("完成") { dismiss() }.keyboardShortcut(.defaultAction)
                    }
                    VStack(spacing: 0) {
                        row(nil).padding(.horizontal, 10).frame(height: rowHeight)
                        ForEach(folders) { folder in
                            let index = folders.firstIndex(of: folder) ?? 0
                            let lifted = drag?.from == index
                            let offset = drag?.displacement(at: index, height: rowHeight) ?? 0
                            row(folder)
                                .padding(.horizontal, 10)
                                .frame(height: rowHeight)
                                .background(.primary.opacity(lifted ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 8))
                                .zIndex(lifted ? 1 : 0)
                                .offset(y: offset)
                                .animation(lifted || reduceMotion ? nil : .easeOut(duration: 0.16), value: offset)
                        }
                    }
                }
                .padding(20).frame(width: 410)
            #endif
        }
        .sheet(item: $editing) { folder in CloudInputSheet(folder: folder, submit: rename) }
    }
}

#if os(iOS)
private extension View {
    @ViewBuilder func cloudEditorSizing() -> some View {
        if #available(iOS 18, *) {
            presentationSizing(.fitted)
        } else {
            self
        }
    }
}
#endif

struct CloudInputSheet: View {
    @Environment(\.dismiss) private var dismiss
    var folder: FavoriteFolder? = nil
    let submit: (Int, String) async throws -> Void
    private var slot: Int { folder?.slot ?? 0 }
    @State private var text = ""
    @State private var busy = false
    @State private var failure: String?
    private var cleaned: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    @FocusState private var focused: Bool
    #if os(iOS)
    @Environment(\.dynamicTypeSize) private var typeSize
    private var editorHeight: CGFloat {
        if typeSize.isAccessibilitySize { return folder == nil ? 470 : 350 }
        return folder == nil ? 304 : 218
    }
    #endif

    private var commentEditor: some View {
        TextEditor(text: $text)
            .font(.body)
            .scrollContentBackground(.hidden)
            .focused($focused)
            .accessibilityLabel("评论内容")
            .overlay(alignment: .topLeading) {
                if text.isEmpty {
                    Text("写下你的评论")
                        .foregroundStyle(.secondary)
                        .padding(.leading, 5)
                        #if os(iOS)
                        .padding(.top, 8)
                        #endif
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
    }

    private var canSubmit: Bool {
        guard !busy, !cleaned.isEmpty else { return false }
        guard let folder else { return true }
        return cleaned.utf16.count <= 20 && cleaned != folder.label
    }

    private func send() {
        guard canSubmit else { return }
        busy = true
        failure = nil
        let input = cleaned
        Task {
            defer { busy = false }
            do { try await submit(slot, input); dismiss() }
            catch { failure = error.userMessage }
        }
    }

    var body: some View {
        #if os(iOS)
        NavigationStack {
            Group {
                if folder == nil {
                    VStack(alignment: .leading, spacing: 10) {
                        commentEditor
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                        Text("评论会以当前账号公开发表。")
                            .font(.footnote).foregroundStyle(CatTheme.inkSecondary)
                            .padding(.horizontal, 8)
                        if let failure {
                            Text(failure).font(.footnote).foregroundStyle(CatTheme.destructive)
                                .lineLimit(3).padding(.horizontal, 8)
                        }
                    }
                    .padding(16)
                    .background(CatTheme.canvas)
                } else {
                    Form {
                        Section {
                            HStack(spacing: 12) {
                                Image(systemName: "folder.fill")
                                    .foregroundStyle(CatTheme.favoriteSlotColor(slot))
                                    .accessibilityHidden(true)
                                TextField("新名称", text: $text)
                                    .focused($focused)
                                    .submitLabel(.done)
                                    .onSubmit(send)
                                    .autocorrectionDisabled()
                            }
                        } footer: {
                            if let failure {
                                Text(failure).foregroundStyle(CatTheme.destructive)
                            } else {
                                HStack(alignment: .firstTextBaseline) {
                                    Text(cleaned.utf16.count > 20 ? "名称不能超过 20 个字符" : "保存后同步到站点")
                                    Spacer()
                                    Text("\(cleaned.utf16.count) / 20").monospacedDigit().fixedSize()
                                }
                                .foregroundStyle(cleaned.utf16.count > 20 ? CatTheme.destructive : CatTheme.inkSecondary)
                            }
                        }
                    }
                }
            }
            .disabled(busy)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(folder == nil ? "发表评论" : "重命名收藏夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }.disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() }
                    else { Button(folder == nil ? "发表" : "保存", action: send).disabled(!canSubmit) }
                }
            }
        }
        .frame(idealWidth: 460, idealHeight: editorHeight)
        .cloudEditorSizing()
        .presentationDetents(folder == nil ? [.height(editorHeight), .large] : [.height(editorHeight)])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .task {
            if let folder { text = folder.label }
            focused = true
        }
        .onChange(of: text) { failure = nil }
        #else
        VStack(alignment: .leading, spacing: 14) {
            Text(folder == nil ? "发表评论" : "重命名收藏夹").font(.headline)
            if let folder {
                Label(folder.label, systemImage: "folder").lineLimit(2)
                TextField("新名称", text: $text).focused($focused)
                HStack {
                    Text("保存后同步到站点")
                    Spacer()
                    Text("\(text.utf16.count)/20").monospacedDigit()
                        .foregroundStyle(text.utf16.count > 20 ? Color.red : Color.secondary)
                }.font(.caption).foregroundStyle(.secondary)
            } else {
                commentEditor
                    .padding(10).frame(height: 150)
                    .background(.background, in: RoundedRectangle(cornerRadius: 8))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(focused ? Color.accentColor : Color.secondary.opacity(0.5), lineWidth: focused ? 2 : 1)
                    }
                Text("评论会以当前账号公开发表。").font(.callout).foregroundStyle(.secondary)
            }
            if let failure { Text(failure).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                Button("取消") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(folder == nil ? "发表" : "保存", action: send)
                    .buttonStyle(.borderedProminent)
                    .disabled(!canSubmit)
            }
        }
        .disabled(busy).interactiveDismissDisabled(busy)
        .textFieldStyle(.roundedBorder).padding(20)
        .frame(width: folder == nil ? 460 : 420)
        .onChange(of: text) { failure = nil }
        .onAppear {
            if let folder { text = folder.label }
            focused = true
        }
        #endif
    }
}
