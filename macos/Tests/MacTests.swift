import AppKit
import SwiftUI
import XCTest

@testable import CatViewer

final class MacTests: XCTestCase {
    private var directory: URL!
    private let pixel = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    private let gallery = Gallery(url: "https://e-hentai.org/g/123/abcdef1212/", title: "Test", pages: 5)

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    private struct SchemeProbe: View {
        @Environment(\.colorScheme) var scheme
        let record: (ColorScheme) -> Void

        var body: some View {
            Text("外观").foregroundStyle(.primary)
                .onChange(of: scheme, initial: true) { _, value in record(value) }
        }
    }

    @MainActor
    func testAppearanceStaysInSyncAcrossWindowsWhenReturningToSystem() async throws {
        let previous = NSApp.appearance
        let suite = "CatViewer.Appearance.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            NSApp.appearance = previous
            defaults.removePersistentDomain(forName: suite)
        }
        NSApp.appearance = nil
        let system = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
        let store = PreferencesStore(defaults: defaults)
        var saved = Preferences()
        saved.appearance = .dark
        store.save(saved)
        let model = MacModel(defaults: store)
        XCTAssertEqual(NSApp.appearance?.name, .darkAqua)
        var observed = [Int: ColorScheme]()
        let windows = (0..<3).map { index in
            let w = NSWindow(
                contentRect: NSRect(x: -3000, y: 0, width: 220, height: 90),
                styleMask: [.titled], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = NSHostingView(rootView: SchemeProbe { observed[index] = $0 })
            w.orderBack(nil)
            return w
        }
        defer { for window in windows { window.close() } }
        for mode in [Appearance.dark, .system, .light, .system, .dark, .system] {
            model.preferences.appearance = mode
            let target: NSAppearance.Name? = mode == .system ? system : mode == .light ? .aqua : .darkAqua
            let swiftUI: ColorScheme = target == .darkAqua ? .dark : .light
            for _ in 0..<50 {
                if observed.count == windows.count && observed.values.allSatisfy({ $0 == swiftUI }) { break }
                try await Task.sleep(for: .milliseconds(10))
            }
            if mode == .system { XCTAssertNil(NSApp.appearance) }
            XCTAssertEqual(store.load().appearance, mode)
            for (index, window) in windows.enumerated() {
                XCTAssertEqual(window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]), target)
                XCTAssertEqual(observed[index], swiftUI)
            }
        }
        model.preferences.appearance = .dark
        model.preferences = model.preferences.resettingRecommended()
        XCTAssertNil(NSApp.appearance)
    }

    @MainActor
    func testSettingsSizeFollowsSelectedPane() async throws {
        let model = MacModel()
        let host = NSHostingView(rootView: MacSettings().environment(model))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 480, height: 300),
            styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        var heights: [CGFloat] = []
        for pane in [SettingsPane.reading, .account, .network, .account, .general] {
            model.settingsPane = pane
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertEqual(host.fittingSize.width, 480, accuracy: 1)
            heights.append(host.fittingSize.height)
        }
        XCTAssertLessThan(heights[1], heights[0])
        XCTAssertLessThan(heights[1], heights[2])
        XCTAssertEqual(heights[1], heights[3], accuracy: 1)
        XCTAssertGreaterThan(heights[1], 100)
        XCTAssertGreaterThan(heights[4], 200)
    }

    @MainActor
    func testAccountButtonAcceptsClicksAcrossEntireRow() async throws {
        var taps = 0
        let host = NSHostingView(rootView: AccountButton(connected: false) { taps += 1 }.frame(width: 168, height: 44))
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 168, height: 44),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(180))
        for (index, point) in [
            NSPoint(x: 16, y: 22), NSPoint(x: 51, y: 22), NSPoint(x: 112, y: 22),
            NSPoint(x: 110, y: 4), NSPoint(x: 152, y: 22),
        ].enumerated() {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: point, modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil,
                        eventNumber: index, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(120))
            XCTAssertEqual(taps, index + 1, "Click at \(point)")
        }
    }

    func testPageTurnGeometryAndBounds() {
        let first = TurnGeometry(slot: 0, count: 3, width: 800)
        XCTAssertEqual(first.direction(distance: 200, projected: 250), 0)
        let middle = TurnGeometry(slot: 1, count: 3, width: 800)
        XCTAssertEqual(middle.direction(distance: -4, projected: -250), 0)
        XCTAssertEqual(middle.direction(distance: -50, projected: 200), 0)
        XCTAssertEqual(middle.direction(distance: -35, projected: -150), 1)
        XCTAssertEqual(middle.direction(distance: 200, projected: 260), -1)
        XCTAssertEqual(middle.direction(distance: -310, projected: 220), 0)
        XCTAssertEqual(middle.direction(distance: -1000, projected: -800), 1)
        let last = TurnGeometry(slot: 2, count: 3, width: 800)
        XCTAssertEqual(last.direction(distance: -200, projected: -320), 0)
    }

    @MainActor
    func testPageCacheAndRapidTurns() async throws {
        for i in 1...15 { try pixel.write(to: directory.appendingPathComponent("\(i).png")) }
        defer { UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(directory.path)) }
        let local = try LocalBook(url: directory)
        let reader = Reading(.file(directory), model: MacModel(), local: local)
        let image = try await reader.localImages.load(1, from: local, pixels: 2048, urgent: false)
        let reused = try await reader.localImages.load(1, from: local, pixels: 1024, urgent: true)
        XCTAssertTrue(image === reused)
        reader.mode = .rightToLeft
        for _ in 0..<7 { reader.arrow(-1) }
        XCTAssertEqual(reader.page, 15)
        XCTAssertTrue(reader.animateTurn)
        for _ in 0..<7 { reader.arrow(1) }
        XCTAssertEqual(reader.page, 1)
        reader.go(9)
        XCTAssertFalse(reader.animateTurn)
        reader.controls = false
        reader.tap(at: 0.5)
        XCTAssertTrue(reader.controls)
        XCTAssertEqual(reader.page, 9)
        reader.scale(2)
        XCTAssertFalse(reader.fitsWindow)
    }

    @MainActor
    func testMouseDragAndRestoringToolbar() async throws {
        for i in 1...4 { try pixel.write(to: directory.appendingPathComponent("\(i).png")) }
        defer { UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(directory.path)) }
        let reader = Reading(.file(directory), model: MacModel(), local: try LocalBook(url: directory))
        reader.mode = .single
        reader.fit = .screen
        reader.go(1)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 800, height: 560),
            styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: ReaderView(reader: reader).frame(width: 800, height: 560))
        window.orderBack(nil)
        defer { window.close() }
        func mouse(_ type: NSEvent.EventType, _ x: CGFloat) async throws {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 280), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(70))
        }
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertNotNil(reader.localImages.cached(2))
        try await mouse(.leftMouseDown, 520)
        try await mouse(.leftMouseDragged, 465)
        try await mouse(.leftMouseDragged, 210)
        try await mouse(.leftMouseUp, 210)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reader.page, 2)
        reader.controls = false
        try await Task.sleep(for: .milliseconds(350))
        try await mouse(.leftMouseDown, 400)
        try await mouse(.leftMouseUp, 400)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertTrue(reader.controls)
        XCTAssertEqual(reader.page, 2)
    }

    func testNaturalFileOrderAndHiddenFiles() throws {
        for name in ["10.PNG", ".hidden.png", "2.png", "1.png", "readme.txt"] {
            try pixel.write(to: directory.appendingPathComponent(name))
        }
        let book = try LocalBook(url: directory)
        XCTAssertEqual(book.names, ["1.png", "2.png", "10.PNG"])
        XCTAssertEqual(try book.image(2, pixels: 100).size.width, 1)
        XCTAssertThrowsError(try book.image(0, pixels: 100))
        XCTAssertThrowsError(try book.image(4, pixels: 100))
    }

    func testDeflatedArchive() throws {
        let data = try XCTUnwrap(
            Data(
                base64Encoded:
                    "UEsDBBQAAAAIALRyjl0zMwpxPwAAAEQAAAAFAAAAMS5wbmfrDPBz5+WS4mJgYOD19HAJAtKMIMzBAiS3yvAwASluTxfHkIpbySk/+BkYWRkZ1SUepwGFGTxd/VzWOSU0AQBQSwECFAAUAAAACAC0co5dMzMKcT8AAABEAAAABQAAAAAAAAAAAAAAgAEAAAAAMS5wbmdQSwUGAAAAAAEAAQAzAAAAYgAAAAAA"
            ))
        let file = directory.appendingPathComponent("zip.cbz")
        try data.write(to: file)
        let book = try LocalBook(url: file)
        XCTAssertEqual(book.count, 1)
        XCTAssertEqual(try book.image(1, pixels: 200).size.height, 1)
        XCTAssertEqual(try book.data(1).0, pixel)
        XCTAssertEqual(try book.data(1).1, "png")
    }

    func testArchiveRoundTripAndCRC() throws {
        let png = directory.appendingPathComponent("one.png")
        try pixel.write(to: png)
        let url = directory.appendingPathComponent("book.cbz")
        try ZipWriter.write(
            entries: ["../escape.png", "folder/10.png", "__MACOSX/file.png", "folder/2.png"].map {
                ZipWriter.EntryInput(filename: $0, fileURL: png)
            }, to: url)
        let book = try LocalBook(url: url)
        XCTAssertEqual(book.names, ["folder/2.png", "folder/10.png"])
        XCTAssertNoThrow(try book.image(1, pixels: 800))
        var corrupt = try Data(contentsOf: url)
        for index in corrupt.indices where corrupt[index] == 137 { corrupt[index] ^= 1 }
        try corrupt.write(to: url)
        XCTAssertThrowsError(try book.image(1, pixels: 800))
    }

    func testTruncatedArchivesAndEmptyFolder() throws {
        XCTAssertThrowsError(try LocalBook(url: directory))
        let url = directory.appendingPathComponent("bad.zip")
        for length in [0, 1, 21, 22, 64, 1024] {
            try Data(repeating: 255, count: length).write(to: url)
            XCTAssertThrowsError(try LocalBook(url: url))
        }
    }

    func testNavigationRoundTrips() throws {
        for offline in [true, false] {
            let book = Book.gallery(gallery, offline: offline, start: 4)
            XCTAssertEqual(try JSONDecoder().decode(Book.self, from: JSONEncoder().encode(book)), book)
        }
    }

    func testSpreadsAreBoundedAndReversible() {
        for mode in ReadingMode.allCases {
            for count in 1...80 {
                for page in 1...count {
                    let slot = readerVisualSlot(forPage: page, totalPages: count, mode: mode)
                    let spread = readerSpread(atVisualSlot: slot, totalPages: count, mode: mode)
                    XCTAssertTrue(spread.visualPages.contains(page))
                    XCTAssertEqual(spread.visualPages.first, mode.isRTL ? spread.lastPage : spread.firstPage)
                    XCTAssertLessThanOrEqual(spread.lastPage, count)
                }
            }
        }
    }

    @MainActor
    func testWindowIndependenceZoomAndResume() throws {
        for i in 1...5 { try pixel.write(to: directory.appendingPathComponent("\(i).png")) }
        let model = MacModel()
        let local = try LocalBook(url: directory)
        let key = "page." + sha256Hex(directory.path)
        defer { UserDefaults.standard.removeObject(forKey: key) }
        let first = Reading(.file(directory), model: model, local: local)
        let second = Reading(.file(directory), model: model, local: local)
        first.mode = .rightToLeft
        first.arrow(-1)
        XCTAssertEqual(first.page, 3)
        XCTAssertEqual(first.spread.visualPages, [4, 3])
        first.step(1)
        first.step(1)
        XCTAssertEqual(first.spread.visualPages, [5])
        XCTAssertEqual(second.page, 1)
        first.scale(100)
        XCTAssertEqual(first.zoom, 6)
        XCTAssertEqual(second.zoom, 1)
        XCTAssertEqual(Reading(.file(directory), model: model, local: local).page, 5)
    }

    @MainActor
    func testContinuousReaderPreservesJumpWhileImagesLoad() async throws {
        for number in 1...8 {
            try pixel.write(to: directory.appendingPathComponent("\(number).png"))
        }
        defer { UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(directory.path)) }
        let reader = Reading(.file(directory), model: MacModel(), local: try LocalBook(url: directory))
        reader.mode = .scroll
        reader.go(3)
        let rect = NSRect(x: -3000, y: 0, width: 460, height: 470)
        let window = NSWindow(
            contentRect: rect, styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: ReaderView(reader: reader).frame(width: 460, height: 470))
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(reader.page, 3)
        reader.go(6)
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(reader.page, 6)
        XCTAssertEqual(UserDefaults.standard.integer(forKey: "page." + sha256Hex(directory.path)), 6)
    }

    @MainActor
    func testLocalThumbnailsRespectPageBounds() async throws {
        try pixel.write(to: directory.appendingPathComponent("01.png"))
        let reader = Reading(.file(directory), model: MacModel(), local: try LocalBook(url: directory))
        let first = await reader.thumbnail(1)
        let absent = await reader.thumbnail(2)
        XCTAssertNotNil(first)
        XCTAssertNil(absent)
        XCTAssertTrue(reader.canExport)
    }

    func testProgressFlushPreservesFavorites() async {
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        _ = store.toggleFavorite(gallery: gallery)
        _ = store.recordProgress(gallery: gallery, page: 4)
        store.flushBeforeTermination()
        let result = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(result[gallery.key]?.page, 4)
        XCTAssertEqual(result[gallery.key]?.favorite, true)
    }

    func testCleanFlushSkipsWritesAndRapidProgressSurvivesExit() async throws {
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        let url = directory.appendingPathComponent("library.json")
        store.flushBeforeTermination()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        _ = store.toggleFavorite(gallery: gallery)
        store.flushBeforeTermination()
        let marker = Date(timeIntervalSince1970: 1234)
        try FileManager.default.setAttributes([.modificationDate: marker], ofItemAtPath: url.path)
        store.flushNow()
        store.flushBeforeTermination()
        _ = await store.loadAsync()
        XCTAssertEqual(try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, marker)
        for page in 1...5 { _ = store.recordProgress(gallery: gallery, page: page) }
        store.flushBeforeTermination()
        let restored = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(restored[gallery.key]?.page, 5)
        XCTAssertEqual(restored[gallery.key]?.favorite, true)
    }

    private func seedLibrary(count: Int = 640) throws -> [String: LibraryEntry] {
        var entries = [String: LibraryEntry]()
        for id in 1...count {
            let book = Gallery(
                url: "https://e-hentai.org/g/\(id)/abcdef1212/", title: "书 \(id) \"\\\n{},📚", pages: 100)
            entries[book.key] = LibraryEntry(gallery: book, page: 1, timestamp: 123, favorite: id <= 600)
        }
        try JSONEncoder().encode(entries).write(to: directory.appendingPathComponent("library.json"), options: .atomic)
        return entries
    }

    func testLargeLibraryEveryFlushIsACompleteSnapshot() async throws {
        var expected = try seedLibrary()
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        let file = directory.appendingPathComponent("library.json")
        func verify() throws {
            store.flushBeforeTermination()
            let disk = try JSONDecoder().decode([String: LibraryEntry].self, from: Data(contentsOf: file))
            XCTAssertEqual(disk, expected)
        }
        for page in 2...5 {
            expected[gallery.key] = try XCTUnwrap(store.recordProgress(gallery: gallery, page: page))
            try verify()
        }
        let other = try XCTUnwrap(expected.values.first { !$0.favorite }).gallery
        _ = store.removeProgress(gallery: other)
        expected[other.key] = nil
        expected[gallery.key] = store.toggleFavorite(gallery: gallery)
        try verify()
        expected = store.clearHistory()
        XCTAssertEqual(expected.count, 599)
        try verify()
        expected[other.key] = store.toggleFavorite(gallery: other)
        try verify()
        let reopened = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(reopened, expected)
    }

    func testLargeLibraryRetriesFailedFlushWithNewChanges() async throws {
        var expected = try seedLibrary()
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        expected[gallery.key] = store.recordProgress(gallery: gallery, page: 2)
        store.flushBeforeTermination()
        let file = directory.appendingPathComponent("library.json")
        let backup = directory.appendingPathComponent("before.json")
        try FileManager.default.moveItem(at: file, to: backup)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        try Data([1]).write(to: file.appendingPathComponent("block"))
        expected[gallery.key] = store.recordProgress(gallery: gallery, page: 3)
        store.flushBeforeTermination()
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: backup, to: file)
        let other = try XCTUnwrap(expected.values.first { !$0.favorite }).gallery
        expected[other.key] = store.toggleFavorite(gallery: other)
        store.flushBeforeTermination()
        let reopened = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(reopened, expected)
    }

    func testLibraryCacheDoesNotSurviveCrossingSizeThreshold() async throws {
        var expected = try seedLibrary(count: 512)
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        expected[gallery.key] = store.recordProgress(gallery: gallery, page: 3)
        store.flushBeforeTermination()
        _ = store.toggleFavorite(gallery: gallery)
        _ = store.removeProgress(gallery: gallery)
        expected[gallery.key] = nil
        store.flushBeforeTermination()
        let added = Gallery(url: "https://e-hentai.org/g/888/abcdef1212/", title: "Added")
        expected[added.key] = store.toggleFavorite(gallery: added)
        store.flushBeforeTermination()
        let reopened = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(reopened, expected)
    }

    func testLargeLibraryKeepsEditsDuringAsyncFlush() async throws {
        var expected = try seedLibrary()
        let store = LibraryStore(directory: directory)
        _ = await store.loadAsync()
        for (index, entry) in Array(expected.values).enumerated() {
            expected[entry.id] = store.recordProgress(gallery: entry.gallery, page: 2 + index % 90)
            if index.isMultiple(of: 50) { store.flushNow() }
        }
        store.flushBeforeTermination()
        let reopened = await LibraryStore(directory: directory).loadAsync()
        XCTAssertEqual(reopened, expected)
    }

    func testCachedDownloadIsIndependentOfCacheReplacement() async throws {
        let store = DownloadStore(directory: directory)
        let repo = GalleryRepository(network: NetworkClient(), downloads: store, imageCache: ImageCache())
        let session = Session(member: UUID().uuidString)
        let key = sha256Hex("\(session.member)||\(gallery.key)|\(gallery.url)|1|\(PictureQuality.standard.rawValue)")
        let cached = URL.cachesDirectory.appendingPathComponent("CatViewer/images/\(key).image")
        try pixel.write(to: cached)
        defer { try? FileManager.default.removeItem(at: cached) }
        let target = store.pageFileURL(gallery: gallery, page: 1, quality: .standard)
        let plan = try await repo.prepareDownload(
            gallery: gallery, number: 1, quality: .standard, target: target, session: session, metaMinutes: 0)
        let bytes = try await plan.finish()
        XCTAssertEqual(bytes, Int64(pixel.count))
        try Data([0, 1]).write(to: cached)
        XCTAssertEqual(try Data(contentsOf: target), pixel)
        try FileManager.default.removeItem(at: cached)
        XCTAssertEqual(try Data(contentsOf: target), pixel)
    }

    func testOfflineNeverFallsThroughToNetwork() async throws {
        let store = DownloadStore(directory: directory)
        let record = DownloadRecord(gallery: gallery, quality: .standard)
        store.add(record)
        let path = store.pageFileURL(gallery: gallery, page: 2, quality: .standard)
        try FileManager.default.createDirectory(at: path.deletingLastPathComponent(), withIntermediateDirectories: true)
        try pixel.write(to: path)
        XCTAssertEqual(store.missingPages(for: record), IndexSet([1, 3, 4, 5]))
        let repo = GalleryRepository(network: NetworkClient(), downloads: store, imageCache: ImageCache())
        let file = try await repo.page(
            gallery: gallery, number: 2, quality: .original, session: Session(), metaMinutes: 0, cacheMb: 64,
            offline: true)
        XCTAssertEqual(file, path)
        do {
            _ = try await repo.page(
                gallery: gallery, number: 1, quality: .standard, session: Session(), metaMinutes: 0, cacheMb: 64,
                offline: true)
            XCTFail("Missing pages must fail offline")
        } catch { XCTAssertTrue(error.userMessage.contains("尚未下载")) }
    }

    func testAccountScopeAndRanking() throws {
        let session = try Session.fromCookies("ipb_member_id=10; ipb_pass_hash=aaaaaaaa; igneous=private")
        XCTAssertNil(session.cookieHeader(for: URL(string: "https://example.org")!))
        XCTAssertFalse(try XCTUnwrap(session.cookieHeader(for: URL(string: gallery.url)!)).contains("igneous"))
        XCTAssertEqual(CatalogRequest(site: .private, channel: .top).url().host, Site.public.host)
        XCTAssertTrue(gallery.forRanking(on: .private).url.contains(Site.private.host))
    }
}

