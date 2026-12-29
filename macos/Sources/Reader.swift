import SwiftUI
import UniformTypeIdentifiers

/// Snapshot the selected page when the user chooses an action. Opening the
/// system share sheet must not expose a cache URL, nor a downsampled bitmap.
struct PageExport: Transferable {
    enum Source: Sendable {
        case book(LocalBook)
        case image(URL)
    }

    let source: Source
    let title: String
    let number: Int

    var baseName: String { "\(macExportStem(title))-\(number)" }

    func contents() async throws -> (data: Data, ext: String) {
        try await Task.detached(priority: .userInitiated) {
            switch source {
            case .book(let book): return try book.data(number)
            case .image(let url):
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard let ext = imageExtension(from: data) else { throw CatError("文件格式无效，请重新加载这一页。") }
                return (data, ext)
            }
        }.value
    }

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .image) { (item: PageExport) in
            try await item.contents().data
        }
        .suggestedFileName { $0.baseName }
    }
}

@MainActor @Observable
final class Reading {
    let book: Book
    let total: Int
    let local: LocalBook?
    let localImages = LocalImagePool()
    private(set) var pages: ReaderPageWindow?
    let model: MacModel
    var page: Int
    private(set) var animateTurn = false
    var mode: ReadingMode
    var fit: FitMode
    var zoom: CGFloat = 1
    var jump: Int?
    var controls = true
    var showJump = false
    var showPages = false
    var error: String?

    init(_ book: Book, model: MacModel, local: LocalBook?) {
        self.book = book
        self.model = model
        self.local = local
        let prefs = model.preferences
        mode = prefs.mode
        fit = prefs.fit
        switch book {
        case .gallery(let g, _, let start):
            total = max(1, g.pages)
            let position = min(max(start ?? model.entries[g.key]?.page ?? 1, 1), max(1, g.pages))
            page = position
            pages = makeWindow()
        case .file(let url):
            total = local?.count ?? 1
            page = min(max(UserDefaults.standard.integer(forKey: "page." + sha256Hex(url.path)), 1), local?.count ?? 1)
            pages = nil
        }
    }

    var online: Bool {
        if case .gallery(_, let offline, _) = book { return !offline }
        return false
    }

    private func makeWindow() -> ReaderPageWindow? {
        guard case .gallery(let gallery, let offline, _) = book else { return nil }
        let prefs = model.preferences
        return ReaderPageWindow(
            repository: model.repository,
            request: ReaderRequest(gallery: gallery, start: page, offline: offline),
            quality: prefs.quality, session: model.session, metaMinutes: prefs.metaMinutes, cacheMb: prefs.cacheMb)
    }

    // Changing account, proxy or quality invalidates page requests, not the current
    // page, zoom or window-specific layout. Offline books need no new requests.
    func refreshSource() {
        guard online else { return }
        pages?.dispose()
        pages = makeWindow()
        updateWindow()
    }

    func updateWindow(backwards: Bool = false) {
        pages?.update(
            page: page, stride: readerStride(for: mode),
            prefetchDistance: max(mode == .scroll ? 2 : 0, model.preferences.prefetch),
            backwards: backwards, maxDecodePixels: 3600)
    }

    func reloadSpread() {
        for number in spread.visualPages { pages?.retry(page: number, reload: online) }
    }

    var spread: ReaderSpread {
        let slot = readerVisualSlot(forPage: page, totalPages: total, mode: mode)
        return readerSpread(atVisualSlot: slot, totalPages: total, mode: mode)
    }

    func go(_ target: Int, scrolling: Bool = false) {
        let previous = page
        let oldGroup = (previous - 1) / readerStride(for: mode)
        page = min(max(1, target), total)
        animateTurn = !scrolling && abs(oldGroup - (page - 1) / readerStride(for: mode)) == 1
        jump = mode == .scroll && !scrolling ? page : nil
        updateWindow(backwards: page < previous)
        model.record(book, page: page)
    }

    func step(_ amount: Int) {
        if let next = readerStepPage(current: page, delta: amount, totalPages: total, mode: mode) {
            go(next)
        }
    }

    func arrowTarget(_ direction: Int) -> Int? {
        readerStepPage(current: page, delta: mode.isRTL ? -direction : direction, totalPages: total, mode: mode)
    }

