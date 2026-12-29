import CoreGraphics
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import XCTest

@testable import CatViewer

#if os(iOS)
    import UIKit
#else
    import AppKit
#endif

final class ReaderAnimationTests: XCTestCase {
    // 16 x 16, red -> green left half -> blue. The second frame is only 8 pixels wide.
    private let gif =
        "R0lGODlhEAAQAIEAAPoUFAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQABgAAACwAAAAAEAAQAAAI"
        + "HQABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFgQEBACH5BAENAAIALAAAAAAIABAAgQ/mD/oUFAAAAAAAAAgV"
        + "AAEIHEiwoMGDCBMqXMiwocOHCAMCACH5BAEZAAEALAAAAAAQABAAgRYX7QAAAAAAAAAAAAgdAAEIHEiwoMGD"
        + "CBMqXMiwocOHECNKnEixosWBAQEAOw=="
    private let webP =
        "UklGRroAAABXRUJQVlA4WAoAAAACAAAADwAADwAAQU5JTQYAAAAAAAAAAABBTk1GKgAAAAAAAAAAAA8AAA8A"
        + "ADwAAAJWUDhMEQAAAC8PwAMAB1CK6pei/4GI6H8AAEFOTUYqAAAAAAAAAAAABwAADwAAggAAAFZQOEwRAAAA"
        + "LwfAAwAHUPM+9KH/gYjofwAAQU5NRioAAAAAAAAAAAAPAAAPAAD6AAAAVlA4TBEAAAAvD8ADAAfQi1q0vf+B" + "iOh/AAA="
    private let still =
        "R0lGODdhEAAQAIEAAPoUFAAAAAAAAAAAACwAAAAAEAAQAEAIHQABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLF" + "gQEBADs="

    private func pixel(_ image: CGImage, x: Int) throws -> [UInt8] {
        let context = try XCTUnwrap(
            CGContext(
                data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        return [data[x * 4], data[x * 4 + 1], data[x * 4 + 2]]
    }

    private func checkPlayback(_ input: ReaderImageSource, type: UTType) async throws {
        let artwork = try XCTUnwrap(ImageCache.readerArtwork(input, maxPixelSize: 4000))
        let animation = try XCTUnwrap(artwork.animation)
        XCTAssertEqual(animation.format, type)
        XCTAssertEqual(animation.count, 3)
        XCTAssertEqual(animation.maxPixels, 2560)
        let stream = ReaderFrameStream(animation)
        for _ in 0..<2 {
            let first = await stream.next()
            let second = await stream.next()
            let third = await stream.next()
            XCTAssertNil(first?.image)
            XCTAssertEqual(try XCTUnwrap(first).duration, 0.06, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(second).duration, 0.13, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(third).duration, 0.25, accuracy: 0.001)
            let partial = try XCTUnwrap(second?.image)
            XCTAssertEqual(partial.width, 16)
            XCTAssertGreaterThan(try pixel(partial, x: 3)[1], 180)
            XCTAssertGreaterThan(try pixel(partial, x: 12)[0], 180)
            XCTAssertGreaterThan(try pixel(XCTUnwrap(third?.image), x: 5)[2], 180)
        }
    }

    func testGIFWithOpaqueCacheExtension() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".image")
        defer { try? FileManager.default.removeItem(at: file) }
        let data = try XCTUnwrap(Data(base64Encoded: gif))
        try data.write(to: file)
        try await checkPlayback(.file(file), type: .gif)
        XCTAssertEqual(try Data(contentsOf: file), data)
        XCTAssertEqual(imageExtension(at: file), "gif")
    }

    func testAnimatedWebPFromArchive() async throws {
        try await checkPlayback(.archive(XCTUnwrap(Data(base64Encoded: webP))), type: .webP)
    }

    func testArchiveGIFAndSingleFrameGIF() async throws {
        let data = try XCTUnwrap(Data(base64Encoded: gif))
        try await checkPlayback(.archive(data), type: .gif)
        let single = try XCTUnwrap(Data(base64Encoded: still))
        let stillPage = try XCTUnwrap(ImageCache.readerArtwork(.archive(single), maxPixelSize: 500))
        XCTAssertNil(stillPage.animation)
        XCTAssertNil(ImageCache.readerArtwork(.archive(Data(data.prefix(8))), maxPixelSize: 500))
    }

