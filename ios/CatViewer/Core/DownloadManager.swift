import BackgroundTasks
import Foundation
import Network
import UIKit
import UserNotifications

enum DownloadTaskStatus: Equatable, Sendable {
    case idle
    case running
    case paused
    case completed
    case failed(String)

    var isActive: Bool {
        self == .running
    }
}

struct DownloadProgressSnapshot: Equatable, Sendable {
    var status: DownloadTaskStatus = .idle
    var completedPages: Int = 0
    var bytesPerSec: Int64 = 0
}

// MARK: - Official Archive Background Download Model

enum ArchiveDownloadStatus: Codable, Equatable, Sendable {
    case resolving
    case downloading
    case completed
    case failed(String)

    var isActive: Bool {
        self == .resolving || self == .downloading
    }
}

struct ArchiveDownloadItem: Codable, Equatable, Identifiable, Sendable {
    let id: String // "\(galleryKey)_\(optionType)"
    let galleryKey: String
    let galleryTitle: String
    let optionType: String // "org" | "res"
    let sizeHint: String
    var status: ArchiveDownloadStatus
    var bytesWritten: Int64
    var totalBytes: Int64
    var fileName: String
    var addedAt: TimeInterval
    var attemptID: UUID?
    var fileReady: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id, galleryKey, galleryTitle, optionType, sizeHint, status, bytesWritten, totalBytes, fileName, addedAt, attemptID
    }

    // The gallery/format key survives retries. Old background tasks used just that key.
    var taskDescription: String {
        guard let attemptID else { return id }
        return "\(id)#\(attemptID.uuidString)"
    }

    static func archiveID(for description: String) -> String {
        String(description.prefix { $0 != "#" })
    }

    func accepts(_ description: String, while phase: ArchiveDownloadStatus) -> Bool {
        status == phase && taskDescription == description
    }

    var isOriginal: Bool { optionType == "org" }
    var kindLabel: String { isOriginal ? "原图归档" : "重采样归档" }
    var progress: Double {
        guard totalBytes > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(bytesWritten) / Double(totalBytes)))
    }
}

/// Coordinates UIApplicationDelegate background URLSession events with DownloadManager.
@MainActor
final class BackgroundSessionCoordinator {
    static let shared = BackgroundSessionCoordinator()
    static let archiveSessionID = "org.ehviewer.ios.bg.archive"
    static let processingTaskID = "org.ehviewer.ios.downloads.continue"

    var pendingCompletionHandlers: [String: () -> Void] = [:]
    weak var downloadManager: DownloadManager?

    func registerSystemCompletionHandler(_ handler: @escaping () -> Void, for identifier: String) {
        pendingCompletionHandlers[identifier] = handler
    }

    func finishSystemEvents(for identifier: String) {
        if let handler = pendingCompletionHandlers.removeValue(forKey: identifier) {
            handler()
        }
    }
}

