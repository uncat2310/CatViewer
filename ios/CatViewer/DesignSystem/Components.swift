import SwiftUI
import UIKit

// MARK: - Shared View Modifiers

extension View {
    func catCard(cornerRadius: CGFloat = 14, fill: Color = CatTheme.surface) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return self
            .background(fill, in: shape)
            .overlay(shape.strokeBorder(CatTheme.hairline, lineWidth: 0.5))
    }

    func catFloatingGlass() -> some View {
        modifier(CatFloatingGlassModifier())
    }

    func shareFileSheet(url: Binding<URL?>, detents: Set<PresentationDetent> = []) -> some View {
        sheet(isPresented: Binding(
            get: { url.wrappedValue != nil },
            set: { if !$0 { url.wrappedValue = nil } }
        )) {
            if let fileURL = url.wrappedValue {
                if detents.isEmpty {
                    ShareSheet(items: [fileURL])
                } else {
                    ShareSheet(items: [fileURL])
                        .presentationDetents(detents)
                }
            }
        }
    }
}

private struct CatFloatingGlassModifier: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(CatTheme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.75))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        } else {
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) {
                content
                    .glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
            }
            #else
            content
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
                .shadow(color: .black.opacity(0.10), radius: 10, y: 4)
            #endif
        }
    }
}

// MARK: - Brand Icon

struct BrandCatAvatar: View {
    var size: CGFloat = 30
    var cornerRadius: CGFloat = 8