    func arrow(_ direction: Int) {
        if let target = arrowTarget(direction) { go(target) }
    }
    var fitsWindow: Bool { mode != .scroll && fit == .screen && zoom == 1 }
    var usesPageStrip: Bool { mode != .scroll && fit != .actual && zoom == 1 }
    var edgeClicks: Bool { mode != .scroll && zoom == 1 && model.preferences.tapZoneFlip }

    func tap(at fraction: CGFloat) {
        if edgeClicks && fraction < 0.25 {
            arrow(-1)
        } else if edgeClicks && fraction > 0.75 {
            arrow(1)
        } else if !controls {
            controls = true
        }
    }

    func scale(_ value: CGFloat) { zoom = min(max(value, 0.35), 6) }

    var export: PageExport? {
        if let local { return PageExport(source: .book(local), title: book.title, number: page) }
        guard let source = pages?.slot(for: page).state.value?.fileURL else { return nil }
        return PageExport(source: .image(source), title: book.title, number: page)
    }

    var canExport: Bool { export != nil }

    func savePage() {
        exportPage { data, name in
            let panel = NSSavePanel()
            panel.nameFieldStringValue = name
            guard panel.runModal() == .OK, let file = panel.url else { return }
            try await Task.detached { try data.write(to: file, options: .atomic) }.value
        }
    }

    func addToPhotos() {
        exportPage { data, _ in
            guard let image = NSImage(data: data) else { throw CatError("无法打开当前页图片。") }
            guard let service = NSSharingService(named: .addToIPhoto), service.canPerform(withItems: [image])
            else { throw CatError("“照片”服务不可用。请先存储图片，再从“照片”中导入。") }
            service.perform(withItems: [image])
        }
    }

    private func exportPage(_ action: @escaping @MainActor (Data, String) async throws -> Void) {
        guard let export else { return }
        Task {
            do {
                let (data, ext) = try await export.contents()
                try await action(data, "\(export.baseName).\(ext)")
            } catch { self.error = (error as? CatError)?.message ?? error.localizedDescription }
        }
    }

    func thumbnail(_ number: Int) async -> NSImage? {
        if let local {
            return await Task.detached(priority: .utility) { try? local.image(number, pixels: 300) }.value
        }
        guard case .gallery(let gallery, let offline, _) = book else { return nil }
        if offline {
            guard let record = model.files.record(for: gallery.key) else { return nil }
            let url = model.files.pageFileURL(gallery: gallery, page: number, quality: record.quality)
            return await Task.detached(priority: .utility) { ImageCache.downsample(fileURL: url, maxPixelSize: 300) }
                .value
        }
        // Only fetch preview sheets here. Scrolling the index must not spend full-page quota.
        let repo = model.repository
        let session = model.session
        let ttl = model.preferences.metaMinutes
        guard var detail = try? await repo.detail(gallery: gallery, session: session, metaMinutes: ttl),
            let stride = detail.previews.keys.max(), stride > 0, !Task.isCancelled
        else { return nil }
        if number > stride {
            guard
                let chunk = try? await repo.detail(
                    gallery: gallery, overview: (number - 1) / stride,
                    session: session, metaMinutes: ttl)
            else { return nil }
            detail = chunk
        }
        guard let item = detail.previews[number], !Task.isCancelled else { return nil }
        return await repo.thumbnailImage(preview: item, session: session)
    }

    func copyPage() {
        if let image = pages?.state(for: page).value?.image {
            put(image)
        } else if let local {
            let target = page
            Task {
                do {
                    let image = try await Task.detached { try local.image(target, pixels: 4800) }.value
                    put(image)
                } catch { self.error = error.userMessage }
            }
        }
    }

    private func put(_ image: NSImage) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
    }
}

