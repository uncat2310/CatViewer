import SwiftUI
import UIKit

struct GalleryDetailView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let seed: Gallery
    var openArchiveOnLoad: Bool = false

    @State private var detailState: LoadState<GalleryDetail> = LoadState(busy: true)
    @State private var overviewPage: Int = 0
    @State private var commentsExpanded: Bool = false
    @State private var showCloudSheet: Bool = false
    @State private var confirmedFavorite: Bool?
    @State private var showArchiveSheet: Bool = false
    @State private var showClearProgressAlert: Bool = false
    @State private var didAutoOpenArchive: Bool = false
    @State private var warmupTask: Task<Void, Never>?

    private var latest: GalleryDetail? { detailState.value }
    private var gallery: Gallery { latest?.gallery ?? seed }
    private var entry: LibraryEntry? { appState.library[gallery.key] }
    private var isLocalFavorite: Bool { entry?.favorite == true }
    private var isCloudFavorite: Bool {
        appState.session.connected && (confirmedFavorite ?? latest?.isCloudFavorite ?? false)
    }
    private var savedProgress: Int { entry?.page ?? 0 }
    private var downloadRecord: DownloadRecord? { appState.downloads[gallery.key] }
    private var downloadedPages: Int { appState.downloadManager.progressByKey[gallery.key]?.completedPages ?? 0 }

    private var previewColumns: [GridItem] {
        let minW: CGFloat = horizontalSizeClass == .regular ? 120 : 98
        return [GridItem(.adaptive(minimum: minW), spacing: 10)]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                heroSection
                primaryActionsRow
                quickActionStrip

                if detailState.busy && latest == nil {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在加载画廊详情…")
                            .font(.subheadline)
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }

                if let err = detailState.error {
                    VStack(spacing: 10) {
                        Text(err)
                            .font(.subheadline)
                            .foregroundStyle(CatTheme.destructive)
                            .multilineTextAlignment(.center)
                        Button("重试") {
                            Task { await loadDetail(overview: overviewPage, forceFresh: true) }
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(16)
                    .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }

                if let detail = latest {
                    if !detail.tags.isEmpty {
                        tagsSection(detail.tags)
                    }
                    if !detail.comments.isEmpty {
                        commentsSection(detail.comments)
                    }
                    if !detail.previews.isEmpty {
                        previewsSection(detail.previews)
                    }
                }
            }
            .padding(.horizontal, horizontalSizeClass == .regular ? 24 : 16)
            .padding(.vertical, 14)
        }
        .background(CatTheme.canvas)
        .navigationTitle("画廊详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        Task { await loadDetail(overview: overviewPage, forceFresh: true) }
                    } label: {
                        Label("刷新详情", systemImage: "arrow.clockwise")
                    }
                    .disabled(detailState.busy)
                    if savedProgress > 1 {
                        Button {
                            appState.openReader(gallery: gallery, page: 1)
                        } label: {
                            Label("从第 1 页开始读", systemImage: "book.pages")
                        }
                    }
                    if savedProgress > 0 {
                        Button(role: .destructive) {
                            showClearProgressAlert = true
                        } label: {
                            Label("清除阅读进度", systemImage: "arrow.counterclockwise")
                        }
                    }
                    if let url = URL(string: gallery.url) {
                        Button {
                            openURL(url)
                        } label: {
                            Label("在浏览器打开", systemImage: "safari")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("更多操作")
            }
        }
        .task(id: seed.key + appState.session.cacheKey) {
            confirmedFavorite = nil
            detailState = LoadState(busy: true)
            await loadDetail(overview: 0, forceFresh: false)
        }
        .onDisappear {
            warmupTask?.cancel()
        }
        .sheet(isPresented: $showCloudSheet) {
            CloudFavoritesSheet(gallery: gallery) { saved in
                confirmedFavorite = saved
            }
            .environment(appState)
        }
        .sheet(isPresented: $showArchiveSheet) {
            if let archiveURL = latest?.archive {
                ArchiveSheet(gallery: gallery, archiveURL: archiveURL)
                    .environment(appState)
            }
        }
        .alert("清除阅读进度？", isPresented: $showClearProgressAlert) {
            Button("取消", role: .cancel) {}
            Button("清除", role: .destructive) {
                appState.removeProgress(gallery: gallery)
            }
        } message: {
            Text("此画廊下次打开将从第 1 页开始阅读。")
        }
    }

    // MARK: - Hero Header

    private var heroSection: some View {
        let coverW: CGFloat = horizontalSizeClass == .regular ? 156 : 114
        let coverH: CGFloat = horizontalSizeClass == .regular ? 216 : 158

        return HStack(alignment: .top, spacing: horizontalSizeClass == .regular ? 20 : 14) {
            ZStack(alignment: .bottomTrailing) {
                CachedCoverView(urlString: gallery.cover, cornerRadius: 12, maxPixelSize: 640, allowRetryButton: true)
                    .frame(width: coverW, height: coverH)
                if gallery.pages > 0 {
                    CoverOverlayBadge(text: "\(gallery.pages) 页")
                        .padding(6)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(gallery.title)
                    .font(horizontalSizeClass == .regular ? .title3.weight(.bold) : .headline)
                    .foregroundStyle(CatTheme.inkPrimary)
                    .textSelection(.enabled)

                if let orig = latest?.originalTitle, !orig.isEmpty, orig != gallery.title {
                    Text(orig)
                        .font(.caption)
                        .foregroundStyle(CatTheme.inkSecondary)
                        .lineLimit(2)
                        .textSelection(.enabled)
                }

                FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    if !gallery.categoryLabel.isEmpty {
                        StatusPill(
                            text: gallery.categoryLabel,
                            background: CatTheme.surfaceSecondary,
                            foreground: CatTheme.inkPrimary,
                            leadingDot: CatTheme.categoryColor(gallery.category)
                        )
                    }
                    if !gallery.languageLabel.isEmpty {
                        StatusPill(text: gallery.languageLabel)
                    }
                    if let size = latest?.size, !size.isEmpty {
                        StatusPill(text: size)
                    }
                }

                HStack(spacing: 10) {
                    RatingBadge(
                        rating: gallery.rating,
                        count: latest?.ratingCount,
                        spacing: 3,
                        iconFont: .caption,
                        textColor: CatTheme.inkPrimary
                    )
                    if let fav = latest?.favoritedCount, !fav.isEmpty {
                        Text("收藏 \(fav)")
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }

                HStack(spacing: 8) {
                    if let uploader = latest?.uploader, !uploader.isEmpty {
                        Button {
                            appState.openTagSearch("uploader:\"\(uploader)\"")
                        } label: {
                            Text(uploader)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CatTheme.accent)
                                .lineLimit(1)
                        }
                    }
                    if !gallery.posted.isEmpty {
                        Text(String(gallery.posted.prefix(16)))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(CatTheme.inkSecondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Primary CTAs & Quick Strip

    private var primaryActionsRow: some View {
        let dlLabel: String = {
            if downloadRecord == nil { return "离线下载" }
            if gallery.pages > 0 && downloadedPages >= gallery.pages { return "已下载" }
            if downloadedPages > 0 { return "下载中 \(downloadedPages)/\(gallery.pages)" }
            return "查看下载"
        }()

        return HStack(spacing: 10) {
            Button {
                appState.openReader(gallery: gallery)
            } label: {
                Label(savedProgress > 0 ? "续读 · 第 \(savedProgress) 页" : "开始阅读", systemImage: "book.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.borderedProminent)
            .disabled(gallery.pages <= 0)

            Button {
                if downloadRecord != nil {
                    appState.selectedSection = .downloads
                } else {
                    appState.enqueueDownload(gallery: gallery)
                }
            } label: {
                Label(dlLabel, systemImage: "arrow.down.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(height: 46)
            }
            .buttonStyle(.bordered)
            .disabled(gallery.pages <= 0)
        }
    }

    private var quickActionStrip: some View {
        HStack(spacing: 0) {
            quickCell(
                symbol: isLocalFavorite ? "bookmark.fill" : "bookmark",
                label: isLocalFavorite ? "已收藏" : "本地收藏",
                active: isLocalFavorite
            ) {
                appState.toggleLocalFavorite(gallery: gallery)
            }

            quickCell(
                symbol: isCloudFavorite ? "checkmark.icloud.fill" : "icloud",
                label: isCloudFavorite ? "已存云端" : "云端收藏",
                active: isCloudFavorite
            ) {
                if appState.session.connected {
                    showCloudSheet = true
                } else {
                    appState.showToast("请先在设置中登录账号以使用云端收藏")
                }
            }

            quickCell(
                symbol: "archivebox",
                label: "官方原包",
                enabled: latest?.archive != nil
            ) {
                if latest?.archive != nil {
                    showArchiveSheet = true
                } else {
                    appState.showToast("当前画廊未提供官方归档入口")
                }
            }

            if let url = URL(string: gallery.url) {
                ShareLink(item: url) {
                    VStack(spacing: 4) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.body)
                        Text("分享链接")
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(CatTheme.inkSecondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
            }
        }
        .catCard()
    }

    private func quickCell(
        symbol: String,
        label: String,
        active: Bool = false,
        enabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.body)
                Text(label)
                    .font(.caption2.weight(active ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(!enabled ? CatTheme.inkSecondary.opacity(0.35) : (active ? CatTheme.accent : CatTheme.inkSecondary))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    // MARK: - Tags, Comments & Previews

    private func tagsSection(_ groups: [TagGroup]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标签")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(CatTheme.inkSecondary)
                .padding(.horizontal, 4)

            VStack(alignment: .leading, spacing: 10) {
                ForEach(groups) { group in
                    HStack(alignment: .top, spacing: 8) {
                        Text(namespaceLabel(group.namespace))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(CatTheme.inkSecondary)
                            .frame(width: 48, alignment: .leading)
                            .padding(.top, 5)

                        FlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(group.tags, id: \.self) { tag in
                                Button {
                                    let query = group.namespace.isEmpty ? tag : "\(group.namespace):\"\(tag)$\""
                                    appState.openTagSearch(query)
                                } label: {
                                    Text(tag)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(CatTheme.inkPrimary)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 5)
                                        .background(CatTheme.surfaceSecondary, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .catCard()
        }
    }

    private func commentsSection(_ comments: [GalleryComment]) -> some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                    commentsExpanded.toggle()
                }
            } label: {
                HStack {
                    Text("评论 · \(comments.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.inkPrimary)
                    Spacer()
                    Image(systemName: commentsExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(CatTheme.inkSecondary)
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(commentsExpanded ? "已展开" : "已折叠")

            if commentsExpanded {
                ForEach(comments) { comment in
                    Divider().padding(.leading, 14)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(comment.author)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(CatTheme.accent)
                            Spacer()
                            if !comment.posted.isEmpty {
                                Text(comment.posted)
                                    .font(.caption2)
                                    .monospacedDigit()
                                    .foregroundStyle(CatTheme.inkSecondary)
                            }
                        }
                        Text(comment.text)
                            .font(.callout)
                            .foregroundStyle(CatTheme.inkPrimary)
                            .textSelection(.enabled)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .catCard()
    }

    private func previewsSection(_ map: [Int: GalleryPreview]) -> some View {
        let sorted = map.values.sorted { $0.page < $1.page }
        let firstPage = sorted.first?.page ?? 1
        let lastPage = sorted.last?.page ?? 1

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("页面预览")
                    .font(.headline)
                Spacer()
                Text("第 \(firstPage)–\(lastPage) / \(gallery.pages) 页")
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(CatTheme.inkSecondary)
            }

            LazyVGrid(columns: previewColumns, spacing: 10) {
                ForEach(sorted) { preview in
                    PreviewTileView(preview: preview) {
                        appState.openReader(gallery: gallery, page: preview.page)
                    }
                }
            }

            if overviewPage > 0 || lastPage < gallery.pages {
                HStack(spacing: 4) {
                    Button {
                        Task { await loadDetail(overview: overviewPage - 1, forceFresh: false) }
                    } label: {
                        Image(systemName: "chevron.left")
                            .frame(width: 44, height: 40)
                    }
                    .disabled(overviewPage <= 0 || detailState.busy)
                    .accessibilityLabel("上一组预览")

                    Text("第 \(firstPage)–\(lastPage) 页")
                        .font(.footnote.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CatTheme.accent)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(CatTheme.accentSoft, in: Capsule())

                    Button {
                        Task { await loadDetail(overview: overviewPage + 1, forceFresh: false) }
                    } label: {
                        Image(systemName: "chevron.right")
                            .frame(width: 44, height: 40)
                    }
                    .disabled(lastPage >= gallery.pages || detailState.busy)
                    .accessibilityLabel("下一组预览")
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(CatTheme.surface, in: Capsule())
                .overlay(Capsule().strokeBorder(CatTheme.hairline, lineWidth: 0.5))
                .frame(maxWidth: .infinity)
                .padding(.top, 6)
            }
        }
    }

    // MARK: - Detail Loading & Background Reading Warmup

    private func loadDetail(overview: Int, forceFresh: Bool) async {
        overviewPage = overview
        var shownCached: GalleryDetail?
        if !forceFresh {
            if let cached = await appState.repository.cachedDetail(
                gallery: seed,
                overview: overview,
                session: appState.session,
                metaMinutes: appState.preferences.metaMinutes
            ) {
                guard !Task.isCancelled else { return }
                shownCached = cached.detail
                detailState = LoadState(value: cached.detail, busy: !cached.fresh)
                if overview == 0 { warmReadingStart(cached.detail.gallery) }
                handleAutoOpenArchive(cached.detail)
                if cached.fresh { return }
            }
        }
        detailState = LoadState(value: shownCached ?? detailState.value, busy: true)
        do {
            let freshDetail = try await appState.repository.detail(
                gallery: seed,
                overview: overview,
                session: appState.session,
                metaMinutes: appState.preferences.metaMinutes,
                fresh: forceFresh || shownCached != nil
            )
            guard !Task.isCancelled else { return }
            if forceFresh { confirmedFavorite = nil }
            detailState = LoadState(value: freshDetail)
            if overview == 0 && shownCached == nil {
                warmReadingStart(freshDetail.gallery)
            }
            handleAutoOpenArchive(freshDetail)
        } catch {
            guard !Task.isCancelled else { return }
            if let fallback = shownCached {
                detailState = LoadState(value: fallback)
            } else {
                detailState = LoadState(value: detailState.value, error: error.userMessage)
            }
        }
    }

    private func handleAutoOpenArchive(_ detail: GalleryDetail) {
        if openArchiveOnLoad && !didAutoOpenArchive {
            didAutoOpenArchive = true
            if detail.archive != nil {
                showArchiveSheet = true
            } else {
                appState.showToast("当前画廊未提供官方归档入口")
            }
        }
    }

    private func warmReadingStart(_ gallery: Gallery) {
        let prefs = appState.preferences
        guard gallery.pages >= 1, prefs.prefetch > 0, prefs.quality != .original else { return }
        warmupTask?.cancel()
        let start = min(max(1, appState.library[gallery.key]?.page ?? 1), gallery.pages)
        let extra = prefs.quality == .standard ? min(prefs.prefetch, 3) : 1
        let session = appState.session
        warmupTask = Task {
            // Prime start page first to capture showKey cleanly
            _ = try? await appState.repository.page(
                gallery: gallery,
                number: start,
                quality: prefs.quality,
                session: session,
                metaMinutes: prefs.metaMinutes,
                cacheMb: prefs.cacheMb
            )
            guard !Task.isCancelled else { return }
            let end = min(gallery.pages, start + extra)
            if start < end {
                await withTaskGroup(of: Void.self) { group in
                    for p in (start + 1)...end {
                        group.addTask {
                            _ = try? await appState.repository.page(
                                gallery: gallery,
                                number: p,
                                quality: prefs.quality,
                                session: session,
                                metaMinutes: prefs.metaMinutes,
                                cacheMb: prefs.cacheMb
                            )
                        }
                    }
                }
            }
        }
    }
}

private struct PreviewTileView: View {
    @Environment(AppState.self) private var appState
    let preview: GalleryPreview
    let onTap: () -> Void

    @State private var image: UIImage?
    @State private var failed = false
    @State private var retryCount = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button {
            if failed {
                failed = false
                retryCount += 1
            } else {
                onTap()
            }
        } label: {
            ZStack(alignment: .bottomTrailing) {
                CatTheme.surfaceTertiary
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                } else if failed {
                    Image(systemName: "arrow.clockwise")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(CatTheme.inkSecondary)
                } else {
                    Image(systemName: "photo")
                        .font(.callout)
                        .foregroundStyle(CatTheme.inkSecondary.opacity(0.4))
                }
                CoverOverlayBadge(text: "\(preview.page)", compact: true)
                    .padding(5)
            }
            .aspectRatio(0.74, contentMode: .fit)
            .clipShape(shape)
            .overlay(shape.strokeBorder(CatTheme.hairline, lineWidth: 0.5))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(failed ? "重试加载第 \(preview.page) 页预览" : "阅读第 \(preview.page) 页")
        .task(id: "\(preview.page)#\(retryCount)") {
            let loaded = await appState.repository.thumbnailImage(preview: preview, session: appState.session)
            if !Task.isCancelled {
                image = loaded
                failed = (loaded == nil)
            }
        }
    }
}