private final class ArchiveSessionDelegateBridge: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    var onProgress: (@Sendable (String, Int64, Int64) -> Void)?
    var onFinished: (@Sendable (String, URL) -> Void)?
    var onError: (@Sendable (String, Error) -> Void)?
    var onEventsComplete: (@Sendable () -> Void)?

    private let throttleLock = NSLock()
    private var lastProgressEmit: [String: CFAbsoluteTime] = [:]

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription, !id.isEmpty else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let isComplete = totalBytesExpectedToWrite > 0 && totalBytesWritten >= totalBytesExpectedToWrite
        let shouldEmit: Bool = throttleLock.withLock {
            if isComplete {
                lastProgressEmit.removeValue(forKey: id)
                return true
            }
            if let last = lastProgressEmit[id], now - last < 0.25 {
                return false
            }
            lastProgressEmit[id] = now
            return true
        }
        if shouldEmit {
            onProgress?(id, totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.taskDescription, !id.isEmpty else { return }
        _ = throttleLock.withLock { lastProgressEmit.removeValue(forKey: id) }
        // Must copy synchronously before returning, because URLSession deletes `location` immediately after this callback!
        let fm = FileManager.default
        let staging = fm.temporaryDirectory.appendingPathComponent("catviewer_bg_\(UUID().uuidString).zip")
        do {
            if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                throw CatError("归档下载失败（HTTP \(http.statusCode)）。")
            }
            try? fm.removeItem(at: staging)
            try fm.moveItem(at: location, to: staging)
            // Validate PKZIP magic bytes from disk (4 bytes, zero RAM spike!)
            let handle = try FileHandle(forReadingFrom: staging)
            let magic = (try? handle.read(upToCount: 4)) ?? Data()
            try? handle.close()
            guard magic.count == 4, [UInt8](magic) == [0x50, 0x4B, 0x03, 0x04] else {
                try? fm.removeItem(at: staging)
                throw CatError("服务器未返回有效的 ZIP 归档文件。")
            }
            onFinished?(id, staging)
        } catch {
            try? fm.removeItem(at: staging)
            onError?(id, error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription, !id.isEmpty else { return }
        _ = throttleLock.withLock { lastProgressEmit.removeValue(forKey: id) }
        onError?(id, error)
    }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        onEventsComplete?()
    }
}

@MainActor
@Observable
final class DownloadManager {
    private(set) var progressByKey: [String: DownloadProgressSnapshot] = [:]
    private(set) var archiveItems: [String: ArchiveDownloadItem] = [:]
    /// Updated only on status transitions so RootView never re-renders during byte/page progress ticks.
    private(set) var totalActiveDownloadCount: Int = 0

    var sortedArchiveItems: [ArchiveDownloadItem] {
        archiveItems.values.sorted { $0.addedAt > $1.addedAt }
    }

    private let store: DownloadStore
    private let repository: GalleryRepository
    private let sessionProvider: () -> Session
    private let preferencesProvider: () -> Preferences

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var pausedByBackgroundRecords: [String: DownloadRecord] = [:]
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
    private nonisolated let pathMonitor = NWPathMonitor()
    private var isOnWiFi: Bool = true

    private let archiveBridge = ArchiveSessionDelegateBridge()
    private var archiveSession: URLSession!
    private var activeArchiveTasks: [String: URLSessionDownloadTask] = [:]
    private var pendingFileSaves: Set<String> = []
    private let archiveDiskQueue = DispatchQueue(label: "org.ehviewer.ios.archive-storage", qos: .utility)
    private var metadataLoad: Task<Void, Never>?
    private let archivesDir: URL
    private let archiveMetadataURL: URL

