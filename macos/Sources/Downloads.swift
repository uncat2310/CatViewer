import Network
import SwiftUI
import UniformTypeIdentifiers

protocol DownloadSource: Sendable {
    func downloadPageTo(
        gallery: Gallery, number: Int, quality: PictureQuality, target: URL,
        session: Session, metaMinutes: Int
    ) async throws -> Int64
    func resolveArchiveDownloadURL(optionsURL: URL, option: ArchiveOption, session: Session) async throws -> URL
}

extension GalleryRepository: DownloadSource {}

@MainActor @Observable
final class Downloads {
    private let store: DownloadStore
    private let repository: any DownloadSource
    let archives: ArchiveTransfers
    private(set) var records: [String: DownloadRecord]
    private(set) var counts = [String: Int]()
    private(set) var rates = [String: Int64]()
    private(set) var errors = [String: String]()
    private var tasks = [String: Task<Void, Never>]()
    private var stopping = Set<String>()
    private var deleting = Set<String>()
    private var restricted = Set<String>()
    private nonisolated let monitor = NWPathMonitor()
    private static let networkMessage = "仅允许通过 Wi-Fi 或有线网络下载。连接后可继续。"
    var active: Int { tasks.count + archives.active }

    init(store: DownloadStore, repository: any DownloadSource, initialProxy: String = "") {
        self.store = store
        self.repository = repository
        records = store.snapshot()
        archives = ArchiveTransfers(
            root: store.offlineRoot.deletingLastPathComponent().appendingPathComponent("Archives"),
            initialProxy: initialProxy)
        monitor.pathUpdateHandler = { [weak self] path in
            guard !Self.allowed(path) else { return }
            Task { @MainActor in
                guard let self, !Self.allowed(self.monitor.currentPath) else { return }
                for key in self.restricted where !self.locked(key) {
                    self.errors[key] = Self.networkMessage
                    self.pause(key)
                }
                self.archives.stopRestricted()
            }
        }
        monitor.start(queue: DispatchQueue(label: "org.ehviewer.download.network"))
    }

    deinit { monitor.cancel() }

    private nonisolated static func allowed(_ path: NWPath) -> Bool {
        path.status == .satisfied && (path.usesInterfaceType(.wifi) || path.usesInterfaceType(.wiredEthernet))
    }

    func scan() async {
        let store = store
        let snapshot = records
        async let restore: Void = archives.restore()
        let found = await Task.detached(priority: .utility) {
            snapshot.mapValues { store.downloadedCount(for: $0) }
        }.value
        for (key, count) in found where counts[key] == nil && snapshot[key] == records[key] {
            counts[key] = count
        }
        await restore
    }

    func complete(_ key: String) -> Bool {
        guard let record = records[key], record.gallery.pages > 0 else { return false }
        return counts[key] == record.gallery.pages
    }

    func busy(_ key: String) -> Bool { tasks[key] != nil }
    func locked(_ key: String) -> Bool { stopping.contains(key) || deleting.contains(key) }

    static func workers(quality: PictureQuality, requested: Int) -> Int {
        switch quality {
        case .standard: min(8, max(1, requested))
        case .preferred: min(2, max(1, requested))
        case .original: 1
        }
    }

