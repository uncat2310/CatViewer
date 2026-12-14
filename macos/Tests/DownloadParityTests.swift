import XCTest

@testable import CatViewer

private actor OfflineDownloadFixture: DownloadSource {
    private(set) var requests: [Int] = []
    private(set) var qualities: [PictureQuality] = []
    private var failOnceOn: Int?
    private let delay: Duration

    init(failOnceOn: Int? = nil, delay: Duration = .zero) {
        self.failOnceOn = failOnceOn
        self.delay = delay
    }

    func downloadPageTo(
        gallery: Gallery, number: Int, quality: PictureQuality, target: URL, session: Session, metaMinutes: Int
    ) async throws -> Int64 {
        requests.append(number)
        qualities.append(quality)
        try await Task.sleep(for: delay)
        if number == failOnceOn {
            failOnceOn = nil
            throw CatError("模拟离线")
        }
        try FileManager.default.createDirectory(
            at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = Data([UInt8(number)])
        try data.write(to: target, options: .atomic)
        return Int64(data.count)
    }

    func resolveArchiveDownloadURL(optionsURL: URL, option: ArchiveOption, session: Session) async throws -> URL {
        try await Task.sleep(for: delay)
        throw CatError("模拟归档查询失败")
    }
}

final class DownloadParityTests: XCTestCase {
    private var directory: URL!
    private let gallery = Gallery(url: "https://e-hentai.org/g/123/0123456789/", title: "测试", pages: 5)
    private let options = URL(string: "https://e-hentai.org/archiver.php?gid=123&token=0123456789")!
    private let original = ArchiveOption(
        type: "org", description: "Download Original Archive", size: "1 MB", cost: "100 GP")

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    @MainActor
    private func waitForIdle(_ queue: Downloads) async throws {
        for _ in 0..<200 where queue.active > 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(queue.active, 0)
    }

    @MainActor
    func testConcurrencyLimitsMatchMobile() {
        XCTAssertEqual(Downloads.workers(quality: .standard, requested: 0), 1)
        XCTAssertEqual(Downloads.workers(quality: .standard, requested: 99), 8)
        XCTAssertEqual(Downloads.workers(quality: .preferred, requested: 6), 2)
        XCTAssertEqual(Downloads.workers(quality: .original, requested: 6), 1)
    }

    @MainActor
    func testFailedDownloadResumesOnlyMissingPagesInItsOriginalQuality() async throws {
        let source = OfflineDownloadFixture(failOnceOn: 3)
        let queue = Downloads(store: DownloadStore(directory: directory), repository: source)
        var preferences = Preferences()
        preferences.quality = .original
        queue.run(gallery, session: Session(), preferences: preferences)
        queue.run(gallery, session: Session(), preferences: preferences)
        try await waitForIdle(queue)
        XCTAssertEqual(queue.counts[gallery.key], 2)
        XCTAssertEqual(queue.errors[gallery.key], "模拟离线")
        let restored = Downloads(store: DownloadStore(directory: directory), repository: source)
        await restored.scan()
        XCTAssertEqual(restored.counts[gallery.key], 2)
        restored.run(gallery, session: Session(), preferences: Preferences())
        try await waitForIdle(restored)
        XCTAssertTrue(restored.complete(gallery.key))
        XCTAssertNil(restored.errors[gallery.key])
        let requests = await source.requests
        let qualities = await source.qualities
        XCTAssertEqual(requests, [1, 2, 3, 3, 4, 5])
        XCTAssertEqual(Set(qualities), [.original])
    }

    @MainActor
    func testDeleteWaitsForWorkersAndDoesNotEraseReplacement() async throws {
        let queue = Downloads(
            store: DownloadStore(directory: directory), repository: OfflineDownloadFixture(delay: .seconds(5)))
        queue.run(gallery, session: Session(), preferences: Preferences())
        let old = try XCTUnwrap(queue.records[gallery.key])
        queue.pause(gallery.key)
        XCTAssertTrue(queue.locked(gallery.key))
        await queue.delete(old)
        XCTAssertFalse(queue.busy(gallery.key))
        XCTAssertNil(queue.records[gallery.key])
        XCTAssertTrue(DownloadStore(directory: directory).snapshot().isEmpty)
        queue.run(gallery, session: Session(), preferences: Preferences())
        let replacement = try XCTUnwrap(queue.records[gallery.key])
        await queue.delete(old)
        XCTAssertEqual(queue.records[gallery.key], replacement)
        await queue.delete(replacement)
    }

    @MainActor
    func testPartialOfflineReadingAndMissingFiles() async throws {
        let store = DownloadStore(directory: directory)
        let record = DownloadRecord(gallery: gallery, quality: .preferred)
        store.add(record)
        let queue = Downloads(store: store, repository: OfflineDownloadFixture())
        for number in [2, 4] {
            let file = store.pageFileURL(gallery: gallery, page: number, quality: record.quality)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data([1]).write(to: file)
        }
        let first = try await queue.readablePage(record, preferred: 1)
        let resume = try await queue.readablePage(record, preferred: 5)
        XCTAssertEqual(first, 2)
        XCTAssertEqual(resume, 4)
        XCTAssertEqual(queue.counts[gallery.key], 2)
        try FileManager.default.removeItem(at: store.offlineRoot)
        do {
            _ = try await queue.readablePage(record, preferred: 1)
            XCTFail("Missing pages should not open")
        } catch { XCTAssertEqual(queue.counts[gallery.key], 0) }
    }

    @MainActor
    func testArchiveRejectsCrossSiteAndCancelledCallbacks() async throws {
        let manager = ArchiveTransfers(root: directory)
        let source = OfflineDownloadFixture(delay: .seconds(5))
        let other = try XCTUnwrap(URL(string: "https://exhentai.org/archiver.php?gid=123"))
        XCTAssertThrowsError(
            try manager.start(
                gallery: gallery, url: other, option: original, session: Session(),
                source: source, wifiOnly: false))
        func begin() throws {
            try manager.start(
                gallery: gallery, url: options, option: original, session: Session(), source: source, wifiOnly: true)
        }
        try begin()
        let old = try XCTUnwrap(manager.job(for: gallery, option: original))
        try begin()
        XCTAssertEqual(manager.job(for: gallery, option: original)?.attempt, old.attempt)
        manager.stopRestricted()
        XCTAssertEqual(manager.active, 0)
        try begin()
        let replacement = try XCTUnwrap(manager.job(for: gallery, option: original))
        XCTAssertNotEqual(replacement.attempt, old.attempt)
        let stale = directory.appendingPathComponent(old.attempt.uuidString + ".zip")
        try Data([1]).write(to: stale)
        manager.finished(old.attempt, outcome: .success(1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stale.path))
        manager.cancel(old)
        try manager.remove(old)
        XCTAssertEqual(manager.job(for: gallery, option: original), replacement)
        manager.cancelResolutions()
        XCTAssertEqual(manager.active, 0)
    }

    @MainActor
    func testArchivePersistsAndReconcilesMovedFilesWithoutRetryingPurchases() throws {
        let pending = ArchiveJob(gallery: gallery, variant: "res", size: "1 MB", wifiOnly: false)
        var job = ArchiveJob(gallery: gallery, variant: "org", size: "1 MB", wifiOnly: false)
        job.phase = .transferring
        let zip = directory.appendingPathComponent(job.attempt.uuidString + ".zip")
        let image = directory.appendingPathComponent("1.png")
        try Data([42]).write(to: image)
        try ZipWriter.write(entries: [.init(filename: "1.png", fileURL: image)], to: zip)
        let size = try ArchiveTransfers.validatedSize(zip)
        let index = directory.appendingPathComponent("index.json")
        try JSONEncoder().encode([job, pending]).write(to: index)
        let queue = ArchiveTransfers(root: directory)
        XCTAssertNotNil(queue.jobs[pending.id]?.failure)
        XCTAssertEqual(queue.active, 1)
        queue.finished(job.attempt, outcome: .success(size))
        let saved = ArchiveTransfers(root: directory)
        let item = try XCTUnwrap(saved.jobs[job.id])
        XCTAssertEqual(saved.savedURL(item), zip)
        XCTAssertEqual(item.phase, .saved)
        XCTAssertEqual(item.total, size)
        try FileManager.default.removeItem(at: zip)
        XCTAssertNotNil(ArchiveTransfers(root: directory).jobs[job.id]?.failure)
    }

    func testExportStemLeavesSpaceForArchiveNamesAndExtensions() {
        for title in [String(repeating: "画廊", count: 63), String(repeating: "👨‍👩‍👦", count: 100), "é/🍀:?."] {
            let stem = macExportStem(title)
            XCTAssertFalse(stem.contains("/"))
            XCTAssertFalse(stem.contains(":"))
            XCTAssertFalse(stem.isEmpty)
            XCTAssertLessThanOrEqual("\(stem)-重采样归档.zip".decomposedStringWithCanonicalMapping.utf8.count, 255)
        }
    }

    func testInvalidArchiveAndAtomicExportReplacement() throws {
        let source = directory.appendingPathComponent("source.zip")
        let destination = directory.appendingPathComponent("saved.cbz")
        try Data(repeating: 42, count: 1024).write(to: source)
        XCTAssertThrowsError(try ArchiveTransfers.validatedSize(source))
        try DownloadsView.saveExport(source: source, destination: destination)
        try Data([0x50, 0x4B, 3, 4] + Array(repeating: UInt8(0), count: 128)).write(to: source)
        XCTAssertThrowsError(try ArchiveTransfers.validatedSize(source))
        try DownloadsView.saveExport(source: source, destination: destination)
        let expected = try Data(contentsOf: source)
        XCTAssertEqual(try Data(contentsOf: destination), expected)
        try FileManager.default.removeItem(at: source)
        XCTAssertThrowsError(try DownloadsView.saveExport(source: source, destination: destination))
        XCTAssertEqual(try Data(contentsOf: destination), expected)
    }
}
