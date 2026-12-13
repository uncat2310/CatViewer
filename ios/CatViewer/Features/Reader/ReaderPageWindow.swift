import Foundation
import SwiftUI
import UIKit

/// Pure, bounds-safe spread descriptor for paged reader modes.
struct ReaderSpread: Identifiable, Equatable, Sendable {
    let logicalIndex: Int
    let firstPage: Int
    let lastPage: Int
    /// Pages ordered visually from left to right (already reversed for RTL double-page spreads).
    let visualPages: [Int]

    var id: Int { logicalIndex }
}

func readerStride(for mode: ReadingMode) -> Int {
    mode.isDoublePage ? 2 : 1
}

func readerSpreadCount(totalPages: Int, mode: ReadingMode) -> Int {
    let total = max(1, totalPages)
    let stride = readerStride(for: mode)
    return max(1, (total + stride - 1) / stride)
}

func readerLogicalSpreadIndex(for page: Int, totalPages: Int, mode: ReadingMode) -> Int {
    let total = max(1, totalPages)
    let clampedPage = min(max(1, page), total)
    let stride = readerStride(for: mode)
    let count = readerSpreadCount(totalPages: total, mode: mode)
    return min(max(0, (clampedPage - 1) / stride), count - 1)
}

func readerVisualSlot(forLogicalSpread logicalIndex: Int, spreadCount: Int, mode: ReadingMode) -> Int {
    let count = max(1, spreadCount)
    let clampedLogical = min(max(0, logicalIndex), count - 1)
    return mode.isRTL ? (count - 1 - clampedLogical) : clampedLogical
}

func readerLogicalSpread(forVisualSlot visualSlot: Int, spreadCount: Int, mode: ReadingMode) -> Int {
    let count = max(1, spreadCount)
    let clampedVisual = min(max(0, visualSlot), count - 1)
    return mode.isRTL ? (count - 1 - clampedVisual) : clampedVisual
}

func readerSpread(atVisualSlot visualSlot: Int, totalPages: Int, mode: ReadingMode) -> ReaderSpread {
    let total = max(1, totalPages)
    let stride = readerStride(for: mode)
    let count = readerSpreadCount(totalPages: total, mode: mode)
    let logical = readerLogicalSpread(forVisualSlot: visualSlot, spreadCount: count, mode: mode)
    let first = min(total, max(1, logical * stride + 1))
    let last = min(total, max(first, first + stride - 1))
    let pages = mode.isRTL ? Array((first...last).reversed()) : Array(first...last)
    return ReaderSpread(logicalIndex: logical, firstPage: first, lastPage: last, visualPages: pages)
}

func readerStepPage(current: Int, delta: Int, totalPages: Int, mode: ReadingMode) -> Int? {
    let total = max(1, totalPages)
    let clamped = min(max(1, current), total)
    let stride = readerStride(for: mode)
    let groupStart = ((clamped - 1) / stride) * stride + 1
    let dest = groupStart + delta * stride
    return (1...total).contains(dest) ? dest : nil
}

/// Computes strict priority page prefetch order (visible pages first, then forward or backward lookahead).
func readerPageOrder(page: Int, total: Int, stride: Int, ahead: Int, backwards: Bool) -> [Int] {
    guard total > 0, stride > 0 else { return [] }
    let clampedPage = min(max(1, page), total)
    let first = ((clampedPage - 1) / stride) * stride + 1
    let end = min(total, max(first, first + stride - 1))
    var order: [Int] = [clampedPage]
    for visible in first...end where visible != clampedPage {
        order.append(visible)
    }
    if ahead > 0 {
        if backwards {
            if first > 1 {
                for p in Swift.stride(from: first - 1, through: max(1, first - ahead), by: -1) {
                    order.append(p)
                }
            }
            if end < total { order.append(end + 1) }
        } else {
            if end < total {
                for p in (end + 1)...min(total, end + ahead) {
                    order.append(p)
                }
            }
            if first > 1 { order.append(first - 1) }
        }
    }
    return order
}

func shouldAutoRetryPrefetch(errorMessage: String?, attempts: Int, now: Date, nextRetryAt: Date, urgent: Bool) -> Bool {
    guard let msg = errorMessage, !msg.isEmpty else { return false }
    if msg.contains("配额") || msg.contains("原图链接") || msg.contains("尚未下载") || msg.contains("登录") {
        return false
    }
    let maxAttempts = urgent ? 3 : 2
    return attempts < maxAttempts && now >= nextRetryAt
}

