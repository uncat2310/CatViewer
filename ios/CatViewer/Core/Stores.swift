import Foundation
import Security

// MARK: - Keychain Session Store

final class KeychainSessionStore: @unchecked Sendable {
    private let service = "org.ehviewer.ios.session"
    private let account = "default-v1"
    private let lock = NSLock()

    func load() -> Session {
        lock.lock()
        defer { lock.unlock() }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return Session()
        }
        return (try? JSONDecoder().decode(Session.self, from: data)) ?? Session()
    }

    func save(_ session: Session) {
        lock.lock()
        defer { lock.unlock() }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(baseQuery as CFDictionary)
        guard session.connected, let data = try? JSONEncoder().encode(session) else {
            return
        }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(addQuery as CFDictionary, nil)
    }
}

// MARK: - Preferences Store

final class PreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "catviewer.preferences.v1"
    private let lock = NSLock()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> Preferences {
        lock.lock()
        defer { lock.unlock() }
        guard let data = defaults.data(forKey: key),
              var decoded = try? JSONDecoder().decode(Preferences.self, from: data)
        else {
            return Preferences()
        }
        decoded.prefetch = min(15, max(0, decoded.prefetch))
        decoded.downloadParallelism = min(8, max(1, decoded.downloadParallelism))
        decoded.cacheMb = min(2048, max(64, decoded.cacheMb))
        decoded.metaMinutes = min(120, max(0, decoded.metaMinutes))
        return decoded
    }

    func save(_ value: Preferences) {
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(value) {
            defaults.set(data, forKey: key)
        }
    }
}

// MARK: - Library Store

final class LibraryStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "org.ehviewer.ios.library-io", qos: .utility)
    private var entries: [String: LibraryEntry] = [:]
    private var loadedFromDisk = false
    private var pendingPersist: DispatchWorkItem?
    private var removedBeforeLoad = Set<String>()
    private var historyClearedBeforeLoad = false

    init(directory: URL? = nil, preloadSynchronously: Bool = false) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("CatViewer", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = base.appendingPathComponent("library.json")
        if preloadSynchronously {
            self.entries = Self.readFromDisk(url: fileURL)
            self.loadedFromDisk = true
        }
    }

    /// Loads library JSON off the Main Thread so even 20,000+ local favorites never stall cold startup.
    func loadAsync() async -> [String: LibraryEntry] {
        await withCheckedContinuation { continuation in
            ioQueue.async { [weak self] in
                guard let self else {
                    continuation.resume(returning: [:])
                    return
                }
                let alreadyLoaded: [String: LibraryEntry]? = self.lock.withLock {
                    self.loadedFromDisk ? self.entries : nil
                }
                if let alreadyLoaded {
                    continuation.resume(returning: alreadyLoaded)
                    return
                }
                let diskEntries = Self.readFromDisk(url: self.fileURL)
                let merged: [String: LibraryEntry] = self.lock.withLock {
                    if self.loadedFromDisk { return self.entries }
                    var result: [String: LibraryEntry] = [:]
                    result.reserveCapacity(diskEntries.count + self.entries.count)
                    for (k, entry) in diskEntries {
                        if self.removedBeforeLoad.contains(k) { continue }
                        if self.historyClearedBeforeLoad {
                            if entry.favorite {
                                var kept = entry
                                kept.page = 0
                                kept.timestamp = 0
                                result[k] = kept
                            }
                        } else {
                            result[k] = entry
                        }
                    }
                    for (k, entry) in self.entries {
                        result[k] = entry
                    }
                    self.entries = result
                    self.removedBeforeLoad.removeAll()
                    self.historyClearedBeforeLoad = false
                    self.loadedFromDisk = true
                    return result
                }
                continuation.resume(returning: merged)
            }
        }
    }

    func snapshot() -> [String: LibraryEntry] {
        lock.withLock { entries }
    }

    func recordProgress(gallery: Gallery, page: Int) -> LibraryEntry? {
        let updated: LibraryEntry? = lock.withLock {
            let before = entries[gallery.key]
            if before?.page == page && before?.gallery == gallery {
                return nil
            }
            let next = LibraryEntry(
                gallery: gallery,
                page: page,
                timestamp: Date().timeIntervalSince1970,
                favorite: before?.favorite ?? false
            )
            putLocked(next)
            return next
        }
        if updated != nil { schedulePersist() }
        return updated
    }

    func toggleFavorite(gallery: Gallery) -> LibraryEntry {
        let updated: LibraryEntry = lock.withLock {
            var item = entries[gallery.key] ?? LibraryEntry(gallery: gallery, timestamp: Date().timeIntervalSince1970)
            item.gallery = gallery
            item.favorite.toggle()
            if item.favorite && item.timestamp == 0 {
                item.timestamp = Date().timeIntervalSince1970
            }
            putLocked(item)
            return item
        }
        schedulePersist()
        return updated
    }

    func removeProgress(gallery: Gallery) -> LibraryEntry? {
        let updated: LibraryEntry? = lock.withLock {
            guard var item = entries[gallery.key] else { return nil }
            item.page = 0
            item.timestamp = item.favorite ? item.timestamp : 0
            putLocked(item)
            return item
        }
        if updated != nil { schedulePersist() }
        return updated
    }

    func clearHistory() -> [String: LibraryEntry] {
        let next: [String: LibraryEntry] = lock.withLock {
            if !loadedFromDisk { historyClearedBeforeLoad = true }
            var kept: [String: LibraryEntry] = [:]
            for (k, entry) in entries {
                if entry.favorite {
                    var updated = entry
                    updated.page = 0
                    updated.timestamp = 0
                    kept[k] = updated
                } else if !loadedFromDisk {
                    removedBeforeLoad.insert(k)
                }
            }
            entries = kept
            return kept
        }
        schedulePersist(immediate: true)
        return next
    }

    /// Flushes any pending debounced disk write (e.g., when app enters background).
    func flushNow() {
        schedulePersist(immediate: true)
    }

    private func putLocked(_ entry: LibraryEntry) {
        if !entry.favorite && entry.page == 0 {
            if !loadedFromDisk { removedBeforeLoad.insert(entry.gallery.key) }
            entries.removeValue(forKey: entry.gallery.key)
        } else {
            removedBeforeLoad.remove(entry.gallery.key)
            entries[entry.gallery.key] = entry
        }
    }

    private func schedulePersist(immediate: Bool = false) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            self.pendingPersist?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                let copy = self.lock.withLock { self.entries }
                if let data = try? JSONEncoder().encode(copy) {
                    try? data.write(to: self.fileURL, options: .atomic)
                }
            }
            self.pendingPersist = work
            if immediate {
                work.perform()
            } else {
                self.ioQueue.asyncAfter(deadline: .now() + 0.4, execute: work)
            }
        }
    }

    private static func readFromDisk(url: URL) -> [String: LibraryEntry] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: LibraryEntry].self, from: data)
        else { return [:] }
        return decoded
    }
}

