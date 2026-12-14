import CoreImage
import SwiftUI

/// Work in visual coordinates so mouse drags, trackpad swipes and arrows agree in RTL.
struct TurnGeometry {
    let slot: Int
    let count: Int
    let width: CGFloat

    func direction(distance: CGFloat, projected: CGFloat) -> Int {
        let threshold = min(100, width * 0.18)
        guard abs(distance) >= 12,
            abs(distance) >= threshold || (abs(projected) >= threshold && distance.sign == projected.sign)
        else { return 0 }
        if projected.sign != distance.sign && abs(projected) > threshold { return 0 }
        let move = distance < 0 ? 1 : -1
        return (0..<count).contains(slot + move) ? move : 0
    }
}

private final class CanvasHolder {
    @MainActor lazy var canvas = TurnCanvas(frame: .zero)
}

struct PageStrip: View {
    let reader: Reading
    let size: CGSize
    let displayScale: CGFloat
    @State private var holder = CanvasHolder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var canvas: TurnCanvas { holder.canvas }

    private var slot: Int { readerVisualSlot(forPage: reader.page, totalPages: reader.total, mode: reader.mode) }
    private var count: Int { readerSpreadCount(totalPages: reader.total, mode: reader.mode) }
    @GestureState private var dragging = false
    private var style: PageTurnStyle { reduceMotion ? .none : reader.model.preferences.pageTurn }
    private func spread(_ index: Int) -> ReaderSpread {
        readerSpread(atVisualSlot: index, totalPages: reader.total, mode: reader.mode)
    }

    @ViewBuilder private var sheet: some View {
        let current = reader.spread
        let images = HStack(spacing: 0) {
            ForEach(current.visualPages, id: \.self) { number in
                ReaderImage(
                    reader: reader, number: number, width: size.width / CGFloat(current.visualPages.count),
                    height: size.height, scale: 1, displayScale: displayScale)
            }
        }
        if reader.fit == .width {
            ScrollView(.vertical) {
                images.frame(minHeight: size.height, alignment: .center)
            }
            .onScrollGeometryChange(for: CGFloat.self) {
                $0.contentOffset.y + $0.contentInsets.top
            } action: { _, value in
                canvas.scroll = max(0, value)
            }
        } else {
            images
        }
    }

    var body: some View {
        let current = slot
        // Scope identity to the page only. Replacing the overlay on every
        // turn would cancel the release animation and lose its previous slot.
        ZStack {
            sheet.task { await preloadNeighbors(of: current) }.id(current)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .contentShape(Rectangle())
        .overlay {
            TurnOverlay(canvas: canvas, slot: current, changed: turnToSlot).allowsHitTesting(false).accessibilityHidden(
                true)
        }
        .simultaneousGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .local)
                .updating($dragging) { _, isDown, _ in isDown = true }
                .onChanged { drag in
                    if abs(drag.translation.width) >= abs(drag.translation.height) || canvas.pair != nil {
                        let anchor = drag.startLocation.y / max(1, size.height)
                        track(drag.translation.width, anchor: anchor, dy: drag.translation.height)
                    }
                }
                .onEnded { drag in
                    if abs(drag.translation.width) > abs(drag.translation.height) {
                        finish(
                            drag.translation.width, drag.predictedEndTranslation.width,
                            velocity: drag.velocity.width)
                    } else {
                        finish(0, 0)
                    }
                }
        )
        .allowsWindowActivationEvents()
        .background {
            PageWheel(
                onTrack: { track($0) }, onFinish: { finish($0, $1) }, onStep: reader.step,
                turnOnWheel: reader.fit == .screen)
        }
        .onChange(of: dragging) {
            if !dragging && canvas.targetSlot == nil && canvas.pair != nil { finish(0, 0) }
        }
        .onChange(of: style) { canvas.reset() }
        .onChange(of: reader.fit) {
            canvas.reset()
            canvas.scroll = 0
        }
        .onDisappear { canvas.reset() }
    }

    private func turnToSlot(_ old: Int, _ new: Int) {
        defer { canvas.scroll = 0 }
        if canvas.targetSlot == new { return }
        guard reader.animateTurn, abs(new - old) == 1, prepare(from: old, to: new) else {
            canvas.reset()
            return
        }
        let end = destination(from: old, to: new)
        canvas.track(1 - end, tilt: -0.20)
        canvas.settle(end, slot: new)
    }

    private func preloadNeighbors(of current: Int) async {
        guard let book = reader.local else { return }
        let forward = reader.mode.isRTL ? -1 : 1
        for position in [current + forward, current - forward] where (0..<count).contains(position) {
            let neighbors = spread(position).visualPages
            let pixels = ReaderImage.decodeTarget(
                fitted: reader.fitsWindow, width: size.width / CGFloat(neighbors.count),
                height: size.height, scale: displayScale)
            for page in neighbors {
                guard !Task.isCancelled else { return }
                _ = try? await reader.localImages.load(page, from: book, pixels: pixels, urgent: false)
            }
        }
    }

    private func surface(_ position: Int, scroll: CGFloat) -> PageSurface? {
        var images = [CIImage]()
        for page in spread(position).visualPages {
            guard let image = reader.localImages.cached(page) ?? reader.pages?.state(for: page).value?.image,
                let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
            else { return nil }
            images.append(CIImage(cgImage: cg))
        }
        return PageSurface(images: images, viewport: size, fitWidth: reader.fit == .width, scroll: scroll)
    }

    private func destination(from: Int, to: Int) -> CGFloat { (to > from) != reader.mode.isRTL ? 1 : 0 }

    private func prepare(from: Int, to: Int) -> Bool {
        guard style != .none, (0..<count).contains(to),
            let source = surface(from, scroll: canvas.scroll), let target = surface(to, scroll: 0)
        else { return false }
        let forward = destination(from: from, to: to) == 1
        var color = NSColor.windowBackgroundColor
        canvas.effectiveAppearance.performAsCurrentDrawingAppearance {
            color = NSColor.underPageBackgroundColor.usingColorSpace(.sRGB) ?? .windowBackgroundColor
        }
        let scene = TurnScene(
            front: forward ? source : target, under: forward ? target : source,
            size: size, rtl: reader.mode.isRTL, style: style, background: CIColor(cgColor: color.cgColor))
        canvas.begin(scene, slots: min(from, to)...max(from, to))
        return true
    }

    private func track(_ distance: CGFloat, anchor: CGFloat = 0.82, dy: CGFloat = 0) {
        guard style != .none else { return }
        let next = slot + (distance < 0 ? 1 : -1)
        if distance == 0 || !(0..<count).contains(next) {
            canvas.reset()
            return
        }
        if canvas.pair?.contains(next) != true || canvas.pair?.contains(slot) != true || canvas.targetSlot != nil {
            guard prepare(from: slot, to: next) else {
                canvas.reset()
                return
            }
        }
        guard let scene = canvas.scene else { return }
        let end = destination(from: slot, to: next)
        let travel = max(1, (scene.front.bounds.width + scene.under.bounds.width) / 2)
        // Keep the folded edge visible while held, including past the opposite margin.
        let progress = min(style == .curl && end == 1 ? 0.90 : 1, abs(distance) / travel)
        let lean = (0.5 - anchor) * 0.56 - dy / max(1, size.height) * 0.85
        canvas.track(end == 1 ? progress : 1 - progress, tilt: max(-0.44, min(0.44, lean)))
    }

    private func finish(_ distance: CGFloat, _ projected: CGFloat, velocity: CGFloat = 0) {
        let width = canvas.scene.map { ($0.front.bounds.width + $0.under.bounds.width) / 2 } ?? size.width
        let layout = TurnGeometry(slot: slot, count: count, width: width)
        let move = layout.direction(distance: distance, projected: projected)
        let next = slot + move
        if let pair = canvas.pair, pair.contains(next) {
            let end: CGFloat = next == (reader.mode.isRTL ? pair.lowerBound : pair.upperBound) ? 1 : 0
            canvas.settle(end, slot: next, velocity: velocity)
        }
        if move != 0 {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { reader.arrow(move) }
        }
    }
}