private actor MockLoginService: LoginService {
    enum Result { case approved, denied, publicDenied, expired, wrongMember, wrongHash }
    let result: Result
    var requests: [String] = []
    init(_ result: Result) { self.result = result }

    func probe(site: Site, auth: Session) async throws {
        requests.append(site.rawValue)
        if result == .expired { throw CatError.loginRequired }
        if site == .public && result == .publicDenied { throw CatError("Public rejected") }
        if site == .private && (result == .denied || auth.pass != "approved") {
            throw CatError("Private rejected", issue: .privateDenied)
        }
    }

    func refreshPass(auth: Session) async throws -> Session {
        requests.append("refresh")
        var next = auth
        next.pass = "approved"
        if result == .wrongMember { next.member = "2" }
        if result == .wrongHash { next.hash = "different" }
        return next
    }
}

extension MacTests {
    func testFavoritesAcceptsFolderButtonsAndKeepsExistingLinks() throws {
        let html = """
            <p>You do not have any favorites</p>
            <a href="?favcat=2">链接</a>
            <div class="fp" onclick="document.location='favorites.php?favcat=2'"><div>重复</div></div>
            <div class="fp" onclick="document.location='favorites.php?favcat=3'"><div>12</div><div></div><div>稍后阅读</div></div>
            <div class="fp" onclick="document.location='favorites.php?favcat=10'"><div>忽略</div></div>
            """
        let url = CatalogRequest(site: .private, channel: .cloud).url()
        let folders = try HTMLParser.catalog(base: url, html: html).folders
        XCTAssertEqual(folders.map(\.slot), [2, 3])
        XCTAssertEqual(folders.map(\.label), ["链接", "稍后阅读"])
    }