struct PageMedia: Equatable {
    let fileURL: URL
    let image: UIImage
    let aspectRatio: CGFloat
    let revision: Int
}

@MainActor
@Observable
final class ReaderPageWindow {
    private(set) var states: [Int: LoadState<PageMedia>] = [:]
    private(set) var readyCount: Int = 0

    private struct SlotMeta {
        var task: Task<Void, Never>?
        var autoRetries: Int = 0
        var nextRetryAt: Date = .distantPast
        var revision: Int = 0
    }

    private let repository: GalleryRepository
    private let request: ReaderRequest
    private let quality: PictureQuality
    private let session: Session
    private let metaMinutes: Int
    private let cacheMb: Int

    private var meta: [Int: SlotMeta] = [:]
    private var ordered: [Int] = []
    private var visible: Set<Int> = []
    private var retained: Set<Int> = []
    private var maxDecodePixels: CGFloat = 2400
    private var indexWarmTask: Task<Void, Never>?
    private var retryPumpTask: Task<Void, Never>?

    init(
        repository: GalleryRepository,
        request: ReaderRequest,
        quality: PictureQuality,
        session: Session,
        metaMinutes: Int,
        cacheMb: Int
    ) {
        self.repository = repository
        self.request = request
        self.quality = quality
        self.session = session
        self.metaMinutes = metaMinutes
        self.cacheMb = cacheMb
    }

    func state(for page: Int) -> LoadState<PageMedia> {
        states[page] ?? LoadState(busy: true)
    }

    func update(page: Int, stride: Int, prefetchDistance: Int, backwards: Bool, maxDecodePixels: CGFloat) {
        self.maxDecodePixels = max(1200, maxDecodePixels)
        let total = max(1, request.gallery.pages)
        let safeStride = max(1, stride)
        let clampedPage = min(max(1, page), total)
        let effectiveAhead: Int = {
            if request.offline || quality == .standard { return prefetchDistance }
            if quality == .preferred { return min(prefetchDistance, 4) }
            return min(prefetchDistance, 2)
        }()

        let nextOrder = readerPageOrder(
            page: clampedPage,
            total: total,
            stride: safeStride,
            ahead: effectiveAhead,
            backwards: backwards
        )
        let groupStart = ((clampedPage - 1) / safeStride) * safeStride + 1
        let visibleCount = min(safeStride, nextOrder.count, max(0, total - groupStart + 1))
        let nextVisible = Set(nextOrder.prefix(max(1, visibleCount)))
        let newlyVisible = nextVisible.subtracting(visible)

        visible = nextVisible
        ordered = nextOrder
        var keep = Set(nextOrder)
        let retainLow = max(1, clampedPage - safeStride - 1)
        let retainHigh = min(total, clampedPage + safeStride + 1)
        if retainLow <= retainHigh {
            for p in retainLow...retainHigh {
                keep.insert(p)
            }
        }
        retained = keep

        // Evict far-offscreen decoded bitmaps to stay lean on memory
        for (p, _) in states where !retained.contains(p) {
            meta[p]?.task?.cancel()
            meta.removeValue(forKey: p)
            states.removeValue(forKey: p)
        }

        for p in visible {
            if newlyVisible.contains(p), states[p]?.error != nil {
                states[p] = LoadState(busy: true)
            }
            if states[p]?.error == nil {
                load(page: p, reload: false)
            }
        }

        if !request.offline {
            indexWarmTask?.cancel()
            indexWarmTask = Task {
                await repository.warmPageIndex(
                    gallery: request.gallery,
                    currentPage: clampedPage,
                    session: session,
                    metaMinutes: metaMinutes
                )
            }
        }

        recount()
        pump()
    }

    func retry(page: Int, reload: Bool = false) {
        meta[page]?.task?.cancel()
        var m = meta[page] ?? SlotMeta()
        m.task = nil
        m.autoRetries = 0
        m.nextRetryAt = .distantPast
        m.revision += 1
        meta[page] = m
        let existing = reload ? states[page]?.value : nil
        states[page] = LoadState(value: existing, busy: true)
        load(page: page, reload: reload)
    }