    func run(_ gallery: Gallery, session: Session, preferences: Preferences) {
        let key = gallery.key
        guard !busy(key), !locked(key), !complete(key), gallery.pages > 0 else { return }
        let record = records[key] ?? DownloadRecord(gallery: gallery, quality: preferences.quality)
        if records[key] == nil { records = store.add(record) }
        errors[key] = nil
        if preferences.wifiOnlyDownload {
            guard Self.allowed(monitor.currentPath) else {
                errors[key] = Self.networkMessage
                return
            }
            restricted.insert(key)
        }
        tasks[key] = Task {
            defer {
                stopping.remove(key)
                restricted.remove(key)
                rates[key] = nil
                tasks[key] = nil
            }
            let store = store
            let repository = repository
            let missing = await Task.detached(priority: .utility) { store.missingPages(for: record) }.value
            counts[key] = record.gallery.pages - missing.count
            guard !Task.isCancelled, !missing.isEmpty else { return }
            var lastSample = ProcessInfo.processInfo.systemUptime
            var bytes: Int64 = 0
            do {
                try await withThrowingTaskGroup(of: Int64.self) { group in
                    var pages = missing.makeIterator()
                    func schedule() throws {
                        try Task.checkCancellation()
                        guard let page = pages.next() else { return }
                        group.addTask(priority: .utility) {
                            try Task.checkCancellation()
                            let target = store.pageFileURL(gallery: record.gallery, page: page, quality: record.quality)
                            return try await repository.downloadPageTo(
                                gallery: record.gallery, number: page,
                                quality: record.quality, target: target, session: session,
                                metaMinutes: preferences.metaMinutes)
                        }
                    }
                    // Establish the route on one page first, especially for original-image requests.
                    var primed = false
                    try schedule()
                    while let received = try await group.next() {
                        try Task.checkCancellation()
                        counts[key, default: 0] += 1
                        bytes += received
                        let now = ProcessInfo.processInfo.systemUptime
                        if now - lastSample >= 0.45 {
                            rates[key] = Int64(Double(bytes) / (now - lastSample))
                            bytes = 0
                            lastSample = now
                        }
                        if !primed {
                            let workers = Self.workers(
                                quality: record.quality, requested: preferences.downloadParallelism)
                            for _ in 1..<workers { try schedule() }
                            primed = true
                        }
                        try schedule()
                    }
                }
            } catch {
                if !Task.isCancelled && !error.isCancellationError { errors[key] = error.userMessage }
            }
            // A cancelled worker may already have atomically committed its page to disk.
            await recount(record)
        }
    }

    func recount(_ record: DownloadRecord) async {
        let store = store
        let found = await Task.detached(priority: .utility) { store.downloadedCount(for: record) }.value
        guard records[record.id] == record else { return }
        counts[record.id] = found
        if complete(record.id) { errors[record.id] = nil }
    }

    func readablePage(_ record: DownloadRecord, preferred: Int) async throws -> Int {
        let store = store
        let missing = await Task.detached(priority: .utility) { store.missingPages(for: record) }.value
        guard records[record.id] == record, !deleting.contains(record.id), record.gallery.pages > 0 else {
            throw CatError("找不到这项下载。")
        }
        if !busy(record.id) { counts[record.id] = record.gallery.pages - missing.count }
        var available = IndexSet(integersIn: 1...record.gallery.pages)
        available.subtract(missing)
        guard let start = available.integerLessThanOrEqualTo(max(1, preferred)) ?? available.first else {
            throw CatError("没有可读取的离线页面，请继续下载。")
        }
        return start
    }

    func pause(_ key: String) {
        guard let task = tasks[key] else { return }
        stopping.insert(key)
        task.cancel()
    }

    func pauseAll() {
        for key in tasks.keys { pause(key) }
        archives.cancelResolutions()
    }

    func delete(_ record: DownloadRecord) async {
        let key = record.id
        guard records[key] == record, deleting.insert(key).inserted else { return }
        pause(key)
        await tasks[key]?.value
        let store = store
        await Task.detached { _ = store.remove(record) }.value
        records[key] = nil
        counts[key] = nil
        errors[key] = nil
        deleting.remove(key)
    }

    func startArchive(gallery: Gallery, url: URL, option: ArchiveOption, session: Session, preferences: Preferences)
        throws
    {
        guard session.connected else { throw CatError("请先登录账号。") }
        if preferences.wifiOnlyDownload && !Self.allowed(monitor.currentPath) { throw CatError(Self.networkMessage) }
        try archives.start(
            gallery: gallery, url: url, option: option, session: session, source: repository,
            wifiOnly: preferences.wifiOnlyDownload)
    }
}

