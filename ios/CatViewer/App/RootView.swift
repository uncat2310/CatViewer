import SwiftUI

struct RootView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var state = appState

        ZStack(alignment: .bottom) {
            navigationShell
                .background(CatTheme.canvas)

            if let toast = appState.toastMessage {
                ToastBanner(message: toast)
                    .padding(.bottom, horizontalSizeClass == .compact ? 64 : 24)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .zIndex(50)
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: appState.toastMessage)
        .fullScreenCover(item: $state.readerRequest) { request in
            ReaderView(request: request)
                .environment(appState)
                .preferredColorScheme(appState.preferences.appearance.colorScheme)
        }
        .sheet(isPresented: $state.showLoginSheet) {
            WebLoginView()
                .environment(appState)
                .preferredColorScheme(appState.preferences.appearance.colorScheme)
        }
    }

    @ViewBuilder
    private var navigationShell: some View {
        if #available(iOS 18.0, *) {
            adaptiveTabView18
        } else if horizontalSizeClass == .regular {
            iPadSplitShell17
        } else {
            iPhoneTabShell17
        }
    }

    // iOS 18 / iPadOS 18+: Native floating bottom Tab Bar on iPhone & sidebar-adaptable top Tab Bar on iPad
    @available(iOS 18.0, *)
    private var adaptiveTabView18: some View {
        @Bindable var state = appState
        let activeDownloads = activeDownloadCount

        return TabView(selection: $state.selectedSection) {
            Tab(AppSection.browse.label, systemImage: AppSection.browse.symbol, value: AppSection.browse) {
                BrowseRootStack()
            }
            Tab(AppSection.library.label, systemImage: AppSection.library.symbol, value: AppSection.library) {
                LibraryRootStack()
            }
            Tab(AppSection.downloads.label, systemImage: AppSection.downloads.symbol, value: AppSection.downloads) {
                NavigationStack {
                    DownloadsView()
                }
            }
            .badge(activeDownloads)
            Tab(AppSection.settings.label, systemImage: AppSection.settings.symbol, value: AppSection.settings) {
                NavigationStack {
                    SettingsView()
                }
            }
        }
        .tabViewStyle(.sidebarAdaptable)
    }

    // iPadOS 17 fallback: Native NavigationSplitView sidebar
    private var iPadSplitShell17: some View {
        @Bindable var state = appState
        let activeDownloads = activeDownloadCount

        return NavigationSplitView {
            List(selection: Binding<AppSection?>(
                get: { state.selectedSection },
                set: { if let v = $0 { state.selectedSection = v } }
            )) {
                Section {
                    ForEach(AppSection.allCases) { section in
                        Label {
                            HStack {
                                Text(section.label)
                                Spacer()
                                if section == .downloads && activeDownloads > 0 {
                                    Text("\(activeDownloads)")
                                        .font(.caption2.weight(.semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(CatTheme.accent, in: Capsule())
                                }
                            }
                        } icon: {
                            Image(systemName: section.symbol)
                        }
                        .tag(section)
                    }
                }
            }
            .listStyle(.sidebar)
            .navigationTitle("CatViewer")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    BrandCatAvatar(size: 28, cornerRadius: 8)
                }
            }
        } detail: {
            switch appState.selectedSection {
            case .browse:
                BrowseRootStack()
            case .library:
                LibraryRootStack()
            case .downloads:
                NavigationStack { DownloadsView() }
            case .settings:
                NavigationStack { SettingsView() }
            }
        }
    }

    // iOS 17 iPhone / Compact fallback
    private var iPhoneTabShell17: some View {
        @Bindable var state = appState
        let activeDownloads = activeDownloadCount

        return TabView(selection: $state.selectedSection) {
            BrowseRootStack()
                .tabItem { Label(AppSection.browse.label, systemImage: AppSection.browse.symbol) }
                .tag(AppSection.browse)

            LibraryRootStack()
                .tabItem { Label(AppSection.library.label, systemImage: AppSection.library.symbol) }
                .tag(AppSection.library)

            NavigationStack {
                DownloadsView()
            }
            .tabItem { Label(AppSection.downloads.label, systemImage: AppSection.downloads.symbol) }
            .badge(activeDownloads)
            .tag(AppSection.downloads)

            NavigationStack {
                SettingsView()
            }
            .tabItem { Label(AppSection.settings.label, systemImage: AppSection.settings.symbol) }
            .tag(AppSection.settings)
        }
    }

    private var activeDownloadCount: Int {
        appState.downloadManager.progressByKey.values.filter { $0.status.isActive }.count
    }
}

private struct BrowseRootStack: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        NavigationStack(path: $state.browsePath) {
            BrowseView()
                .navigationDestination(for: NavRoute.self) { route in
                    routeDestination(route)
                }
        }
    }
}

private struct LibraryRootStack: View {
    @Environment(AppState.self) private var appState

    var body: some View {
        @Bindable var state = appState
        NavigationStack(path: $state.libraryPath) {
            LibraryView()
                .navigationDestination(for: NavRoute.self) { route in
                    routeDestination(route)
                }
        }
    }
}

@ViewBuilder
private func routeDestination(_ route: NavRoute) -> some View {
    switch route {
    case let .detail(gallery, openArchive):
        GalleryDetailView(seed: gallery, openArchiveOnLoad: openArchive)
    case let .tagSearch(query, site):
        ScopedSearchView(query: query, site: site)
    }
}
