import AppKit
import CoreImage
import SwiftUI
import XCTest

@testable import CatViewer

final class ReaderParityTests: XCTestCase {
    private let png = Data(
        base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

    @MainActor
    func testReaderPageInspectorSurvivesQuickReopen() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(folder.path))
        }
        for number in 1...6 { try png.write(to: folder.appendingPathComponent("\(number).png")) }
        let reader = Reading(.file(folder), model: MacModel(), local: try LocalBook(url: folder))
        reader.mode = .single
        let panel = NSPanel(
            contentRect: NSRect(x: -2800, y: 0, width: 980, height: 570),
            styleMask: [.titled, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.contentViewController = NSHostingController(rootView: ReaderView(reader: reader))
        panel.orderBack(nil)
        defer { panel.close() }
        func hasIndex(_ view: NSView) -> Bool {
            if let list = view as? NSTableView { return list.numberOfRows == 6 && !list.isHiddenOrHasHiddenAncestor }
            return view.subviews.contains(where: hasIndex)
        }
        let root = try XCTUnwrap(panel.contentView)
        try await Task.sleep(for: .milliseconds(300))
        reader.showPages = true
        try await Task.sleep(for: .milliseconds(480))
        XCTAssertTrue(hasIndex(root))
        reader.showPages = false
        try await Task.sleep(for: .milliseconds(80))
        reader.showPages = true
        try await Task.sleep(for: .milliseconds(760))
        XCTAssertTrue(hasIndex(root))
        reader.showPages = false
        try await Task.sleep(for: .milliseconds(450))
        XCTAssertFalse(hasIndex(root))
        XCTAssertEqual(reader.page, 1)
    }

    func testSlideJoinsImageEdgesInBothDirections() throws {
        let viewport = CGSize(width: 940, height: 520)
        func makePage(_ w: CGFloat, _ color: CIColor) throws -> PageSurface {
            let img = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: w, height: 520))
            return try XCTUnwrap(PageSurface(images: [img], viewport: viewport, fitWidth: false, scroll: 0))
        }
        let front = try makePage(360, .red)
        let under = try makePage(410, .blue)
        let context = CIContext()
        for rtl in [false, true] {
            for style in [PageTurnStyle.slide, .cover, .curl] {
                let frames = TurnScene(
                    front: front, under: under, size: viewport, rtl: rtl, style: style, background: .green)
                for fraction: CGFloat in [0.15, 0.4, 0.6, 0.85] {
                    let img = frames.frame(at: fraction, tilt: 0.17)
                    var pixels = [UInt8](repeating: 0, count: 350 * 4)
                    context.render(
                        img, toBitmap: &pixels, rowBytes: pixels.count,
                        bounds: CGRect(x: 295, y: 260, width: 350, height: 1),
                        format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                    let gap = stride(from: 1, to: pixels.count, by: 4).filter {
                        pixels[$0] > 230 && pixels[$0 - 1] < 30 && pixels[$0 + 1] < 30
                    }
                    XCTAssertLessThanOrEqual(gap.count, 1, "Unexpected gutter in \(style) at \(fraction)")
                }
            }
        }
    }

    @MainActor
    func testArrowsAndSliderEndpointsAgreeForAllModes() {
        let gallery = Gallery(url: "https://example.invalid/", title: "Test", pages: 5)
        let reader = Reading(.gallery(gallery, offline: true, start: 1), model: MacModel(), local: nil)
        for mode in ReadingMode.allCases {
            reader.mode = mode
            let forward = mode.isRTL ? -1 : 1
            reader.page = 1
            XCTAssertNil(reader.arrowTarget(-forward))
            XCTAssertEqual(reader.arrowTarget(forward), mode.isDoublePage ? 3 : 2)
            reader.page = 5
            XCTAssertEqual(reader.arrowTarget(-forward), mode.isDoublePage ? 3 : 4)
            XCTAssertNil(reader.arrowTarget(forward))
        }
    }

    @MainActor
    func testOfflineSourceIgnoresAccountChangesAndReloadsBothVisiblePages() throws {
        let gallery = Gallery(url: "https://example.invalid/", title: "Offline", pages: 5)
        let reader = Reading(.gallery(gallery, offline: true, start: 4), model: MacModel(), local: nil)
        let pages = try XCTUnwrap(reader.pages)
        defer { pages.dispose() }
        reader.mode = .rightToLeft
        reader.scale(2)
        reader.refreshSource()
        XCTAssertTrue(reader.pages === pages)
        XCTAssertFalse(reader.online)
        XCTAssertEqual(reader.page, 4)
        XCTAssertEqual(reader.zoom, 2)
        for number in 1...5 { pages.slot(for: number).state = LoadState(error: "Missing") }
        reader.reloadSpread()
        for number in 1...5 {
            let requested = (3...4).contains(number)
            XCTAssertEqual(pages.state(for: number).busy, requested)
            XCTAssertEqual(pages.state(for: number).error == nil, requested)
        }
    }

    @MainActor
    func testWidthFitAllowsHorizontalTurnsButLeavesZoomedImagesScrollable() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: folder)
            UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(folder.path))
        }
        for page in 1...3 { try png.write(to: folder.appendingPathComponent("\(page).png")) }
        let reader = Reading(.file(folder), model: MacModel(), local: try LocalBook(url: folder))
        reader.mode = .single
        reader.fit = .width
        XCTAssertTrue(reader.usesPageStrip)
        XCTAssertFalse(reader.fitsWindow)
        let window = NSWindow(
            contentRect: NSRect(x: -3000, y: 0, width: 800, height: 560),
            styleMask: [.titled, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: ReaderView(reader: reader).frame(width: 800, height: 560))
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(350))
        let events: [(NSEvent.EventType, CGFloat)] = [
            (.leftMouseDown, 520), (.leftMouseDragged, 475), (.leftMouseDragged, 210), (.leftMouseUp, 210),
        ]
        for (type, x) in events {
            let event = try XCTUnwrap(
                NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 280), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1))
            NSApp.postEvent(event, atStart: false)
            try await Task.sleep(for: .milliseconds(70))
        }
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(reader.page, 2)
        reader.scale(2)
        XCTAssertFalse(reader.usesPageStrip)
        reader.scale(1)
        reader.fit = .actual
        XCTAssertFalse(reader.usesPageStrip)
    }

    @MainActor
    func testShareSnapshotPreservesOriginalCBZPageWhenReaderAdvances() async throws {
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: temp) }
        let image = temp.appendingPathComponent("source.png")
        try png.write(to: image)
        let archive = temp.appendingPathComponent("test.cbz")
        try ZipWriter.write(
            entries: [1, 2].map { ZipWriter.EntryInput(filename: "\($0).png", fileURL: image) }, to: archive)
        let reader = Reading(.file(archive), model: MacModel(), local: try LocalBook(url: archive))
        let snapshot = try XCTUnwrap(reader.export)
        reader.page = 2
        let saved = try await snapshot.contents()
        XCTAssertEqual(saved.data, png)
        XCTAssertEqual(saved.ext, "png")
        XCTAssertEqual(snapshot.number, 1)
        XCTAssertEqual(reader.export?.number, 2)
    }

    func testExportUsesImageSignatureAndRejectsAnErrorResponse() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".image")
        defer { try? FileManager.default.removeItem(at: url) }
        let item = PageExport(source: .image(url), title: "a:b", number: 4)
        try png.write(to: url)
        let result = try await item.contents()
        XCTAssertEqual(result.ext, "png")
        XCTAssertEqual(result.data, png)
        XCTAssertEqual(item.baseName, "a_b-4")
        try Data("<html>not an image</html>".utf8).write(to: url, options: .atomic)
        do {
            _ = try await item.contents()
            XCTFail("An HTML response must not be shared as an image")
        } catch {
            XCTAssertTrue(error.userMessage.contains("格式"))
        }
    }

    @MainActor
    func testDragCanReverseOrCompleteOnceWithoutFlashing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer {
            try? FileManager.default.removeItem(at: dir)
            UserDefaults.standard.removeObject(forKey: "page." + sha256Hex(dir.path))
        }
        for n in 1...6 { try png.write(to: dir.appendingPathComponent("\(n).png")) }
        let model = MacModel()
        let original = model.preferences
        defer { model.preferences = original }
        let reader = Reading(.file(dir), model: model, local: try LocalBook(url: dir))
        reader.fit = .screen
        reader.mode = .single
        reader.go(1)
        let window = NSPanel(
            contentRect: NSRect(x: -3200, y: 0, width: 940, height: 580),
            styleMask: [.nonactivatingPanel, .titled, .resizable, .fullSizeContentView], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(
            rootView: ReaderView(reader: reader)
                .frame(width: 940, height: 580))
        window.orderBack(nil)
        defer { window.close() }
        func post(_ type: NSEvent.EventType, _ x: CGFloat) async throws {
            NSApp.postEvent(
                try XCTUnwrap(
                    NSEvent.mouseEvent(
                        with: type, location: NSPoint(x: x, y: 134), modifierFlags: [],
                        timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                        context: nil, eventNumber: 2,
                        clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)), atStart: false)
            try await Task.sleep(for: .milliseconds(80))
        }
        func find(_ view: NSView) -> TurnCanvas? {
            if let canvas = view as? TurnCanvas { return canvas }
            for child in view.subviews { if let c = find(child) { return c } }
            return nil
        }
        try await Task.sleep(for: .milliseconds(360))
        let canvas = try XCTUnwrap(find(try XCTUnwrap(window.contentView)))
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for style in [PageTurnStyle.curl, .cover, .slide, .none] {
            model.preferences.pageTurn = style
            reader.go(1)
            try await Task.sleep(for: .milliseconds(470))
            try await post(.leftMouseDown, 690)
            try await post(.leftMouseDragged, 580)
            try await post(.leftMouseDragged, 350)
            XCTAssertEqual(reader.page, 1)
            XCTAssertEqual(canvas.isHidden, reduced || style == .none)
            if !reduced && style != .none { XCTAssertGreaterThan(canvas.fraction, 0.40) }
            try await post(.leftMouseDragged, 685)
            try await post(.leftMouseUp, 685)
            try await Task.sleep(for: .milliseconds(250))
            XCTAssertEqual(reader.page, 1)
            XCTAssertTrue(canvas.isHidden)
            try await post(.leftMouseDown, 730)
            try await post(.leftMouseDragged, 627)
            try await post(.leftMouseDragged, 90)
            if !reduced && style == .curl {
                XCTAssertGreaterThan(canvas.fraction, 0.8)
                XCTAssertLessThan(canvas.fraction, 1)
            }
            try await post(.leftMouseUp, 90)
            try await Task.sleep(for: .milliseconds(170))
            XCTAssertEqual(reader.page, 2)
            XCTAssertTrue(canvas.isHidden)
        }
        model.preferences.pageTurn = .curl
        reader.mode = .rightToLeft
        reader.go(1)
        try await Task.sleep(for: .milliseconds(350))
        try await post(.leftMouseDown, 211)
        try await post(.leftMouseDragged, 320)
        try await post(.leftMouseDragged, 628)
        try await post(.leftMouseUp, 628)
        try await Task.sleep(for: .milliseconds(480))
        XCTAssertEqual(reader.page, 3)
        let rtlCanvas = try XCTUnwrap(find(try XCTUnwrap(window.contentView)))
        reader.arrow(-1)
        try await Task.sleep(for: .milliseconds(105))
        if !reduced {
            XCTAssertFalse(rtlCanvas.isHidden)
            XCTAssertTrue(rtlCanvas.scene?.rtl == true)
        }
        reader.arrow(1)
        reader.arrow(-1)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(reader.page, 5)
    }

    @MainActor
    func testHighResolutionWindowKeepsBothAdjacentSpreads() throws {
        let book = Gallery(url: "https://example.invalid/", title: "Fixture", pages: 50)
        let reader = Reading(.gallery(book, offline: true, start: 1), model: MacModel(), local: nil)
        let pages = try XCTUnwrap(reader.pages)
        defer { pages.dispose() }
        let value = PageMedia(
            fileURL: URL(fileURLWithPath: "/not-used"), image: NSImage(size: NSSize(width: 60, height: 90)),
            aspectRatio: 2 / 3, revision: 0)
        for n in 1...12 {
            pages.slot(for: n).state = LoadState(value: value)
            pages.update(page: n, stride: 1, prefetchDistance: 0, backwards: false, maxDecodePixels: 3600)
        }
        XCTAssertNil(pages.state(for: 9).value)
        XCTAssertNotNil(pages.state(for: 10).value)
        for n in 13...16 { pages.slot(for: n).state = LoadState(value: value) }
        pages.update(page: 13, stride: 2, prefetchDistance: 0, backwards: false, maxDecodePixels: 3600)
        for n in 11...16 { XCTAssertNotNil(pages.state(for: n).value) }
    }

    @MainActor
    func testEvictOnlyDecodedImagesLeavingTheReaderWindow() {
        let gallery = Gallery(url: "https://example.invalid/", title: "Fixture", pages: 2000)
        let reader = Reading(.gallery(gallery, offline: true, start: 1), model: MacModel(), local: nil)
        guard let pages = reader.pages else { return XCTFail("Missing page window") }
        defer { pages.dispose() }
        let first = pages.slot(for: 1)
        let value = PageMedia(
            fileURL: URL(fileURLWithPath: "/not-used"), image: NSImage(size: NSSize(width: 60, height: 90)),
            aspectRatio: 2 / 3, revision: 0)
        for n in [1, 6, 7, 1800, 1799] {
            pages.slot(for: n).state = LoadState(value: value)
            pages.update(page: n, stride: 1, prefetchDistance: 0, backwards: false, maxDecodePixels: 1024)
            XCTAssertTrue(first === pages.slot(for: 1))
            XCTAssertNotNil(pages.state(for: n).value)
            XCTAssertEqual(first.state.value != nil, n <= 6)
        }
        XCTAssertNil(pages.state(for: 7).value)
        XCTAssertNotNil(pages.state(for: 1800).value)
    }
}