// MARK: - Download Store

final class DownloadStore: @unchecked Sendable {
    let offlineRoot: URL
    private let indexURL: URL
    private let lock = NSLock()
    private var records: [String: DownloadRecord] = [:]

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("CatViewer", isDirectory: true)
        self.offlineRoot = base.appendingPathComponent("offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: offlineRoot, withIntermediateDirectories: true)
        self.indexURL = base.appendingPathComponent("downloads.json")
        self.records = Self.readFromDisk(url: indexURL)
    }

    func snapshot() -> [String: DownloadRecord] {
        lock.lock()
        defer { lock.unlock() }
        return records
    }

    func record(for key: String) -> DownloadRecord? {
        lock.lock()
        defer { lock.unlock() }
        return records[key]
    }

    func pageFileURL(gallery: Gallery, page: Int, quality: PictureQuality) -> URL {
        offlineRoot
            .appendingPathComponent(gallery.key, isDirectory: true)
            .appendingPathComponent(quality.rawValue, isDirectory: true)
            .appendingPathComponent(String(format: "%05d.image", page))
    }

    func downloadedCount(for record: DownloadRecord) -> Int {
        let dir = offlineRoot
            .appendingPathComponent(record.gallery.key, isDirectory: true)
            .appendingPathComponent(record.quality.rawValue, isDirectory: true)
        guard let items = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        return items.filter { url in
            guard url.pathExtension == "image" else { return false }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return size > 0
        }.count
    }

    @discardableResult
    func add(_ record: DownloadRecord) -> [String: DownloadRecord] {
        lock.lock()
        defer { lock.unlock() }
        records[record.gallery.key] = record
        persistLocked()
        return records
    }

    @discardableResult
    func remove(_ record: DownloadRecord) -> [String: DownloadRecord] {
        lock.lock()
        defer { lock.unlock() }
        records.removeValue(forKey: record.gallery.key)
        let dir = offlineRoot.appendingPathComponent(record.gallery.key, isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        persistLocked()
        return records
    }

    private func persistLocked() {
        if let data = try? JSONEncoder().encode(records) {
            try? data.write(to: indexURL, options: .atomic)
        }
    }

    private static func readFromDisk(url: URL) -> [String: DownloadRecord] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: DownloadRecord].self, from: data)
        else { return [:] }
        return decoded
    }
}
