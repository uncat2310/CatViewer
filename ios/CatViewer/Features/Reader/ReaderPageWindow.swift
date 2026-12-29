import Foundation
import SwiftUI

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

func readerVisualSlot(forPage page: Int, totalPages: Int, mode: ReadingMode) -> Int {
    let count = readerSpreadCount(totalPages: totalPages, mode: mode)
    let logical = readerLogicalSpreadIndex(for: page, totalPages: totalPages, mode: mode)
    return readerVisualSlot(forLogicalSpread: logical, spreadCount: count, mode: mode)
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
    let image: PlatformImage
    let aspectRatio: CGFloat
    let revision: Int
    var animation: ReaderAnimation? = nil
}

/// Isolated per-page observable box so offscreen prefetch completions never invalidate the visible page.
@MainActor
@Observable
final class PageSlotState {
    var state: LoadState<PageMedia> = LoadState(busy: true)
    var isInSpread = false
}

@MainActor
@Observable
final class ReaderPageWindow {
    private(set) var readyCount: Int = 0

    private struct SlotMeta {
        var task: Task<Void, Never>?
        var autoRetries: Int = 0
        var nextRetryAt: Date = .distantPast
        var revision: Int = 0
        var diskError: String? = nil
    }

    @ObservationIgnored private let repository: GalleryRepository
    @ObservationIgnored private let request: ReaderRequest
    @ObservationIgnored private let quality: PictureQuality
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let metaMinutes: Int
    @ObservationIgnored private let cacheMb: Int

    @ObservationIgnored private var slots: [Int: PageSlotState] = [:]
    @ObservationIgnored private var meta: [Int: SlotMeta] = [:]
    @ObservationIgnored private var diskReadyPages: Set<Int> = []
    @ObservationIgnored private var ordered: [Int] = []
    @ObservationIgnored private var visible: Set<Int> = []
    @ObservationIgnored private var ramRetained: Set<Int> = []
    @ObservationIgnored private var maxDecodePixels: CGFloat = 2400
    @ObservationIgnored private var hasPrimedRoute: Bool = false
    @ObservationIgnored private var indexWarmTask: Task<Void, Never>?
    @ObservationIgnored private var retryPumpTask: Task<Void, Never>?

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

    func slot(for page: Int) -> PageSlotState {
        if let existing = slots[page] { return existing }
        let created = PageSlotState()
        slots[page] = created
        return created
    }

