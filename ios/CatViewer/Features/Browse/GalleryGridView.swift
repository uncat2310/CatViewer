import SwiftUI

struct GalleryGridView: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    let galleries: [Gallery]
    let compact: Bool
    let isLoadingEmpty: Bool
    var rankingSite: Site? = nil
    var onRemoveCloudFavorite: ((Gallery) -> Void)? = nil
    var onManageCloudFavorite: ((Gallery) -> Void)? = nil
    var trackVisibility = false
    let onSelect: (Gallery) -> Void

    private var gridColumns: [GridItem] {
        if compact {
            if horizontalSizeClass == .regular && !typeSize.isAccessibilitySize {
                return [GridItem(.adaptive(minimum: 300), spacing: 12)]
            }
            return [GridItem(.flexible(), spacing: 10)]
        }
        if typeSize.isAccessibilitySize { return [GridItem(.flexible())] }
        let minWidth: CGFloat = horizontalSizeClass == .regular ? 176 : 138
        let spacing: CGFloat = horizontalSizeClass == .regular ? 14 : 11
        return [GridItem(.adaptive(minimum: minWidth, maximum: 230), spacing: spacing)]
    }

    var body: some View {
        let spacing: CGFloat = compact ? 10 : (horizontalSizeClass == .regular ? 16 : 13)
        LazyVGrid(columns: gridColumns, spacing: spacing) {
            if isLoadingEmpty {
                ForEach(0..<(horizontalSizeClass == .regular ? 12 : 6), id: \.self) { _ in
                    SkeletonGalleryCard(compact: compact)
                }
            } else {
                ForEach(IndexedGalleries(items: galleries), id: \.item.id) { index, item in
                    GalleryTile(
                        gallery: item.forRanking(on: rankingSite),
                        compact: compact,
                        onRemoveCloudFavorite: onRemoveCloudFavorite,
                        onManageCloudFavorite: onManageCloudFavorite,
                        onSelect: onSelect
                    )
                    .catalogScrollTarget(index: index, enabled: trackVisibility)
                }
            }
        }
        .scrollTargetLayout(isEnabled: trackVisibility)
        // A list and a grid cannot share cached lazy rows across layout changes.
        .id(compact)
    }
}

// Store the actual gallery array in the collection. A lazy map over an unchanged
// index range can keep old rows when a search returns the same number of items.
private struct IndexedGalleries: RandomAccessCollection {
    let items: [Gallery]
    var startIndex: Int { items.startIndex }
    var endIndex: Int { items.endIndex }
    subscript(index: Int) -> (index: Int, item: Gallery) { (index, items[index]) }
}

// Only observe the scroll view. Binding its scroll position back to the page
// indicator would fight native dragging and deceleration when the grid changes.
extension View {
    @ViewBuilder
    func onCatalogVisibilityChange(scrolledPastTop: Binding<Bool>, updatePage: @escaping (Int) -> Void) -> some View {
        let action: (Int) -> Void = { index in
            if index >= 6 && !scrolledPastTop.wrappedValue {
                scrolledPastTop.wrappedValue = true
            } else if index <= 1 && scrolledPastTop.wrappedValue {
                scrolledPastTop.wrappedValue = false
            }
            updatePage(index)
        }
        if #available(iOS 18.0, *) {
            onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.25) { indices in
                if let first = indices.min() { action(first) }
            }
        } else {
            onPreferenceChange(VisibleGalleryIndex.self) { index in
                if let index { action(index) }
            }
        }
    }

    @ViewBuilder
    fileprivate func catalogScrollTarget(index: Int, enabled: Bool) -> some View {
        if !enabled {
            self
        } else if #available(iOS 18.0, *) {
            self.id(index)
        } else {
            background {
                GeometryReader { proxy in
                    let frame = proxy.frame(in: .scrollView)
                    let height = proxy.bounds(of: .scrollView)?.height ?? 0
                    let visible = frame.maxY >= frame.height * 0.25 && frame.minY < height
                    Color.clear.preference(key: VisibleGalleryIndex.self, value: visible ? index : nil)
                }
            }
        }
    }
}

private struct VisibleGalleryIndex: PreferenceKey {
    static var defaultValue: Int? { nil }

    static func reduce(value: inout Int?, nextValue: () -> Int?) {
        guard let next = nextValue() else { return }
        value = min(value ?? next, next)
    }
}

// Observe reading progress and downloads only in cells the lazy grid materializes.
private struct GalleryTile: View {
    @Environment(AppState.self) private var appState
    let gallery: Gallery
    let compact: Bool
    let onRemoveCloudFavorite: ((Gallery) -> Void)?
    let onManageCloudFavorite: ((Gallery) -> Void)?
    let onSelect: (Gallery) -> Void