// An attempt owns one file and one URLSession task. A late callback from a cancelled
// transfer must never overwrite the result of a new attempt for the same gallery.
struct ArchiveJob: Identifiable, Codable, Equatable, Sendable {
    enum Phase: Codable, Equatable, Sendable {
        case resolving, transferring, saved
        case failed(String)
    }

    let gallery: Gallery
    let variant: String
    let size: String
    let wifiOnly: Bool
    var attempt = UUID()
    var addedAt = Date()
    var phase: Phase = .resolving
    var bytes: Int64 = 0
    var total: Int64 = 0
    var id: String { gallery.key + "_" + variant }
    var kind: String { variant == "org" ? "原图归档" : "重采样归档" }
    var isActive: Bool { phase == .resolving || phase == .transferring }
    var failure: String? { if case .failed(let message) = phase { message } else { nil } }
    var label: String {
        switch phase {
        case .resolving: "正在获取地址"
        case .transferring: total > 0 ? "\(formatBytes(bytes)) / \(formatBytes(total))" : "已下载 \(formatBytes(bytes))"
        case .saved: "已保存 · \(formatBytes(bytes))"
        case .failed: "已停止"
        }
    }
}

private final class ArchiveDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let root: URL
    let update: @Sendable (UUID, Int64, Int64) -> Void
    let finish: @Sendable (UUID, Result<Int64, Error>) -> Void
    // URLSession creates a serial delegate queue.
    private var lastUpdate = [UUID: TimeInterval]()

    init(
        root: URL, update: @escaping @Sendable (UUID, Int64, Int64) -> Void,
        finish: @escaping @Sendable (UUID, Result<Int64, Error>) -> Void
    ) {
        self.root = root
        self.update = update
        self.finish = finish
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (lastUpdate[id] ?? 0) >= 0.25 else { return }
        lastUpdate[id] = now
        update(id, totalBytesWritten, max(0, totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard let id = downloadTask.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        lastUpdate[id] = nil
        finish(
            id,
            Result {
                guard let response = downloadTask.response as? HTTPURLResponse, response.statusCode == 200 else {
                    throw CatError("归档服务器拒绝下载，请重新查询归档。")
                }
                let bytes = try ArchiveTransfers.validatedSize(location)
                // URLSession deletes its temporary file as soon as this callback returns.
                try FileManager.default.moveItem(at: location, to: root.appendingPathComponent(id.uuidString + ".zip"))
                return bytes
            })
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, let id = task.taskDescription.flatMap(UUID.init(uuidString:)) else { return }
        lastUpdate[id] = nil
        finish(id, .failure(error))
    }
}

@MainActor @Observable
final class ArchiveTransfers {
    let root: URL
    private var index: URL { root.appendingPathComponent("index.json") }
    private(set) var jobs: [String: ArchiveJob] = [:]
    private(set) var saveFailure: String?
    private var resolving = [UUID: Task<Void, Never>]()
    private var transfers = [UUID: URLSessionTask]()
    private var background: URLSession?
    private var proxy: String
    // Keep the sidebar badge independent of byte progress callbacks.
    private(set) var active = 0

    init(root: URL, initialProxy: String = "") {
        self.root = root
        self.proxy = initialProxy.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = try? Data(contentsOf: index),
            let decoded = try? JSONDecoder().decode([ArchiveJob].self, from: data)
        else { return }
        for var job in decoded {
            if job.phase == .resolving {
                job.phase = .failed("上次查询已中断，请重新确认费用。")
            } else if job.phase == .saved && !FileManager.default.fileExists(atPath: file(job.attempt).path) {
                job.phase = .failed("归档文件已移走或删除。")
            }
            jobs[job.id] = job
        }
        active = jobs.values.count(where: \.isActive)
    }

    private func file(_ attempt: UUID) -> URL { root.appendingPathComponent(attempt.uuidString + ".zip") }

    func savedURL(_ job: ArchiveJob) -> URL? {
        guard jobs[job.id]?.attempt == job.attempt, job.phase == .saved else { return nil }
        return file(job.attempt)
    }

    func job(for gallery: Gallery, option: ArchiveOption) -> ArchiveJob? {
        jobs[gallery.key + "_" + option.type]
    }

    nonisolated static func validatedSize(_ url: URL) throws -> Int64 {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let length = try file.seekToEnd()
        let invalid = CatError("服务器未返回完整的 ZIP 归档。")
        guard length >= 52 else { throw invalid }
        try file.seek(toOffset: 0)
        guard try file.read(upToCount: 4) == Data([0x50, 0x4B, 3, 4]) else { throw invalid }
        let endWindow = Int(min(65_557, length))
        try file.seek(toOffset: length - UInt64(endWindow))
        let tail = try file.read(upToCount: endWindow) ?? Data()
        let marker = Data([0x50, 0x4B, 5, 6])
        guard let end = tail.range(of: marker, options: .backwards)?.lowerBound, end + 22 <= tail.count,
            end + 22 + Int(tail[end + 20]) + (Int(tail[end + 21]) << 8) == tail.count
        else { throw invalid }
        return Int64(length)
    }

    func updateProxy(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != proxy else { return }
        proxy = trimmed
        background?.finishTasksAndInvalidate()
        background = nil
    }

    private func session() -> URLSession {
        if let background { return background }
        let route = try? NetworkClient.parseProxy(proxy)
        let config: URLSessionConfiguration
        if route == nil, let identifier = Bundle.main.bundleIdentifier, Bundle.main.bundleURL.pathExtension == "app" {
            config = .background(withIdentifier: identifier + ".officialArchives")
            config.isDiscretionary = false
        } else {
            config = .ephemeral
        }
        if let route {
            config.proxyConfigurations = NetworkClient.proxyConfigurations(for: route)
        }
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        let delegate = ArchiveDelegate(root: root) { [weak self] attempt, bytes, total in
            Task { @MainActor in
                guard let self, var job = self.current(attempt) else { return }
                job.bytes = bytes
                job.total = total
                self.jobs[job.id] = job
            }
        } finish: { [weak self] attempt, outcome in
            Task { @MainActor in self?.finished(attempt, outcome: outcome) }
        }
        let created = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        background = created
        return created
    }

    private func current(_ attempt: UUID) -> ArchiveJob? {
        jobs.values.first { $0.attempt == attempt && $0.phase == .transferring }
    }

    func restore() async {
        let pending = jobs.values.filter { $0.phase == .transferring }
        guard !pending.isEmpty, Bundle.main.bundleURL.pathExtension == "app" else { return }
        let tasks = await session().allTasks
        for job in pending {
            let task = tasks.first { $0.taskDescription == job.attempt.uuidString }
            guard current(job.attempt) != nil else {
                task?.cancel()
                continue
            }
            if let task {
                transfers[job.attempt] = task
            } else {
                let outcome = Result { try Self.validatedSize(file(job.attempt)) }
                finished(job.attempt, outcome: outcome)
            }
        }
    }

    func start(
        gallery: Gallery, url: URL, option: ArchiveOption, session auth: Session, source: any DownloadSource,
        wifiOnly: Bool
    ) throws {
        guard url.isCatSite, url.path == "/archiver.php", url.host == galleryAddress(gallery.url)?.host,
            url.queryValue(for: "gid") == gallery.gid, ["org", "res"].contains(option.type)
        else {
            throw CatError("归档地址与当前画廊不匹配。")
        }
        let job = ArchiveJob(gallery: gallery, variant: option.type, size: option.size, wifiOnly: wifiOnly)
        if let previous = jobs[job.id], previous.isActive || previous.phase == .saved { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        jobs[job.id] = job
        persist()
        guard saveFailure == nil else {
            jobs[job.id] = nil
            active = jobs.values.count(where: \.isActive)
            throw CatError("无法保存归档任务，请检查磁盘空间。")
        }
        resolving[job.attempt] = Task {
            defer { resolving[job.attempt] = nil }
            do {
                try Task.checkCancellation()
                let direct = try await source.resolveArchiveDownloadURL(optionsURL: url, option: option, session: auth)
                try Task.checkCancellation()
                guard HTMLParser.safeImage(base: url, value: direct.absoluteString) != nil else {
                    throw CatError("归档下载链接无效。")
                }
                var request = URLRequest(url: direct)
                request.allowsCellularAccess = !wifiOnly
                request.setValue(NetworkClient.userAgent, forHTTPHeaderField: "User-Agent")
                if direct.host == url.host, let cookie = auth.cookieHeader(for: direct) {
                    request.setValue(cookie, forHTTPHeaderField: "Cookie")
                }
                let task = session().downloadTask(with: request)
                task.taskDescription = job.attempt.uuidString
                transfers[job.attempt] = task
                jobs[job.id]?.phase = .transferring
                persist()
                task.resume()
            } catch {
                guard !Task.isCancelled, jobs[job.id]?.attempt == job.attempt else { return }
                jobs[job.id]?.phase = .failed(error.userMessage)
                persist()
            }
        }
    }

    func finished(_ attempt: UUID, outcome: Result<Int64, Error>) {
        transfers[attempt] = nil
        guard var job = current(attempt) else {
            if case .success = outcome, !jobs.values.contains(where: { $0.attempt == attempt && $0.phase == .saved }) {
                try? FileManager.default.removeItem(at: file(attempt))
            }
            return
        }
        switch outcome {
        case .success(let size):
            job.bytes = size
            job.total = size
            job.phase = .saved
        case .failure(let error):
            job.phase = .failed(error.userMessage)
        }
        jobs[job.id] = job
        persist()
    }

    private func stop(_ job: ArchiveJob) {
        resolving[job.attempt]?.cancel()
        transfers.removeValue(forKey: job.attempt)?.cancel()
    }

    func cancel(_ job: ArchiveJob) {
        guard let current = jobs[job.id], current.attempt == job.attempt, current.isActive else { return }
        cancel([current])
    }

    private func cancel(_ pending: [ArchiveJob], reason: String = "下载已取消。") {
        guard !pending.isEmpty else { return }
        for job in pending {
            stop(job)
            jobs[job.id]?.phase = .failed(reason)
        }
        persist()
    }

    func cancelResolutions() {
        cancel(jobs.values.filter { $0.phase == .resolving })
    }

    func stopRestricted() {
        cancel(jobs.values.filter { $0.wifiOnly && $0.isActive }, reason: "已离开 Wi-Fi 或有线网络，归档已停止。")
    }

    func remove(_ job: ArchiveJob) throws {
        guard jobs[job.id]?.attempt == job.attempt else { return }
        let target = file(job.attempt)
        if FileManager.default.fileExists(atPath: target.path) { try FileManager.default.removeItem(at: target) }
        stop(job)
        jobs[job.id] = nil
        persist()
    }

    private func persist() {
        let count = jobs.values.count(where: \.isActive)
        if count != active { active = count }
        do {
            try JSONEncoder().encode(Array(jobs.values)).write(to: index, options: .atomic)
            saveFailure = nil
        } catch { saveFailure = "无法保存归档进度，请检查磁盘空间。" }
    }
}

/// Leave space for the archive kind, page number and extension on UTF-8 file systems.
func macExportStem(_ title: String) -> String {
    var stem = safeFileName(title)
    while stem.decomposedStringWithCanonicalMapping.utf8.count > 220 { stem.removeLast() }
    return stem.isEmpty ? "CatViewer" : stem
}

private protocol DownloadListEntry {
    var gallery: Gallery { get }
    associatedtype Timestamp: Comparable
    var addedAt: Timestamp { get }
}
extension DownloadRecord: DownloadListEntry {}
extension ArchiveJob: DownloadListEntry {}

struct DownloadsView: View {
    @Environment(MacModel.self) private var model
    @Environment(\.openWindow) private var open
    @State private var pending: DownloadRecord?
    @State private var removingArchive: ArchiveJob?
    @State private var selectingArchive: Gallery?
    @State private var exporting: String?
    let query: String
    let onDetail: (Gallery) -> Void

    private var queue: Downloads { model.queue }
    private func matching<Item: DownloadListEntry>(_ items: Dictionary<String, Item>.Values) -> [Item] {
        items.filter { query.isEmpty || $0.gallery.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.addedAt > $1.addedAt }
    }

    var body: some View {
        let pages = matching(queue.records.values)
        let zips = matching(queue.archives.jobs.values)
        let completed = pages.count { queue.complete($0.id) } + zips.count { $0.phase == .saved }
        let active = pages.count { queue.busy($0.id) } + zips.count(where: \.isActive)
        List {
            if let message = queue.archives.saveFailure { Label(message, systemImage: "exclamationmark.triangle") }
            if !zips.isEmpty {
                Section("官方归档") { ForEach(zips) { archiveRow($0) } }
            }
            if !pages.isEmpty {
                Section("离线画廊") { ForEach(pages) { galleryRow($0) } }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !zips.isEmpty || !pages.isEmpty {
                Text("下载中 \(active) · 已完成 \(completed) · 共 \(zips.count + pages.count) 项")
                    .monospacedDigit().foregroundStyle(.secondary)
                    .padding(8).frame(maxWidth: .infinity).background(.bar)
            }
        }
        .overlay {
            if zips.isEmpty && pages.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView(
                        "没有下载项目", systemImage: "arrow.down.circle",
                        description: Text("在画廊详情中选择离线下载或官方归档。"))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .alert(
            "移除离线文件？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { item in
            Button("移除", role: .destructive) { Task { await queue.delete(item) } }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text(item.gallery.title)
        }
        .alert(
            "移除官方归档？",
            isPresented: Binding(get: { removingArchive != nil }, set: { if !$0 { removingArchive = nil } }),
            presenting: removingArchive
        ) { item in
            Button("移除", role: .destructive) {
                do { try queue.archives.remove(item) } catch { model.message = error.localizedDescription }
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("将停止「\(item.gallery.title)」的\(item.kind)下载，并删除本机归档文件和记录。")
        }
        .sheet(item: $selectingArchive) { ArchiveSheet(gallery: $0, archiveURL: nil) }
    }

    private func galleryRow(_ record: DownloadRecord) -> some View {
        let g = record.gallery
        let done = queue.complete(g.key)
        let count = queue.counts[g.key] ?? 0
        let busy = queue.busy(g.key)
        let locked = queue.locked(g.key)
        let issue = queue.errors[g.key]
        let status = done ? "已完成" : (busy ? "下载中" : (issue == nil ? "已暂停" : "未完成"))
        let rate = formatTransferRate(queue.rates[g.key] ?? 0)
        return HStack(spacing: 12) {
            Cover(gallery: g, pixels: 160, localOnly: true).frame(width: 52, height: 70)
                .id(count > 0)
            VStack(alignment: .leading, spacing: 5) {
                Text(g.title).font(.headline).lineLimit(2).help(g.title)
                ProgressView(value: Double(count), total: Double(max(1, g.pages)))
                Text(
                    [status, record.quality.label, "\(count) / \(g.pages) 页", rate]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                )
                .monospacedDigit().foregroundStyle(.secondary)
                if let issue {
                    Text(issue).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button("查询官方归档") { selectingArchive = g }.buttonStyle(.link)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Button("阅读") {
                Task {
                    do {
                        let page = try await queue.readablePage(record, preferred: model.entries[g.key]?.page ?? 1)
                        open(value: Book.gallery(g, offline: true, start: page))
                    } catch { model.message = error.userMessage }
                }
            }.disabled(count == 0 || locked)
            if !done {
                Button(busy ? "暂停" : (issue == nil ? "继续" : "重试")) {
                    if busy { queue.pause(g.key) } else { model.enqueue(g) }
                }.disabled(locked)
            }
            if exporting == g.key { ProgressView().controlSize(.small) }
            Menu {
                Button("查看画廊详情") { onDetail(g) }
                Button("官方归档…") { selectingArchive = g }
                Divider()
                ForEach(["cbz", "zip"], id: \.self) { ext in
                    Button("导出 \(ext.uppercased())…") { export(record, ext: ext) }
                        .disabled(!done || exporting != nil || locked)
                }
                Button("在访达中显示") {
                    NSWorkspace.shared.activateFileViewerSelecting([
                        model.files.offlineRoot.appendingPathComponent(g.key)
                    ])
                }.disabled(count == 0)
                Divider()
                Button("移除下载…", role: .destructive) { pending = record }.disabled(locked || exporting == g.key)
            } label: {
                Label("更多下载操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
            }.menuStyle(.borderlessButton).fixedSize()
        }.padding(.vertical, 8)
    }

    private func archiveRow(_ job: ArchiveJob) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.zipper").font(.title).foregroundStyle(.secondary).frame(width: 52)
            VStack(alignment: .leading, spacing: 5) {
                Text(job.gallery.title).font(.headline).lineLimit(2)
                ArchiveStatus(job: job)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let url = queue.archives.savedURL(job) {
                Button("阅读") { open(value: Book.file(url)) }
                Menu {
                    Button("另存为…") { saveArchive(job, source: url) }.disabled(exporting != nil)
                    ShareLink(item: url)
                    Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                } label: {
                    Label("归档操作", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
                }.menuStyle(.borderlessButton).fixedSize()
                if exporting == job.id { ProgressView().controlSize(.small) }
            } else if job.isActive {
                Button("取消下载") { queue.archives.cancel(job) }
            } else {
                Button("重新查询…") { selectingArchive = job.gallery }
            }
            Button("移除归档…", systemImage: "trash", role: .destructive) { removingArchive = job }
                .labelStyle(.iconOnly).help("移除归档").disabled(exporting == job.id)
        }.padding(.vertical, 8)
    }

    private func saveArchive(_ job: ArchiveJob, source: URL) {
        save(id: job.id, name: "\(macExportStem(job.gallery.title))-\(job.kind).zip", source: source)
    }

    private func export(_ record: DownloadRecord, ext: String) {
        save(id: record.id, name: "\(macExportStem(record.gallery.title)).\(ext)", record: record)
    }

    private func save(id: String, name: String, source: URL? = nil, record: DownloadRecord? = nil) {
        guard exporting == nil else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        let ext = (name as NSString).pathExtension
        if let type = UTType(filenameExtension: ext) { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        exporting = id
        Task {
            defer { exporting = nil }
            do {
                let file: URL
                if let source {
                    file = source
                } else if let record {
                    file = try await model.repository.exportOfflineArchive(record: record, fileExtension: ext)
                } else {
                    return
                }
                try await Task.detached(priority: .utility) {
                    defer { if source == nil { try? FileManager.default.removeItem(at: file) } }
                    try Self.saveExport(source: file, destination: destination)
                }.value
            } catch {
                if let record { await queue.recount(record) }
                model.message = "导出失败。\(error.localizedDescription)"
            }
        }
    }

    nonisolated static func saveExport(source: URL, destination: URL) throws {
        // Copy on disk, including across volumes. Never truncate the old file on a failed export.
        let fm = FileManager.default
        let scratch = try fm.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
        defer { try? fm.removeItem(at: scratch) }
        let staged = scratch.appendingPathComponent(destination.lastPathComponent)
        try fm.copyItem(at: source, to: staged)
        if fm.fileExists(atPath: destination.path) {
            _ = try fm.replaceItemAt(destination, withItemAt: staged)
        } else {
            try fm.moveItem(at: staged, to: destination)
        }
    }
}

private struct ArchiveStatus: View {
    let job: ArchiveJob
    var body: some View {
        HStack {
            if job.isActive && job.total == 0 { ProgressView().controlSize(.small) }
            Text([job.kind, job.total == 0 ? job.size : "", job.label].filter { !$0.isEmpty }.joined(separator: " · "))
                .monospacedDigit().foregroundStyle(.secondary)
        }
        if job.isActive && job.total > 0 {
            ProgressView(value: Double(min(job.bytes, job.total)), total: Double(job.total))
        }
        if let failure = job.failure {
            Label(failure, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ArchiveSheet: View {
    @Environment(MacModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let gallery: Gallery
    let archiveURL: URL?
    @State private var options: ArchiveOptions?
    @State private var pending: ArchiveOption?
    @State private var issue: String?
    @State private var revision = 0
    @State private var verifiedSession: Session?
    private var jobs: ArchiveTransfers { model.queue.archives }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("官方归档", systemImage: "archivebox").font(.title2.bold())
            Text(gallery.title).font(.headline).lineLimit(3)
            if let options {
                if !options.balance.isEmpty {
                    LabeledContent(
                        "账号余额",
                        value: options.balance.replacingOccurrences(
                            of: "Current funds:", with: "",
                            options: .caseInsensitive
                        ).trimmingCharacters(in: .whitespaces)
                    )
                    .monospacedDigit().foregroundStyle(.secondary)
                }
                ForEach(options.options) { option in
                    Divider()
                    optionRow(option)
                }
                Text("关闭此窗口后，仍可在「下载」中查看进度、打开或分享归档。")
                    .font(.callout).foregroundStyle(.secondary)
            } else if issue == nil {
                ProgressView("正在查询大小和费用…").controlSize(.small)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if issue != nil { Button("重新查询") { revision += 1 } }
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(width: 410, alignment: .leading).padding(22)
        .task(id: "\(model.networkRevision)-\(revision)") { await query() }
        .alert(
            "确认下载归档？", isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
            presenting: pending
        ) { option in
            Button("取消", role: .cancel) {}
            Button("确认下载") {
                guard let options, let verifiedSession, verifiedSession == model.session else {
                    issue = "账号已更改，请重新查询。"
                    return
                }
                do {
                    try model.queue.startArchive(
                        gallery: gallery, url: options.url, option: option,
                        session: verifiedSession, preferences: model.preferences)
                    issue = nil
                } catch { issue = error.userMessage }
            }
        } message: { option in
            Text("「\(gallery.title)」的\(kind(option)) · \(option.cost)。提交后取消下载可能仍会产生费用。")
        }
    }

    private func kind(_ option: ArchiveOption) -> String { option.type == "org" ? "原图归档" : "重采样归档" }

    private func optionRow(_ option: ArchiveOption) -> some View {
        let job = jobs.job(for: gallery, option: option)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                if let job {
                    ArchiveStatus(job: job)
                } else {
                    Text(kind(option)).font(.headline)
                }
                if job?.isActive != true && job?.phase != .saved {
                    Text([option.size, option.cost].filter { !$0.isEmpty }.joined(separator: " · "))
                        .monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let job, let url = jobs.savedURL(job) {
                Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            } else if let job, job.isActive {
                Button("取消下载") { jobs.cancel(job) }
            } else {
                Button("下载…") { pending = option }.accessibilityLabel("下载\(kind(option))")
            }
        }
    }

    private func query() async {
        options = nil
        pending = nil
        issue = nil
        verifiedSession = nil
        do {
            guard model.session.connected else { throw CatError("请先登录账号。") }
            try await model.prepareAccess(to: gallery)
            try Task.checkCancellation()
            let user = model.session
            var endpoint = revision == 0 ? archiveURL : nil
            if endpoint == nil {
                endpoint = try await model.repository.detail(
                    gallery: gallery, session: user,
                    metaMinutes: model.preferences.metaMinutes, fresh: true
                ).archive
            }
            guard let endpoint else { throw CatError("此画廊没有可用的官方归档。") }
            try Task.checkCancellation()
            let result = try await model.repository.archiveOptions(url: endpoint, session: user)
            try Task.checkCancellation()
            guard user == model.session else { throw CatError("账号已更改，请重新查询。") }
            verifiedSession = user
            options = result
        } catch {
            if !Task.isCancelled { issue = error.userMessage }
        }
    }
}
