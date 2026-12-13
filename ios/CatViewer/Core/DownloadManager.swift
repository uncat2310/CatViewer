import BackgroundTasks
import Foundation
import Network
import UIKit
import UserNotifications

enum DownloadTaskStatus: Equatable, Sendable {
    case idle
    case queued
    case running
    case paused
    case completed
    case failed(String)

    var isActive: Bool {
        self == .queued || self == .running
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
        downloadManager?.reconnectBackgroundArchiveSession()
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

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription, !id.isEmpty else { return }
        onProgress?(id, totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didFinishDownloadingTo location: URL
    ) {
        guard let id = downloadTask.taskDescription, !id.isEmpty else { return }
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

    var totalActiveDownloadCount: Int {
        let galleryActive = progressByKey.values.filter { $0.status.isActive }.count
        let archiveActive = archiveItems.values.filter { $0.status.isActive }.count
        return galleryActive + archiveActive
    }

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
        try? fm.createDirectory(at: archivesDir, withIntermediateDirectories: true)
        let support = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CatViewer", isDirectory: true)
        try? fm.createDirectory(at: support, withIntermediateDirectories: true)
        self.archiveMetadataURL = support.appendingPathComponent("archive_downloads.json")

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "org.ehviewer.ios.netmonitor"))

        configureBackgroundArchiveSession()
        loadArchiveMetadata()
        BackgroundSessionCoordinator.shared.downloadManager = self
    }

    deinit {
        pathMonitor.cancel()
    }

    // MARK: - Background Archive URLSession Setup

    private func configureBackgroundArchiveSession() {
        archiveBridge.onProgress = { [weak self] id, written, expected in
            Task { @MainActor in
                guard let self, var item = self.archiveItems[id] else { return }
                item.status = .downloading
                item.bytesWritten = written
                if expected > 0 { item.totalBytes = expected }
                self.archiveItems[id] = item
            }
        }
        archiveBridge.onFinished = { [weak self] id, stagedURL in
            Task { @MainActor in
                self?.completeBackgroundArchive(id: id, stagedURL: stagedURL)
            }
        }
        archiveBridge.onError = { [weak self] id, error in
            Task { @MainActor in
                guard let self else { return }
                self.activeArchiveTasks.removeValue(forKey: id)
                guard var item = self.archiveItems[id] else { return }
                if error.isCancellationError {
                    item.status = .failed("下载已取消。")
                } else {
                    item.status = .failed(error.userMessage)
                }
                self.archiveItems[id] = item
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

    func reconnectBackgroundArchiveSession() {
        _ = archiveSession
    }

    func archiveFileURL(for item: ArchiveDownloadItem) -> URL? {
        guard item.status == .completed, !item.fileName.isEmpty else { return nil }
        let url = archivesDir.appendingPathComponent(item.fileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func archiveItem(galleryKey: String, optionType: String) -> ArchiveDownloadItem? {
        archiveItems["\(galleryKey)_\(optionType)"]
    }

    func startBackgroundArchiveDownload(
        gallery: Gallery,
        optionsURL: URL,
        option: ArchiveOption
    ) async throws {
        let id = "\(gallery.key)_\(option.type)"
        if let existing = archiveItems[id], existing.status.isActive {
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
            addedAt: Date().timeIntervalSince1970
        )
        archiveItems[id] = initial
        saveArchiveMetadata()

        do {
            let directURL = try await repository.resolveArchiveDownloadURL(
                optionsURL: optionsURL,
                option: option,
                session: sessionProvider()
            )
            var req = URLRequest(url: directURL)
            req.setValue(NetworkClient.userAgent, forHTTPHeaderField: "User-Agent")
            if let cookie = sessionProvider().cookieHeader(for: directURL) {
                req.setValue(cookie, forHTTPHeaderField: "Cookie")
            }

            let task = archiveSession.downloadTask(with: req)
            task.taskDescription = id
            activeArchiveTasks[id] = task
            if var item = archiveItems[id] {
                item.status = .downloading
                archiveItems[id] = item
                saveArchiveMetadata()
            }
            task.resume()
        } catch {
            if var item = archiveItems[id] {
                item.status = .failed(error.userMessage)
                archiveItems[id] = item
                saveArchiveMetadata()
            }
            throw error
        }
    }

    func cancelArchiveDownload(id: String) {
        activeArchiveTasks[id]?.cancel()
        activeArchiveTasks.removeValue(forKey: id)
        if var item = archiveItems[id], item.status.isActive {
            item.status = .failed("已取消下载")
            archiveItems[id] = item
            saveArchiveMetadata()
        }
    }

    func removeArchiveItem(id: String) {
        activeArchiveTasks[id]?.cancel()
        activeArchiveTasks.removeValue(forKey: id)
        if let item = archiveItems.removeValue(forKey: id), !item.fileName.isEmpty {
            let url = archivesDir.appendingPathComponent(item.fileName)
            try? FileManager.default.removeItem(at: url)
        }
        saveArchiveMetadata()
    }

    private func completeBackgroundArchive(id: String, stagedURL: URL) {
        activeArchiveTasks.removeValue(forKey: id)
        let fm = FileManager.default
        guard var item = archiveItems[id] else {
            try? fm.removeItem(at: stagedURL)
            return
        }
        let dest = archivesDir.appendingPathComponent(item.fileName)
        do {
            try fm.createDirectory(at: archivesDir, withIntermediateDirectories: true)
            try? fm.removeItem(at: dest)
            try fm.moveItem(at: stagedURL, to: dest)
            let finalSize = Int64((try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            item.status = .completed
            if finalSize > 0 {
                item.bytesWritten = finalSize
                item.totalBytes = finalSize
            }
            archiveItems[id] = item
            saveArchiveMetadata()
            postArchiveCompletionNotification(item: item)
        } catch {
            try? fm.removeItem(at: stagedURL)
            item.status = .failed("保存归档文件失败：\(error.localizedDescription)")
            archiveItems[id] = item
            saveArchiveMetadata()
        }
    }

    private func loadArchiveMetadata() {
        let fm = FileManager.default
        if let data = try? Data(contentsOf: archiveMetadataURL),
           let decoded = try? JSONDecoder().decode([ArchiveDownloadItem].self, from: data) {
            for var item in decoded {
                if item.status == .completed {
                    let fileURL = archivesDir.appendingPathComponent(item.fileName)
                    if !fm.fileExists(atPath: fileURL.path) {
                        continue
                    }
                } else if item.status == .resolving {
                    item.status = .failed("上次下载已中断，请重新开始。")
                }
                archiveItems[item.id] = item
            }
        }
        // Reconcile any active background URLSession tasks that survived app suspension/relaunch
        archiveSession.getTasksWithCompletionHandler { [weak self] _, _, downloadTasks in
            Task { @MainActor in
                guard let self else { return }
                var liveIDs = Set<String>()
                for task in downloadTasks {
                    guard let id = task.taskDescription, !id.isEmpty else { continue }
                    liveIDs.insert(id)
                    self.activeArchiveTasks[id] = task
                    if var item = self.archiveItems[id] {
                        item.status = .downloading
                        item.bytesWritten = task.countOfBytesReceived
                        if task.countOfBytesExpectedToReceive > 0 {
                            item.totalBytes = task.countOfBytesExpectedToReceive
                        }
                        self.archiveItems[id] = item
                    }
                }
                for (id, var item) in self.archiveItems where item.status == .downloading && !liveIDs.contains(id) {
                    let fileURL = self.archivesDir.appendingPathComponent(item.fileName)
                    if FileManager.default.fileExists(atPath: fileURL.path) {
                        item.status = .completed
                    } else {
                        item.status = .failed("后台传输已结束，请重新下载。")
                    }
                    self.archiveItems[id] = item
                }
                self.saveArchiveMetadata()
            }
        }
    }

    private func saveArchiveMetadata() {
        let snapshot = Array(archiveItems.values)
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: archiveMetadataURL, options: .atomic)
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
        for (key, rec) in records {
            let count = store.downloadedCount(for: rec)
            let done = rec.gallery.pages > 0 && count >= rec.gallery.pages
            var snap = progressByKey[key] ?? DownloadProgressSnapshot()
            snap.completedPages = count
            if done {
                snap.status = .completed
                snap.bytesPerSec = 0
            } else if !snap.status.isActive {
                snap.status = .paused
            }
            progressByKey[key] = snap
        }
    }

    func enqueue(_ record: DownloadRecord) {
        let key = record.gallery.key
        guard record.gallery.pages > 0 else { return }
        pausedByBackgroundRecords.removeValue(forKey: key)
        if activeTasks[key] != nil { return }

        let prefs = preferencesProvider()
        if prefs.wifiOnlyDownload && !isOnWiFi {
            progressByKey[key] = DownloadProgressSnapshot(
                status: .failed("当前非 Wi-Fi 网络，已在设置中开启「仅在 Wi-Fi 下离线下载」。"),
                completedPages: store.downloadedCount(for: record),
                bytesPerSec: 0
            )
            return
        }

        let currentCount = store.downloadedCount(for: record)
        if currentCount >= record.gallery.pages {
            progressByKey[key] = DownloadProgressSnapshot(status: .completed, completedPages: currentCount, bytesPerSec: 0)
            return
        }

        beginBackgroundGraceIfNeeded()
        progressByKey[key] = DownloadProgressSnapshot(status: .running, completedPages: currentCount, bytesPerSec: 0)

        let task = Task { [weak self] in
            guard let self else { return }
            await self.runDownload(record: record)
        }
        activeTasks[key] = task
    }

    func pause(key: String) {
        pausedByBackgroundRecords.removeValue(forKey: key)
        activeTasks[key]?.cancel()
        activeTasks.removeValue(forKey: key)
        if var snap = progressByKey[key] {
            snap.status = .paused
            snap.bytesPerSec = 0
            progressByKey[key] = snap
        }
        endBackgroundGraceIfIdle()
    }

    func remove(record: DownloadRecord) {
        let key = record.gallery.key
        pausedByBackgroundRecords.removeValue(forKey: key)
        activeTasks[key]?.cancel()
        activeTasks.removeValue(forKey: key)
        progressByKey.removeValue(forKey: key)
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

        let effectiveWorkers: Int = {
            switch quality {
            case .standard: return min(8, max(1, prefs.downloadParallelism))
            case .preferred: return min(2, max(1, prefs.downloadParallelism))
            case .original: return 1
            }
        }()

        var missing: [Int] = []
        var completed = 0
        for p in 1...total {
            let dest = store.pageFileURL(gallery: gallery, page: p, quality: quality)
            let size = (try? dest.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if size > 0 {
                completed += 1
            } else {
                missing.append(p)
            }
        }

        if missing.isEmpty {
            progressByKey[key] = DownloadProgressSnapshot(status: .completed, completedPages: total, bytesPerSec: 0)
            activeTasks.removeValue(forKey: key)
            endBackgroundGraceIfIdle()
            return
        }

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

        do {
            if let firstPage = missing.first {
                try Task.checkCancellation()
                let dest = store.pageFileURL(gallery: gallery, page: firstPage, quality: quality)
                let bytes = try await repository.downloadPageTo(
                    gallery: gallery,
                    number: firstPage,
                    quality: quality,
                    target: dest,
                    session: session,
                    metaMinutes: prefs.metaMinutes
                )
                completed += 1
                emit(completedCount: completed, addedBytes: bytes)
                missing.removeFirst()
            }

            var iterator = missing.makeIterator()
            try await withThrowingTaskGroup(of: Int64.self) { group in
                for _ in 0..<min(effectiveWorkers, missing.count) {
                    if let nextPage = iterator.next() {
                        let dest = store.pageFileURL(gallery: gallery, page: nextPage, quality: quality)
                        group.addTask {
                            try Task.checkCancellation()
                            return try await self.repository.downloadPageTo(
                                gallery: gallery,
                                number: nextPage,
                                quality: quality,
                                target: dest,
                                session: session,
                                metaMinutes: prefs.metaMinutes
                            )
                        }
                    }
                }

                while let bytes = try await group.next() {
                    completed += 1
                    emit(completedCount: completed, addedBytes: bytes)
                    if prefs.wifiOnlyDownload && !isOnWiFi {
                        group.cancelAll()
                        throw CatError("已切换到非 Wi-Fi 网络，下载已暂停。")
                    }
                    if let nextPage = iterator.next() {
                        let dest = store.pageFileURL(gallery: gallery, page: nextPage, quality: quality)
                        group.addTask {
                            try Task.checkCancellation()
                            return try await self.repository.downloadPageTo(
                                gallery: gallery,
                                number: nextPage,
                                quality: quality,
                                target: dest,
                                session: session,
                                metaMinutes: prefs.metaMinutes
                            )
                        }
                    }
                }
            }

            if store.record(for: key) != nil {
                let finalCount = store.downloadedCount(for: record)
                progressByKey[key] = DownloadProgressSnapshot(
                    status: finalCount >= total ? .completed : .paused,
                    completedPages: finalCount,
                    bytesPerSec: 0
                )
            }
        } catch {
            if store.record(for: key) != nil {
                let finalCount = store.downloadedCount(for: record)
                if Task.isCancelled || error.isCancellationError {
                    progressByKey[key] = DownloadProgressSnapshot(status: .paused, completedPages: finalCount, bytesPerSec: 0)
                } else {
                    progressByKey[key] = DownloadProgressSnapshot(
                        status: .failed(error.userMessage),
                        completedPages: finalCount,
                        bytesPerSec: 0
                    )
                }
            }
        }

        activeTasks.removeValue(forKey: key)
        endBackgroundGraceIfIdle()
    }

    private func suspendActiveDownloadsForBackground() {
        for key in Array(activeTasks.keys) {
            if let rec = store.record(for: key) {
                pausedByBackgroundRecords[key] = rec
            }
            activeTasks[key]?.cancel()
            activeTasks.removeValue(forKey: key)
            if var snap = progressByKey[key] {
                snap.status = .paused
                snap.bytesPerSec = 0
                progressByKey[key] = snap
            }
        }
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
