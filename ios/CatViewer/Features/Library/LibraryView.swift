import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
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

    private var searchText: Binding<String> {
        shelf == .cloud ? $cloudSearch : $localSearch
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
            .catalogPickerStyle(accessible: typeSize.isAccessibilitySize)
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
        .navigationBarTitleDisplayMode(.inline)
        .searchable(
            text: searchText,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: Text("搜索\(shelf.label)")
        )
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) {
            if shelf == .cloud && appState.session.connected && !cloudSearch.isEmpty {
                appState.submitSearch(cloudSearch, isCloud: true)
            }
        }
        .onChange(of: cloudSearch) { _, value in
            guard value.isEmpty, !cloud.request.query.isEmpty,
                shelf == .cloud, appState.session.connected,
                appState.libraryPath.isEmpty, appState.readerRequest == nil
            else { return }
            appState.submitSearch("", isCloud: true)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if shelf == .cloud && appState.session.connected {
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
                        Label("云端收藏排序", systemImage: "arrow.up.arrow.down")
                    }
                    .accessibilityValue(cloud.request.sortByPosted ? "最新发布" : "最近收藏")
                }
                if shelf == .history && !appState.readingHistoryGalleries.isEmpty {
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
        .task(id: appState.session.cacheKey + String(describing: shelf)) {
            if shelf != .cloud {
                await appState.tagPalette.load(session: appState.session, repository: appState.repository)
            }
        }
        .onAppear {
            if shelf == .cloud && appState.session.connected {
                if cloudSearch.isEmpty { cloudSearch = cloud.request.query }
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
                    VStack(spacing: 12) {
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
                .onCatalogVisibilityChange(scrolledPastTop: $cloudScrolledPastTop) { index in
                    guard appState.libraryPath.isEmpty, appState.readerRequest == nil else { return }
                    appState.updateVisiblePage(isCloud: true, itemIndex: index)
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
            .frame(minHeight: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .tint(selected ? CatTheme.accent : .secondary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func localListContent(galleries: [Gallery], emptyTitle: String, emptyDesc: String, emptyIcon: String) -> some View {
        let totalRaw = (shelf == .local ? appState.localFavoriteGalleries.count : appState.readingHistoryGalleries.count)
        if totalRaw == 0 {
            ContentUnavailableView(emptyTitle, systemImage: emptyIcon, description: Text(emptyDesc))
        } else {
            let colors = appState.tagPalette.values(for: appState.session)
            let sliced = galleries.prefix(visibleLocalCount).map { $0.libraryDisplay(colors) }
            ScrollView {
                VStack(spacing: 12) {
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
                            .id(sliced.count)
                            .onApproachingCatalogEnd { visibleLocalCount += 60 }
                        }
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                .padding(.vertical, 12)
            }
        }
    }
}