    func testGuestOrIncompleteSessionNeverProbesEitherSite() async {
        let service = MockLoginService(.approved)
        for account in [Session(), Session(member: "12"), Session(hash: "abcdefgh", pass: "approved")] {
            do {
                _ = try await VerifiedLogin.check(account, using: service)
                XCTFail("Missing login information should fail before verification")
            } catch {
                XCTAssertTrue(error is CatError)
            }
        }
        let requests = await service.requests
        XCTAssertTrue(requests.isEmpty)
    }

    func testPrivateDenialPreservesPublicSessionAndAllowsRetry() async throws {
        let saved = Session(member: "12", hash: "abcdefgh", pass: "approved", accessKey: "fixture")
        let result = try await VerifiedLogin.check(saved, using: MockLoginService(.denied))
        var publicOnly = saved
        publicOnly.pass = ""
        XCTAssertEqual(result.session, publicOnly)
        XCTAssertNotEqual(result.session.cacheKey, saved.cacheKey)
        XCTAssertNotNil(result.privateFailure)
        let renewed = try await VerifiedLogin.check(result.session, using: MockLoginService(.approved))
        XCTAssertEqual(renewed.session, saved)
        XCTAssertNil(renewed.privateFailure)
    }

    func testPrivateFailureDoesNotBlockPublicAccess() async throws {
        for outcome in [MockLoginService.Result.denied, .wrongMember, .wrongHash] {
            let account = Session(member: "12", hash: "abcdefgh")
            let result = try await VerifiedLogin.check(account, using: MockLoginService(outcome))
            XCTAssertEqual(result.session, account)
            XCTAssertFalse(result.session.privateReady)
            XCTAssertNotNil(result.privateFailure)
        }
    }