    var body: some View {
        let entry = appState.library[gallery.key]
        let savedPage = entry?.page ?? 0
        let isFav = entry?.favorite == true
        let isOffline = isGalleryOffline(gallery)

        ZStack(alignment: .topTrailing) {
            Button {
                onSelect(gallery)
            } label: {
                if compact {
                    CompactGalleryRow(
                        gallery: gallery,
                        savedPage: savedPage,
                        isOffline: isOffline,
                        reserveTrailingSpace: onRemoveCloudFavorite != nil
                    )
                } else {
                    CoverGalleryCard(
                        gallery: gallery,
                        savedPage: savedPage,
                        isOffline: isOffline
                    )
                }
            }
            .buttonStyle(.plain)

            if let onRemoveCloudFavorite {
                Button {
                    onRemoveCloudFavorite(gallery)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(compact ? CatTheme.inkSecondary : CatTheme.badgeInk)
                        .frame(width: 26, height: 26)
                        .background(
                            compact ? CatTheme.surfaceSecondary : CatTheme.badgeBackdrop,
                            in: Circle()
                        )
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("移出云端收藏")
            }
        }
        .contextMenu {
            if let onRemoveCloudFavorite {
                Button(role: .destructive) {
                    onRemoveCloudFavorite(gallery)
                } label: {
                    Label("移出云端收藏", systemImage: "icloud.slash")
                }
            }
            if let onManageCloudFavorite {
                Button {
                    onManageCloudFavorite(gallery)
                } label: {
                    Label("更改云端分类…", systemImage: "icloud")
                }
            }
            if onRemoveCloudFavorite != nil || onManageCloudFavorite != nil {
                Divider()
            }
            if gallery.pages > 0 {
                Button {
                    appState.openReader(gallery: gallery, offline: isOffline)
                } label: {
                    Label(savedPage > 0 ? "续读（第 \(savedPage) 页）" : "立即阅读", systemImage: "book")
                }
            }
            Button {
                appState.toggleLocalFavorite(gallery: gallery)
            } label: {
                Label(isFav ? "取消本地收藏" : "加入本地收藏", systemImage: isFav ? "bookmark.slash" : "bookmark")
            }
            if gallery.pages > 0 {
                Button {
                    appState.enqueueDownload(gallery: gallery)
                } label: {
                    Label("离线下载", systemImage: "arrow.down.circle")
                }
            }
            Divider()
            Button {
                UIPasteboard.general.string = gallery.url
                appState.showToast("已复制画廊链接")
            } label: {
                Label("复制链接", systemImage: "doc.on.doc")
            }
        }
    }

    private func isGalleryOffline(_ gallery: Gallery) -> Bool {
        guard gallery.pages > 0, let rec = appState.downloads[gallery.key] else { return false }
        let snap = appState.downloadManager.progressByKey[gallery.key]
        return (snap?.completedPages ?? 0) >= gallery.pages && rec.gallery.pages > 0
    }
}

private struct CoverGalleryCard: View {
    let gallery: Gallery
    let savedPage: Int
    let isOffline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            CachedCoverView(urlString: gallery.cover, cornerRadius: 12, maxPixelSize: 520)
                .aspectRatio(0.73, contentMode: .fit)
                .overlay(alignment: .bottomTrailing) {
                    if gallery.pages > 0 {
                        CoverOverlayBadge(text: "\(gallery.pages) 页")
                            .padding(6)
                    }
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 4) {
                        GalleryHighlights(gallery: gallery)
                        if isOffline {
                            Text("已离线")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(CatTheme.badgeInk)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(CatTheme.success.opacity(0.9), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        if savedPage > 0 {
                            CoverOverlayBadge(text: "读至 \(savedPage)", compact: true)
                        }
                    }
                    .lineLimit(1)
                    .padding(6)
                    .padding(.trailing, 30)
                }

            Text(gallery.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(CatTheme.inkPrimary)
                .lineLimit(2, reservesSpace: true)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 5) {
                if !gallery.categoryLabel.isEmpty {
                    CategoryDot(color: CatTheme.categoryColor(gallery.category), size: 7)
                    Text(gallery.categoryLabel)
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .lineLimit(1)
                }
                if !gallery.languageLabel.isEmpty {
                    Text("· \(gallery.languageLabel)")
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                RatingBadge(rating: gallery.rating)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct GalleryTagStrip: View {
    let tags: [CatalogTag]

    var body: some View {
        let ordered = Self.leadingTags(tags)
        ViewThatFits(in: .horizontal) {
            row(ordered, limit: 4)
            row(ordered, limit: 2)
            row(ordered, limit: 1)
        }
        .lineLimit(1)
        .font(.caption.weight(.medium))
    }

    // ViewThatFits displays at most four tags. Keep their order without sorting the entire gallery.
    static func leadingTags(_ tags: [CatalogTag]) -> [CatalogTag] {
        var leading = Array(tags.lazy.filter { $0.color != nil }.prefix(4))
        if leading.count < 4 {
            leading += tags.lazy.filter { $0.color == nil }.prefix(4 - leading.count)
        }
        return leading
    }

    private func row(_ ordered: [CatalogTag], limit: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<min(ordered.count, limit), id: \.self) { index in
                let tag = ordered[index]
                let paint = tag.color.map(TagPaint.init)
                Text(tag.label)
                    .foregroundStyle(paint?.foreground ?? CatTheme.inkPrimary)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .background(paint?.background ?? CatTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 6))
            }
            if tags.count > limit {
                Text("+\(tags.count - limit)").foregroundStyle(CatTheme.inkSecondary).fixedSize()
            }
        }
    }
}

private struct CompactGalleryRow: View {
    // Keep the metadata baseline even when the server omits the tag strip.
    @ScaledMetric(relativeTo: .subheadline) private var minimumContentHeight: CGFloat = 119
    let gallery: Gallery
    let savedPage: Int
    let isOffline: Bool
    var reserveTrailingSpace: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                CachedCoverView(urlString: gallery.cover, cornerRadius: 9, maxPixelSize: 520)
                    .frame(width: 72, height: 100)
                if gallery.pages > 0 {
                    CoverOverlayBadge(text: "\(gallery.pages)", compact: true)
                        .padding(4)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(gallery.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(CatTheme.inkPrimary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)
                    .padding(.trailing, reserveTrailingSpace ? 30 : 0)

                HStack(spacing: 6) {
                    gallery.metadataPills
                    if isOffline {
                        StatusPill(text: "已离线", background: CatTheme.successSoft, foreground: CatTheme.success)
                    }
                }

                if let tags = gallery.catalogTags, !tags.isEmpty {
                    GalleryTagStrip(tags: tags)
                }
                Spacer(minLength: 0)

                HStack(spacing: 8) {
                    RatingBadge(rating: gallery.rating, spacing: 3)
                    if savedPage > 0 {
                        Text("读至第 \(savedPage) 页")
                            .font(.caption.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.accent)
                    }
                    Spacer(minLength: 4)
                    gallery.postedLabel
                }
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: max(100, minimumContentHeight), alignment: .leading)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .catCard()
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private struct SkeletonGalleryCard: View {
    let compact: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        Group {
            if compact {
                HStack(spacing: 12) {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(CatTheme.surfaceTertiary)
                        .frame(width: 72, height: 100)
                    VStack(alignment: .leading, spacing: 8) {
                        RoundedRectangle(cornerRadius: 4).fill(CatTheme.surfaceTertiary).frame(height: 14)
                        RoundedRectangle(cornerRadius: 4).fill(CatTheme.surfaceTertiary).frame(width: 140, height: 12)
                        Spacer()
                        RoundedRectangle(cornerRadius: 4).fill(CatTheme.surfaceTertiary).frame(width: 90, height: 10)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(10)
                .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(CatTheme.surfaceTertiary)
                        .aspectRatio(0.73, contentMode: .fit)
                    RoundedRectangle(cornerRadius: 4).fill(CatTheme.surfaceTertiary).frame(height: 13)
                    RoundedRectangle(cornerRadius: 4).fill(CatTheme.surfaceTertiary).frame(width: 90, height: 11)
                }
            }
        }
        .opacity(reduceMotion ? 0.65 : (pulse ? 0.45 : 0.85))
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityHidden(true)
    }
}

extension Gallery {
    @MainActor @ViewBuilder var metadataPills: some View {
        if !categoryLabel.isEmpty {
            StatusPill(
                text: categoryLabel,
                background: CatTheme.surfaceSecondary,
                foreground: CatTheme.inkPrimary,
                leadingDot: CatTheme.categoryColor(category)
            )
        }
        if !languageLabel.isEmpty {
            StatusPill(text: languageLabel)
        }
    }

    @MainActor @ViewBuilder var postedLabel: some View {
        if !posted.isEmpty {
            Text(String(posted.prefix(16)))
                .font(.caption2)
                .monospacedDigit()
                .foregroundStyle(CatTheme.inkSecondary)
        }
    }
}
