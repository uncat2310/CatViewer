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
    @State private var spreadIndex: Int = 0
    @State private var showControls: Bool = true
    @State private var showSettings: Bool = false
    @State private var showJumpAlert: Bool = false
    @State private var jumpText: String = ""
    @State private var sliderValue: Double? = nil
    @State private var backwards: Bool = false
    @State private var window: ReaderPageWindow? = nil
    @State private var shareFileURL: URL? = nil
    @State private var scrollJumpToken: Int = 0
    @FocusState private var readerFocused: Bool

    init(request: ReaderRequest) {
        self.request = request
        _currentPage = State(initialValue: request.start)
    }

    private var gallery: Gallery { request.gallery }
    private var totalPages: Int { max(1, gallery.pages) }
    private var prefs: Preferences { appState.preferences }
    private var mode: ReadingMode { prefs.mode }
    private var strideStep: Int { mode.isDoublePage ? 2 : 1 }
    private var spreadCount: Int { (totalPages + strideStep - 1) / strideStep }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                CatTheme.readerCanvas.ignoresSafeArea()

                if let window {
                    readerCanvas(window: window, viewport: geo.size)
                        .id("\(mode.rawValue)-\(prefs.quality.rawValue)")
                } else {
                    ProgressView()
                }

                // Minimal Ambient Page Pill when HUD is hidden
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

                // Floating Top & Bottom HUD Capsules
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
            }
            .onAppear {
                setupWindow(viewport: geo.size)
                readerFocused = true
            }
            .onDisappear {
                window?.dispose()
            }
            .onChange(of: currentPage) { oldValue, newValue in
                backwards = newValue < oldValue
                syncSpreadToCurrentPage()
                updatePrefetchWindow(viewport: geo.size)
                appState.recordProgress(gallery: gallery, page: newValue)
            }
            .onChange(of: prefs.mode) { _, _ in
                syncSpreadToCurrentPage()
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
                window?.retry(page: currentPage, reload: true)
                appState.showToast("正在换线重载第 \(currentPage) 页…")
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
        .sheet(isPresented: $showSettings) {
            ReaderSettingsSheet(
                isOffline: request.offline,
                currentPage: currentPage,
                currentMedia: window?.state(for: currentPage).value,
                onReloadPage: {
                    window?.retry(page: currentPage, reload: true)
                },
                onSaveToPhotos: { image in
                    UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil)
                    appState.showToast("已保存到系统相册")
                },
                onShareFile: { fileURL in
                    prepareShareableCopy(from: fileURL)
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

    // MARK: - Reader Canvas (Paged vs Webtoon Scroll)

    @ViewBuilder
    private func readerCanvas(window: ReaderPageWindow, viewport: CGSize) -> some View {
        if mode == .scroll {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 4) {
                        ForEach(1...totalPages, id: \.self) { pageNum in
                            let pageState = window.state(for: pageNum)
                            let aspect = min(4.0, max(0.08, pageState.value?.aspectRatio ?? 0.72))
                            WebtoonPageView(
                                pageNumber: pageNum,
                                state: pageState,
                                onRetry: { window.retry(page: pageNum) },
                                onTap: toggleControls
                            )
                            .frame(width: viewport.width)
                            .aspectRatio(aspect, contentMode: .fit)
                            .id(pageNum)
                            .onAppear {
                                if currentPage != pageNum {
                                    currentPage = pageNum
                                }
                            }
                        }
                    }
                }
                .ignoresSafeArea()
                .onAppear {
                    proxy.scrollTo(currentPage, anchor: .top)
                }
                .onChange(of: scrollJumpToken) { _, _ in
                    proxy.scrollTo(currentPage, anchor: .top)
                }
            }
        } else {
            TabView(selection: $spreadIndex) {
                ForEach(0..<spreadCount, id: \.self) { idx in
                    let first = idx * strideStep + 1
                    let last = min(totalPages, first + strideStep - 1)
                    let pagesInSpread = mode.isRTL ? Array((first...last).reversed()) : Array(first...last)

                    HStack(spacing: 2) {
                        ForEach(pagesInSpread, id: \.self) { pageNum in
                            ZoomablePageView(
                                pageNumber: pageNum,
                                state: window.state(for: pageNum),
                                fitMode: prefs.fit,
                                tapZoneEnabled: prefs.tapZoneFlip,
                                onRetry: { window.retry(page: pageNum) },
                                onToggleControls: toggleControls,
                                onTapLeft: { step(mode.isRTL ? 1 : -1) },
                                onTapRight: { step(mode.isRTL ? -1 : 1) }
                            )
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .environment(\.layoutDirection, .leftToRight)
                    .tag(idx)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .environment(\.layoutDirection, mode.isRTL ? .rightToLeft : .leftToRight)
            .ignoresSafeArea()
            .onChange(of: spreadIndex) { _, newIdx in
                let first = newIdx * strideStep + 1
                if currentPage < first || currentPage >= first + strideStep {
                    currentPage = min(totalPages, max(1, first))
                }
            }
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
                Text("\(mode.shortLabel) · \(prefs.quality.label)")
                    .font(.caption2)
                    .foregroundStyle(CatTheme.inkSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !request.offline {
                Button {
                    window?.retry(page: currentPage, reload: true)
                    appState.showToast("正在换线重载第 \(currentPage) 页…")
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
                        get: { sliderValue ?? Double(currentPage) },
                        set: { sliderValue = $0 }
                    ),
                    in: 1...Double(totalPages),
                    step: 1
                ) { editing in
                    if !editing, let picked = sliderValue {
                        sliderValue = nil
                        jump(to: Int(picked.rounded()))
                    }
                }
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
        syncSpreadToCurrentPage()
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

    private func syncSpreadToCurrentPage() {
        let targetSpread = max(0, min(spreadCount - 1, (currentPage - 1) / strideStep))
        if spreadIndex != targetSpread {
            spreadIndex = targetSpread
        }
    }

    private func jump(to page: Int) {
        let clamped = min(totalPages, max(1, page))
        currentPage = clamped
        syncSpreadToCurrentPage()
        if mode == .scroll {
            scrollJumpToken += 1
        }
    }

    private func step(_ delta: Int) {
        let groupStart = ((currentPage - 1) / strideStep) * strideStep + 1
        let dest = groupStart + delta * strideStep
        if (1...totalPages).contains(dest) {
            jump(to: dest)
        }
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

// MARK: - Zoomable Paged Image View

private struct ZoomablePageView: View {
    let pageNumber: Int
    let state: LoadState<PageMedia>
    let fitMode: FitMode
    let tapZoneEnabled: Bool
    let onRetry: () -> Void
    let onToggleControls: () -> Void
    let onTapLeft: () -> Void
    let onTapRight: () -> Void

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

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
                        .onTapGesture(count: 2) { location in
                            withAnimation(.snappy(duration: 0.2)) {
                                if scale > 1.05 {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                } else {
                                    let target: CGFloat = 2.4
                                    scale = target
                                    lastScale = target
                                    let dx = (geo.size.width / 2 - location.x) * (target - 1)
                                    let dy = (geo.size.height / 2 - location.y) * (target - 1)
                                    offset = clampOffset(CGSize(width: dx, height: dy), scale: target, size: geo.size)
                                    lastOffset = offset
                                }
                            }
                        }
                        .onTapGesture(count: 1) { location in
                            if tapZoneEnabled && scale <= 1.02 && geo.size.width > 0 {
                                let ratio = location.x / geo.size.width
                                if ratio < 0.28 {
                                    onTapLeft()
                                } else if ratio > 0.72 {
                                    onTapRight()
                                } else {
                                    onToggleControls()
                                }
                            } else {
                                onToggleControls()
                            }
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
                    .onTapGesture { onToggleControls() }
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
                    .onTapGesture { onToggleControls() }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityLabel("第 \(pageNumber) 页")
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
