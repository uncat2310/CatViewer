import SwiftUI

enum Book: Codable, Hashable {
    case gallery(Gallery, offline: Bool, start: Int?)
    case file(URL)

    var title: String {
        switch self {
        case .gallery(let gallery, _, _): gallery.title
        case .file(let url): url.lastPathComponent
        }
    }
}

@MainActor @Observable
final class MacModel {
    let library = LibraryStore()
    let historySync = HistorySync()
    func syncHistory(_ delay: Int = 300) {
        historySync.schedule(library, delay: delay, update: updateHistory)
    }
    func updateHistory(_ latest: [String: LibraryEntry]) {
        entries = latest
        lastRead = nil
        libraryRevision += 1
    }
    let files = DownloadStore()
    let covers = ImageCache()
    let updates = UpdateCheck()
    let network: NetworkClient
    let repository: GalleryRepository
    let tagPalette = AccountTagPalette()
    let queue: Downloads
    let account: MacAccount
    var session: Session { account.session }
    var loginExpired: Bool { account.loginExpired }
    var privateVerified: Bool { account.privateVerified }
    var sessionRevision: Int { account.sessionRevision }
    private let defaults: PreferencesStore
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            if preferences.appearance != oldValue.appearance { applyAppearance() }
            defaults.save(preferences)
        }
    }
    private(set) var entries = [String: LibraryEntry]()
    private(set) var ready = false
    var libraryRevision = 0
    var settingsPane: SettingsPane = .general
    var cloudRevision = 0
    var networkRevision = 0
    var recentFiles = NSDocumentController.shared.recentDocumentURLs

    func noteFile(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        recentFiles = NSDocumentController.shared.recentDocumentURLs
    }
    var message: String?
    private var lastRead: String?
    private var startup: Task<Void, Never>?

    init(defaults: PreferencesStore = PreferencesStore()) {
        self.defaults = defaults
        let initial = defaults.load()
        preferences = initial
        network = NetworkClient(initialProxy: initial.proxy)
        account = MacAccount(service: network)
        repository = GalleryRepository(network: network, downloads: files, imageCache: covers)
        queue = Downloads(store: files, repository: repository, initialProxy: initial.proxy)
        historySync.member = { [weak self] in self?.session.member ?? "" }
        account.identityChanged = { [weak self] hadAccount in
            guard let self else { return }
            self.queue.pauseAll()
            if !self.session.connected { self.preferences.site = .public }
            self.networkRevision += 1
            if hadAccount { await self.repository.clearAllCache() }
        }
        applyAppearance()
    }

    // Keep SwiftUI and AppKit on a single inherited appearance. Per-window
    // overrides can leave controls drawing dark-mode labels on a light window.
    private func applyAppearance() {
        NSApplication.shared.appearance =
            switch preferences.appearance {
            case .system: nil
            case .dark: NSAppearance(named: .darkAqua)
            case .light: NSAppearance(named: .aqua)
            }
    }

    func start() async {
        if let startup { return await startup.value }
        let task = Task {
            async let loaded = library.loadAsync()
            await account.restore()
            entries = await loaded
            ready = true
            if preferences.autoCheckUpdates {
                updates.run(manual: false)
            }
            await queue.scan()
        }
        startup = task
        await task.value
    }

    func prepareAccess(to gallery: Gallery) async throws {
        guard galleryAddress(gallery.url)?.host == Site.private.host else { return }
        try Task.checkCancellation()
        try await ensurePrivateAccess()
        try Task.checkCancellation()
    }

    func ensurePrivateAccess(force: Bool = false) async throws {
        try await account.ensurePrivateAccess(force: force)
    }

    func handleAccessFailure(_ error: Error, site: Site, session attempted: Session) async -> Bool {
        await account.recover(error, site: site, attempted: attempted)
    }

    func toggle(_ gallery: Gallery) {
        libraryRevision += 1
        let item = library.toggleFavorite(gallery: gallery)
        entries[gallery.key] = item.favorite || item.page > 0 ? item : nil
    }

    func clearHistory() {
        historySync.deleted("*")
        entries = library.clearHistory()
        syncHistory()
        lastRead = nil
        libraryRevision += 1
    }

    func forget(_ gallery: Gallery) {
        libraryRevision += 1
        let item = library.removeProgress(gallery: gallery)
        historySync.deleted(gallery.url)
        syncHistory()
        lastRead = nil
        entries[gallery.key] = item?.favorite == true ? item : nil
    }

    func record(_ book: Book, page: Int) {
        switch book {
        case .gallery(let gallery, _, _):
            if let item = library.recordProgress(gallery: gallery, page: page) {
                if entries[gallery.key]?.page ?? 0 == 0 || lastRead != gallery.key { libraryRevision += 1 }
                historySync.progress(library, update: updateHistory)
                lastRead = gallery.key
                entries[gallery.key] = item
            }
        case .file(let url):
            let key = "page." + sha256Hex(url.path)
            if UserDefaults.standard.integer(forKey: key) != page { UserDefaults.standard.set(page, forKey: key) }
        }
    }

    func enqueue(_ gallery: Gallery) {
        if galleryAddress(gallery.url)?.host == Site.private.host && !privateVerified {
            Task {
                do {
                    try await prepareAccess(to: gallery)
                    queue.run(gallery, session: session, preferences: preferences)
                } catch { message = error.userMessage }
            }
        } else {
            queue.run(gallery, session: session, preferences: preferences)
        }
    }
}

extension MacModel {
    // GETs only. A pass may change while this request is in flight, but the
    // account, network selection and request owner must still be the same.
    func readWithAccess<Value: Sendable>(
        on site: Site, _ read: (Session, Bool) async throws -> Value
    ) async throws -> Value {
        let member = session.member
        let network = networkRevision
        func checkOwner() throws {
            try Task.checkCancellation()
            guard member == session.member, network == networkRevision else { throw CancellationError() }
        }
        try checkOwner()
        if site == .private {
            try await ensurePrivateAccess()
            try checkOwner()
            guard privateVerified else { throw CancellationError() }
        }

        let attempted = session
        let revision = sessionRevision
        let value: Value
        do {
            value = try await read(attempted, false)
        } catch {
            try checkOwner()
            guard error.accessIssue == .loginRequired || error.accessIssue == .privateDenied else { throw error }
            let retry: Bool
            if revision == sessionRevision {
                retry = await handleAccessFailure(error, site: site, session: attempted)
            } else {
                retry = session.connected && !loginExpired
            }
            try checkOwner()
            if loginExpired { throw CatError.loginRequired }
            guard retry else { throw error }
            value = try await read(session, true)
        }
        try checkOwner()
        return value
    }
}

extension View {
    func errorAlert(_ error: Binding<String?>) -> some View {
        alert(
            "未能完成操作",
            isPresented: Binding(
                get: { error.wrappedValue != nil },
                set: {
                    if !$0 { error.wrappedValue = nil }
                })
        ) {
            Button("好", role: .cancel) {}
        } message: {
            Text(error.wrappedValue ?? "")
        }
    }
}
