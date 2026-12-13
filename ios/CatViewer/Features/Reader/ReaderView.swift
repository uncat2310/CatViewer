import SwiftUI
import UIKit

struct ReaderView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    let request: ReaderRequest

    @State private var currentPage: Int
    @State private var showControls: Bool = true
    @State private var showSettings: Bool = false
    @State private var showJumpAlert: Bool = false
    @State private var jumpText: String = ""
    @State private var sliderValue: Double? = nil
    @State private var backwards: Bool = false
    @State private var window: ReaderPageWindow? = nil
    @State private var shareFileURL: URL? = nil
    @State private var pendingShareSourceURL: URL? = nil
    @State private var jumpToken: Int = 0
    @State private var progressSaveTask: Task<Void, Never>? = nil
    @FocusState private var readerFocused: Bool

    init(request: ReaderRequest) {
        self.request = request
        let total = max(1, request.gallery.pages)
        _currentPage = State(initialValue: min(max(1, request.start), total))
    }

    private var gallery: Gallery { request.gallery }
    private var totalPages: Int { max(1, gallery.pages) }
    private var prefs: Preferences { appState.preferences }
    private var mode: ReadingMode { prefs.mode }
    private var pageTurn: PageTurnStyle { prefs.pageTurn }
    private var strideStep: Int { readerStride(for: mode) }

    var body: some View {
        ZStack {
            CatTheme.readerCanvas.ignoresSafeArea()

            // Full-bleed GeometryReader guarantees exact paging viewport width in iPhone landscape (no safe-area drift!)
            GeometryReader { geo in
                Group {
                    if let window, geo.size.width > 0, geo.size.height > 0 {
                        readerCanvas(window: window, viewport: geo.size)
                            .id("\(mode.rawValue)-\(pageTurn.rawValue)-\(prefs.quality.rawValue)")
                    } else {
                        ProgressView()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .onAppear {
                    setupWindow(viewport: geo.size)
                    readerFocused = true
                }
                .onDisappear {
                    progressSaveTask?.cancel()
                    appState.recordProgress(gallery: gallery, page: currentPage)
                    window?.dispose()
                }
                .onChange(of: currentPage) { oldValue, newValue in
                    backwards = newValue < oldValue
                    updatePrefetchWindow(viewport: geo.size)
                    scheduleRecordProgress(page: newValue)
                }
                .onChange(of: prefs.mode) { _, _ in
                    sliderValue = nil
                    updatePrefetchWindow(viewport: geo.size)
                }
                .onChange(of: prefs.quality) { _, _ in
                    window?.dispose()
                    setupWindow(viewport: geo.size)
                }
                .onChange(of: prefs.fit) { _, _ in
                    updatePrefetchWindow(viewport: geo.size)
                }
                .onChange(of: geo.size) { _, newSize in
                    updatePrefetchWindow(viewport: newSize)
                }
            }
            .ignoresSafeArea()

            // Minimal Ambient Page Pill when HUD is hidden (stays inside safe area)
            if !showControls && prefs.showReaderStatus {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Text("\(currentPage) / \(totalPages)")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkPrimary.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(hudMaterial, in: Capsule())
                            .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
                            .padding(.trailing, 14)
                            .padding(.bottom, 10)
                    }
                }
                .transition(.opacity)
            }

            // Floating Top & Bottom HUD Capsules (stays inside safe area)
            if showControls {
                VStack {
                    topHUD
                    Spacer()
                    bottomHUD
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            }

            // In-reader Toast Overlay (RootView's toast sits underneath fullScreenCover)
            if let toast = appState.toastMessage {
                VStack {
                    Spacer()
                    ToastBanner(message: toast)
                        .padding(.bottom, showControls ? 112 : 44)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .allowsHitTesting(false)
            }
        }
        .animation(.spring(duration: 0.28), value: appState.toastMessage)
        .focusable()
        .focused($readerFocused)
        .onKeyPress(.leftArrow) {
            step(mode.isRTL ? 1 : -1)
            return .handled
        }
        .onKeyPress(.rightArrow) {
            step(mode.isRTL ? -1 : 1)
            return .handled
        }
        .onKeyPress(.space) {
            step(1)
            return .handled
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "hHrR")) { press in
            let lower = press.characters.lowercased()
            if lower == "h" {
                toggleControls()
                return .handled
            }
            if lower == "r" && !request.offline {
                reloadVisibleSpread()
                return .handled
            }
            return .ignored
        }
        .statusBarHidden(!showControls)
        .persistentSystemOverlays(showControls ? .visible : .hidden)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: showControls)
        .alert("跳转阅读页", isPresented: $showJumpAlert) {
            TextField("页码 (1–\(totalPages))", text: $jumpText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("跳转") {
                if let p = Int(jumpText.trimmingCharacters(in: .whitespacesAndNewlines)) {
                    jump(to: p)
                }
            }
        }
        .sheet(isPresented: $showSettings, onDismiss: {
            if let source = pendingShareSourceURL {
                pendingShareSourceURL = nil
                prepareShareableCopy(from: source)
            }
        }) {
            ReaderSettingsSheet(
                isOffline: request.offline,
                currentPage: currentPage,
                currentMedia: window?.state(for: currentPage).value,
                onReloadPage: {
                    reloadVisibleSpread()
                },
                onSaveToPhotos: { image in
                    PhotoSaveBridge.save(image) { error in
                        if let error {
                            appState.showToast("保存失败：\(error.localizedDescription)")
                        } else {
                            appState.showToast("已保存到系统相册")
                        }
                    }
                },
                onShareFile: { fileURL in
                    pendingShareSourceURL = fileURL
                }
            )
            .environment(appState)
        }
        .sheet(isPresented: Binding(
            get: { shareFileURL != nil },
            set: { if !$0 { shareFileURL = nil } }
        )) {
            if let url = shareFileURL {
                ShareSheet(items: [url])
            }
        }
    }

    // MARK: - Reader Canvas (Isolated Child Views per Mode & Page-Turn Style)

    @ViewBuilder
    private func readerCanvas(window: ReaderPageWindow, viewport: CGSize) -> some View {
        if mode == .scroll {
            WebtoonReaderCanvas(
                window: window,
                totalPages: totalPages,
                viewport: viewport,
                currentPage: currentPage,
                jumpToken: jumpToken,
                onVisiblePageChanged: { page in
                    let clamped = min(max(1, page), totalPages)
                    if currentPage != clamped {
                        currentPage = clamped
                    }
                },
                onToggleControls: toggleControls
            )
        } else if pageTurn == .curl {
            PageCurlReaderCanvas(
                window: window,
                mode: mode,
                fitMode: prefs.fit,
                tapZoneEnabled: prefs.tapZoneFlip,
                reduceMotion: reduceMotion,
                totalPages: totalPages,
                currentPage: currentPage,
                jumpToken: jumpToken,
                onSpreadChanged: { spread in
                    if currentPage < spread.firstPage || currentPage > spread.lastPage {
                        currentPage = spread.firstPage
                    }
                },
                onToggleControls: toggleControls,
                onStep: step
            )
            .ignoresSafeArea()
        } else if pageTurn == .cover {
            CoverReaderCanvas(
                window: window,
                mode: mode,
                fitMode: prefs.fit,
                tapZoneEnabled: prefs.tapZoneFlip,
                reduceMotion: reduceMotion,
                totalPages: totalPages,
                viewport: viewport,
                currentPage: currentPage,
                jumpToken: jumpToken,
                onSpreadChanged: { spread in
                    if currentPage < spread.firstPage || currentPage > spread.lastPage {
                        currentPage = spread.firstPage
                    }
                },
                onToggleControls: toggleControls,
                onStep: step
            )
        } else {
            PagedReaderCanvas(
                window: window,
                mode: mode,
                pageTurn: pageTurn,
                fitMode: prefs.fit,
                tapZoneEnabled: prefs.tapZoneFlip,
                reduceMotion: reduceMotion,
                totalPages: totalPages,
                viewport: viewport,
                currentPage: currentPage,
                jumpToken: jumpToken,
                onSpreadChanged: { spread in
                    if currentPage < spread.firstPage || currentPage > spread.lastPage {
                        currentPage = spread.firstPage
                    }
                },
                onToggleControls: toggleControls,
                onStep: step
            )
        }
    }

    // MARK: - Floating Top & Bottom HUD Capsules

    private var hudMaterial: AnyShapeStyle {
        reduceTransparency ? AnyShapeStyle(CatTheme.readerCapsuleSolid) : AnyShapeStyle(.regularMaterial)
    }

    private var topHUD: some View {
        HStack(spacing: 4) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(CatTheme.inkPrimary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("退出阅读")

            VStack(alignment: .leading, spacing: 2) {
                Text(gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CatTheme.inkPrimary)
                    .lineLimit(1)
                let turnSuffix = mode == .scroll ? "" : " · \(pageTurn.label)"
                Text("\(mode.shortLabel)\(turnSuffix) · \(prefs.quality.label)")
                    .font(.caption2)
                    .foregroundStyle(CatTheme.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !request.offline {
                Button {
                    reloadVisibleSpread()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.body.weight(.medium))
                        .foregroundStyle(CatTheme.inkPrimary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("换线重载本页")
            }

            Button {
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.body.weight(.medium))
                    .foregroundStyle(CatTheme.inkPrimary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("阅读设置")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: 660)
        .background(hudMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
        )
    }

    private var bottomHUD: some View {
        let groupStart = ((currentPage - 1) / strideStep) * strideStep + 1
        let prevTarget = groupStart - strideStep
        let nextTarget = groupStart + strideStep
        let ready = window?.readyCount ?? 0

        return VStack(spacing: 4) {
            if totalPages > 1 {
                Slider(
                    value: Binding(
                        get: { min(Double(totalPages), max(1, sliderValue ?? Double(currentPage))) },
                        set: { sliderValue = min(Double(totalPages), max(1, $0)) }
                    ),
                    in: 1...Double(totalPages),
                    step: 1
                ) { editing in
                    if !editing, let picked = sliderValue {
                        sliderValue = nil
                        jump(to: Int(picked.rounded()))
                    }
                }
                .id("slider-\(mode.isRTL)-\(totalPages)")
                .tint(CatTheme.accent)
                .environment(\.layoutDirection, mode.isRTL ? .rightToLeft : .leftToRight)
                .padding(.horizontal, 12)
                .accessibilityLabel("阅读进度")
            }

            HStack {
                Button {
                    jump(to: mode.isRTL ? nextTarget : prevTarget)
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .disabled(mode.isRTL ? nextTarget > totalPages : prevTarget < 1)
                .accessibilityLabel(mode.isRTL ? "下一页" : "上一页")

                Spacer()

                HStack(spacing: 8) {
                    Button {
                        jumpText = String(currentPage)
                        showJumpAlert = true
                    } label: {
                        let shown = sliderValue.map { Int($0.rounded()) } ?? currentPage
                        Text("\(shown) / \(totalPages)")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkPrimary)
                    }
                    .accessibilityLabel("跳转到指定页")

                    if ready > 0 {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(ready >= 3 ? CatTheme.success : CatTheme.accent)
                                .frame(width: 6, height: 6)
                            Text("已预载 \(ready)")
                                .font(.caption2.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(CatTheme.inkSecondary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(CatTheme.surfaceSecondary.opacity(0.8), in: Capsule())
                    }
                }

                Spacer()

                Button {
                    jump(to: mode.isRTL ? prevTarget : nextTarget)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                }
                .disabled(mode.isRTL ? prevTarget < 1 : nextTarget > totalPages)
                .accessibilityLabel(mode.isRTL ? "上一页" : "下一页")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: 640)
        .background(hudMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
        )
    }

    // MARK: - Actions

    private func setupWindow(viewport: CGSize) {
        let win = ReaderPageWindow(
            repository: appState.repository,
            request: request,
            quality: prefs.quality,
            session: appState.session,
            metaMinutes: prefs.metaMinutes,
            cacheMb: prefs.cacheMb
        )
        window = win
        updatePrefetchWindow(viewport: viewport)
        appState.recordProgress(gallery: gallery, page: currentPage)
    }

    private func updatePrefetchWindow(viewport: CGSize) {
        let baseMax = max(viewport.width, viewport.height) * max(1, displayScale)
        let decodeMax: CGFloat = prefs.fit == .actual ? 4096 : min(3200, max(1600, baseMax * 1.4))
        window?.update(
            page: currentPage,
            stride: strideStep,
            prefetchDistance: prefs.prefetch,
            backwards: backwards,
            maxDecodePixels: decodeMax
        )
    }

    /// Debounces library persistence off the 120Hz page-turn animation frame to prevent frame drops.
    private func scheduleRecordProgress(page: Int) {
        progressSaveTask?.cancel()
        progressSaveTask = Task {
            try? await Task.sleep(for: .milliseconds(280))
            guard !Task.isCancelled else { return }
            appState.recordProgress(gallery: gallery, page: page)
        }
    }

    private func jump(to page: Int) {
        let clamped = min(totalPages, max(1, page))
        currentPage = clamped
        jumpToken &+= 1
    }

    private func step(_ delta: Int) {
        if let dest = readerStepPage(current: currentPage, delta: delta, totalPages: totalPages, mode: mode) {
            jump(to: dest)
        }
    }

    private func reloadVisibleSpread() {
        let groupStart = ((currentPage - 1) / strideStep) * strideStep + 1
        let groupEnd = min(totalPages, groupStart + strideStep - 1)
        for p in groupStart...groupEnd {
            window?.retry(page: p, reload: true)
        }
        let label = groupEnd > groupStart ? "第 \(groupStart)–\(groupEnd) 页" : "第 \(groupStart) 页"
        appState.showToast("正在换线重载\(label)…")
    }

    private func toggleControls() {
        showControls.toggle()
    }

    private func prepareShareableCopy(from sourceURL: URL) {
        let ext = imageExtension(at: sourceURL) ?? "jpg"
        let copyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(safeFileName(gallery.title))-\(currentPage).\(ext)")
        try? FileManager.default.removeItem(at: copyURL)
        if (try? FileManager.default.copyItem(at: sourceURL, to: copyURL)) != nil {
            shareFileURL = copyURL
        } else {
            appState.showToast("无法准备保存文件。")
        }
    }
}

// MARK: - Shared Spread Content View (Used by Slide, Cover, None, and UIKit PageCurl)

private struct SpreadPageContentView: View {
    let window: ReaderPageWindow
    let spread: ReaderSpread
    let mode: ReadingMode
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let isActive: Bool
    let onZoomChanged: (Int, Bool) -> Void
    let onToggleControls: () -> Void
    let onStep: (Int) -> Void

    var body: some View {
        HStack(spacing: mode.isDoublePage ? 2 : 0) {
            ForEach(Array(spread.visualPages.enumerated()), id: \.element) { offset, pageNum in
                ZoomablePageView(
                    pageNumber: pageNum,
                    state: window.state(for: pageNum),
                    fitMode: fitMode,
                    tapZoneEnabled: tapZoneEnabled,
                    isActive: isActive,
                    slotIndex: offset,
                    slotCount: spread.visualPages.count,
                    onZoomChanged: { zoomed in onZoomChanged(pageNum, zoomed) },
                    onRetry: { window.retry(page: pageNum) },
                    onToggleControls: onToggleControls,
                    onTapLeft: { onStep(mode.isRTL ? 1 : -1) },
                    onTapRight: { onStep(mode.isRTL ? -1 : 1) }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(CatTheme.readerCanvas)
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Isolated Paged Reader Canvas (Slide / None, Pure LTR ScrollView)

private struct PagedReaderCanvas: View {
    let window: ReaderPageWindow
    let mode: ReadingMode
    let pageTurn: PageTurnStyle
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let reduceMotion: Bool
    let totalPages: Int
    let viewport: CGSize
    let currentPage: Int
    let jumpToken: Int
    let onSpreadChanged: (ReaderSpread) -> Void
    let onToggleControls: () -> Void
    let onStep: (Int) -> Void

    @State private var visualSlot: Int?
    @State private var zoomedPages: Set<Int> = []
    @State private var readyForCallbacks: Bool = false

    private var spreadCount: Int {
        readerSpreadCount(totalPages: totalPages, mode: mode)
    }

    init(
        window: ReaderPageWindow,
        mode: ReadingMode,
        pageTurn: PageTurnStyle,
        fitMode: FitMode,
        tapZoneEnabled: Bool,
        reduceMotion: Bool,
        totalPages: Int,
        viewport: CGSize,
        currentPage: Int,
        jumpToken: Int,
        onSpreadChanged: @escaping (ReaderSpread) -> Void,
        onToggleControls: @escaping () -> Void,
        onStep: @escaping (Int) -> Void
    ) {
        self.window = window
        self.mode = mode
        self.pageTurn = pageTurn
        self.fitMode = fitMode
        self.tapZoneEnabled = tapZoneEnabled
        self.reduceMotion = reduceMotion
        self.totalPages = max(1, totalPages)
        self.viewport = viewport
        self.currentPage = currentPage
        self.jumpToken = jumpToken
        self.onSpreadChanged = onSpreadChanged
        self.onToggleControls = onToggleControls
        self.onStep = onStep

        let count = readerSpreadCount(totalPages: self.totalPages, mode: mode)
        let logical = readerLogicalSpreadIndex(for: currentPage, totalPages: self.totalPages, mode: mode)
        let slot = readerVisualSlot(forLogicalSpread: logical, spreadCount: count, mode: mode)
        _visualSlot = State(initialValue: slot)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 0) {
                    ForEach(0..<spreadCount, id: \.self) { slot in
                        let spread = readerSpread(atVisualSlot: slot, totalPages: totalPages, mode: mode)
                        SpreadPageContentView(
                            window: window,
                            spread: spread,
                            mode: mode,
                            fitMode: fitMode,
                            tapZoneEnabled: tapZoneEnabled,
                            isActive: visualSlot == slot,
                            onZoomChanged: { pageNum, zoomed in
                                if zoomed { zoomedPages.insert(pageNum) }
                                else { zoomedPages.remove(pageNum) }
                            },
                            onToggleControls: onToggleControls,
                            onStep: onStep
                        )
                        .frame(width: viewport.width, height: viewport.height)
                        .id(slot)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $visualSlot)
            .scrollDisabled(!zoomedPages.isEmpty)
            .environment(\.layoutDirection, .leftToRight)
            .ignoresSafeArea()
            .onAppear {
                let target = targetVisualSlot(for: currentPage)
                if visualSlot != target {
                    visualSlot = target
                }
                DispatchQueue.main.async {
                    readyForCallbacks = true
                }
            }
            .onChange(of: visualSlot) { _, newSlot in
                zoomedPages.removeAll()
                guard readyForCallbacks, let newSlot else { return }
                let spread = readerSpread(atVisualSlot: newSlot, totalPages: totalPages, mode: mode)
                onSpreadChanged(spread)
            }
            .onChange(of: jumpToken) { _, _ in
                zoomedPages.removeAll()
                let target = targetVisualSlot(for: currentPage)
                if visualSlot != target {
                    let distance = abs(target - (visualSlot ?? target))
                    if pageTurn != .none && !reduceMotion && distance == 1 {
                        withAnimation(.easeOut(duration: 0.20)) {
                            visualSlot = target
                        }
                    } else {
                        visualSlot = target
                    }
                }
            }
            .onChange(of: viewport) { _, _ in
                if let active = visualSlot {
                    proxy.scrollTo(active, anchor: .center)
                }
            }
        }
    }

    private func targetVisualSlot(for page: Int) -> Int {
        let logical = readerLogicalSpreadIndex(for: page, totalPages: totalPages, mode: mode)
        return readerVisualSlot(forLogicalSpread: logical, spreadCount: spreadCount, mode: mode)
    }
}

// MARK: - Deterministic Cover Reader Canvas (Never Freezes Mid-Page)

private struct CoverReaderCanvas: View {
    private enum SlideRole {
        case turningCurrentAway(underneath: Int)
        case pullingPreviousOver(incoming: Int)
    }

    let window: ReaderPageWindow
    let mode: ReadingMode
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let reduceMotion: Bool
    let totalPages: Int
    let viewport: CGSize
    let currentPage: Int
    let jumpToken: Int
    let onSpreadChanged: (ReaderSpread) -> Void
    let onToggleControls: () -> Void
    let onStep: (Int) -> Void

    @State private var currentSlot: Int
    @State private var dragX: CGFloat = 0
    @State private var activeRole: SlideRole? = nil
    @State private var zoomedPages: Set<Int> = []
    @State private var animGeneration: Int = 0
    @State private var lastJumpToken: Int
    @State private var isProgrammaticAnimating: Bool = false
    @GestureState private var isUserDragging: Bool = false

    private var spreadCount: Int {
        readerSpreadCount(totalPages: totalPages, mode: mode)
    }

    init(
        window: ReaderPageWindow,
        mode: ReadingMode,
        fitMode: FitMode,
        tapZoneEnabled: Bool,
        reduceMotion: Bool,
        totalPages: Int,
        viewport: CGSize,
        currentPage: Int,
        jumpToken: Int,
        onSpreadChanged: @escaping (ReaderSpread) -> Void,
        onToggleControls: @escaping () -> Void,
        onStep: @escaping (Int) -> Void
    ) {
        self.window = window
        self.mode = mode
        self.fitMode = fitMode
        self.tapZoneEnabled = tapZoneEnabled
        self.reduceMotion = reduceMotion
        self.totalPages = max(1, totalPages)
        self.viewport = viewport
        self.currentPage = currentPage
        self.jumpToken = jumpToken
        self.onSpreadChanged = onSpreadChanged
        self.onToggleControls = onToggleControls
        self.onStep = onStep

        let count = readerSpreadCount(totalPages: self.totalPages, mode: mode)
        let logical = readerLogicalSpreadIndex(for: currentPage, totalPages: self.totalPages, mode: mode)
        let slot = readerVisualSlot(forLogicalSpread: logical, spreadCount: count, mode: mode)
        _currentSlot = State(initialValue: slot)
        _lastJumpToken = State(initialValue: jumpToken)
    }

    var body: some View {
        let w = max(1, viewport.width)
        let progress = min(1.0, max(0.0, abs(dragX) / w))

        ZStack {
            // Bottom stationary layer (revealed underneath during active transition)
            if let role = activeRole {
                switch role {
                case let .turningCurrentAway(underneath):
                    spreadLayer(slot: underneath, active: false)
                        .scaleEffect(0.97 + 0.03 * progress)
                        .brightness(-0.16 * (1.0 - progress))
                        .zIndex(1)
                case .pullingPreviousOver:
                    spreadLayer(slot: currentSlot, active: false)
                        .scaleEffect(1.0 - 0.03 * progress)
                        .brightness(-0.16 * progress)
                        .zIndex(1)
                }
            }

            // Top sliding layer (always opaque with crisp trailing edge shadow)
            if let role = activeRole {
                switch role {
                case .turningCurrentAway:
                    spreadLayer(slot: currentSlot, active: true)
                        .shadow(color: .black.opacity(0.28 * (1.0 - progress * 0.4)), radius: 14, x: mode.isRTL ? -6 : 6, y: 0)
                        .offset(x: dragX)
                        .zIndex(2)
                case let .pullingPreviousOver(incoming):
                    let incomingOffset = mode.isRTL ? (w + dragX) : (-w + dragX)
                    spreadLayer(slot: incoming, active: false)
                        .shadow(color: .black.opacity(0.28 * (1.0 - progress * 0.4)), radius: 14, x: mode.isRTL ? -6 : 6, y: 0)
                        .offset(x: incomingOffset)
                        .zIndex(2)
                }
            } else {
                spreadLayer(slot: currentSlot, active: true)
                    .offset(x: dragX)
                    .zIndex(2)
            }
        }
        .frame(width: viewport.width, height: viewport.height)
        .clipped()
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 10)
                .updating($isUserDragging) { _, state, _ in
                    state = true
                }
                .onChanged { value in
                    guard zoomedPages.isEmpty else { return }
                    let dx = value.translation.width
                    let dy = value.translation.height
                    // Only engage horizontal cover slide when drag is primarily horizontal (or already engaged)
                    if activeRole == nil && dragX == 0 && abs(dy) > abs(dx) * 1.15 {
                        return
                    }
                    // Cancel any in-flight tap animation immediately so finger always wins
                    animGeneration &+= 1
                    isProgrammaticAnimating = false
                    updateDrag(dx: dx, width: w)
                }
                .onEnded { value in
                    guard zoomedPages.isEmpty else { return }
                    finishDrag(dx: value.translation.width, predictedDx: value.predictedEndTranslation.width, width: w)
                },
            including: zoomedPages.isEmpty ? .all : .none
        )
        .onChange(of: isUserDragging) { wasDragging, nowDragging in
            // Safety net: if a system gesture (Home bar / Control Center) cancels DragGesture without onEnded,
            // never leave the page stranded mid-screen!
            if wasDragging && !nowDragging {
                let genSnapshot = animGeneration
                DispatchQueue.main.async {
                    guard genSnapshot == animGeneration, !isProgrammaticAnimating, (activeRole != nil || dragX != 0) else {
                        return
                    }
                    withAnimation(.easeOut(duration: 0.18)) {
                        dragX = 0
                    } completion: {
                        guard genSnapshot == animGeneration, !isProgrammaticAnimating else { return }
                        commitSlotWithoutAnimation(currentSlot, notifyParent: false)
                    }
                }
            }
        }
        .onChange(of: jumpToken) { _, newToken in
            guard newToken != lastJumpToken else { return }
            lastJumpToken = newToken
            let target = targetVisualSlot(for: currentPage)
            animateProgrammaticTransition(to: target, width: w)
        }
        .onChange(of: viewport) { _, _ in
            // Snap cleanly if device rotates mid-transition
            if activeRole != nil || dragX != 0 {
                animGeneration &+= 1
                snapImmediately(to: currentSlot)
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .ignoresSafeArea()
    }

    private func spreadLayer(slot: Int, active: Bool) -> some View {
        let spread = readerSpread(atVisualSlot: slot, totalPages: totalPages, mode: mode)
        return SpreadPageContentView(
            window: window,
            spread: spread,
            mode: mode,
            fitMode: fitMode,
            tapZoneEnabled: tapZoneEnabled,
            isActive: active,
            onZoomChanged: { pageNum, zoomed in
                if zoomed { zoomedPages.insert(pageNum) }
                else { zoomedPages.remove(pageNum) }
            },
            onToggleControls: onToggleControls,
            onStep: onStep
        )
        .frame(width: viewport.width, height: viewport.height)
        .id(slot)
    }

    private func nextForwardSlot(from slot: Int) -> Int? {
        let candidate = mode.isRTL ? (slot - 1) : (slot + 1)
        return (0..<spreadCount).contains(candidate) ? candidate : nil
    }

    private func prevBackwardSlot(from slot: Int) -> Int? {
        let candidate = mode.isRTL ? (slot + 1) : (slot - 1)
        return (0..<spreadCount).contains(candidate) ? candidate : nil
    }

    private func updateDrag(dx: CGFloat, width: CGFloat) {
        // In LTR: dragging left (dx < 0) advances forward; dragging right (dx > 0) pulls previous page back over.
        // In RTL: dragging right (dx > 0) advances forward; dragging left (dx < 0) pulls previous page back over.
        let isForwardDrag = mode.isRTL ? (dx > 0) : (dx < 0)
        if isForwardDrag {
            if let next = nextForwardSlot(from: currentSlot) {
                activeRole = .turningCurrentAway(underneath: next)
                dragX = mode.isRTL ? min(width, max(0, dx)) : max(-width, min(0, dx))
            } else {
                activeRole = nil
                dragX = dx * 0.22
            }
        } else if dx != 0 {
            if let prev = prevBackwardSlot(from: currentSlot) {
                activeRole = .pullingPreviousOver(incoming: prev)
                dragX = mode.isRTL ? max(-width, min(0, dx)) : min(width, max(0, dx))
            } else {
                activeRole = nil
                dragX = dx * 0.22
            }
        }
    }

    private func finishDrag(dx: CGFloat, predictedDx: CGFloat, width: CGFloat) {
        guard let role = activeRole else {
            // Rubber-band boundary bounce back
            withAnimation(.easeOut(duration: 0.18)) {
                dragX = 0
            }
            return
        }

        let threshold = width * 0.22
        let velocityThreshold = width * 0.36
        let shouldCommit: Bool
        let destSlot: Int
        let endX: CGFloat

        switch role {
        case let .turningCurrentAway(underneath):
            let effective = mode.isRTL ? max(dx, predictedDx) : -min(dx, predictedDx)
            let direct = mode.isRTL ? dx : -dx
            shouldCommit = direct > threshold || effective > velocityThreshold
            destSlot = underneath
            endX = mode.isRTL ? width : -width
        case let .pullingPreviousOver(incoming):
            let effective = mode.isRTL ? -min(dx, predictedDx) : max(dx, predictedDx)
            let direct = mode.isRTL ? -dx : dx
            shouldCommit = direct > threshold || effective > velocityThreshold
            destSlot = incoming
            endX = mode.isRTL ? -width : width
        }

        animGeneration &+= 1
        let gen = animGeneration
        isProgrammaticAnimating = true

        if shouldCommit {
            let remaining = max(0.08, Double(1.0 - min(1.0, abs(dragX) / width)) * 0.22)
            withAnimation(.easeOut(duration: remaining)) {
                dragX = endX
            } completion: {
                guard gen == animGeneration else { return }
                commitSlotWithoutAnimation(destSlot, notifyParent: true)
            }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                dragX = 0
            } completion: {
                guard gen == animGeneration else { return }
                commitSlotWithoutAnimation(currentSlot, notifyParent: false)
            }
        }
    }

    private func animateProgrammaticTransition(to rawTarget: Int, width: CGFloat) {
        let target = min(max(0, rawTarget), spreadCount - 1)
        zoomedPages.removeAll()
        animGeneration &+= 1
        let gen = animGeneration

        // If a previous transition was in flight, commit its destination cleanly so rapid taps glide smoothly!
        if let inFlight = activeRole {
            let settledSlot: Int = {
                switch inFlight {
                case let .turningCurrentAway(underneath): return underneath
                case let .pullingPreviousOver(incoming): return incoming
                }
            }()
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) {
                currentSlot = settledSlot
                dragX = 0
                activeRole = nil
                isProgrammaticAnimating = false
            }
        }

        guard target != currentSlot else { return }
        if reduceMotion || abs(target - currentSlot) != 1 {
            snapImmediately(to: target)
            return
        }

        let isAdvancing = mode.isRTL ? (target < currentSlot) : (target > currentSlot)
        let endX: CGFloat
        var setupTx = Transaction()
        setupTx.disablesAnimations = true
        withTransaction(setupTx) {
            isProgrammaticAnimating = true
            if isAdvancing {
                activeRole = .turningCurrentAway(underneath: target)
                dragX = 0
                endX = mode.isRTL ? width : -width
            } else {
                activeRole = .pullingPreviousOver(incoming: target)
                dragX = 0
                endX = mode.isRTL ? -width : width
            }
        }

        withAnimation(.easeOut(duration: 0.22)) {
            dragX = endX
        } completion: {
            guard gen == animGeneration else { return }
            commitSlotWithoutAnimation(target, notifyParent: false)
        }
    }

    private func commitSlotWithoutAnimation(_ slot: Int, notifyParent: Bool) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            currentSlot = slot
            dragX = 0
            activeRole = nil
            isProgrammaticAnimating = false
        }
        if notifyParent {
            let spread = readerSpread(atVisualSlot: slot, totalPages: totalPages, mode: mode)
            onSpreadChanged(spread)
        }
    }

    private func snapImmediately(to slot: Int) {
        var tx = Transaction()
        tx.disablesAnimations = true
        withTransaction(tx) {
            currentSlot = slot
            dragX = 0
            activeRole = nil
            isProgrammaticAnimating = false
        }
    }

    private func targetVisualSlot(for page: Int) -> Int {
        let logical = readerLogicalSpreadIndex(for: page, totalPages: totalPages, mode: mode)
        return readerVisualSlot(forLogicalSpread: logical, spreadCount: spreadCount, mode: mode)
    }
}

// MARK: - Native UIKit 3D Page-Curl Canvas (Apple Books Hardware-Accelerated Physics)

private final class SpreadHostController: UIHostingController<SpreadPageContentView> {
    let visualSlot: Int

    init(visualSlot: Int, rootView: SpreadPageContentView) {
        self.visualSlot = visualSlot
        super.init(rootView: rootView)
        view.backgroundColor = UIColor(CatTheme.readerCanvas)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}

private struct PageCurlReaderCanvas: UIViewControllerRepresentable {
    let window: ReaderPageWindow
    let mode: ReadingMode
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let reduceMotion: Bool
    let totalPages: Int
    let currentPage: Int
    let jumpToken: Int
    let onSpreadChanged: (ReaderSpread) -> Void
    let onToggleControls: () -> Void
    let onStep: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIViewController(context: Context) -> UIPageViewController {
        let pvc = UIPageViewController(
            transitionStyle: .pageCurl,
            navigationOrientation: .horizontal,
            options: [.spineLocation: NSNumber(value: UIPageViewController.SpineLocation.min.rawValue)]
        )
        pvc.view.backgroundColor = UIColor(CatTheme.readerCanvas)
        pvc.dataSource = context.coordinator
        pvc.delegate = context.coordinator
        // Disable built-in tap recognizer so our 0ms edge-tap handler owns tap zones cleanly without conflict.
        for gr in pvc.gestureRecognizers where gr is UITapGestureRecognizer {
            gr.isEnabled = false
        }
        let startSlot = context.coordinator.visualSlot(for: currentPage)
        context.coordinator.currentSlot = startSlot
        context.coordinator.lastJumpToken = jumpToken
        let initialVC = context.coordinator.makeHostController(forVisualSlot: startSlot)
        pvc.setViewControllers([initialVC], direction: .forward, animated: false)
        return pvc
    }

    func updateUIViewController(_ pvc: UIPageViewController, context: Context) {
        let coord = context.coordinator
        coord.parent = self
        coord.updatePanEnabled(on: pvc)

        // Only refresh visible controller's SwiftUI props when fitMode or tapZoneEnabled actually changed
        if coord.lastFitMode != fitMode || coord.lastTapZoneEnabled != tapZoneEnabled {
            coord.lastFitMode = fitMode
            coord.lastTapZoneEnabled = tapZoneEnabled
            if let visible = pvc.viewControllers?.first as? SpreadHostController {
                visible.rootView = coord.makeRootView(forVisualSlot: visible.visualSlot)
            }
        }

        if coord.lastJumpToken != jumpToken {
            coord.lastJumpToken = jumpToken
            let targetSlot = coord.visualSlot(for: currentPage)
            coord.navigate(on: pvc, toVisualSlot: targetSlot)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIPageViewControllerDataSource, UIPageViewControllerDelegate {
        var parent: PageCurlReaderCanvas
        var currentSlot: Int = 0
        var lastJumpToken: Int = 0
        var lastFitMode: FitMode
        var lastTapZoneEnabled: Bool
        private var isAnimating: Bool = false
        private var pendingSlot: Int? = nil
        private var zoomedPages: Set<Int> = []
        private weak var pageViewController: UIPageViewController?

        init(parent: PageCurlReaderCanvas) {
            self.parent = parent
            self.lastFitMode = parent.fitMode
            self.lastTapZoneEnabled = parent.tapZoneEnabled
        }

        private var spreadCount: Int {
            readerSpreadCount(totalPages: parent.totalPages, mode: parent.mode)
        }

        func visualSlot(for page: Int) -> Int {
            let logical = readerLogicalSpreadIndex(for: page, totalPages: parent.totalPages, mode: parent.mode)
            return readerVisualSlot(forLogicalSpread: logical, spreadCount: spreadCount, mode: parent.mode)
        }

        func makeRootView(forVisualSlot slot: Int) -> SpreadPageContentView {
            let spread = readerSpread(atVisualSlot: slot, totalPages: parent.totalPages, mode: parent.mode)
            return SpreadPageContentView(
                window: parent.window,
                spread: spread,
                mode: parent.mode,
                fitMode: parent.fitMode,
                tapZoneEnabled: parent.tapZoneEnabled,
                isActive: true,
                onZoomChanged: { [weak self] pageNum, zoomed in
                    guard let self else { return }
                    if zoomed { self.zoomedPages.insert(pageNum) }
                    else { self.zoomedPages.remove(pageNum) }
                    if let pvc = self.pageViewController {
                        self.updatePanEnabled(on: pvc)
                    }
                },
                onToggleControls: parent.onToggleControls,
                onStep: parent.onStep
            )
        }

        func makeHostController(forVisualSlot slot: Int) -> SpreadHostController {
            SpreadHostController(visualSlot: slot, rootView: makeRootView(forVisualSlot: slot))
        }

        func updatePanEnabled(on pvc: UIPageViewController) {
            pageViewController = pvc
            let allowPan = zoomedPages.isEmpty
            for gr in pvc.gestureRecognizers where gr is UIPanGestureRecognizer {
                gr.isEnabled = allowPan
            }
        }

        func navigate(on pvc: UIPageViewController, toVisualSlot rawTarget: Int) {
            let target = min(max(0, rawTarget), spreadCount - 1)
            guard target != currentSlot else { return }
            if isAnimating {
                pendingSlot = target
                return
            }
            zoomedPages.removeAll()
            updatePanEnabled(on: pvc)
            let direction: UIPageViewController.NavigationDirection = target > currentSlot ? .forward : .reverse
            let animated = !parent.reduceMotion && abs(target - currentSlot) == 1
            let destVC = makeHostController(forVisualSlot: target)
            if !animated {
                currentSlot = target
                pendingSlot = nil
                pvc.setViewControllers([destVC], direction: direction, animated: false)
                return
            }
            isAnimating = true
            pvc.setViewControllers([destVC], direction: direction, animated: true) { [weak self, weak pvc] completed in
                guard let self else { return }
                self.isAnimating = false
                if completed {
                    self.currentSlot = target
                } else if let actual = (pvc?.viewControllers?.first as? SpreadHostController)?.visualSlot {
                    self.currentSlot = actual
                }
                if let queued = self.pendingSlot, let pvc {
                    self.pendingSlot = nil
                    if queued != self.currentSlot {
                        self.navigate(on: pvc, toVisualSlot: queued)
                    }
                }
            }
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerBefore viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? SpreadHostController else { return nil }
            let prev = host.visualSlot - 1
            guard prev >= 0, prev < spreadCount else { return nil }
            return makeHostController(forVisualSlot: prev)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            viewControllerAfter viewController: UIViewController
        ) -> UIViewController? {
            guard let host = viewController as? SpreadHostController else { return nil }
            let next = host.visualSlot + 1
            guard next >= 0, next < spreadCount else { return nil }
            return makeHostController(forVisualSlot: next)
        }

        func pageViewController(
            _ pageViewController: UIPageViewController,
            didFinishAnimating finished: Bool,
            previousViewControllers: [UIViewController],
            transitionCompleted completed: Bool
        ) {
            guard completed, let visible = pageViewController.viewControllers?.first as? SpreadHostController else {
                return
            }
            zoomedPages.removeAll()
            updatePanEnabled(on: pageViewController)
            currentSlot = visible.visualSlot
            let spread = readerSpread(atVisualSlot: visible.visualSlot, totalPages: parent.totalPages, mode: parent.mode)
            parent.onSpreadChanged(spread)
        }
    }
}

// MARK: - Isolated Webtoon Scroll Canvas (Position-Safe)

private struct WebtoonReaderCanvas: View {
    let window: ReaderPageWindow
    let totalPages: Int
    let viewport: CGSize
    let currentPage: Int
    let jumpToken: Int
    let onVisiblePageChanged: (Int) -> Void
    let onToggleControls: () -> Void

    @State private var visiblePage: Int?
    @State private var readyForCallbacks: Bool = false

    init(
        window: ReaderPageWindow,
        totalPages: Int,
        viewport: CGSize,
        currentPage: Int,
        jumpToken: Int,
        onVisiblePageChanged: @escaping (Int) -> Void,
        onToggleControls: @escaping () -> Void
    ) {
        self.window = window
        self.totalPages = max(1, totalPages)
        self.viewport = viewport
        self.currentPage = min(max(1, currentPage), self.totalPages)
        self.jumpToken = jumpToken
        self.onVisiblePageChanged = onVisiblePageChanged
        self.onToggleControls = onToggleControls
        _visiblePage = State(initialValue: self.currentPage)
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(spacing: 4) {
                ForEach(1...totalPages, id: \.self) { pageNum in
                    let pageState = window.state(for: pageNum)
                    let aspect = min(4.0, max(0.08, pageState.value?.aspectRatio ?? 0.72))
                    WebtoonPageView(
                        pageNumber: pageNum,
                        state: pageState,
                        onRetry: { window.retry(page: pageNum) },
                        onTap: onToggleControls
                    )
                    .frame(width: viewport.width)
                    .aspectRatio(aspect, contentMode: .fit)
                    .id(pageNum)
                }
            }
            .scrollTargetLayout()
        }
        .scrollPosition(id: $visiblePage)
        .ignoresSafeArea()
        .onAppear {
            let target = min(max(1, currentPage), totalPages)
            if visiblePage != target {
                visiblePage = target
            }
            DispatchQueue.main.async {
                readyForCallbacks = true
            }
        }
        .onChange(of: visiblePage) { _, newPage in
            guard readyForCallbacks, let newPage else { return }
            onVisiblePageChanged(newPage)
        }
        .onChange(of: jumpToken) { _, _ in
            let target = min(max(1, currentPage), totalPages)
            visiblePage = target
        }
    }
}

// MARK: - Zoomable Paged Image View (0ms Instant Edge-Tap + Fast Center Double-Tap Zoom)

private struct ZoomablePageView: View {
    let pageNumber: Int
    let state: LoadState<PageMedia>
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let isActive: Bool
    let slotIndex: Int
    let slotCount: Int
    let onZoomChanged: (Bool) -> Void
    let onRetry: () -> Void
    let onToggleControls: () -> Void
    let onTapLeft: () -> Void
    let onTapRight: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var lastCenterTapAt: TimeInterval = 0
    @State private var lastCenterTapPoint: CGPoint = .zero
    @State private var pendingSingleTapTask: Task<Void, Never>? = nil

    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let media = state.value {
                    Image(uiImage: media.image)
                        .resizable()
                        .aspectRatio(contentMode: fitMode == .width ? .fill : .fit)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .scaleEffect(scale)
                        .offset(offset)
                        .clipped()
                        .gesture(
                            MagnifyGesture()
                                .onChanged { value in
                                    let next = min(5.0, max(1.0, lastScale * value.magnification))
                                    scale = next
                                    offset = clampOffset(offset, scale: next, size: geo.size)
                                    onZoomChanged(next > 1.02)
                                }
                                .onEnded { _ in
                                    lastScale = scale
                                    if scale <= 1.02 {
                                        withAnimation(.snappy(duration: 0.18)) {
                                            scale = 1.0
                                            lastScale = 1.0
                                            offset = .zero
                                            lastOffset = .zero
                                        }
                                        onZoomChanged(false)
                                    } else {
                                        onZoomChanged(true)
                                    }
                                }
                        )
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 6)
                                .onChanged { value in
                                    guard scale > 1.02 else { return }
                                    let proposed = CGSize(
                                        width: lastOffset.width + value.translation.width,
                                        height: lastOffset.height + value.translation.height
                                    )
                                    offset = clampOffset(proposed, scale: scale, size: geo.size)
                                }
                                .onEnded { _ in
                                    guard scale > 1.02 else { return }
                                    lastOffset = offset
                                },
                            including: scale > 1.02 ? .all : .none
                        )
                        // Single tap recognizer ONLY — eliminates UIKit's ~300ms double-tap wait on edge flips!
                        .onTapGesture(count: 1) { location in
                            handleTap(at: location, in: geo.size)
                        }
                } else if let error = state.error {
                    VStack(spacing: 12) {
                        Text("第 \(pageNumber) 页加载失败")
                            .font(.headline)
                            .foregroundStyle(CatTheme.inkPrimary)
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(CatTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 28)
                        Button("重试", action: onRetry)
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 1) { location in
                        handleEdgeOrToggleTap(at: location, in: geo.size)
                    }
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("第 \(pageNumber) 页")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 1) { location in
                        handleEdgeOrToggleTap(at: location, in: geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .onChange(of: isActive) { _, active in
            if !active && (scale > 1.02 || offset != .zero) {
                scale = 1.0
                lastScale = 1.0
                offset = .zero
                lastOffset = .zero
                onZoomChanged(false)
            }
        }
        .onDisappear {
            pendingSingleTapTask?.cancel()
            pendingSingleTapTask = nil
            if scale > 1.02 {
                scale = 1.0
                lastScale = 1.0
                offset = .zero
                lastOffset = .zero
                onZoomChanged(false)
            }
        }
        .accessibilityLabel("第 \(pageNumber) 页")
    }

    private func handleEdgeOrToggleTap(at location: CGPoint, in size: CGSize) {
        if tapZoneEnabled && size.width > 0 {
            let totalWidth = size.width * CGFloat(max(1, slotCount))
            let ratio = (CGFloat(slotIndex) * size.width + location.x) / totalWidth
            if ratio < 0.28 {
                onTapLeft()
                return
            } else if ratio > 0.72 {
                onTapRight()
                return
            }
        }
        onToggleControls()
    }

    private func handleTap(at location: CGPoint, in size: CGSize) {
        // 0ms immediate flip in edge zones when not zoomed
        if tapZoneEnabled && scale <= 1.02 && size.width > 0 {
            let totalWidth = size.width * CGFloat(max(1, slotCount))
            let ratio = (CGFloat(slotIndex) * size.width + location.x) / totalWidth
            if ratio < 0.28 {
                pendingSingleTapTask?.cancel()
                pendingSingleTapTask = nil
                lastCenterTapAt = 0
                onTapLeft()
                return
            } else if ratio > 0.72 {
                pendingSingleTapTask?.cancel()
                pendingSingleTapTask = nil
                lastCenterTapAt = 0
                onTapRight()
                return
            }
        }

        // Fast manual double-tap zoom vs single-tap HUD toggle in center / zoomed state
        let now = ProcessInfo.processInfo.systemUptime
        let dist = hypot(location.x - lastCenterTapPoint.x, location.y - lastCenterTapPoint.y)
        if now - lastCenterTapAt <= 0.23 && dist <= 56 {
            pendingSingleTapTask?.cancel()
            pendingSingleTapTask = nil
            lastCenterTapAt = 0
            toggleDoubleTapZoom(at: location, in: size)
        } else {
            lastCenterTapAt = now
            lastCenterTapPoint = location
            pendingSingleTapTask?.cancel()
            pendingSingleTapTask = Task {
                try? await Task.sleep(for: .milliseconds(215))
                guard !Task.isCancelled else { return }
                onToggleControls()
            }
        }
    }

    private func toggleDoubleTapZoom(at location: CGPoint, in size: CGSize) {
        withAnimation(.snappy(duration: 0.2)) {
            if scale > 1.05 {
                scale = 1.0
                lastScale = 1.0
                offset = .zero
                lastOffset = .zero
                onZoomChanged(false)
            } else {
                let target: CGFloat = 2.4
                scale = target
                lastScale = target
                let dx = (size.width / 2 - location.x) * (target - 1)
                let dy = (size.height / 2 - location.y) * (target - 1)
                offset = clampOffset(CGSize(width: dx, height: dy), scale: target, size: size)
                lastOffset = offset
                onZoomChanged(true)
            }
        }
    }

    private func clampOffset(_ raw: CGSize, scale: CGFloat, size: CGSize) -> CGSize {
        guard scale > 1.02 else { return .zero }
        let maxX = max(0, size.width * (scale - 1) / 2)
        let maxY = max(0, size.height * (scale - 1) / 2)
        return CGSize(
            width: min(maxX, max(-maxX, raw.width)),
            height: min(maxY, max(-maxY, raw.height))
        )
    }
}

private struct WebtoonPageView: View {
    let pageNumber: Int
    let state: LoadState<PageMedia>
    let onRetry: () -> Void
    let onTap: () -> Void

    var body: some View {
        ZStack {
            if let media = state.value {
                Image(uiImage: media.image)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity)
            } else if let error = state.error {
                VStack(spacing: 10) {
                    Text("第 \(pageNumber) 页加载失败")
                        .font(.subheadline.weight(.semibold))
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .multilineTextAlignment(.center)
                    Button("重试", action: onRetry)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
                .padding(20)
            } else {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("第 \(pageNumber) 页")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
    }
}

/// Bridges UIImageWriteToSavedPhotosAlbum completion callback so Photos permission/save errors are accurately reported.
private final class PhotoSaveBridge: NSObject {
    @MainActor private static var activeBridges: Set<PhotoSaveBridge> = []
    private let completion: (Error?) -> Void

    private init(completion: @escaping (Error?) -> Void) {
        self.completion = completion
    }

    @MainActor
    static func save(_ image: UIImage, completion: @escaping (Error?) -> Void) {
        let bridge = PhotoSaveBridge(completion: completion)
        activeBridges.insert(bridge)
        UIImageWriteToSavedPhotosAlbum(image, bridge, #selector(handleFinish(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func handleFinish(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer?) {
        Task { @MainActor in
            self.completion(error)
            Self.activeBridges.remove(self)
        }
    }
}
