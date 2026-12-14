import ImageIO
import SwiftUI
import XCTest

@testable import CatViewer

final class PreviewTests: XCTestCase {
    private func previews(_ css: [String]) throws -> [Int: GalleryPreview] {
        let anchors = css.enumerated().map { index, style in
            "<a href='/s/1234567890/1001-\(index + 1)'><div style=\"\(style)\"></div></a>"
        }
        let base = try XCTUnwrap(URL(string: "https://exhentai.org/g/1001/1234567890/"))
        let html = "<h1 id='gn'>Sample</h1><div id='gdt'>\(anchors.joined())</div>"
        return try HTMLParser.detail(base: base, html: html).previews
    }

    func testGalleryUnitlessZeroAndPixelOffsets() throws {
        let pages = try previews(
            (0..<20).map {
                "width:200px;height:114px;background:transparent url(https://s.exhentai.org/m/sheet.jpg) -\($0 * 200)px 0 no-repeat"
            })
        XCTAssertEqual(pages.count, 20)
        for i in 0..<20 {
            XCTAssertEqual(pages[i + 1]?.sprite, SpriteRect(x: i * 200, y: 0, width: 200, height: 114))
        }
    }

    func testSeparatePositionMultirowOffsetsAndSingleImages() throws {
        let root = "width:100px;height:140px;background-image:url(https://ehgt.org/image.jpg);"
        let pages = try previews([
            root + "background-position: 0 -140px;",
            root + "background-position: -100px -280px;",
            root,
            root + "background-position: -100px -9223372036854775808px;",
            "max-width:99px; width : 120px; HEIGHT: 160px; background: url('https://ehgt.org/image.jpg') no-repeat 0 0;",
        ])
        XCTAssertEqual(pages[1]?.sprite, SpriteRect(x: 0, y: 140, width: 100, height: 140))
        XCTAssertEqual(pages[2]?.sprite, SpriteRect(x: 100, y: 280, width: 100, height: 140))
        XCTAssertNil(pages[3]?.sprite)
        XCTAssertNil(pages[4]?.sprite)
        XCTAssertEqual(pages[5]?.sprite, SpriteRect(x: 0, y: 0, width: 120, height: 160))
    }

    private func sheetPNG() throws -> Data {
        // Four quadrants with distinct luminance. No screen, browser, or real gallery required.
        let samples = [UInt8](arrayLiteral: 12, 12, 60, 60, 12, 12, 60, 60, 150, 150, 242, 242, 150, 150, 242, 242)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(samples) as CFData))
        let image = try XCTUnwrap(
            CGImage(
                width: 4, height: 4, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider, decode: nil,
                shouldInterpolate: false, intent: .defaultIntent))
        let png = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil))
        CGImageDestinationAddImage(dest, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return png as Data
    }

    func testCropSelectsCorrectPixelsAndRejectsOutOfRangeRects() throws {
        let cache = ImageCache()
        let data = try sheetPNG()
        let sheet = try XCTUnwrap(cache.decodeSheet(data, for: "test"))
        XCTAssertTrue(cache.spriteSheet(for: "test") === sheet)
        var previous: CGFloat = -1
        for i in 0..<4 {
            let sprite = SpriteRect(x: (i % 2) * 2, y: (i / 2) * 2, width: 2, height: 2)
            let image = try XCTUnwrap(ImageCache.cropSprite(sheet, sprite: sprite))
            let cg = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
            XCTAssertEqual(cg.width, 2)
            XCTAssertEqual(cg.height, 2)
            let sample = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).colorAt(x: 0, y: 1)?.usingColorSpace(.genericGray))
            XCTAssertGreaterThan(sample.whiteComponent, previous)
            previous = sample.whiteComponent
        }
        for rect in [
            SpriteRect(x: 3, y: 2, width: 2, height: 2), SpriteRect(x: 0, y: -1, width: 2, height: 2),
            SpriteRect(x: Int.max, y: 0, width: 1, height: 1),
        ] {
            XCTAssertNil(ImageCache.cropSprite(sheet, sprite: rect))
        }
        cache.clearMemory()
        XCTAssertNil(cache.spriteSheet(for: "test"))
    }

    func testConcurrentTileRequestsShareSheetAndReusePixelsWithoutDisk() async throws {
        let cache = ImageCache()
        let repo = GalleryRepository(network: NetworkClient(), downloads: DownloadStore(), imageCache: cache)
        let source = "https://preview.invalid/\(UUID().uuidString)"
        let address = try XCTUnwrap(URL(string: source))
        let path = cache.coverDirectory.deletingLastPathComponent()
            .appendingPathComponent("images/\(sha256Hex("sheet|\(source)")).image")
        try sheetPNG().write(to: path)
        defer { try? FileManager.default.removeItem(at: path) }
        let previews = (0..<4).map { i in
            GalleryPreview(
                page: i + 1, url: address, image: source,
                sprite: SpriteRect(x: (i % 2) * 2, y: (i / 2) * 2, width: 2, height: 2))
        }
        async let first = repo.thumbnailImage(preview: previews[0], session: Session())
        async let second = repo.thumbnailImage(preview: previews[1], session: Session())
        let initial = await [first, second]
        XCTAssertEqual(initial.compactMap { $0 }.count, 2)
        try FileManager.default.removeItem(at: path)
        let third = await repo.thumbnailImage(preview: previews[2], session: Session())
        let repeated = await repo.thumbnailImage(preview: previews[0], session: Session())
        XCTAssertNotNil(third)
        XCTAssertTrue(initial[0] === repeated)
    }

    private struct SampleGroup: View {
        @State private var isExpanded = false
        let update: (Bool) -> Void
        let childAction: () -> Void
        var body: some View {
            DisclosureGroup("评论（12）", isExpanded: $isExpanded) {
                Button("内容", action: childAction).buttonStyle(.plain)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
            }
            .disclosureGroupStyle(FullRowDisclosureStyle())
            .frame(width: 300, height: 90, alignment: .top)
            .onChange(of: isExpanded) { update(isExpanded) }
        }
    }

    @MainActor
    func testInspectorHeaderAcceptsChevronTextAndTrailingSpace() async throws {
        var expanded = false
        var changes = 0
        var childClicks = 0
        let group = SampleGroup(
            update: {
                expanded = $0
                changes += 1
            }, childAction: { childClicks += 1 })
        let host = NSHostingView(rootView: group)
        let window = NSWindow(
            contentRect: NSRect(x: -2000, y: 0, width: 300, height: 90), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(150))
        func click(_ x: Int, _ y: Int, _ step: Int) async throws {
            for event in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                NSApp.postEvent(
                    try XCTUnwrap(
                        NSEvent.mouseEvent(
                            with: event, location: NSPoint(x: x, y: y),
                            modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                            windowNumber: window.windowNumber,
                            context: nil, eventNumber: step, clickCount: 1, pressure: event == .leftMouseDown ? 1 : 0)),
                    atStart: false)
            }
            try await Task.sleep(for: .milliseconds(190))
        }
        for (step, x) in [6, 34, 173, 295].enumerated() {
            try await click(x, 74, step)
            if step == 0 {
                try await click(28, 40, 10)
                XCTAssertEqual(childClicks, 1)
            }
            XCTAssertEqual(changes, step + 1)
            XCTAssertEqual(expanded, step % 2 == 0)
        }
    }
}
