import Foundation
import Security

#if os(macOS)
import Synchronization
#endif

// MARK: - Keychain Session Store

final class KeychainSessionStore: @unchecked Sendable {
    #if os(macOS)
    private let service: String
    init(service: String = "org.ehviewer.macos.session") { self.service = service }
    #else
    private let service = "org.ehviewer.ios.session"
    #endif
    private let account = "default-v1"
    private let lock = NSLock()

    func load() -> Session {
        (try? restore()) ?? Session()
    }

    func restore() throws -> Session {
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
        if status == errSecItemNotFound { return Session() }
        guard status == errSecSuccess, let data = item as? Data else {
            throw CatError("无法读取钥匙串。请解锁钥匙串并允许访问，然后重试。")
        }
        guard let session = try? JSONDecoder().decode(Session.self, from: data) else {
            throw CatError("保存的会话无法读取，请重新登录。")
        }
        return session
    }

    @discardableResult
    func save(_ session: Session) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        guard session.connected else {
            let result = SecItemDelete(baseQuery as CFDictionary)
            return result == errSecSuccess || result == errSecItemNotFound
        }
        guard let data = try? JSONEncoder().encode(session) else { return false }
        // Never discard the current session first when replacing an expired grant.
        let attributes = [kSecValueData as String: data]
        let status = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        guard status == errSecItemNotFound else { return status == errSecSuccess }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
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

#if os(macOS)
/// Cache JSON objects on the serial I/O queue. Each save still produces a complete library.json.
private struct LibraryJSON {
    private var buckets = [Data]()
    private static let count = UInt64.bitWidth

    static func bucket(for key: String) -> Int {
        key.hashValue & (count - 1)
    }

    mutating func encode(_ entries: [String: LibraryEntry], changed: UInt64) throws -> Data {
        guard entries.count >= 512 else {
            buckets.removeAll()
            return try JSONEncoder().encode(entries)
        }

        let dirty = buckets.isEmpty ? UInt64.max : changed
        var groups = Array(repeating: [String: LibraryEntry](), count: Self.count)
        for (key, entry) in entries {
            let index = Self.bucket(for: key)
            if dirty & (1 << index) != 0 { groups[index][key] = entry }
        }
        if buckets.isEmpty { buckets = Array(repeating: Data(), count: Self.count) }
        // A cold save can encode multiple independent groups in parallel.
        let jobs = groups.enumerated().filter { dirty & (1 << $0.offset) != 0 }
        let results = Mutex(Array(repeating: Result<Data, Error>.success(Data()), count: jobs.count))
        DispatchQueue.concurrentPerform(iterations: jobs.count) { i in
            let group = jobs[i].element
            guard !group.isEmpty else { return }
            let result = Result { try JSONEncoder().encode(group) }
            results.withLock { $0[i] = result }
        }
        try results.withLock { values in
            for i in jobs.indices { buckets[jobs[i].offset] = try values[i].get() }
        }

        // Join nonempty objects without their outer braces. JSONEncoder handles all keys and values.
        let size = buckets.reduce(0) { $0 + $1.count }
        var data = Data(capacity: size + 2)
        data.append(UInt8(ascii: "{"))
        for bucket in buckets where !bucket.isEmpty {
            if data.count > 1 { data.append(UInt8(ascii: ",")) }
            data.append(bucket.dropFirst().dropLast())
        }
        data.append(UInt8(ascii: "}"))
        if size > 4 * 1024 * 1024 { buckets.removeAll() }
        return data
    }
}
#endif

final class LibraryStore: @unchecked Sendable {
    private let fileURL: URL
    private let lock = NSLock()
    private let ioQueue = DispatchQueue(label: "org.ehviewer.ios.library-io", qos: .utility)
    private var entries: [String: LibraryEntry] = [:]
    private var loadedFromDisk = false
    private var pendingPersist: DispatchWorkItem?
    private var revision: UInt64 = 0
    private var savedRevision: UInt64 = 0
    #if os(macOS)
    private var changedBuckets: UInt64 = .max
    private var json = LibraryJSON()
    private var nextProgressWrite = DispatchTime.now()
    #endif
    private var removedBeforeLoad = Set<String>()
    private var historyClearedBeforeLoad = false

    init(directory: URL? = nil) {
        let base =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appendingPathComponent("CatViewer", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        self.fileURL = base.appendingPathComponent("library.json")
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
                    if self.entries.isEmpty && self.removedBeforeLoad.isEmpty && !self.historyClearedBeforeLoad {
                        self.entries = diskEntries
                        self.loadedFromDisk = true
                        return diskEntries
                    }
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
                if self.lock.withLock({ self.revision != self.savedRevision }) { self.schedulePersist() }
                continuation.resume(returning: merged)
            }
        }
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
        if updated != nil { schedulePersist(progressOnly: true) }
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