    func testExistingPrivateAccessIsCheckedAndStalePassRenewedOnce() async throws {
        for pass in ["approved", "old"] {
            let account = Session(member: "12", hash: "abcdefgh", pass: pass)
            let service = MockLoginService(.approved)
            let result = try await VerifiedLogin.check(account, using: service)
            let requests = await service.requests
            XCTAssertEqual(
                requests, pass == "approved" ? ["Public", "Private"] : ["Public", "Private", "refresh", "Private"])
            XCTAssertTrue(result.session.privateReady)
            XCTAssertNil(result.privateFailure)
        }
    }

    func testInvalidPublicSessionCannotRequestPrivateAccess() async throws {
        let service = MockLoginService(.publicDenied)
        do {
            _ = try await VerifiedLogin.check(Session(member: "12", hash: "abcdefgh"), using: service)
            XCTFail("Should reject invalid login")
        } catch {
            let requests = await service.requests
            XCTAssertEqual(requests, ["Public"])
        }
    }
}

/// Hold the grant until the test releases it, even if the requesting task was cancelled.
/// The time limit also prevents a regression in signIn from hanging the test suite.
@MainActor
private final class DeferredPrivateLogin: LoginService {
    private let gate = Task<Void, Never> { try? await Task.sleep(for: .seconds(5)) }
    private(set) var renewals = 0
    private(set) var privateProbes = 0

