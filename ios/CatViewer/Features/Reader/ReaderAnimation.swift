import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A preview, a page-turn snapshot and the first paint all use the same still.
struct ReaderArtwork {
    let image: PlatformImage
    let animation: ReaderAnimation?
}

enum ReaderImageSource: Sendable {
    case file(URL)
    case archive(Data)

    func open() -> CGImageSource? {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        switch self {
        case .file(let url): return CGImageSourceCreateWithURL(url as CFURL, options)
        case .archive(let data): return CGImageSourceCreateWithData(data as CFData, options)
        }
    }

    var retainedBytes: Int {
        if case .archive(let data) = self { return data.count }
        return 0
    }
}

/// Keep a file reference (or the compressed CBZ entry), never an array of full-sized frames.
final class ReaderAnimation: Sendable, Equatable {
    static func == (lhs: ReaderAnimation, rhs: ReaderAnimation) -> Bool { lhs === rhs }

    let input: ReaderImageSource
    let maxPixels: Int
    let format: UTType
    let count: Int

    init?(input: ReaderImageSource, source: CGImageSource, maxPixelSize: CGFloat) {
        guard let type = CGImageSourceGetType(source) as String?,
            type == UTType.gif.identifier || type == UTType.webP.identifier
        else { return nil }
        let count = CGImageSourceGetCount(source)
        guard count > 1 else { return nil }
        self.input = input
        self.count = count
        self.format = type == UTType.gif.identifier ? .gif : .webP
        self.maxPixels = min(2560, max(64, Int(maxPixelSize)))
    }

    static func seconds(_ delay: Double?) -> Double {
        guard let delay, delay.isFinite, delay >= 0.011 else { return 0.1 }
        return min(delay, 65_535)
    }

    /// ImageIO already converts the GIF repeat field into a total pass count.
    static func passes(_ loops: Int?) -> Int? {
        guard let loops, loops >= 0 else { return 1 }
        return loops == 0 ? nil : loops
    }
}

/// One serial decoder per visible animation. Decode the next frame while the current one is on screen.
actor ReaderFrameStream {
    struct Frame {
        let image: CGImage?
        let duration: Double
    }

    private let animation: ReaderAnimation
    private var source: CGImageSource?
    private var index = 0
    private var remaining: Int?
    private var cache: [Int: Frame] = [:]
    private var cacheSmallLoop = false
    private var availableCacheBytes = 4 * 1024 * 1024

    init(_ animation: ReaderAnimation) {
        self.animation = animation
    }

    func next() -> Frame? {
        guard !Task.isCancelled else { return nil }
        return autoreleasepool {
            let gif = animation.format == .gif
            let key = gif ? kCGImagePropertyGIFDictionary : kCGImagePropertyWebPDictionary
            if source == nil {
                guard let opened = animation.input.open(), CGImageSourceGetCount(opened) == animation.count,
                    CGImageSourceGetType(opened) as String? == animation.format.identifier
                else { return nil }
                source = opened
                let properties = CGImageSourceCopyProperties(opened, nil) as? [CFString: Any]
                let metadata = properties?[key] as? [CFString: Any]
                let loops = metadata?[gif ? kCGImagePropertyGIFLoopCount : kCGImagePropertyWebPLoopCount] as? Int
                remaining = ReaderAnimation.passes(loops)
            }
            guard let source, remaining != 0 else { return nil }
            let current = index
            index += 1
            if index == animation.count {
                index = 0
                if let passes = remaining { remaining = passes - 1 }
            }
            if let cached = cache[current] { return cached }
            let properties = CGImageSourceCopyPropertiesAtIndex(source, current, nil) as? [CFString: Any]
            let metadata = properties?[key] as? [CFString: Any]
            let raw = metadata?[gif ? kCGImagePropertyGIFUnclampedDelayTime : kCGImagePropertyWebPUnclampedDelayTime]
            let clamped = metadata?[gif ? kCGImagePropertyGIFDelayTime : kCGImagePropertyWebPDelayTime]
            let seconds = ReaderAnimation.seconds((raw ?? clamped) as? Double)
            // A nil frame image selects the existing poster without decoding frame zero twice.
            var image: CGImage?
            if current != 0 {
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCacheImmediately: true,
                    kCGImageSourceThumbnailMaxPixelSize: animation.maxPixels,
                ]
                guard let decoded = CGImageSourceCreateThumbnailAtIndex(source, current, options as CFDictionary)
                else { return nil }
                image = decoded
                let cost = decoded.bytesPerRow * decoded.height
                if current == 1 {
                    cacheSmallLoop = animation.count <= 60 && cost <= availableCacheBytes / (animation.count - 1)
                }
                if cacheSmallLoop {
                    // Never grow the cache if later frames have a different stride or size.
                    if cost <= availableCacheBytes {
                        availableCacheBytes -= cost
                    } else {
                        cacheSmallLoop = false
                        cache.removeAll(keepingCapacity: false)
                    }
                }
                CGImageSourceRemoveCacheAtIndex(source, current)
            }
            let result = Frame(image: image, duration: seconds)
            if current == 0 || cacheSmallLoop { cache[current] = result }
            return result
        }
    }
}