    var body: some View {
        Image("BrandCat")
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Status Pill, Category Dot & Rating Badge

struct CategoryDot: View {
    let color: Color
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct StatusPill: View {
    let text: String
    var background: Color = CatTheme.surfaceSecondary
    var foreground: Color = CatTheme.inkSecondary
    var leadingDot: Color? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let leadingDot {
                CategoryDot(color: leadingDot, size: 7)
            }
            Text(text)
                .font(.caption.weight(.medium))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(background, in: Capsule())
    }
}

struct RatingBadge: View {
    let rating: String
    var count: String? = nil
    var spacing: CGFloat = 2
    var iconFont: Font = .caption2
    var textColor: Color = CatTheme.inkSecondary

    var body: some View {
        if !rating.isEmpty && rating != "0.0" {
            HStack(spacing: spacing) {
                Image(systemName: "star.fill")
                    .font(iconFont)
                    .foregroundStyle(CatTheme.star)
                let suffix = (count?.isEmpty == false) ? " (\(count!))" : ""
                Text("\(rating)\(suffix)")
                    .font(.caption.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(textColor)
            }
        }
    }
}

struct CoverOverlayBadge: View {
    let text: String
    var compact: Bool = false

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(CatTheme.badgeInk)
            .padding(.horizontal, compact ? 6 : 7)
            .padding(.vertical, compact ? 2 : 3)
            .background(CatTheme.badgeBackdrop, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - Shared Toolbar & Search Controls

struct CatalogLayoutToggleButton: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        Button {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                appState.updatePreferences { $0.compactCatalog.toggle() }
            }
        } label: {
            Image(systemName: appState.preferences.compactCatalog ? "square.grid.2x2" : "list.bullet")
        }
        .accessibilityLabel(appState.preferences.compactCatalog ? "切换为封面网格" : "切换为详细列表")
    }
}

struct InlineSearchField: View {
    let placeholder: String
    @Binding var text: String
    var clearLabel: String = "清除搜索"
    var onSubmit: (() -> Void)? = nil
    var onClear: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(CatTheme.inkSecondary)
            TextField(placeholder, text: $text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(onSubmit != nil ? .search : .done)
                .onSubmit { onSubmit?() }
            if !text.isEmpty {
                Button {
                    text = ""
                    onClear?()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .accessibilityLabel(clearLabel)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .catCard(cornerRadius: 11)
    }
}

// MARK: - Shared Catalog Content View (Browse, Cloud Favorites & Scoped Tag Search)

struct CatalogContentView<ExtraErrorActions: View>: View {
    @Environment(AppState.self) private var appState

    let result: LoadState<Catalog>
    var appendingMore: Bool = false
    var appendError: String? = nil
    var nextLoadingPage: Int = 0
    var errorTitle: String = "加载失败"
    var errorIcon: String = "wifi.exclamationmark"
    var emptyTitle: String = "没有找到画廊"
    var emptyIcon: String = "magnifyingglass"
    var emptyDescription: String = "试试调整搜索关键词或放宽分类筛选条件。"
    var showFooterError: Bool = false
    var onRemoveCloudFavorite: ((Gallery) -> Void)? = nil
    var onManageCloudFavorite: ((Gallery) -> Void)? = nil
    var onItemAppear: ((Int) -> Void)? = nil
    var onLoadMore: (() -> Void)? = nil
    var onRetryAppend: (() -> Void)? = nil
    let onRetry: () -> Void
    @ViewBuilder let extraErrorActions: () -> ExtraErrorActions

    init(
        result: LoadState<Catalog>,
        appendingMore: Bool = false,
        appendError: String? = nil,
        nextLoadingPage: Int = 0,
        errorTitle: String = "加载失败", errorIcon: String = "wifi.exclamationmark",
        emptyTitle: String = "没有找到画廊", emptyIcon: String = "magnifyingglass",
        emptyDescription: String = "试试调整搜索关键词或放宽分类筛选条件。",
        showFooterError: Bool = false,
        onRemoveCloudFavorite: ((Gallery) -> Void)? = nil,
        onManageCloudFavorite: ((Gallery) -> Void)? = nil,
        onItemAppear: ((Int) -> Void)? = nil,
        onLoadMore: (() -> Void)? = nil,
        onRetryAppend: (() -> Void)? = nil,
        onRetry: @escaping () -> Void,
        @ViewBuilder extraErrorActions: @escaping () -> ExtraErrorActions = { EmptyView() }
    ) {
        self.result = result
        self.appendingMore = appendingMore
        self.appendError = appendError
        self.nextLoadingPage = nextLoadingPage
        self.errorTitle = errorTitle; self.errorIcon = errorIcon
        self.emptyTitle = emptyTitle; self.emptyIcon = emptyIcon; self.emptyDescription = emptyDescription
        self.showFooterError = showFooterError
        self.onRemoveCloudFavorite = onRemoveCloudFavorite
        self.onManageCloudFavorite = onManageCloudFavorite
        self.onItemAppear = onItemAppear
        self.onLoadMore = onLoadMore
        self.onRetryAppend = onRetryAppend
        self.onRetry = onRetry
        self.extraErrorActions = extraErrorActions
    }

    var body: some View {
        let continuous = appState.preferences.continuousScroll
        if let error = result.error, result.value == nil {
            ContentUnavailableView {
                Label(errorTitle, systemImage: errorIcon)
            } description: {
                Text(error)
            } actions: {
                Button("重试", action: onRetry)
                    .buttonStyle(.borderedProminent)
                extraErrorActions()
            }
            .padding(.top, 36)
        } else if let catalog = result.value, catalog.galleries.isEmpty {
            ContentUnavailableView(
                emptyTitle,
                systemImage: emptyIcon,
                description: Text(emptyDescription)
            )
            .padding(.top, 36)
        } else {
            GalleryGridView(
                galleries: result.value?.galleries ?? [],
                compact: appState.preferences.compactCatalog,
                isLoadingEmpty: result.value == nil && result.busy,
                rankingSite: result.value?.url.lastPathComponent == Channel.top.path ? appState.preferences.site : nil,
                onRemoveCloudFavorite: onRemoveCloudFavorite,
                onManageCloudFavorite: onManageCloudFavorite,
                onItemAppear: continuous ? onItemAppear : nil,
                onLoadMore: continuous ? onLoadMore : nil
            ) { gallery in
                appState.openDetail(gallery)
            }

            if let catalog = result.value, !catalog.galleries.isEmpty {
                if showFooterError, let error = result.error {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(CatTheme.destructive)
                        .padding(.top, 4)
                }

                if continuous {
                    continuousFooter(for: catalog)
                } else if !catalog.resultCount.isEmpty {
                    Text(catalog.resultCount)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
            }
        }
    }

    @ViewBuilder
    private func continuousFooter(for catalog: Catalog) -> some View {
        if appendingMore {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text(nextLoadingPage > 0 ? "正在加载第 \(nextLoadingPage) 页…" : "正在加载下一页…")
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(CatTheme.inkSecondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        } else if let appendError {
            VStack(spacing: 8) {
                Text(appendError)
                    .font(.footnote)
                    .foregroundStyle(CatTheme.destructive)
                    .multilineTextAlignment(.center)
                if let onRetryAppend {
                    Button("重试加载下一页", action: onRetryAppend)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
        } else if catalog.next == nil {
            VStack(spacing: 4) {
                Text("已显示全部画廊")
                    .font(.footnote)
                    .foregroundStyle(CatTheme.inkSecondary)
                if !catalog.resultCount.isEmpty {
                    Text(catalog.resultCount)
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary.opacity(0.8))
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
        } else {
            Color.clear
                .frame(height: 12)
                .onAppear {
                    onLoadMore?()
                }
        }
    }
}

// MARK: - Cached Cover View

struct CachedCoverView: View {
    @Environment(AppState.self) private var appState
    let urlString: String
    var cornerRadius: CGFloat = 12
    var maxPixelSize: CGFloat = 520
    var allowRetryButton: Bool = false

    @State private var image: UIImage?
    @State private var failed = false
    @State private var reloadToken = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let displayImage = image ?? appState.imageCache.cachedCover(urlString: urlString, maxPixelSize: maxPixelSize)
        ZStack {
            CatTheme.surfaceTertiary

            if let displayImage {
                Image(uiImage: displayImage)
                    .resizable()
                    .scaledToFill()
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                    .clipped()
            } else if failed && allowRetryButton {
                Button {
                    failed = false
                    reloadToken += 1
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(CatTheme.inkSecondary)
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("重新加载封面")
            } else if failed {
                Image(systemName: "photo.badge.exclamationmark")
                    .font(.title3)
                    .foregroundStyle(CatTheme.inkSecondary.opacity(0.5))
                    .accessibilityHidden(true)
            } else {
                Image(systemName: "photo")
                    .font(.title3)
                    .foregroundStyle(CatTheme.inkSecondary.opacity(0.45))
                    .accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(CatTheme.hairline, lineWidth: 0.5))
        // Scaled-to-fill pixels outside the clip must never intercept a neighboring card.
        .contentShape(Rectangle())
        .allowsHitTesting(allowRetryButton && failed)
        .task(id: "\(urlString)#\(reloadToken)") {
            guard !urlString.isEmpty else {
                image = nil
                failed = false
                return
            }
            if let hit = appState.imageCache.cachedCover(urlString: urlString, maxPixelSize: maxPixelSize) {
                image = hit
                failed = false
                return
            }
            let loaded = await appState.imageCache.loadCover(
                urlString: urlString,
                maxPixelSize: maxPixelSize,
                network: appState.network,
                session: appState.session,
                priority: .userInitiated
            )
            if !Task.isCancelled {
                image = loaded
                failed = (loaded == nil)
            }
        }
    }
}

// MARK: - Resume Reading Banner

struct ResumeReadingCard: View {
    let entry: LibraryEntry
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                CachedCoverView(urlString: entry.gallery.cover, cornerRadius: 8, maxPixelSize: 180)
                    .frame(width: 40, height: 54)

                VStack(alignment: .leading, spacing: 3) {
                    Text("继续阅读")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CatTheme.accent)
                    Text(entry.gallery.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CatTheme.inkPrimary)
                        .lineLimit(1)
                    Text("第 \(entry.page) / \(max(entry.gallery.pages, entry.page)) 页")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkSecondary)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(CatTheme.inkSecondary)
            }
            .padding(10)
            .catCard()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("继续阅读 \(entry.gallery.title)，第 \(entry.page) 页")
    }
}

// MARK: - Apple-Native Floating Liquid Glass Pager

struct FloatingCatalogPager: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let catalog: Catalog
    let activePage: Int
    let continuousScroll: Bool
    let busy: Bool
    let appendingMore: Bool
    let showScrollToTop: Bool
    let onMove: (String) -> Void
    let onJump: (Int) -> Void
    let onScrollToTop: () -> Void
    let onToggleContinuousScroll: (Bool) -> Void

    @State private var showJumpAlert = false
    @State private var jumpText = ""
    @State private var feedbackCount = 0

    private var pageLabel: String {
        activePage > 0 ? "第 \(activePage) 页" : "末页"
    }

    var body: some View {
        HStack(spacing: 0) {
            if continuousScroll {
                Spacer(minLength: 0)
                continuousPill
            } else {
                Spacer(minLength: 0)
                classicPagedPill
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 16)
        .padding(.bottom, 8)
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: activePage)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: showScrollToTop)
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: continuousScroll)
        .sensoryFeedback(.selection, trigger: feedbackCount)
        .alert("跳转页码", isPresented: $showJumpAlert) {
            TextField("输入页码", text: $jumpText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("前往") {
                if let target = Int(jumpText.trimmingCharacters(in: .whitespacesAndNewlines)), target >= 1 {
                    feedbackCount &+= 1
                    onJump(target)
                }
            }
        } message: {
            Text("请输入目标页码（从 1 开始）")
        }
    }

    private var continuousPill: some View {
        let canScrollTop = showScrollToTop || activePage > 1
        return HStack(spacing: 0) {
            Menu {
                Button {
                    openJumpPrompt()
                } label: {
                    Label("跳至指定页码…", systemImage: "arrow.right.to.line")
                }

                Button {
                    feedbackCount &+= 1
                    onScrollToTop()
                } label: {
                    Label("回到顶部", systemImage: "arrow.up.to.line")
                }

                if activePage > 1 || (catalog.first != nil && activePage != 1) {
                    Button {
                        feedbackCount &+= 1
                        onMove("first")
                    } label: {
                        Label("首页", systemImage: "backward.end")
                    }
                }

                Divider()

                Button {
                    feedbackCount &+= 1
                    onToggleContinuousScroll(false)
                } label: {
                    Label("切换为传统分页", systemImage: "rectangle.split.2x1")
                }
            } label: {
                HStack(spacing: 6) {
                    if appendingMore || busy {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(pageLabel)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .foregroundStyle(CatTheme.inkPrimary)
                .padding(.leading, 16)
                .padding(.trailing, canScrollTop ? 12 : 16)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(busy)
            .accessibilityLabel("当前\(pageLabel)，打开页码菜单")

            if canScrollTop {
                pillDivider
                Button {
                    feedbackCount &+= 1
                    onScrollToTop()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(CatTheme.inkPrimary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("回到顶部")
                .transition(reduceMotion ? .opacity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }
        .frame(height: 44)
        .catFloatingGlass()
    }

    private var classicPagedPill: some View {
        let canPrevious = !busy && catalog.previous != nil
        let canNext = !busy && catalog.next != nil

        return HStack(spacing: 0) {
            pagerArrowButton("chevron.left", label: "上一页", enabled: canPrevious) {
                feedbackCount &+= 1
                onMove("previous")
            }

            pillDivider

            Menu {
                Button {
                    openJumpPrompt()
                } label: {
                    Label("跳至指定页码…", systemImage: "arrow.right.to.line")
                }

                if catalog.first != nil && activePage != 1 {
                    Button {
                        feedbackCount &+= 1
                        onMove("first")
                    } label: {
                        Label("首页", systemImage: "backward.end")
                    }
                }

                if catalog.last != nil {
                    Button {
                        feedbackCount &+= 1
                        onMove("last")
                    } label: {
                        Label("尾页", systemImage: "forward.end")
                    }
                }

                Button {
                    feedbackCount &+= 1
                    onScrollToTop()
                } label: {
                    Label("回到顶部", systemImage: "arrow.up.to.line")
                }

                Divider()

                Button {
                    feedbackCount &+= 1
                    onToggleContinuousScroll(true)
                } label: {
                    Label("切换为连续滚动", systemImage: "scroll")
                }
            } label: {
                HStack(spacing: 6) {
                    if busy {
                        ProgressView()
                            .controlSize(.mini)
                    }
                    Text(pageLabel)
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .foregroundStyle(CatTheme.inkPrimary)
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .disabled(busy)
            .accessibilityLabel("当前\(pageLabel)，打开翻页菜单")

            pillDivider

            pagerArrowButton("chevron.right", label: "下一页", enabled: canNext) {
                feedbackCount &+= 1
                onMove("next")
            }
        }
        .frame(height: 44)
        .catFloatingGlass()
    }

    private var pillDivider: some View {
        Rectangle()
            .fill(CatTheme.hairline)
            .frame(width: 0.5, height: 18)
            .accessibilityHidden(true)
    }

    private func pagerArrowButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(enabled ? CatTheme.inkPrimary : CatTheme.inkSecondary.opacity(0.35))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func openJumpPrompt() {
        jumpText = activePage > 0 ? String(activePage) : ""
        showJumpAlert = true
    }
}

// MARK: - Adaptive Flow Layout (for Tags & Pills)

struct FlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            x += size.width + horizontalSpacing
            totalWidth = max(totalWidth, min(maxWidth, x - horizontalSpacing))
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: totalWidth, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + verticalSpacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Floating Toast Banner

struct ToastBanner: View {
    let message: String
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        Text(message)
            .font(.subheadline.weight(.medium))
            .foregroundStyle(CatTheme.inkPrimary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background {
                if reduceTransparency {
                    Capsule().fill(CatTheme.surface)
                } else {
                    Capsule().fill(.regularMaterial)
                }
            }
            .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
            .shadow(color: .black.opacity(0.12), radius: 10, y: 4)
            .padding(.horizontal, 20)
            .accessibilityAddTraits(.isStaticText)
    }
}

// MARK: - Activity Share Sheet Bridge

struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