    func probe(site: Site, auth: Session) async throws {
        if site == .private { privateProbes += 1 }
    }

    func refreshPass(auth: Session) async throws -> Session {
        renewals += 1
        await gate.value
        var updated = auth
        updated.pass = "renewed"
        return updated
    }

    func release() { gate.cancel() }

    func waitForRenewal() async throws {
        for _ in 0..<100 where renewals == 0 { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(renewals, 1)
    }
}

@MainActor
extension MacTests {
    private func isolatedAccount(_ service: any LoginService) throws -> (MacAccount, MacSessionStore) {
        try XCTSkipUnless(MacSessionStore.hasDeviceKey, "Requires a Mac with Secure Enclave")
        let suite = "CatViewer.MacAccount.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        let store = MacSessionStore(directory: directory)
        return (MacAccount(service: service, store: store, defaults: defaults), store)
    }

    func testPublicLoginIsDurableWhileTwoWindowsShareOnePendingGrant() async throws {
        let service = DeferredPrivateLogin()
        defer { service.release() }
        let (account, store) = try isolatedAccount(service)
        let original = Session(member: "12", hash: "fixtureHash")
        try await account.signIn(original)
        try await service.waitForRenewal()
        XCTAssertTrue(account.publicVerified)
        XCTAssertTrue(account.checkingPrivate)
        XCTAssertFalse(account.privateVerified)
        XCTAssertEqual(try store.restore(), original)

        let starts = AsyncStream<Void>.makeStream()
        let windows = (0..<2).map { _ in
            Task { @MainActor in
                starts.continuation.yield(())
                try await account.ensurePrivateAccess()
            }
        }
        for await _ in starts.stream.prefix(windows.count) {}
        service.release()
        for window in windows { try await window.value }
        XCTAssertEqual(service.renewals, 1)
        XCTAssertEqual(service.privateProbes, 1)
        XCTAssertTrue(account.privateVerified)
        XCTAssertEqual(account.session.pass, "renewed")
        XCTAssertEqual(try store.restore(), account.session)
    }

