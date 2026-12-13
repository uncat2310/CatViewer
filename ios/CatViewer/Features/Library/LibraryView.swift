import SwiftUI

struct LibraryView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var cloudSearch = ""
    @State private var localSearch = ""
    @State private var visibleLocalCount = 60
    @State private var showClearHistoryConfirm = false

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
                Button {
                    appState.updatePreferences { $0.compactCatalog.toggle() }
                } label: {
                    Image(systemName: appState.preferences.compactCatalog ? "square.grid.2x2" : "list.bullet")
                }
                .accessibilityLabel(appState.preferences.compactCatalog ? "切换为封面网格" : "切换为详细列表")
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
        .onChange(of: shelf) { _, _ in
            visibleLocalCount = 60
        }
        .onChange(of: localSearch) { _, _ in
            visibleLocalCount = 60
        }
        .onAppear {
            if shelf == .cloud && appState.session.connected {
                appState.ensureCloudLoaded()
            }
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
            ScrollView {
                LazyVStack(spacing: 12) {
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

                    // Cloud Search Field
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(CatTheme.inkSecondary)
                        TextField("搜索云端收藏", text: $cloudSearch)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .onSubmit {
                                appState.submitSearch(cloudSearch, isCloud: true)
                            }
                        if !cloudSearch.isEmpty {
                            Button {
                                cloudSearch = ""
                                appState.submitSearch("", isCloud: true)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(CatTheme.inkSecondary)
                            }
                            .accessibilityLabel("清除搜索")
                        }
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 38)
                    .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
                    )

                    if let error = cloud.result.error, cloud.result.value == nil {
                        ContentUnavailableView {
                            Label("云端收藏加载失败", systemImage: "exclamationmark.icloud")
                        } description: {
                            Text(error)
                        } actions: {
                            Button("重试") {
                                appState.loadCatalog(cloud.request, fresh: true)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.top, 36)
                    } else if let catalog = cloud.result.value, catalog.galleries.isEmpty {
                        ContentUnavailableView(
                            "暂无云端收藏",
                            systemImage: "star.slash",
                            description: Text("在画廊详情点击「云端收藏」即可同步至此。")
                        )
                        .padding(.top, 36)
                    } else {
                        GalleryGridView(
                            galleries: cloud.result.value?.galleries ?? [],
                            compact: appState.preferences.compactCatalog,
                            isLoadingEmpty: cloud.result.value == nil && cloud.result.busy
                        ) { gallery in
                            appState.openDetail(gallery)
                        }

                        if let catalog = cloud.result.value, !catalog.galleries.isEmpty {
                            PaginationCapsule(
                                catalog: catalog,
                                currentPage: cloud.pageIndex,
                                busy: cloud.result.busy,
                                onMove: { appState.moveCatalog(isCloud: true, direction: $0) },
                                onJump: { appState.jumpCatalog(isCloud: true, targetPage: $0) }
                            )
                        }
                    }
                }
                .padding(.horizontal, horizontalSizeClass == .regular ? 20 : 14)
                .padding(.vertical, 10)
            }
            .refreshable {
                appState.loadCatalog(cloud.request, fresh: true)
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
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(CatTheme.inkSecondary)
                            TextField(shelf == .local ? "筛选 \(totalRaw) 条本地收藏…" : "筛选 \(totalRaw) 条阅读历史…", text: $localSearch)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            if !localSearch.isEmpty {
                                Button {
                                    localSearch = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(CatTheme.inkSecondary)
                                }
                                .accessibilityLabel("清除筛选")
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(CatTheme.surface, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(CatTheme.hairline, lineWidth: 0.5)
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
