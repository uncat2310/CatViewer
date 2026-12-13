import Foundation
import Network
import UIKit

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

@MainActor
@Observable
final class DownloadManager {
    private(set) var progressByKey: [String: DownloadProgressSnapshot] = [:]

    private let store: DownloadStore
    private let repository: GalleryRepository
    private let sessionProvider: () -> Session
    private let preferencesProvider: () -> Preferences

    private var activeTasks: [String: Task<Void, Never>] = [:]
    private var bgTaskId: UIBackgroundTaskIdentifier = .invalid
    private nonisolated let pathMonitor = NWPathMonitor()
    private var isOnWiFi: Bool = true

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

        pathMonitor.pathUpdateHandler = { [weak self] path in
            let wifi = path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet)
            Task { @MainActor in
                self?.isOnWiFi = wifi
            }
        }
        pathMonitor.start(queue: DispatchQueue(label: "org.ehviewer.ios.netmonitor"))
    }

    deinit {
        pathMonitor.cancel()
    }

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
        activeTasks[key]?.cancel()
        activeTasks.removeValue(forKey: key)
        progressByKey.removeValue(forKey: key)
        endBackgroundGraceIfIdle()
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

        // Find remaining pages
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

        // Prime first missing page sequentially so `showKey` is captured cleanly before fanning out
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
            // Step 1: Prime showKey with first page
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

            // Step 2: Sliding-window concurrent pool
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

            let finalCount = store.downloadedCount(for: record)
            progressByKey[key] = DownloadProgressSnapshot(
                status: finalCount >= total ? .completed : .paused,
                completedPages: finalCount,
                bytesPerSec: 0
            )
        } catch is CancellationError {
            let finalCount = store.downloadedCount(for: record)
            progressByKey[key] = DownloadProgressSnapshot(status: .paused, completedPages: finalCount, bytesPerSec: 0)
        } catch {
            let finalCount = store.downloadedCount(for: record)
            progressByKey[key] = DownloadProgressSnapshot(
                status: .failed(error.userMessage),
                completedPages: finalCount,
                bytesPerSec: 0
            )
        }

        activeTasks.removeValue(forKey: key)
        endBackgroundGraceIfIdle()
    }

    private func beginBackgroundGraceIfNeeded() {
        guard bgTaskId == .invalid else { return }
        bgTaskId = UIApplication.shared.beginBackgroundTask(withName: "CatViewerDownloads") { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                for key in Array(self.activeTasks.keys) {
                    self.pause(key: key)
                }
                self.endBackgroundGraceIfIdle()
            }
        }
    }

    private func endBackgroundGraceIfIdle() {
        guard activeTasks.isEmpty, bgTaskId != .invalid else { return }
        UIApplication.shared.endBackgroundTask(bgTaskId)
        bgTaskId = .invalid
    }
}
