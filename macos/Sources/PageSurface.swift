import CoreImage
import CoreImage.CIFilterBuiltins
import Metal
import SwiftUI

/// All coordinates are points in the reader viewport. A sheet includes exactly
/// the visible images of one spread, never the side margins of the window.
struct PageSurface {
    let image: CIImage
    let bounds: CGRect

    init?(images: [CIImage], viewport: CGSize, fitWidth: Bool, scroll: CGFloat) {
        guard !images.isEmpty, viewport.width > 0, viewport.height > 0 else { return nil }
        let column = viewport.width / CGFloat(images.count)
        let fitted = images.map { image in
            let sx = column / image.extent.width
            let scale = fitWidth ? sx : min(sx, viewport.height / image.extent.height)
            return image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        let width = fitted.reduce(CGFloat.zero) { $0 + $1.extent.width }
        let height = fitted.map(\.extent.height).max() ?? 0
        let visibleHeight = min(viewport.height, height)
        bounds = CGRect(
            x: (viewport.width - width) / 2, y: (viewport.height - visibleHeight) / 2,
            width: width, height: visibleHeight)
        let bottom =
            height <= viewport.height
            ? bounds.minY : viewport.height - height + min(max(0, scroll), height - viewport.height)
        var x = bounds.minX
        var combined = CIImage.empty()
        for item in fitted {
            let y = bottom + (height - item.extent.height) / 2
            let positioned = item.transformed(
                by: CGAffineTransform(
                    translationX: x - item.extent.minX, y: y - item.extent.minY))
            combined = positioned.composited(over: combined)
            x += item.extent.width
        }
        image = combined.cropped(to: bounds)
    }
}

/// Retain source textures for the entire gesture. Going back traverses the
/// same physical transition in reverse, including the face of the turning page.
struct TurnScene {
    let front: PageSurface
    let under: PageSurface
    let rtl: Bool
    let style: PageTurnStyle
    let viewport: CGRect
    let backdrop: CIImage
    private let verso: CIImage

    init(front: PageSurface, under: PageSurface, size: CGSize, rtl: Bool, style: PageTurnStyle, background: CIColor) {
        self.front = front
        self.under = under
        self.rtl = rtl
        self.style = style
        self.viewport = CGRect(origin: .zero, size: size)
        self.backdrop = CIImage(color: background).cropped(to: viewport)
        // Paper backing. Core Image mirrors the texture and shades the bend.
        let ink = front.image.applyingFilter(
            "CIColorControls",
            parameters: [kCIInputSaturationKey: 0.48, kCIInputContrastKey: 0.30, kCIInputBrightnessKey: 0.30])
        self.verso = ink
    }