/// Observe only scroll events over a fitted page in this window. Do not steal scrolling
/// from the thumbnail list, other readers, the inspector, or a magnified image.
private struct PageWheel: NSViewRepresentable {
    let onTrack: (CGFloat) -> Void
    let onFinish: (CGFloat, CGFloat) -> Void
    let onStep: (Int) -> Void
    let turnOnWheel: Bool

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ view: WheelView, context: Context) { view.input = self }
    static func dismantleNSView(_ view: WheelView, coordinator: ()) { view.detach() }

    final class WheelView: NSView {
        var input: PageWheel?
        private var monitor: Any?
        private var distance: CGFloat = 0
        private var lastWheel: TimeInterval = -.infinity
        private var lastDelta: CGFloat = 0
        private var lastMotion: TimeInterval = 0
        private var tracking = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            detach()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.window === event.window, self.window != nil,
                    !self.isHiddenOrHasHiddenAncestor
                else { return event }
                return self.handle(event) ? nil : event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            tracking = false
        }

        private func handle(_ event: NSEvent) -> Bool {
            guard let input else { return false }
            let point = convert(event.locationInWindow, from: nil)
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                if tracking { input.onFinish(0, 0) }
                tracking = false
                distance = 0
                lastDelta = 0
            }
            guard tracking || bounds.contains(point) else { return false }
            guard event.momentumPhase.isEmpty else { return false }
            if event.phase.contains(.cancelled) || event.phase.contains(.ended) {
                guard tracking else { return false }
                let recent = event.timestamp - lastMotion < 0.09
                let projected = distance + (recent ? lastDelta * 5 : 0)
                tracking = false
                if event.phase.contains(.cancelled) {
                    input.onFinish(0, 0)
                } else {
                    input.onFinish(distance, projected)
                }
                distance = 0
                return true
            }
            guard event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY
            if event.phase.isEmpty {
                guard input.turnOnWheel, dy != 0, abs(dy) > abs(dx) else { return false }
                if event.timestamp - lastWheel >= 0.12 {
                    lastWheel = event.timestamp
                    input.onStep(dy < 0 ? 1 : -1)
                }
                return true
            }
            guard tracking || (abs(dx) > abs(dy) && dx != 0) else { return false }
            tracking = true
            distance += dx
            if dx != 0 {
                lastDelta = dx
                lastMotion = event.timestamp
            }
            input.onTrack(distance)
            return true
        }
    }
}