    init(
        store: DownloadStore,
        repository: GalleryRepository,
        sessionProvider: @escaping () -> Session,
        preferencesProvider: @escaping () -> Preferences
    ) {
        self.store = store
        self.repository = repository
        self.sessionProvider = sessionProvider
        self.preferencesProvider = preferencesProvider

        let fm = FileManager.default
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.archivesDir = docs.appendingPathComponent("Archives", isDirectory: true)
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatViewer", isDirectory: true)
        self.archiveMetadataURL = support.appendingPathComponent("archive_downloads.json")

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "org.ehviewer.ios.netmonitor"))

        configureBackgroundArchiveSession()
        BackgroundSessionCoordinator.shared.downloadManager = self
        metadataLoad = Task { [weak self] in
            await self?.loadArchiveMetadataAsync()
        }
    }

    deinit {
        pathMonitor.cancel()
    }

    private func recomputeActiveCount() {
        let galleryActive = progressByKey.values.reduce(0) { $0 + ($1.status.isActive ? 1 : 0) }
        let archiveActive = archiveItems.values.reduce(0) { $0 + ($1.status.isActive ? 1 : 0) }
        let next = galleryActive + archiveActive
        if totalActiveDownloadCount != next {
            totalActiveDownloadCount = next
        }
    }

    // MARK: - Background Archive URLSession Setup

    private func configureBackgroundArchiveSession() {
        archiveBridge.onProgress = { [weak self] description, written, expected in
            Task { @MainActor in
                guard let self else { return }
                await self.metadataLoad?.value
                guard var item = self.transferringArchive(description) else { return }
                item.bytesWritten = written
                if expected > 0 { item.totalBytes = expected }
                self.archiveItems[item.id] = item
            }
        }
        archiveBridge.onFinished = { [weak self] description, stagedURL in
            Task { @MainActor in
                await self?.metadataLoad?.value
                self?.completeBackgroundArchive(description: description, stagedURL: stagedURL)
            }
        }
        archiveBridge.onError = { [weak self] description, error in
            Task { @MainActor in
                guard let self else { return }
                await self.metadataLoad?.value
                guard var item = self.transferringArchive(description) else { return }
                self.activeArchiveTasks.removeValue(forKey: item.id)
                item.status = .failed(error.isCancellationError ? "下载已取消。" : error.userMessage)
                item.fileReady = false
                self.archiveItems[item.id] = item
                self.recomputeActiveCount()
                self.saveArchiveMetadata()
            }
        }
        archiveBridge.onEventsComplete = {
            Task { @MainActor in
                BackgroundSessionCoordinator.shared.finishSystemEvents(for: BackgroundSessionCoordinator.archiveSessionID)
            }
        }

        let config = URLSessionConfiguration.background(withIdentifier: BackgroundSessionCoordinator.archiveSessionID)
        config.isDiscretionary = false
        config.sessionSendsLaunchEvents = true
        config.allowsConstrainedNetworkAccess = true
        config.allowsExpensiveNetworkAccess = true
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.timeoutIntervalForResource = 60 * 60 * 4 // Up to 4 hours for huge multi-GB archives
        self.archiveSession = URLSession(configuration: config, delegate: archiveBridge, delegateQueue: nil)
    }

    /// Zero-I/O accessor backed by cached `item.fileReady` so SwiftUI `body` never calls `FileManager.fileExists`.
    func archiveFileURL(for item: ArchiveDownloadItem) -> URL? {
        guard item.status == .completed, item.fileReady, !item.fileName.isEmpty else { return nil }
        return archivesDir.appendingPathComponent(item.fileName)
    }

    func archiveItem(galleryKey: String, optionType: String) -> ArchiveDownloadItem? {
        archiveItems["\(galleryKey)_\(optionType)"]
    }

    private func transferringArchive(_ description: String) -> ArchiveDownloadItem? {
        guard let item = archiveItems[ArchiveDownloadItem.archiveID(for: description)],
            item.accepts(description, while: .downloading), !pendingFileSaves.contains(description)
        else { return nil }
        return item
    }

    func startBackgroundArchiveDownload(
        gallery: Gallery,
        optionsURL: URL,
        option: ArchiveOption
    ) async throws {
        await metadataLoad?.value
        let id = "\(gallery.key)_\(option.type)"
        if let existing = archiveItems[id], existing.status.isActive || existing.fileReady {
            return
        }
        let prefs = preferencesProvider()
        if prefs.wifiOnlyDownload && !isOnWiFi {
            throw CatError("当前非 Wi-Fi 网络，已在设置中开启「仅在 Wi-Fi 下离线下载」。")
        }

        requestNotificationPermissionIfNeeded()

        let suffix = option.type == "org" ? "Original" : "Resample"
        let fileName = "\(safeFileName(gallery.title)) - \(suffix).zip"
        let initial = ArchiveDownloadItem(
            id: id,
            galleryKey: gallery.key,
            galleryTitle: gallery.title,
            optionType: option.type,
            sizeHint: option.size,
            status: .resolving,
            bytesWritten: 0,
            totalBytes: 0,
            fileName: fileName,
            addedAt: Date().timeIntervalSince1970,
            attemptID: UUID(),
            fileReady: false
        )
        archiveItems[id] = initial
        recomputeActiveCount()
        saveArchiveMetadata()

        do {
            let directURL = try await repository.resolveArchiveDownloadURL(
                optionsURL: optionsURL,
                option: option,
                session: sessionProvider()
            )
            guard var item = archiveItems[id], item.accepts(initial.taskDescription, while: .resolving) else { return }
            var req = URLRequest(url: directURL)
            req.setValue(NetworkClient.userAgent, forHTTPHeaderField: "User-Agent")
            if let cookie = sessionProvider().cookieHeader(for: directURL) {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }

            let task = archiveSession.downloadTask(with: req)
            task.taskDescription = initial.taskDescription
            activeArchiveTasks[id] = task
            item.status = .downloading
            archiveItems[id] = item
            saveArchiveMetadata()
            task.resume()
        } catch {
            guard var item = archiveItems[id], item.accepts(initial.taskDescription, while: .resolving) else { return }
            item.status = .failed(error.userMessage)
            archiveItems[id] = item
            recomputeActiveCount()
            saveArchiveMetadata()
            throw error
        }
    }

    func cancelArchiveDownload(id: String) {
        activeArchiveTasks[id]?.cancel()
        activeArchiveTasks.removeValue(forKey: id)
        if var item = archiveItems[id], item.status.isActive {
            if pendingFileSaves.contains(item.taskDescription) { removeArchiveFile(item) }
            item.status = .failed("已取消下载")
            item.fileReady = false
            archiveItems[id] = item
            recomputeActiveCount()
            saveArchiveMetadata()
        }
    }

    func removeArchiveItem(id: String) {
        activeArchiveTasks[id]?.cancel()
        activeArchiveTasks.removeValue(forKey: id)
        if let item = archiveItems.removeValue(forKey: id) { removeArchiveFile(item) }
        recomputeActiveCount()
        saveArchiveMetadata()
    }

    private func removeArchiveFile(_ item: ArchiveDownloadItem) {
        guard !item.fileName.isEmpty else { return }
        let url = archivesDir.appendingPathComponent(item.fileName)
        archiveDiskQueue.async { try? FileManager.default.removeItem(at: url) }
    }

    private func completeBackgroundArchive(description: String, stagedURL: URL) {
        guard let existing = transferringArchive(description) else {
            archiveDiskQueue.async {
                try? FileManager.default.removeItem(at: stagedURL)
            }
            return
        }
        let id = existing.id
        activeArchiveTasks.removeValue(forKey: id)
        pendingFileSaves.insert(description)
        let dir = archivesDir
        let dest = dir.appendingPathComponent(existing.fileName)
        // Enqueue the move before any cancellation/removal to keep file operations ordered.
        archiveDiskQueue.async { [weak self] in
            let outcome = Result<Int64, Error> {
                let fm = FileManager.default
                defer { try? fm.removeItem(at: stagedURL) }
                try fm.createDirectory(at: dir, withIntermediateDirectories: true)
                try? fm.removeItem(at: dest)
                try fm.moveItem(at: stagedURL, to: dest)
                return Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.pendingFileSaves.remove(description)
                guard var item = self.transferringArchive(description) else { return }
                switch outcome {
                case .success(let finalSize):
                    item.status = .completed
                    item.fileReady = true
                    if finalSize > 0 {
                        item.bytesWritten = finalSize
                        item.totalBytes = finalSize
                    }
                    self.postArchiveCompletionNotification(item: item)
                case .failure(let error):
                    item.status = .failed("保存归档文件失败：\(error.localizedDescription)")
                    item.fileReady = false
                }
                self.archiveItems[id] = item
                self.recomputeActiveCount()
                self.saveArchiveMetadata()
            }
        }
    }

    private func loadArchiveMetadataAsync() async {
        let metaURL = archiveMetadataURL
        let dir = archivesDir
        let loaded: [String: ArchiveDownloadItem] = await Task.detached(priority: .utility) {
            let fm = FileManager.default
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try? fm.createDirectory(at: metaURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard let data = try? Data(contentsOf: metaURL),
                  let decoded = try? JSONDecoder().decode([ArchiveDownloadItem].self, from: data)
            else { return [:] }
            var map: [String: ArchiveDownloadItem] = [:]
            for var item in decoded {
                if item.status == .completed {
                    let fileURL = dir.appendingPathComponent(item.fileName)
                    if !fm.fileExists(atPath: fileURL.path) {
                        continue
                    }
                    item.fileReady = true
                } else if item.status == .resolving {
                    item.status = .failed("上次下载已中断，请重新开始。")
                    item.fileReady = false
                } else {
                    item.fileReady = false
                }
                map[item.id] = item
            }
            return map
        }.value

        for (id, item) in loaded where archiveItems[id] == nil {
            archiveItems[id] = item
        }
        recomputeActiveCount()
        Task { [weak self] in await self?.reconcileArchiveTasks() }
    }

    private func reconcileArchiveTasks() async {
        // Reconcile any active background URLSession tasks that survived app suspension/relaunch
        let downloadTasks: [URLSessionDownloadTask] = await withCheckedContinuation { cont in
            archiveSession.getTasksWithCompletionHandler { _, _, tasks in
                cont.resume(returning: tasks)
            }
        }
        for task in downloadTasks {
            guard let description = task.taskDescription, !description.isEmpty else { continue }
            guard var item = transferringArchive(description) else {
                task.cancel()
                continue
            }
            activeArchiveTasks[item.id] = task
            item.bytesWritten = task.countOfBytesReceived
            if task.countOfBytesExpectedToReceive > 0 {
                item.totalBytes = task.countOfBytesExpectedToReceive
            }
            archiveItems[item.id] = item
        }
        let staleCandidates = archiveItems.values.filter {
            $0.status == .downloading && activeArchiveTasks[$0.id] == nil && !pendingFileSaves.contains($0.taskDescription)
        }
        if !staleCandidates.isEmpty {
            let dir = archivesDir
            let existingIDs: Set<String> = await Task.detached(priority: .utility) {
                let fm = FileManager.default
                var ready = Set<String>()
                for item in staleCandidates {
                    if fm.fileExists(atPath: dir.appendingPathComponent(item.fileName).path) {
                        ready.insert(item.id)
                    }
                }
                return ready
            }.value
            for item in staleCandidates {
                guard var current = transferringArchive(item.taskDescription), activeArchiveTasks[item.id] == nil else { continue }
                if existingIDs.contains(item.id) {
                    current.status = .completed
                    current.fileReady = true
                } else {
                    current.status = .failed("后台传输已结束，请重新下载。")
                    current.fileReady = false
                }
                archiveItems[item.id] = current
            }
        }
        recomputeActiveCount()
        saveArchiveMetadata()
    }

    private func saveArchiveMetadata() {
        let snapshot = Array(archiveItems.values)
        let metaURL = archiveMetadataURL
        archiveDiskQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: metaURL, options: .atomic)
            }
        }
    }

    private func requestNotificationPermissionIfNeeded() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postArchiveCompletionNotification(item: ArchiveDownloadItem) {
        guard UIApplication.shared.applicationState != .active else { return }
        let content = UNMutableNotificationContent()
        content.title = "官方归档下载完成"
        content.body = "\(item.galleryTitle)（\(item.kindLabel)）已保存至「文件」App → CatViewer → Archives"
        content.sound = .default
        let req = UNNotificationRequest(identifier: "archive_\(item.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Multi-Page Offline Gallery Downloads + Background Resilience

    func refreshInitialCounts(records: [String: DownloadRecord]) {
        guard !records.isEmpty else { return }
        let storeRef = store
        Task { [weak self] in
            let counts: [(String, Int, Int)] = await Task.detached(priority: .utility) {
                records.map { key, rec in
                    (key, storeRef.downloadedCount(for: rec), rec.gallery.pages)
                }
            }.value
            guard let self else { return }
            for (key, count, total) in counts {
                // The initial scan may finish after a new task started, paused or was removed.
                guard self.progressByKey[key] == nil, self.store.record(for: key) == records[key] else { continue }
                self.progressByKey[key] = DownloadProgressSnapshot(
                    status: total > 0 && count >= total ? .completed : .paused,
                    completedPages: count
                )
            }
            self.recomputeActiveCount()
        }
    }

    func enqueue(_ record: DownloadRecord) {
        let key = record.gallery.key
        guard record.gallery.pages > 0 else { return }
        pausedByBackgroundRecords.removeValue(forKey: key)
        if activeTasks[key] != nil { return }

        let knownCompleted = progressByKey[key]?.completedPages ?? 0
        let prefs = preferencesProvider()
        if prefs.wifiOnlyDownload && !isOnWiFi {
            progressByKey[key] = DownloadProgressSnapshot(
                status: .failed("当前非 Wi-Fi 网络，已在设置中开启「仅在 Wi-Fi 下离线下载」。"),
                completedPages: knownCompleted,
                bytesPerSec: 0
            )
            recomputeActiveCount()
            return
        }

        if progressByKey[key]?.status == .completed && knownCompleted >= record.gallery.pages {
            return
        }

        beginBackgroundGraceIfNeeded()
        progressByKey[key] = DownloadProgressSnapshot(status: .running, completedPages: knownCompleted, bytesPerSec: 0)
        recomputeActiveCount()

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDownload(record: record)
        }
        activeTasks[key] = task
    }

    func pause(key: String) {
        pausedByBackgroundRecords.removeValue(forKey: key)
        pauseTask(key)
        recomputeActiveCount()
        endBackgroundGraceIfIdle()
    }

    private func pauseTask(_ key: String) {
        activeTasks.removeValue(forKey: key)?.cancel()
        if let snap = progressByKey[key] {
            progressByKey[key] = DownloadProgressSnapshot(status: .paused, completedPages: snap.completedPages)
        }
    }

    func remove(record: DownloadRecord) {
        let key = record.gallery.key
        pausedByBackgroundRecords.removeValue(forKey: key)
        activeTasks.removeValue(forKey: key)?.cancel()
        progressByKey.removeValue(forKey: key)
        recomputeActiveCount()
        endBackgroundGraceIfIdle()
    }

    /// Called when app moves to background: schedules BGProcessingTask so iOS can continue pending offline downloads.
    func scheduleBackgroundContinuationIfNeeded() {
        guard !activeTasks.isEmpty || !pausedByBackgroundRecords.isEmpty else { return }
        let request = BGProcessingTaskRequest(identifier: BackgroundSessionCoordinator.processingTaskID)
        request.requiresNetworkConnectivity = true
        request.requiresExternalPower = false
        try? BGTaskScheduler.shared.submit(request)
    }

    /// Called when app returns to foreground: automatically resumes any downloads paused when iOS background grace expired.
    func resumeBackgroundInterrupted() {
        guard !pausedByBackgroundRecords.isEmpty else { return }
        let toResume = Array(pausedByBackgroundRecords.values)
        pausedByBackgroundRecords.removeAll()
        for record in toResume {
            if store.record(for: record.gallery.key) != nil {
                enqueue(record)
            }
        }
    }

    /// Called by iOS BGProcessingTask when the OS grants a background execution window.
    func handleBackgroundProcessingTask(_ task: BGProcessingTask) {
        task.expirationHandler = { [weak self] in
            Task { @MainActor in
                self?.suspendActiveDownloadsForBackground()
            }
        }
        resumeBackgroundInterrupted()
        Task {
            while !activeTasks.isEmpty && !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
            }
            let finishedAll = pausedByBackgroundRecords.isEmpty
            if !finishedAll {
                scheduleBackgroundContinuationIfNeeded()
            }
            task.setTaskCompleted(success: finishedAll)
        }
    }

    private func runDownload(record: DownloadRecord) async {
        let key = record.gallery.key
        let gallery = record.gallery
        let total = gallery.pages
        let quality = record.quality
        let prefs = preferencesProvider()
        let session = sessionProvider()
        let storeRef = store

        let effectiveWorkers: Int = {
            switch quality {
            case .standard: return min(8, max(1, prefs.downloadParallelism))
            case .preferred: return min(2, max(1, prefs.downloadParallelism))
            case .original: return 1
            }
        }()

        // Cancellation is owned by pause/remove. Never clear a replacement task on late completion.
        defer {
            if !Task.isCancelled {
                activeTasks.removeValue(forKey: key)
                recomputeActiveCount()
                endBackgroundGraceIfIdle()
            }
        }
        let missing = await Task.detached(priority: .utility) { storeRef.missingPages(for: record) }.value
        guard !Task.isCancelled else { return }
        var completed = total - missing.count
        progressByKey[key] = DownloadProgressSnapshot(
            status: missing.isEmpty ? .completed : .running, completedPages: completed
        )
        guard !missing.isEmpty else { return }

        var windowBytes: Int64 = 0
        var windowStart = Date()

        func emit(completedCount: Int, addedBytes: Int64) {
            windowBytes += addedBytes
            let now = Date()
            let dt = now.timeIntervalSince(windowStart)
            var rate = progressByKey[key]?.bytesPerSec ?? 0
            if dt >= 0.45 {
                rate = Int64(Double(windowBytes) / dt)
                windowBytes = 0
                windowStart = now
            }
            progressByKey[key] = DownloadProgressSnapshot(
                status: .running,
                completedPages: min(total, completedCount),
                bytesPerSec: rate
            )
        }

        let repo = repository
        @Sendable func fetch(_ page: Int) async throws -> Int64 {
            try Task.checkCancellation()
            let dest = storeRef.pageFileURL(gallery: gallery, page: page, quality: quality)
            return try await repo.downloadPageTo(
                gallery: gallery, number: page, quality: quality, target: dest,
                session: session, metaMinutes: prefs.metaMinutes
            )
        }

        var failure: DownloadTaskStatus?
        do {
            // Prime the image route with one page before filling the parallel worker slots.
            var iterator = missing.makeIterator()
            try await withThrowingTaskGroup(of: Int64.self) { group in
                func enqueueNext() {
                    guard let next = iterator.next() else { return }
                    group.addTask { try await fetch(next) }
                }
                enqueueNext()
                var primed = false
                while let bytes = try await group.next() {
                    try Task.checkCancellation()
                    completed += 1
                    emit(completedCount: completed, addedBytes: bytes)
                    if prefs.wifiOnlyDownload && !isOnWiFi {
                        throw CatError("已切换到非 Wi-Fi 网络，下载已暂停。")
                    }
                    if !primed {
                        for _ in 1..<effectiveWorkers { enqueueNext() }
                        primed = true
                    }
                    enqueueNext()
                }
            }
        } catch {
            failure = error.isCancellationError ? .paused : .failed(error.userMessage)
        }
        guard !Task.isCancelled else { return }
        let finalCount = await Task.detached(priority: .utility) {
            storeRef.downloadedCount(for: record)
        }.value
        guard !Task.isCancelled, store.record(for: key) != nil else { return }
        progressByKey[key] = DownloadProgressSnapshot(
            status: failure ?? (finalCount >= total ? .completed : .paused), completedPages: finalCount
        )
    }

    private func suspendActiveDownloadsForBackground() {
        for key in Array(activeTasks.keys) {
            if let rec = store.record(for: key) {
                pausedByBackgroundRecords[key] = rec
            }
            pauseTask(key)
        }
        recomputeActiveCount()
        scheduleBackgroundContinuationIfNeeded()
        endBackgroundGraceIfIdle()
    }

    private func beginBackgroundGraceIfNeeded() {
        guard bgTaskId == .invalid else { return }
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "CatViewerDownloads") { [weak self] in
            Task { @MainActor in
                self?.suspendActiveDownloadsForBackground()
            }
        }
    }

    private func endBackgroundGraceIfIdle() {
        guard activeTasks.isEmpty, bgTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTaskId)
        bgTaskId = .invalid
    }
}
