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
            appState.updatePreferences { $0.compactCatalog.toggle() }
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
    let pageIndex: Int
    var errorTitle: String = "加载失败"
    var errorIcon: String = "wifi.exclamationmark"
    var emptyTitle: String = "没有找到画廊"
    var emptyIcon: String = "magnifyingglass"
    var emptyDescription: String = "试试调整搜索关键词或放宽分类筛选条件。"
    var showFooterError: Bool = false
    var onRemoveCloudFavorite: ((Gallery) -> Void)? = nil
    var onManageCloudFavorite: ((Gallery) -> Void)? = nil
    let onRetry: () -> Void
    let onMove: (String) -> Void
    let onJump: (Int) -> Void
    @ViewBuilder let extraErrorActions: () -> ExtraErrorActions

    init(
        result: LoadState<Catalog>, pageIndex: Int,
        errorTitle: String = "加载失败", errorIcon: String = "wifi.exclamationmark",
        emptyTitle: String = "没有找到画廊", emptyIcon: String = "magnifyingglass",
        emptyDescription: String = "试试调整搜索关键词或放宽分类筛选条件。",
        showFooterError: Bool = false,
        onRemoveCloudFavorite: ((Gallery) -> Void)? = nil,
        onManageCloudFavorite: ((Gallery) -> Void)? = nil,
        onRetry: @escaping () -> Void, onMove: @escaping (String) -> Void, onJump: @escaping (Int) -> Void,
        @ViewBuilder extraErrorActions: @escaping () -> ExtraErrorActions = { EmptyView() }
    ) {
        self.result = result; self.pageIndex = pageIndex
        self.errorTitle = errorTitle; self.errorIcon = errorIcon
        self.emptyTitle = emptyTitle; self.emptyIcon = emptyIcon; self.emptyDescription = emptyDescription
        self.showFooterError = showFooterError
        self.onRemoveCloudFavorite = onRemoveCloudFavorite
        self.onManageCloudFavorite = onManageCloudFavorite
        self.onRetry = onRetry; self.onMove = onMove; self.onJump = onJump
        self.extraErrorActions = extraErrorActions
    }

    var body: some View {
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
                onRemoveCloudFavorite: onRemoveCloudFavorite,
                onManageCloudFavorite: onManageCloudFavorite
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
                PaginationCapsule(
                    catalog: catalog,
                    currentPage: pageIndex,
                    busy: result.busy,
                    onMove: onMove,
                    onJump: onJump
                )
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
        }
        .buttonStyle(.plain)
        .accessibilityLabel("继续阅读 \(entry.gallery.title)，第 \(entry.page) 页")
    }
}

// MARK: - Symmetrical Pagination Capsule

struct PaginationCapsule: View {
    let catalog: Catalog
    let currentPage: Int
    let busy: Bool
    let onMove: (String) -> Void
    let onJump: (Int) -> Void

    @State private var showJumpAlert = false
    @State private var jumpText = ""

    var body: some View {
        VStack(spacing: 8) {
            if !catalog.resultCount.isEmpty {
                Text(catalog.resultCount)
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CatTheme.inkSecondary)
            }

            HStack(spacing: 2) {
                navButton("backward.end", label: "首页", enabled: !busy && catalog.first != nil && currentPage != 1) {
                    onMove("first")
                }
                navButton("chevron.left", label: "上一页", enabled: !busy && catalog.previous != nil) {
                    onMove("previous")
                }

                Button {
                    jumpText = currentPage > 0 ? String(currentPage) : ""
                    showJumpAlert = true
                } label: {
                    HStack(spacing: 6) {
                        if busy {
                            ProgressView()
                                .controlSize(.mini)
                        }
                        Text(currentPage > 0 ? "第 \(currentPage) 页" : "末页")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    .foregroundStyle(CatTheme.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(CatTheme.accentSoft, in: Capsule())
                }
                .disabled(busy)
                .accessibilityLabel("跳转到指定页码")

                navButton("chevron.right", label: "下一页", enabled: !busy && catalog.next != nil) {
                    onMove("next")
                }
                navButton("forward.end", label: "末页", enabled: !busy && catalog.last != nil) {
                    onMove("last")
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(CatTheme.surface, in: Capsule())
            .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .alert("跳转页码", isPresented: $showJumpAlert) {
            TextField("输入页码", text: $jumpText)
                .keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("前往") {
                if let p = Int(jumpText.trimmingCharacters(in: .whitespacesAndNewlines)), p >= 1 {
                    onJump(p)
                }
            }
        } message: {
            Text("请输入目标页码（从 1 开始）")
        }
    }

    private func navButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(enabled ? CatTheme.inkPrimary : CatTheme.inkSecondary.opacity(0.35))
                .frame(width: 44, height: 44)
        }
        .disabled(!enabled)
        .accessibilityLabel(label)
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