    func testLateGrantCannotRestoreSignedOutSession() async throws {
        let service = DeferredPrivateLogin()
        defer { service.release() }
        let (account, store) = try isolatedAccount(service)
        try await account.signIn(Session(member: "12", hash: "fixtureHash"))
        try await service.waitForRenewal()
        let logout = Task { @MainActor in
            defer { service.release() }
            try await account.signOut()
        }
        do {
            try await account.ensurePrivateAccess()
            XCTFail("A pending grant must be invalidated when signing out")
        } catch {
            XCTAssertTrue(error.isCancellationError)
        }
        try await logout.value
        XCTAssertFalse(account.privateVerified)
        XCTAssertFalse(account.checkingPrivate)
        XCTAssertNil(account.privateFailure)
        XCTAssertEqual(account.session, Session())
        XCTAssertEqual(try store.restore(), Session())
    }

    func testSigningInAsSameMemberUpdatesCredentialsWithoutIdentityChange() async throws {
        let (account, store) = try isolatedAccount(MockLoginService(.approved))
        var previousStates = [Bool]()
        account.identityChanged = { previousStates.append($0) }
        try await account.signIn(Session(member: "12", hash: "fixtureHash", pass: "approved"))
        try await account.ensurePrivateAccess()
        let revision = account.sessionRevision
        let updated = Session(member: "12", hash: "updatedHash", pass: "approved")
        try await account.signIn(updated)
        try await account.ensurePrivateAccess()
        XCTAssertEqual(previousStates, [false])
        XCTAssertGreaterThan(account.sessionRevision, revision)
        XCTAssertEqual(try store.restore(), updated)
        try await account.signIn(Session(member: "13", hash: "otherHash", pass: "approved"))
        try await account.ensurePrivateAccess()
        XCTAssertEqual(previousStates, [false, true])
    }