// UIPageViewController hosts can report SwiftUI's default background phase even in a visible
// scene. Observe the window that owns this specific image, including split-screen and minimization.
#if os(macOS)
    private struct ReaderWindowProbe: NSViewRepresentable {
        @Binding var visible: Bool

        final class Probe: NSView {
            var report: ((Bool) -> Void)?

            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                let center = NotificationCenter.default
                center.removeObserver(self)
                if let window {
                    center.addObserver(
                        self, selector: #selector(refresh), name: NSWindow.didChangeOcclusionStateNotification,
                        object: window)
                }
                refresh()
            }

            @objc private func refresh() {
                DispatchQueue.main.async { [weak self] in
                    self?.report?(self?.window?.occlusionState.contains(.visible) == true)
                }
            }
        }

        func makeNSView(context: Context) -> Probe {
            let probe = Probe()
            probe.report = { visible = $0 }
            return probe
        }

        func updateNSView(_ view: Probe, context: Context) {}
    }
#else
    private struct ReaderWindowProbe: UIViewRepresentable {
        @Binding var visible: Bool

        final class Probe: UIView {
            var report: ((Bool) -> Void)?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                let center = NotificationCenter.default
                center.removeObserver(self)
                if let window, let scene = window.windowScene {
                    center.addObserver(
                        self, selector: #selector(refresh), name: UIScene.didActivateNotification, object: scene)
                    center.addObserver(
                        self, selector: #selector(pause), name: UIScene.willDeactivateNotification, object: scene)
                    center.addObserver(
                        self, selector: #selector(refresh), name: UIWindow.didBecomeVisibleNotification, object: window)
                    center.addObserver(
                        self, selector: #selector(pause), name: UIWindow.didBecomeHiddenNotification, object: window)
                }
                refresh()
            }

            @objc private func pause() { report?(false) }

            @objc private func refresh() {
                DispatchQueue.main.async { [weak self] in
                    let window = self?.window
                    self?.report?(
                        window?.isHidden == false && window?.windowScene?.activationState == .foregroundActive)
                }
            }
        }

        func makeUIView(context: Context) -> Probe {
            let probe = Probe()
            probe.report = { visible = $0 }
            return probe
        }

        func updateUIView(_ view: Probe, context: Context) {}
    }
#endif

/// Only the image view redraws at frame rate. Outer gestures, controls and page tracking stay untouched.
struct AnimatedReaderImage: View {
    let poster: PlatformImage
    let animation: ReaderAnimation
    let active: Bool
    let scrolling: Bool
    let mode: ContentMode
    @State private var windowVisible = false
    @State private var inViewport = false
    @State private var frame: CGImage?

    private var playing: Bool { active && windowVisible && (!scrolling || inViewport) }

    private var picture: Image {
        if playing, let frame { return Image(decorative: frame, scale: 1) }
        #if os(macOS)
            return Image(nsImage: poster)
        #else
            return Image(uiImage: poster)
        #endif
    }

    var body: some View {
        picture.resizable().interpolation(.high)
            .aspectRatio(poster.size.width / max(1, poster.size.height), contentMode: mode)
            .background { ReaderWindowProbe(visible: $windowVisible).allowsHitTesting(false) }
            .onGeometryChange(for: Bool.self) { proxy in
                guard scrolling, let viewport = proxy.bounds(of: .scrollView) else { return true }
                return viewport.intersects(CGRect(origin: .zero, size: proxy.size))
            } action: {
                inViewport = $0
            }
            .task(id: playing) {
                frame = nil
                guard playing else { return }
                let frames = ReaderFrameStream(animation)
                let clock = ContinuousClock()
                var deadline = clock.now
                while !Task.isCancelled, let next = await frames.next() {
                    if clock.now < deadline {
                        do { try await clock.sleep(until: deadline) } catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    frame = next.image
                    deadline = max(clock.now, deadline).advanced(by: .seconds(next.duration))
                }
            }
    }
}