    #if os(macOS)
        @MainActor
        func testLocalImagePoolAndCBZRetainAnimatedData() async throws {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let file = directory.appendingPathComponent("frame.gif")
            let archive = directory.appendingPathComponent("pages.cbz")
            let data = try XCTUnwrap(Data(base64Encoded: gif))
            try data.write(to: file)
            try ZipWriter.write(entries: [.init(filename: "1.gif", fileURL: file)], to: archive)
            for url in [file, directory, archive] {
                let book = try LocalBook(url: url)
                let pool = LocalImagePool()
                let still = try await pool.load(1, from: book, pixels: 3072, urgent: false)
                let active = try await pool.loadArtwork(1, from: book, pixels: 2048, urgent: true)
                XCTAssertTrue(active.image === still)
                XCTAssertEqual(active.animation?.count, 3)
                XCTAssertEqual(active.animation?.input.retainedBytes, url == archive ? data.count : 0)
                let exported = try await PageExport(source: .book(book), title: "test", number: 1).contents()
                XCTAssertEqual(exported.data, data)
            }
        }
    #endif

    @MainActor
    func testRenderedFramesChangeInScrollingReader() async throws {
        let data = try XCTUnwrap(Data(base64Encoded: gif))
        let page = try XCTUnwrap(ImageCache.readerArtwork(.archive(data), maxPixelSize: 160))
        let animation = try XCTUnwrap(page.animation)
        #if os(macOS)
            let side: CGFloat = 32
        #else
            let side: CGFloat = 128
        #endif
        let root = ZStack {
            Color.black
            ScrollView {
                AnimatedReaderImage(
                    poster: page.image, animation: animation, active: true, scrolling: true, mode: .fit
                )
                .frame(width: side, height: side)
            }
            .frame(width: side, height: side)
        }.ignoresSafeArea()
        #if os(macOS)
            let host = NSHostingView(rootView: root)
            let panel = NSPanel(
                contentRect: NSRect(x: 2, y: 10, width: side, height: side),
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.contentView = host
            // An off-screen or fully covered window intentionally pauses playback.
            panel.ignoresMouseEvents = true
            panel.orderFront(nil)
            defer { panel.close() }
            func render() throws -> CGImage {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                return try XCTUnwrap(bitmap.cgImage)
            }
        #else
            let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
            let host = UIHostingController(rootView: root)
            let window = UIWindow(windowScene: scene)
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            let view = try XCTUnwrap(host.view)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
            func render() throws -> CGImage {
                let image = renderer.image { context in
                    let rect = view.bounds
                    context.cgContext.translateBy(x: side / 2 - rect.midX, y: side / 2 - rect.midY)
                    view.drawHierarchy(in: rect, afterScreenUpdates: true)
                }
                return try XCTUnwrap(image.cgImage)
            }
        #endif
        var channels = Set<Int>()
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(32))
            let values = try pixel(render(), x: 3)
            if let max = values.max(), max > 150, let min = values.min(), min < 100,
                let index = values.firstIndex(of: max)
            {
                channels.insert(index)
            }
            if channels.count == 3 { break }
        }
        XCTAssertEqual(channels.count, 3)
    }

    func testLoopAndTimingLimits() {
        XCTAssertEqual(ReaderAnimation.passes(nil), 1)
        XCTAssertNil(ReaderAnimation.passes(0))
        XCTAssertEqual(ReaderAnimation.passes(1), 1)
        XCTAssertEqual(ReaderAnimation.passes(2), 2)
        XCTAssertEqual(ReaderAnimation.seconds(0), 0.1)
        XCTAssertEqual(ReaderAnimation.seconds(.nan), 0.1)
        XCTAssertEqual(ReaderAnimation.seconds(0.02), 0.02)
    }

    func testFiniteLoopAndCancellation() async throws {
        var bytes = try XCTUnwrap(Data(base64Encoded: gif))
        let field = try XCTUnwrap(bytes.range(of: Data("NETSCAPE2.0".utf8)))
        bytes[field.upperBound + 2] = 1
        let art = try XCTUnwrap(ImageCache.readerArtwork(.archive(bytes), maxPixelSize: 200))
        let stream = ReaderFrameStream(try XCTUnwrap(art.animation))
        for _ in 0..<6 {
            let value = await stream.next()
            XCTAssertNotNil(value)
        }
        let finished = await stream.next()
        XCTAssertNil(finished)
        let active = ReaderFrameStream(try XCTUnwrap(art.animation))
        let test = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await active.next()
        }
        let stopped = await test.value
        XCTAssertNil(stopped)
        let initial = await active.next()
        XCTAssertNil(initial?.image)
    }
}