    func state(for page: Int) -> LoadState<PageMedia> {
        slots[page]?.state ?? LoadState(busy: true)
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

        for p in visible.subtracting(nextVisible) { slots[p]?.isInSpread = false }
        for p in newlyVisible { slot(for: p).isInSpread = true }
        visible = nextVisible
        ordered = nextOrder

        // Keep neighboring spreads for animation, independent of the longer disk prefetch queue.
        var ramRadius = max(5, safeStride * 2 + 1)
        #if os(macOS)
            if self.maxDecodePixels > 2048 { ramRadius = safeStride + 1 }
        #endif
        let ramLow = max(1, clampedPage - ramRadius)
        let ramHigh = min(total, clampedPage + ramRadius)
        let previousRAM = ramRetained
        let nextRAM = Set(ramLow...ramHigh).union(nextVisible)
        ramRetained = nextRAM

        let keepTasks = Set(nextOrder).union(nextRAM)
        for p in Array(meta.keys) where !keepTasks.contains(p) {
            meta[p]?.task?.cancel()
            meta.removeValue(forKey: p)
        }

        // Release far-offscreen decoded bitmaps from RAM while keeping PageSlotState box identity intact
        // so mounted SwiftUI / UIPageViewController views never observe a detached stale box.
        // Only the previous RAM window can own decoded images. A long book may
        // have thousands of empty slot boxes, none of which need visiting here.
        for p in previousRAM where !nextRAM.contains(p) {
            if let box = slots[p], box.state.value != nil { box.state = LoadState(busy: true) }
        }

        for p in visible {
            let box = slot(for: p)
            if newlyVisible.contains(p), box.state.error != nil {
                box.state = LoadState(busy: true)
                meta[p]?.diskError = nil
            }
            if box.state.value == nil && box.state.error == nil {
                load(page: p, decodeToRAM: true, reload: false)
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
        m.diskError = nil
        meta[page] = m
        diskReadyPages.remove(page)
        let box = slot(for: page)
        let existing = reload ? box.state.value : nil
        box.state = LoadState(value: existing, busy: true)
        load(page: page, decodeToRAM: true, reload: reload)
    }

    func dispose() {
        indexWarmTask?.cancel()
        retryPumpTask?.cancel()
        for (_, m) in meta { m.task?.cancel() }
        meta.removeAll()
        for page in visible { slots[page]?.isInSpread = false }
        visible.removeAll()
        slots.removeAll()
        diskReadyPages.removeAll()
        readyCount = 0
    }

    private func recount() {
        let next = ordered.reduce(0) { sum, p in
            let isReady = slots[p]?.state.value != nil || diskReadyPages.contains(p)
            return sum + (isReady ? 1 : 0)
        }
        if readyCount != next {
            readyCount = next
        }
    }

    private func pump() {
        let visibleLoading =
            !request.offline
            && visible.contains { p in
                slots[p]?.state.value == nil && meta[p]?.task != nil
            }
        // On cold online reader open, let the first visible page prime `showKey` before fanning out parallel prefetch.
        if !request.offline && !hasPrimedRoute && visibleLoading {
            return
        }

        let baseLimit: Int = {
            if request.offline || quality == .standard { return 5 }
            if quality == .preferred { return 2 }
            return 1
        }()
        let limit = visibleLoading ? min(baseLimit, 2) : baseLimit
        let activeBackground = meta.reduce(into: 0) { count, item in
            if item.value.task != nil && !visible.contains(item.key) { count += 1 }
        }
        var available = max(0, limit - activeBackground)
        let now = Date()
        let offscreen = ordered.filter { !visible.contains($0) }
        let immediateNext = Set(offscreen.prefix(2))
        var earliestRetryDelay: TimeInterval = .infinity

        for p in offscreen {
            guard available > 0 else { break }
            if meta[p]?.task != nil { continue }

            let wantsRAM = ramRetained.contains(p)
            if wantsRAM {
                if slots[p]?.state.value != nil { continue }
            } else if diskReadyPages.contains(p) {
                continue
            }

            let err = wantsRAM ? (slots[p]?.state.error ?? meta[p]?.diskError) : meta[p]?.diskError
            if err == nil {
                available -= 1
                load(page: p, decodeToRAM: wantsRAM, reload: false)
            } else {
                var m = meta[p] ?? SlotMeta()
                let urgent = immediateNext.contains(p)
                let maxAttempts = urgent ? 3 : 2
                if shouldAutoRetryPrefetch(
                    errorMessage: err, attempts: m.autoRetries, now: now, nextRetryAt: m.nextRetryAt, urgent: urgent)
                {
                    m.autoRetries += 1
                    m.diskError = nil
                    meta[p] = m
                    if wantsRAM {
                        slot(for: p).state = LoadState(busy: true)
                    }
                    available -= 1
                    load(page: p, decodeToRAM: wantsRAM, reload: false)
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

    private func load(page: Int, decodeToRAM: Bool, reload: Bool) {
        if meta[page]?.task != nil { return }
        if !reload && decodeToRAM && slots[page]?.state.value != nil { return }
        if !reload && !decodeToRAM && diskReadyPages.contains(page) { return }

        let decodeMax = maxDecodePixels
        var slotMeta = meta[page] ?? SlotMeta()
        let revision = slotMeta.revision
        let isUrgent = visible.contains(page)
        if decodeToRAM && slots[page] == nil {
            slots[page] = PageSlotState()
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
                self.diskReadyPages.insert(page)
                self.hasPrimedRoute = true
                self.meta[page]?.autoRetries = 0
                self.meta[page]?.nextRetryAt = .distantPast
                self.meta[page]?.diskError = nil

                if self.ramRetained.contains(page) {
                    let priority: TaskPriority = isUrgent ? .userInitiated : .utility
                    let decoded = await Task.detached(priority: priority) {
                        ImageCache.readerArtwork(.file(fileURL), maxPixelSize: decodeMax)
                    }.value
                    try Task.checkCancellation()
                    guard let decoded else {
                        throw CatError("无法解码本页图片，请重试。")
                    }
                    if self.ramRetained.contains(page) {
                        let size = decoded.image.size
                        let aspect = size.height > 0 ? size.width / size.height : 0.72
                        self.slot(for: page).state = LoadState(
                            value: PageMedia(
                                fileURL: fileURL, image: decoded.image, aspectRatio: aspect, revision: revision,
                                animation: decoded.animation)
                        )
                    }
                }
            } catch {
                if Task.isCancelled { return }
                var m = self.meta[page] ?? SlotMeta()
                let backoff: TimeInterval = m.autoRetries == 0 ? 1.2 : 3.0
                m.nextRetryAt = Date().addingTimeInterval(backoff)
                m.diskError = error.userMessage
                self.meta[page] = m
                if self.ramRetained.contains(page) {
                    let box = self.slot(for: page)
                    box.state = LoadState(value: box.state.value, error: error.userMessage)
                }
            }
            self.meta[page]?.task = nil
            self.recount()
            self.pump()
        }
        slotMeta.task = task
        meta[page] = slotMeta
    }
}