    func applyHistory(_ records: HistoryTransport.Snapshot, before: [String: LibraryEntry]) -> [String: LibraryEntry]? {
        let result: [String: LibraryEntry]? = lock.withLock {
            var changed = false
            let original = entries
            if let cutoff = records["*"]?.at {
                for (key, var entry) in before where entry.page > 0 && HistoryRecord.milliseconds(entry) <= cutoff {
                    guard let current = original[key], entry == current else { continue }
                    entry.page = 0
                    entry.timestamp = 0
                    putLocked(entry)
                    changed = true
                }
            }
            for record in records.values where record.url != "*" {
                let base = Gallery(url: record.url, title: record.title, pages: record.pages)
                let old = entries[base.key]
                guard before[base.key]?.timestamp == original[base.key]?.timestamp,
                      before[base.key]?.page == original[base.key]?.page else { continue }
                if var old, old.page > 0, !record.newer(at: HistoryRecord.milliseconds(old), page: old.page) {
                    guard record.page > 0, record.meta != nil else { continue }
                    let enriched = record.gallery(filling: old.gallery)
                    if enriched != old.gallery {
                        old.gallery = enriched
                        putLocked(old)
                        changed = true
                    }
                    continue
                }
                if record.page == 0 {
                    guard var item = old, item.page > 0 else { continue }
                    item.page = 0
                    putLocked(item)
                    changed = true
                    continue
                }
                putLocked(LibraryEntry(gallery: record.gallery(filling: old?.gallery), page: record.page,
                                       timestamp: Double(record.at) / 1000, favorite: old?.favorite ?? false))
                changed = true
            }
            return changed ? entries : nil
        }
        if result != nil { schedulePersist(immediate: true) }
        return result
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
            #if os(macOS)
            changedBuckets = .max
            #endif
            revision &+= 1
            return kept
        }
        schedulePersist(immediate: true)
        return next
    }

    /// Flushes any pending debounced disk write (e.g., when app enters background).
    func flushNow() {
        schedulePersist(immediate: true)
    }

    #if os(macOS)
    func flushBeforeTermination() {
        guard lock.withLock({ loadedFromDisk && revision != savedRevision }) else { return }
        flushNow()
        ioQueue.sync {}
    }
    #endif

    private func putLocked(_ entry: LibraryEntry) {
        revision &+= 1
        #if os(macOS)
        changedBuckets |= 1 << LibraryJSON.bucket(for: entry.gallery.key)
        #endif
        if !entry.favorite && entry.page == 0 {
            if !loadedFromDisk { removedBeforeLoad.insert(entry.gallery.key) }
            entries.removeValue(forKey: entry.gallery.key)
        } else {
            removedBeforeLoad.remove(entry.gallery.key)
            entries[entry.gallery.key] = entry
        }
    }

    private func schedulePersist(immediate: Bool = false, progressOnly: Bool = false) {
        ioQueue.async { [weak self] in
            guard let self else { return }
            #if os(macOS)
            // A pending snapshot includes later page turns. Never postpone a favorite change or an explicit flush.
            if progressOnly && self.pendingPersist != nil { return }
            #endif
            self.pendingPersist?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.pendingPersist = nil
                self.persistSnapshot()
            }
            self.pendingPersist = work
            if immediate {
                work.perform()
            } else {
                var deadline = DispatchTime.now() + 0.4
                #if os(macOS)
                if progressOnly { deadline = max(deadline, self.nextProgressWrite) }
                #endif
                self.ioQueue.asyncAfter(deadline: deadline, execute: work)
            }
        }
    }

    // Capture the dirty set and entries together. Later edits belong to the next snapshot.
    private func persistSnapshot() {
        #if os(macOS)
        var changed: UInt64 = 0
        #endif
        let snapshot = lock.withLock { () -> (UInt64, [String: LibraryEntry])? in
            guard loadedFromDisk, savedRevision != revision else { return nil }
            #if os(macOS)
            changed = changedBuckets
            changedBuckets = 0
            #endif
            return (revision, entries)
        }
        guard let (version, copy) = snapshot else { return }
        do {
            #if os(macOS)
            let data = try json.encode(copy, changed: changed)
            #else
            let data = try JSONEncoder().encode(copy)
            #endif
            try data.write(to: fileURL, options: .atomic)
            lock.withLock { savedRevision = version }
            #if os(macOS)
            nextProgressWrite = .now() + 4
            #endif
        } catch {
            #if os(macOS)
            // Leave the revision dirty and rebuild all buckets on retry.
            json = LibraryJSON()
            #endif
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
        let base =
            directory
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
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

    private func pageDirectory(_ gallery: Gallery, quality: PictureQuality) -> URL {
        offlineRoot
            .appendingPathComponent(gallery.key, isDirectory: true)
            .appendingPathComponent(quality.rawValue, isDirectory: true)
    }

    func pageFileURL(gallery: Gallery, page: Int, quality: PictureQuality) -> URL {
        pageDirectory(gallery, quality: quality)
            .appendingPathComponent(String(format: "%05d.image", page), isDirectory: false)
    }

    /// Read the existing pages once, including file metadata. New downloads have no files to probe.
    private func forEachDownloadedPage(in record: DownloadRecord, visit: (Int) -> Void) {
        let dir = pageDirectory(record.gallery, quality: record.quality)
        let directory = open(dir.path, O_RDONLY | O_DIRECTORY)
        guard directory >= 0 else { return }
        defer { close(directory) }
        guard let items = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { return }
        var info = stat()
        for name in items {
            // Canonical %05d names, excluding alternate spellings like +0001 or 000001.
            guard name.hasSuffix(".image"), name.utf8.count >= 11,
                name.utf8.count == 11 || !name.hasPrefix("0"),
                !name.hasPrefix("+"), let page = Int(name.dropLast(6)),
                page > 0, page <= record.gallery.pages,
                fstatat(directory, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                info.st_mode & S_IFMT == S_IFREG, info.st_size > 0
            else { continue }
            visit(page)
        }
    }

    func downloadedCount(for record: DownloadRecord) -> Int {
        var count = 0
        forEachDownloadedPage(in: record) { _ in count += 1 }
        return count
    }

    func missingPages(for record: DownloadRecord) -> IndexSet {
        guard record.gallery.pages > 0 else { return [] }
        var missing = IndexSet(integersIn: 1...record.gallery.pages)
        forEachDownloadedPage(in: record) { missing.remove($0) }
        return missing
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