    func testPrivateFailureAndTimeoutKeepVerifiedPublicAccount() async throws {
        let (account, store) = try isolatedAccount(MockLoginService(.denied))
        let original = Session(member: "12", hash: "fixtureHash")
        try await account.signIn(original)
        do {
            try await account.ensurePrivateAccess()
            XCTFail("The private grant was rejected")
        } catch {
            XCTAssertEqual(error.accessIssue, .privateDenied)
        }
        for site in [Site.public, .private] {
            let retry = await account.recover(URLError(.timedOut), site: site, attempted: original)
            XCTAssertFalse(retry)
        }
        XCTAssertFalse(account.loginExpired)
        XCTAssertTrue(account.publicVerified)
        XCTAssertFalse(account.privateVerified)
        XCTAssertNotNil(account.privateFailure)
        XCTAssertEqual(try store.restore(), original)
        let retry = await account.recover(CatError.loginRequired, site: .public, attempted: original)
        XCTAssertFalse(retry)
        XCTAssertTrue(account.loginExpired)
    }

    func testRestoredPrivateDenialRequiresPublicEvidenceBeforeRelogin() async throws {
        for expired in [false, true] {
            let service = MockLoginService(expired ? .expired : .denied)
            let (account, store) = try isolatedAccount(service)
            let original = Session(member: "12", hash: "fixtureHash")
            try store.save(original)
            await account.restore()
            do {
                try await account.ensurePrivateAccess()
                XCTFail("Private access should be denied")
            } catch {
                XCTAssertEqual(error.accessIssue, expired ? .loginRequired : .privateDenied)
            }
            XCTAssertEqual(account.loginExpired, expired)
            XCTAssertEqual(account.publicVerified, !expired)
            XCTAssertEqual(try store.restore(), original)
            let calls = await service.requests
            XCTAssertEqual(calls, ["refresh", "Private", "Public"])
        }
    }

    func testLateDenialsForOldGrantReuseOneRenewal() async throws {
        let service = DeferredPrivateLogin()
        service.release()
        let (account, store) = try isolatedAccount(service)
        let earlier = Session(member: "12", hash: "fixtureHash", pass: "earlier")
        try await account.signIn(earlier)
        try await account.ensurePrivateAccess()
        for _ in 0..<2 {
            let retry = await account.recover(CatError.privateDenied, site: .private, attempted: earlier)
            XCTAssertTrue(retry)
        }
        XCTAssertEqual(service.renewals, 1)
        XCTAssertEqual(service.privateProbes, 2)
        XCTAssertTrue(account.privateVerified)
        XCTAssertEqual(try store.restore().pass, "renewed")
    }
}