    func frame(at fraction: CGFloat, tilt: CGFloat) -> CIImage {
        let p = max(0, min(1, fraction))
        if p == 0 { return front.image.composited(over: backdrop) }
        if p == 1 { return under.image.composited(over: backdrop) }
        let width = front.bounds.width * (1 - p) + under.bounds.width * p
        let span = CGRect(x: viewport.midX - width / 2, y: 0, width: width, height: viewport.height)
        let sign: CGFloat = rtl ? -1 : 1
        let page: CIImage
        switch style {
        case .curl:
            let curl = CIFilter.pageCurlWithShadowTransition()
            let rect = front.bounds
            curl.inputImage = front.image
            curl.targetImage = .empty()
            curl.backsideImage = verso
            curl.extent = rect
            curl.shadowExtent = rect
            let lift = sin(.pi * p)
            curl.time = Float(p)
            curl.angle = Float((rtl ? 0 : CGFloat.pi) + sign * tilt * (0.55 + 0.45 * lift))
            curl.radius = Float(min(rect.width, rect.height) * (0.035 + 0.09 * lift))
            curl.shadowAmount = Float(0.52 * lift)
            curl.shadowSize = Float(0.12 + 0.28 * lift)
            // Let the back of the turned sheet leave the viewport at the end
            // of the release instead of vanishing suddenly in the side margin.
            let exit = min(1, max(0, (p - 0.90) / 0.10))
            let sweep = -sign * (rect.minX + rect.width * 0.12) * exit * exit
            let paper = (curl.outputImage ?? front.image)
                .transformed(by: CGAffineTransform(translationX: sweep, y: 0))
            page = paper.composited(over: under.image).cropped(to: viewport)
        case .slide, .cover:
            // Join the actual page edges, even for portrait/landscape pairs.
            let distance = (front.bounds.width + under.bounds.width) / 2
            let frontX = -sign * p * distance
            let underX = style == .slide ? sign * (1 - p) * distance : sign * (width - under.bounds.width) / 2
            let moving = front.image.transformed(by: CGAffineTransform(translationX: frontX, y: 0))
            var base = under.image.transformed(by: CGAffineTransform(translationX: underX, y: 0))
            if style == .cover {
                let edge = rtl ? moving.extent.minX : moving.extent.maxX
                let shadow = CIFilter.linearGradient()
                shadow.point0 = CGPoint(x: edge, y: 0)
                shadow.point1 = CGPoint(x: edge + sign * min(18, width * 0.04), y: 0)
                shadow.color0 = CIColor(red: 0, green: 0, blue: 0, alpha: 0.23 * sin(.pi * p))
                shadow.color1 = .clear
                if let shade = shadow.outputImage {
                    base = shade.cropped(to: base.extent.intersection(moving.extent.insetBy(dx: -20, dy: 0)))
                        .composited(over: base)
                }
            }
            page = moving.composited(over: base).cropped(to: span)
        case .none: page = front.image
        }
        return page.composited(over: backdrop).cropped(to: viewport)
    }
}

/// Demand-driven GPU canvas. SwiftUI continues to own the stationary page,
/// error states, keyboard focus and accessibility. No idle display link.
@MainActor
final class TurnCanvas: NSView {
    private static let queue = MTLCreateSystemDefaultDevice()?.makeCommandQueue()
    private static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .priorityRequestLow: false]
        if let queue { return CIContext(mtlDevice: queue.device, options: options) }
        return CIContext(options: options)
    }()
    private static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
    private var output: CAMetalLayer?
    private var link: CADisplayLink?
    private let frameSlots = DispatchSemaphore(value: 2)
    private var start: CFTimeInterval = 0
    private var duration: CFTimeInterval = 0
    private var from: CGFloat = 0
    private var to: CGFloat = 0
    private var tilt: CGFloat = 0
    private var pending = false
    private var tapped = false
    var presentedSlot: Int?
    private(set) var scene: TurnScene?
    private(set) var fraction: CGFloat = 0
    private(set) var pair: ClosedRange<Int>?
    private(set) var targetSlot: Int?
    var scroll: CGFloat = 0

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        isHidden = true
        if let queue = Self.queue {
            let surface = CAMetalLayer()
            surface.device = queue.device
            surface.framebufferOnly = false
            surface.pixelFormat = .bgra8Unorm
            surface.colorspace = Self.colorSpace
            surface.isOpaque = true
            layer?.addSublayer(surface)
            output = surface
        }
    }
    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func setFrameSize(_ newSize: NSSize) {
        if scene != nil && frame.size != newSize { reset() }
        super.setFrameSize(newSize)
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        if scene != nil { reset() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { reset() }
    }

    func begin(_ scene: TurnScene, slots: ClosedRange<Int>) {
        self.scene = scene
        pair = slots
        targetSlot = nil
        duration = 0
        tapped = false
        if link == nil {
            let timer = displayLink(target: self, selector: #selector(tick(_:)))
            if let rate = window?.screen?.maximumFramesPerSecond, rate > 60 {
                timer.preferredFrameRateRange = CAFrameRateRange(
                    minimum: 60, maximum: Float(rate), preferred: Float(rate))
            }
            timer.add(to: .main, forMode: .common)
            link = timer
        }
    }

    func track(_ value: CGFloat, tilt: CGFloat) {
        fraction = min(1, max(0, value))
        self.tilt = tilt
        targetSlot = nil
        duration = 0
        pending = true
        if isHidden { drawFrame() }
    }

    func settle(_ end: CGFloat, slot: Int, velocity: CGFloat = 0) {
        guard let scene else { return }
        targetSlot = slot
        from = fraction
        to = end
        let travel = Double(abs(end - from))
        tapped = travel >= 0.999
        // Keep the destination through SwiftUI's slot change, even for a completed drag.
        start = CACurrentMediaTime()
        let full = scene.style == .curl ? 0.40 : 0.25
        duration =
            travel <= 0.001 ? 0.016 : max(0.09, full * sqrt(travel) / (1 + min(0.9, Double(abs(velocity)) / 1800)))
        // A hidden window or sleeping display may suspend CADisplayLink before the last tick.
        // A newer drag clears duration or replaces start, and must not be reset by this one.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration + 0.025) { [weak self, start] in
            guard let self, self.duration > 0, self.start == start else { return }
            self.reset()
        }
    }

    @objc private func tick(_ timer: CADisplayLink) {
        if duration > 0 {
            let t = max(0, (timer.targetTimestamp - start) / duration)
            if t >= 1 {
                reset()
                return
            }
            let eased = tapped ? t * t * (3 - 2 * t) : 1 - pow(1 - t, 3)
            fraction = from + (to - from) * eased
            pending = true
        }
        if pending { drawFrame() }
    }

    private func drawFrame() {
        guard let scene, bounds.width > 0, bounds.height > 0 else { return }
        let scale = min(window?.backingScaleFactor ?? 1, 3000 / max(bounds.width, bounds.height))
        let rect = CGRect(
            origin: .zero,
            size: CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded()))
        let image = scene.frame(at: fraction, tilt: tilt).transformed(
            by: CGAffineTransform(
                scaleX: rect.width / scene.viewport.width, y: rect.height / scene.viewport.height))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if let output, let command = Self.queue?.makeCommandBuffer() {
            if output.frame != bounds { output.frame = bounds }
            if output.drawableSize != rect.size { output.drawableSize = rect.size }
            // Keep the latest gesture sample pending when the GPU is behind.
            guard frameSlots.wait(timeout: .now()) == .success else { return }
            guard let drawable = output.nextDrawable() else {
                frameSlots.signal()
                return
            }
            let target = CIRenderDestination(mtlTexture: drawable.texture, commandBuffer: command)
            target.colorSpace = Self.colorSpace
            target.isFlipped = true
            do { _ = try Self.context.startTask(toRender: image, to: target) } catch {
                frameSlots.signal()
                reset()
                return
            }
            command.addCompletedHandler { [frameSlots] _ in frameSlots.signal() }
            command.present(drawable)
            command.commit()
        } else {
            layer?.contents = Self.context.createCGImage(image, from: rect)
        }
        pending = false
        isHidden = false
    }

    func reset() {
        link?.invalidate()
        link = nil
        duration = 0
        pending = false
        scene = nil
        pair = nil
        targetSlot = nil
        isHidden = true
        layer?.contents = nil
    }
}

struct TurnOverlay: NSViewRepresentable {
    let canvas: TurnCanvas
    let slot: Int
    let changed: (Int, Int) -> Void
    func makeNSView(context: Context) -> TurnCanvas {
        canvas.presentedSlot = slot
        return canvas
    }
    func updateNSView(_ view: TurnCanvas, context: Context) {
        let old = view.presentedSlot
        view.presentedSlot = slot
        if let old, old != slot { changed(old, slot) }
    }
    static func dismantleNSView(_ view: TurnCanvas, coordinator: ()) { view.reset() }
}