struct ReaderHost: View {
    let model: MacModel
    let book: Book
    @State private var reader: Reading?
    @State private var failure: String?
    @State private var access: URL?
    @State private var retry = 0
    @State private var webLogin = false
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Group {
            if let reader {
                ReaderView(reader: reader)
                    .focusedSceneValue(reader)
            } else if let failure {
                ContentUnavailableView {
                    Label("无法打开", systemImage: "book.closed")
                } description: {
                    Text(failure)
                } actions: {
                    Button("重试") { retry += 1 }
                    if case .gallery(_, false, _) = book {
                        if !model.session.connected || model.loginExpired {
                            Button(model.loginExpired ? "重新登录" : "登录") { webLogin = true }
                                .buttonStyle(.borderedProminent)
                        } else {
                            Button("账号设置") {
                                model.settingsPane = .account
                                openSettings()
                            }
                        }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .navigationTitle(book.title)
        .sheet(isPresented: $webLogin) { WebLogin(model: model) }
        .task(id: "\(retry)-\(model.networkRevision)-\(model.sessionRevision)") {
            guard reader == nil else { return }
            failure = nil
            if case .gallery(let gallery, false, _) = book {
                do {
                    try await model.prepareAccess(to: gallery)
                } catch {
                    if !Task.isCancelled { failure = error.userMessage }
                    return
                }
            }
            var local: LocalBook?
            if case .file(let file) = book {
                if access == nil && file.startAccessingSecurityScopedResource() { access = file }
                do {
                    local = try await Task.detached { try LocalBook(url: file) }.value
                    guard !Task.isCancelled else { return }
                    model.noteFile(file)
                } catch {
                    failure = (error as? CatError)?.message ?? error.localizedDescription
                    return
                }
            }
            let value = Reading(book, model: model, local: local)
            value.go(value.page)
            reader = value
        }
        .onDisappear {
            if case .gallery = book {
                model.library.flushNow()
                model.syncHistory()
            }
            reader?.pages?.dispose()
            access?.stopAccessingSecurityScopedResource()
            access = nil
            reader = nil
        }
    }
}

extension Reading {
    fileprivate var modePicker: some View {
        @Bindable var reader = self
        return Picker("阅读方式", selection: $reader.mode) {
            ForEach(ReadingMode.allCases) { Text($0.label).tag($0) }
        }
    }
    fileprivate var fitPicker: some View {
        @Bindable var reader = self
        return Picker("分页显示", selection: $reader.fit) {
            ForEach(FitMode.allCases) { Text($0.label).tag($0) }
        }
    }
}

private struct ReaderOptions: View {
    @Bindable var reader: Reading

    var body: some View {
        @Bindable var model = reader.model
        Menu("阅读设置", systemImage: "slider.horizontal.3") {
            reader.modePicker
            if reader.mode != .scroll {
                reader.fitPicker
                Picker("翻页效果", selection: $model.preferences.pageTurn) {
                    ForEach(PageTurnStyle.allCases) { item in Text(item.label).tag(item) }
                }
                Toggle("点按左右边缘翻页", isOn: $model.preferences.tapZoneFlip)
            }
            if reader.online {
                Divider()
                Picker("在线画质", selection: $model.preferences.quality) {
                    ForEach(PictureQuality.allCases) { item in Text(item.label).tag(item) }
                }
            }
        }
    }
}

private struct ReaderSharing: View {
    let reader: Reading

    var body: some View {
        if let export = reader.export {
            ShareLink(item: export, preview: SharePreview(export.baseName)) {
                Label("分享当前页…", systemImage: "square.and.arrow.up")
            }
        }
        Button("添加到“照片”", systemImage: "photo.badge.plus") { reader.addToPhotos() }
            .disabled(!reader.canExport)
    }
}

struct ReaderCommands: Commands {
    @FocusedValue(Reading.self) private var reader

    var body: some Commands {
        CommandMenu("阅读") {
            Group {
                Button("上一页") { reader?.step(-1) }.keyboardShortcut(.pageUp, modifiers: [])
                Button("下一页") { reader?.step(1) }.keyboardShortcut(.pageDown, modifiers: [])
                Button("第一页") { reader?.go(1) }.keyboardShortcut(.home, modifiers: [])
                Button("最后一页") { if let reader { reader.go(reader.total) } }.keyboardShortcut(.end, modifiers: [])
                Button("前往页码…") { reader?.showJump = true }.keyboardShortcut("g")
                Divider()
                Button("放大") { if let reader { reader.scale(reader.zoom * 1.25) } }.keyboardShortcut("=")
                Button("缩小") { if let reader { reader.scale(reader.zoom / 1.25) } }.keyboardShortcut("-")
                Button("适合窗口") {
                    reader?.fit = .screen
                    reader?.scale(1)
                }.keyboardShortcut("0")
                Button("复制当前页") { reader?.copyPage() }.keyboardShortcut("c", modifiers: [.command, .shift]).disabled(
                    reader?.canExport != true)
                Button("存储当前页…") { reader?.savePage() }.keyboardShortcut("s").disabled(reader?.canExport != true)
                if let reader {
                    ReaderSharing(reader: reader)
                    Divider()
                    ReaderOptions(reader: reader)
                    if reader.pages != nil {
                        Button(reader.online ? "换线重载当前画面" : "重新载入当前画面") { reader.reloadSpread() }
                            .keyboardShortcut("r")
                    }
                }
                Button(reader?.showPages == true ? "隐藏缩略图" : "显示缩略图") { reader?.showPages.toggle() }.keyboardShortcut(
                    "2")
                Divider()
                Button(reader?.controls == false ? "显示工具栏" : "隐藏工具栏") {
                    reader?.controls.toggle()
                }.keyboardShortcut("h", modifiers: [.command, .shift])
            }.disabled(reader == nil)
        }
    }
}

struct ReaderView: View {
    @Bindable var reader: Reading
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hintVisible = false
    @State private var canRevealAtTop = false
    @State private var number = ""
    @State private var scrub: Double?
    @State private var manualScroll = false
    @State private var visiblePage: Int?
    @FocusState private var focused: Bool
    @GestureState private var magnification: CGFloat = 1
    @Environment(\.displayScale) private var displayScale

    private var factor: CGFloat { min(6, max(0.35, reader.zoom * magnification)) }
    private var isScroll: Bool { reader.mode == .scroll }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { viewport in
                Group {
                    if isScroll {
                        continuous(viewport.size)
                    } else if reader.usesPageStrip && magnification == 1 {
                        PageStrip(reader: reader, size: viewport.size, displayScale: displayScale).id(reader.mode)
                    } else {
                        ZStack { paged(viewport.size) }
                            .animation(
                                reduceMotion || reader.model.preferences.pageTurn == .none || !reader.animateTurn
                                    ? nil : .easeOut(duration: 0.15),
                                value: reader.spread.firstPage)
                    }
                }
                .contentShape(Rectangle())
                .simultaneousGesture(
                    MagnifyGesture()
                        .updating($magnification) { value, state, _ in state = value.magnification }
                        .onEnded { reader.scale(reader.zoom * $0.magnification) }
                )
                .onTapGesture { point in
                    focused = true
                    reader.tap(at: point.x / max(viewport.size.width, 1))
                }
                .simultaneousGesture(
                    SpatialTapGesture(count: 2).onEnded { tap in
                        let x = tap.location.x / max(viewport.size.width, 1)
                        guard !reader.edgeClicks || (0.25...0.75).contains(x) else { return }
                        withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) {
                            reader.scale(reader.zoom == 1 ? 2 : 1)
                        }
                    }
                )
                .allowsWindowActivationEvents()
                .contextMenu { pageActions }
                .onContinuousHover { phase in
                    guard !reader.controls, case .active(let point) = phase else { return }
                    if point.y > 44 { canRevealAtTop = true }
                    if canRevealAtTop && point.y < 24 { reader.controls = true }
                }
                .overlay(alignment: .top) {
                    if !reader.controls && hintVisible {
                        Button {
                            reader.controls = true
                        } label: {
                            Label("显示工具栏  ·  Esc", systemImage: "menubar.arrow.up.rectangle")
                                .foregroundStyle(.primary)
                        }
                        .floatingReaderButton()
                        .padding(.top, 12).transition(.opacity)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if !reader.controls {
                        ReaderCounter(reader: reader, scrub: nil, compact: true)
                            .floatingReaderButton().padding(12)
                    }
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))
            .focusable().focusEffectDisabled().focused($focused)
            .onKeyPress(.leftArrow) {
                reader.arrow(-1)
                return .handled
            }
            .onKeyPress(.rightArrow) {
                reader.arrow(1)
                return .handled
            }
            .onKeyPress(.space) {
                reader.step(1)
                return .handled
            }
            .onKeyPress(.escape) {
                guard !reader.controls else { return .ignored }
                reader.controls = true
                return .handled
            }
            .onKeyPress("h") {
                reader.controls.toggle()
                return .handled
            }
            .onKeyPress("r") {
                guard reader.pages != nil else { return .ignored }
                reader.reloadSpread()
                return .handled
            }
            if reader.controls { status.transition(.opacity) }
        }
        .navigationSubtitle(reader.controls && reader.online ? reader.model.preferences.quality.label : "")
        .toolbar(reader.controls ? .visible : .hidden, for: .windowToolbar)
        .toolbar { if reader.controls { tools } }
        .stableInspector(isPresented: $reader.showPages) {
            PageIndex(reader: reader).id(reader.online ? reader.model.networkRevision : 0)
                .inspectorColumnWidth(min: 120, ideal: 158, max: 240)
        }
        .onChange(of: reader.model.networkRevision) { reader.refreshSource() }
        .onChange(of: reader.model.session) { before, after in
            guard before.member == after.member, case .gallery(let gallery, false, _) = reader.book,
                let url = galleryAddress(gallery.url)
            else { return }
            if before.cookieHeader(for: url) != after.cookieHeader(for: url) { reader.refreshSource() }
        }
        .onChange(of: reader.model.preferences.quality) { reader.refreshSource() }
        .onChange(of: reader.model.preferences.prefetch) { reader.updateWindow() }
        .onChange(of: reader.page) { if !focused { focused = true } }
        .task(id: reader.controls) {
            await Task.yield()
            guard !Task.isCancelled else { return }
            focused = true
            hintVisible = !reader.controls
            canRevealAtTop = false
            guard !reader.controls else { return }
            reader.showPages = false
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            canRevealAtTop = true
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { hintVisible = false }
        }
        .onChange(of: reader.mode) {
            scrub = nil
            reader.scale(1)
            reader.go(reader.page)
            focused = true
        }
        .onChange(of: reader.fit) { reader.scale(1) }
        .errorAlert($reader.error)
        .alert("前往页码", isPresented: $reader.showJump) {
            let parsed = Int(number.trimmingCharacters(in: .whitespaces))
            TextField("1 – \(reader.total)", text: $number)
            Button("前往") {
                if let page = parsed { reader.go(page) }
                number = ""
            }.disabled(parsed.map { !(1...reader.total).contains($0) } ?? true)
            Button("取消", role: .cancel) { number = "" }
        }
    }

    @ViewBuilder private var pageActions: some View {
        Button("前往页码…", systemImage: "number") { reader.showJump = true }
        Button(reader.showPages ? "隐藏缩略图" : "显示缩略图", systemImage: "sidebar.right") { reader.showPages.toggle() }
        ReaderOptions(reader: reader)
        Divider()
        Button("复制当前页", systemImage: "doc.on.doc") { reader.copyPage() }.disabled(!reader.canExport)
        Button("存储当前页…", systemImage: "square.and.arrow.down") { reader.savePage() }.disabled(!reader.canExport)
        ReaderSharing(reader: reader)
        if reader.pages != nil {
            Button(reader.online ? "换线重载当前画面" : "重新载入当前画面", systemImage: "arrow.clockwise") {
                reader.reloadSpread()
            }
        }
        Divider()
        Button(reader.controls ? "隐藏工具栏" : "显示工具栏", systemImage: "menubar.rectangle") { reader.controls.toggle() }
    }

    private func directionButton(_ direction: Int) -> some View {
        let forward = (direction < 0) == reader.mode.isRTL
        return PageControlButton(
            symbol: direction < 0 ? "chevron.left" : "chevron.right",
            label: forward ? "下一页" : "上一页",
            help: forward ? "下一页（空格或 Page Down）" : "上一页（Page Up）",
            compact: true, enabled: reader.arrowTarget(direction) != nil
        ) { reader.arrow(direction) }
    }

    private var status: some View {
        HStack(alignment: .center, spacing: 10) {
            directionButton(-1)
            NativeScrubSlider(
                title: "阅读进度", range: 1...Double(max(2, reader.total)),
                value: Double(reader.page), preview: $scrub, reversed: reader.mode.isRTL
            ) { target in
                reader.go(Int(target))
            }.disabled(reader.total == 1)
            directionButton(1)
            ReaderCounter(reader: reader, scrub: scrub).buttonStyle(.borderless)
            Menu {
                pageActions
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.body)
                    .frame(width: 28, height: 28)
                    .contentShape(Circle())
            }
            .pageMenuStyle()
            .accessibilityLabel("页面操作")
            .help("阅读设置、分享和页面操作")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .floatingControlBar()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    @ToolbarContentBuilder private var tools: some ToolbarContent {
        ToolbarItem {
            Menu {
                reader.modePicker.pickerStyle(.inline)
            } label: {
                Text(reader.mode.label)
            }
            .help("切换阅读方式")
        }
        ToolbarItem {
            Menu {
                reader.fitPicker.pickerStyle(.inline).disabled(isScroll)
                Divider()
                Button("放大") { reader.scale(reader.zoom * 1.25) }
                Button("缩小") { reader.scale(reader.zoom / 1.25) }
                Button("还原缩放") { reader.scale(1) }
            } label: {
                Text("\(Int(reader.zoom * 100))%").monospacedDigit()
            }
            .help("画面适配与缩放")
        }
        ToolbarItemGroup {
            if reader.online {
                Button("换线重载当前画面", systemImage: "arrow.clockwise") { reader.reloadSpread() }
                    .help("换线重载当前画面 (R)")
            }
            Button("复制当前页", systemImage: "doc.on.doc") { reader.copyPage() }
                .disabled(!reader.canExport).help("复制当前页 (⇧⌘C)")
            Button("存储当前页", systemImage: "square.and.arrow.down") { reader.savePage() }
                .disabled(!reader.canExport).help("存储当前页 (⌘S)")
        }
        ToolbarItem {
            Button("缩略图", systemImage: "sidebar.right") { reader.showPages.toggle() }.help("缩略图 (⌘2)")
        }
        ToolbarItem {
            Button("隐藏工具栏", systemImage: "rectangle.compress.vertical") { reader.controls = false }
                .help("隐藏工具栏 (⇧⌘H)，按 Esc 恢复")
        }
    }

    private func paged(_ size: CGSize) -> some View {
        let group = reader.spread
        let width = size.width / CGFloat(group.visualPages.count)
        return ScrollView([.horizontal, .vertical]) {
            HStack(spacing: 0) {
                ForEach(group.visualPages, id: \.self) { page in
                    ReaderImage(
                        reader: reader, number: page, width: width, height: size.height,
                        scale: factor, displayScale: displayScale)
                }
            }
            .frame(minWidth: size.width, minHeight: size.height)
        }
        .defaultScrollAnchor(.top)
        .id(group.firstPage)
        .transition(.opacity)
    }

    private func continuous(_ size: CGSize) -> some View {
        ScrollViewReader { proxy in
            ScrollView([.vertical, .horizontal]) {
                LazyVStack(spacing: 2) {
                    ForEach(1...reader.total, id: \.self) { page in
                        ReaderImage(
                            reader: reader, number: page, width: size.width, height: size.height,
                            scale: factor, displayScale: displayScale
                        )
                        .id(page)
                    }
                }.scrollTargetLayout().frame(minWidth: size.width)
            }
            .defaultScrollAnchor(.top)
            .scrollPosition(id: $visiblePage, anchor: .top)
            .onScrollPhaseChange { _, phase in
                manualScroll = phase == .interacting || phase == .decelerating || phase == .tracking
            }
            .onChange(of: visiblePage) {
                // Ignore layout and programmatic jumps, especially the first placeholder pass.
                if manualScroll, let visiblePage, visiblePage != reader.page, reader.jump == nil {
                    reader.go(visiblePage, scrolling: true)
                }
            }
            .task(id: reader.jump) {
                if let target = reader.jump {
                    await Task.yield()
                    guard !Task.isCancelled, reader.jump == target else { return }
                    manualScroll = false
                    visiblePage = target
                    withAnimation(!reduceMotion && reader.animateTurn ? .smooth(duration: 0.22) : nil) {
                        proxy.scrollTo(target, anchor: .top)
                    }
                    reader.jump = nil
                }
            }
        }
    }
}

private struct ReaderCounter: View {
    let reader: Reading
    let scrub: Double?
    var compact = false

    var body: some View {
        let number = Int(scrub ?? Double(reader.page))
        Button {
            reader.showJump = true
        } label: {
            VStack(spacing: 1) {
                ZStack {
                    if !compact { Text("\(reader.total) / \(reader.total)").hidden() }
                    Text("\(number) / \(reader.total)")
                }
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
                if !compact, reader.online, let pages = reader.pages {
                    Text("已预载 \(pages.readyCount)").font(.caption2).foregroundStyle(.secondary)
                }
            }
            .monospacedDigit()
            .frame(minWidth: compact ? nil : 64, minHeight: compact ? nil : 28)
            .contentShape(Rectangle())
        }
        .help("前往页码 (⌘G)")
        .accessibilityLabel("前往页码")
        .accessibilityValue("第 \(number) 页，共 \(reader.total) 页")
    }
}

private struct PageIndex: View {
    let reader: Reading
    var body: some View {
        ScrollViewReader { proxy in
            List(
                1...reader.total, id: \.self,
                selection: Binding<Int?>(
                    get: { reader.page },
                    set: {
                        if let page = $0, page != reader.page { reader.go(page) }
                    })
            ) { number in
                PageThumbnail(reader: reader, number: number).tag(number)
            }
            .task(id: reader.page) {
                await Task.yield()
                if !Task.isCancelled { proxy.scrollTo(reader.page, anchor: .center) }
            }
        }
    }
}

private struct PageThumbnail: View {
    let reader: Reading
    let number: Int
    @State private var image: NSImage?
    var body: some View {
        PagePreview(image: image, number: number, aspect: 0.75)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("第 \(number) 页")
            .task(id: number) {
                let result = await reader.thumbnail(number)
                if !Task.isCancelled { image = result }
            }
            .onDisappear { image = nil }
    }
}

struct ReaderImage: View {
    let reader: Reading
    let number: Int
    let width: CGFloat
    let height: CGFloat
    let scale: CGFloat
    let displayScale: CGFloat
    @State private var local: ReaderArtwork?
    @State private var failure: String?
    @State private var retry = 0

    private var decodeSize: Int {
        Self.decodeTarget(fitted: reader.fitsWindow, width: width, height: height, scale: displayScale)
    }

    static func decodeTarget(fitted: Bool, width: CGFloat, height: CGFloat, scale: CGFloat) -> Int {
        guard fitted else { return 4200 }
        let target = max(width, height) * scale
        if target <= 2048 { return 2048 }
        if target <= 3072 { return 3072 }
        return 4200
    }

    var body: some View {
        let state = reader.pages?.slot(for: number).state
        Group {
            let localPage = local ?? reader.localImages.cachedArtwork(number)
            if let image = localPage?.image ?? state?.value?.image {
                let aspect = image.size.width / max(1, image.size.height)
                let w = displayWidth(image, aspect: aspect)
                Group {
                    if let animation = localPage?.animation ?? state?.value?.animation {
                        AnimatedReaderImage(
                            poster: image, animation: animation, active: true, scrolling: reader.mode == .scroll,
                            mode: .fit
                        ).id(ObjectIdentifier(animation))
                    } else {
                        Image(nsImage: image).resizable().interpolation(.high)
                    }
                }
                .frame(width: w, height: w / max(0.001, aspect))
                .accessibilityLabel("第 \(number) 页")
                .overlay(alignment: .bottom) {
                    if let error = state?.error {
                        VStack(spacing: 8) {
                            Text(error).multilineTextAlignment(.center)
                            Button("重试") { reader.pages?.retry(page: number, reload: reader.online) }
                        }
                        .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                    } else if state?.busy == true {
                        ProgressView("正在重载第 \(number) 页…")
                            .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                            .padding()
                    }
                }
            } else {
                VStack(spacing: 12) {
                    if let problem = failure ?? state?.error {
                        Text(problem).multilineTextAlignment(.center)
                        Button("重试") {
                            retry += 1
                            reader.pages?.retry(page: number, reload: reader.online)
                        }
                    } else {
                        ProgressView()
                    }
                    Text("第 \(number) 页").foregroundStyle(.secondary)
                }
                .frame(width: width * scale, height: reader.mode == .scroll ? width * scale * 1.4 : height)
            }
        }
        .task(id: "\(number)-\(retry)-\(decodeSize)") {
            guard let book = reader.local else { return }
            failure = nil
            let urgent = reader.spread.visualPages.contains(number)
            do {
                let image = try await reader.localImages.loadArtwork(
                    number, from: book, pixels: decodeSize, urgent: urgent)
                if !Task.isCancelled { local = image }
            } catch { if !Task.isCancelled { failure = error.userMessage } }
        }.onDisappear { local = nil }
    }

    private func displayWidth(_ image: NSImage, aspect: CGFloat) -> CGFloat {
        if reader.mode == .scroll { return width * scale }
        switch reader.fit {
        case .screen: return min(width, height * aspect) * scale
        case .width: return width * scale
        case .actual: return image.size.width / displayScale * scale
        }
    }
}