    func dispose() {
        indexWarmTask?.cancel()
        retryPumpTask?.cancel()
        for (_, m) in meta { m.task?.cancel() }
        meta.removeAll()
        states.removeAll()
        readyCount = 0
    }

    private func recount() {
        readyCount = ordered.filter { states[$0]?.value != nil }.count
    }

    private func pump() {
        let visibleLoading = !request.offline && visible.contains { p in
            states[p]?.value == nil && meta[p]?.task != nil
        }
        let baseLimit: Int = {
            if request.offline || quality == .standard { return 5 }
            if quality == .preferred { return 2 }
            return 1
        }()
        let limit = visibleLoading ? min(baseLimit, 2) : baseLimit
        let activeBackground = meta.filter { !visible.contains($0.key) && $0.value.task != nil }.count
        var available = max(0, limit - activeBackground)
        let now = Date()
        let offscreen = ordered.filter { !visible.contains($0) }
        let immediateNext = Set(offscreen.prefix(2))
        var earliestRetryDelay: TimeInterval = .infinity

        for p in offscreen {
            guard available > 0 else { break }
            if meta[p]?.task != nil || states[p]?.value != nil { continue }
            let err = states[p]?.error
            if err == nil {
                available -= 1
                load(page: p, reload: false)
            } else {
                var m = meta[p] ?? SlotMeta()
                let urgent = immediateNext.contains(p)
                let maxAttempts = urgent ? 3 : 2
                if shouldAutoRetryPrefetch(errorMessage: err, attempts: m.autoRetries, now: now, nextRetryAt: m.nextRetryAt, urgent: urgent) {
                    m.autoRetries += 1
                    meta[p] = m
                    states[p] = LoadState(busy: true)
                    available -= 1
                    load(page: p, reload: false)
                } else if m.autoRetries < maxAttempts && m.nextRetryAt > now {
                    earliestRetryDelay = min(earliestRetryDelay, m.nextRetryAt.timeIntervalSince(now))
                }
            }
        }

        if earliestRetryDelay.isFinite && retryPumpTask == nil {
            let waitSec = min(4.0, max(0.3, earliestRetryDelay))
            retryPumpTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(waitSec))
                guard let self, !Task.isCancelled else { return }
                self.retryPumpTask = nil
                self.pump()
            }
        }
    }

    private func load(page: Int, reload: Bool) {
        if meta[page]?.task != nil || (!reload && states[page]?.value != nil) { return }
        let decodeMax = maxDecodePixels
        var slot = meta[page] ?? SlotMeta()
        let revision = slot.revision
        if states[page] == nil {
            states[page] = LoadState(busy: true)
        }

        let task = Task { [weak self] in
            guard let self else { return }
            do {
                let fileURL = try await self.repository.page(
                    gallery: self.request.gallery,
                    number: page,
                    quality: self.quality,
                    session: self.session,
                    metaMinutes: self.metaMinutes,
                    cacheMb: self.cacheMb,
                    offline: self.request.offline,
                    reload: reload
                )
                try Task.checkCancellation()
                let decoded: (UIImage, CGFloat)? = await Task.detached(priority: .userInitiated) {
                    guard let img = ImageCache.downsample(fileURL: fileURL, maxPixelSize: decodeMax) else {
                        return nil
                    }
                    let aspect = ImageCache.imageAspectRatio(at: fileURL)
                    return (img, aspect)
                }.value
                try Task.checkCancellation()
                guard let (img, aspect) = decoded else {
                    throw CatError("无法解码本页图片，请重试。")
                }
                self.meta[page]?.autoRetries = 0
                self.meta[page]?.nextRetryAt = .distantPast
                self.states[page] = LoadState(value: PageMedia(fileURL: fileURL, image: img, aspectRatio: aspect, revision: revision))
            } catch {
                if Task.isCancelled || error.isCancellationError { return }
                var m = self.meta[page] ?? SlotMeta()
                let backoff: TimeInterval = m.autoRetries == 0 ? 1.2 : 3.0
                m.nextRetryAt = Date().addingTimeInterval(backoff)
                self.meta[page] = m
                self.states[page] = LoadState(value: self.states[page]?.value, error: error.userMessage)
            }
            self.meta[page]?.task = nil
            self.recount()
            self.pump()
        }
        slot.task = task
        meta[page] = slot
    }
}
