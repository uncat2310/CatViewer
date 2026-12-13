import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var cloudSearch = ""
    @State private var localSearch = ""
    @State private var visibleLocalCount = 60
    @State private var showClearHistoryConfirm = false
    @State private var pendingRemoval: Gallery?
    @State private var managingCloudGallery: Gallery?
    @State private var cloudScrolledPastTop = false

    private var shelf: Shelf { appState.selectedShelf }
    private var cloud: BrowseState { appState.cloudState }

    private var localFavorites: [Gallery] {
        filterLocal(appState.localFavoriteGalleries)
    }

    private var readingHistory: [Gallery] {
        filterLocal(appState.readingHistoryGalleries)
    }

    private func filterLocal(_ list: [Gallery]) -> [Gallery] {
        let q = localSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return list }
        return list.filter {
            $0.title.lowercased().contains(q) ||
            $0.categoryLabel.lowercased().contains(q) ||
            $0.languageLabel.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("书库分类", selection: Binding(
                get: { appState.selectedShelf },
                set: { appState.selectShelf($0) }
            )) {
                ForEach(Shelf.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
            .padding(.vertical, 8)
            .background(CatTheme.canvas)

            Divider()

            Group {
                switch shelf {
                case .cloud:
                    cloudShelfContent
                case .local:
                    localListContent(
                        galleries: localFavorites,
                        emptyTitle: "还没有本地收藏",
                        emptyDesc: "在画廊详情点击「本地收藏」，离线也能快速找到。",
                        emptyIcon: "bookmark"
                    )
                case .history:
                    localListContent(
                        galleries: readingHistory,
                        emptyTitle: "还没有阅读记录",
                        emptyDesc: "阅读过的画廊会自动保存进度在这里。",
                        emptyIcon: "clock"
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(CatTheme.canvas)
        .navigationTitle("书库")
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if shelf == .history && !readingHistory.isEmpty {
                    Button(role: .destructive) {
                        showClearHistoryConfirm = true
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("清空阅读历史")
                }
                CatalogLayoutToggleButton()
            }
        }
        .alert("清空阅读历史？", isPresented: $showClearHistoryConfirm) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) {
                appState.clearHistory()
            }
        } message: {
            Text("将清除所有阅读进度记录，不影响本地收藏与离线下载。")
        }
        .onChange(of: shelf) { _, _ in visibleLocalCount = 60 }
        .onChange(of: localSearch) { _, _ in visibleLocalCount = 60 }
        .onAppear {
            if shelf == .cloud && appState.session.connected {
                appState.ensureCloudLoaded()
            }
        }
        .confirmCloudRemoval($pendingRemoval) { appState.removeCloudFavorite($0) }
        .sheet(item: $managingCloudGallery) { gallery in
            CloudFavoritesSheet(gallery: gallery)
                .environment(appState)
        }
    }

    @ViewBuilder
    private var cloudShelfContent: some View {
        if !appState.session.connected {
            ContentUnavailableView {
                Label("登录后查看云端收藏", systemImage: "icloud")
            } description: {
                Text("在设置中完成账号登录或导入 Cookie 后，即可同步 0–9 云端收藏夹。")
            } actions: {
                Button("前往设置登录") {
                    appState.selectedSection = .settings
                }
                .buttonStyle(.borderedProminent)
            }
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 12) {
                        Color.clear.frame(height: 0).id("cloud-top")

                        // Folder Filter Chips (0-9)
                        if let folders = cloud.result.value?.folders, !folders.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    folderChip(slot: nil, label: "全部", color: CatTheme.accent)
                                    ForEach(folders) { folder in
                                        folderChip(
                                            slot: folder.slot,
                                            label: folder.label,
                                            color: CatTheme.favoriteSlotColor(folder.slot)
                                        )
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }

                        HStack(spacing: 10) {
                            InlineSearchField(
                                placeholder: "搜索云端收藏",
                                text: $cloudSearch,
                                onSubmit: { appState.submitSearch(cloudSearch, isCloud: true) },
                                onClear: { appState.submitSearch("", isCloud: true) }
                            )
                            Menu {
                                Picker(
                                    "排序方式",
                                    selection: Binding(
                                        get: { cloud.request.sortByPosted },
                                        set: { appState.selectCloudSort(byPosted: $0) }
                                    )
                                ) {
                                    Text("最近收藏").tag(false)
                                    Text("最新发布").tag(true)
                                }
                            } label: {
                                Label(cloud.request.sortByPosted ? "最新发布" : "最近收藏", systemImage: "arrow.up.arrow.down")
                                    .font(.subheadline.weight(.medium))
                                    .frame(minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }

                        CatalogContentView(
                            result: cloud.result,
                            appendingMore: cloud.appendingMore,
                            appendError: cloud.appendError,
                            nextLoadingPage: cloud.nextLoadingPage,
                            errorTitle: "云端收藏加载失败",
                            errorIcon: "exclamationmark.icloud",
                            emptyTitle: "暂无云端收藏",
                            emptyIcon: "star.slash",
                            emptyDescription: "在画廊详情点击「云端收藏」即可同步至此。",
                            onRemoveCloudFavorite: { pendingRemoval = $0 },
                            onManageCloudFavorite: { managingCloudGallery = $0 },
                            onItemAppear: { index in
                                appState.updateVisiblePage(isCloud: true, itemIndex: index)
                                if index >= 6 && !cloudScrolledPastTop {
                                    cloudScrolledPastTop = true
                                } else if index <= 1 && cloudScrolledPastTop {
                                    cloudScrolledPastTop = false
                                }
                            },
                            onLoadMore: {
                                appState.appendNextCatalog(isCloud: true)
                            },
                            onRetryAppend: {
                                appState.appendNextCatalog(isCloud: true, retry: true)
                            },
                            onRetry: { appState.loadCatalog(cloud.request, fresh: true) }
                        )
                    }
                    .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                    .padding(.vertical, 10)
                }
                .refreshable {
                    await appState.refreshCatalog(cloud.request)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if let catalog = cloud.result.value, !catalog.galleries.isEmpty {
                        let continuous = appState.preferences.continuousScroll
                        FloatingCatalogPager(
                            catalog: catalog,
                            activePage: continuous ? cloud.activeVisiblePage : cloud.pageIndex,
                            continuousScroll: continuous,
                            busy: cloud.result.busy,
                            appendingMore: cloud.appendingMore,
                            showScrollToTop: cloudScrolledPastTop || cloud.activeVisiblePage > 1,
                            onMove: { appState.moveCatalog(isCloud: true, direction: $0) },
                            onJump: { appState.jumpCatalog(isCloud: true, targetPage: $0) },
                            onScrollToTop: {
                                cloudScrolledPastTop = false
                                scrollCloudToTop(proxy)
                            },
                            onToggleContinuousScroll: { enabled in
                                appState.updatePreferences { $0.continuousScroll = enabled }
                            }
                        )
                    }
                }
                .onChange(of: cloud.scrollResetToken) { _, _ in
                    cloudScrolledPastTop = false
                    proxy.scrollTo("cloud-top", anchor: .top)
                }
            }
        }
    }

    private func scrollCloudToTop(_ proxy: ScrollViewProxy) {
        if reduceMotion {
            proxy.scrollTo("cloud-top", anchor: .top)
        } else {
            withAnimation(.easeOut(duration: 0.24)) {
                proxy.scrollTo("cloud-top", anchor: .top)
            }
        }
    }

    private func folderChip(slot: Int?, label: String, color: Color) -> some View {
        let selected = cloud.request.folder == slot
        return Button {
            appState.selectCloudFolder(slot)
        } label: {
            HStack(spacing: 6) {
                if slot != nil {
                    CategoryDot(color: color, size: 8)
                }
                Text(label)
                    .font(.footnote.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? CatTheme.accent : CatTheme.inkPrimary)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(
                selected ? CatTheme.accentSoft : CatTheme.surface,
                in: Capsule()
            )
            .overlay(
                Capsule().strokeBorder(
                    selected ? CatTheme.accent.opacity(0.45) : CatTheme.hairline,
                    lineWidth: selected ? 1 : 0.5
                )
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func localListContent(galleries: [Gallery], emptyTitle: String, emptyDesc: String, emptyIcon: String) -> some View {
        let totalRaw = (shelf == .local ? appState.localFavoriteGalleries.count : appState.readingHistoryGalleries.count)
        if totalRaw == 0 {
            ContentUnavailableView(emptyTitle, systemImage: emptyIcon, description: Text(emptyDesc))
        } else {
            let sliced = Array(galleries.prefix(visibleLocalCount))
            ScrollView {
                LazyVStack(spacing: 12) {
                    if totalRaw > 24 || !localSearch.isEmpty {
                        InlineSearchField(
                            placeholder: shelf == .local ? "筛选 \(totalRaw) 条本地收藏…" : "筛选 \(totalRaw) 条阅读历史…",
                            text: $localSearch,
                            clearLabel: "清除筛选"
                        )
                    }

                    if sliced.isEmpty {
                        ContentUnavailableView("没有匹配项", systemImage: "magnifyingglass", description: Text(localSearch))
                            .padding(.top, 36)
                    } else {
                        GalleryGridView(
                            galleries: sliced,
                            compact: appState.preferences.compactCatalog,
                            isLoadingEmpty: false
                        ) { gallery in
                            appState.openDetail(gallery)
                        }

                        if sliced.count < galleries.count {
                            Button {
                                visibleLocalCount += 60
                            } label: {
                                Text("加载更多（已显示 \(sliced.count) / \(galleries.count)）")
                                    .font(.subheadline.weight(.medium))
                                    .monospacedDigit()
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .buttonStyle(.bordered)
                            .onAppear {
                                visibleLocalCount += 60
                            }
                        }
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                .padding(.vertical, 12)
            }
        }
    }
}
