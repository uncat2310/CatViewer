package org.ehviewer.mobile

import android.content.Context
import android.graphics.BitmapFactory
import android.os.SystemClock
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import coil.ImageLoader
import coil.request.ErrorResult
import coil.request.ImageRequest
import coil.size.Precision
import coil.size.Scale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File

@Immutable
internal data class PageFile(val file: File, val aspect: Float, val revision: Long, val motion: PageMotion? = null)

@Immutable
internal data class PageDecodeSize(val width: Int, val height: Int, val fit: Fit) {
    fun request(context: Context, image: PageFile, animate: Boolean = false): ImageRequest = ImageRequest.Builder(context)
        .data(image.file)
        .memoryCacheKey("${image.file.path}:${image.revision}:$width:$height:$fit")
        .precision(Precision.INEXACT)
        .allowHardware(true)
        .apply {
            if (animate && image.motion != null) enablePageAnimation(this@PageDecodeSize)
            if (fit == Fit.Actual) size(4096, 4096)
            else size(width.coerceAtLeast(1), height.coerceAtLeast(1))
        }
        .scale(if (fit == Fit.Width) Scale.FILL else Scale.FIT)
        .crossfade(false)
        .build()
}

internal fun readerSpreadCount(total: Int, stride: Int): Int {
    val safeTotal = total.coerceAtLeast(1)
    val safeStride = stride.coerceAtLeast(1)
    return ((safeTotal + safeStride - 1) / safeStride).coerceAtLeast(1)
}

internal fun readerSpreadIndex(page: Int, total: Int, stride: Int): Int {
    val safeTotal = total.coerceAtLeast(1)
    val safeStride = stride.coerceAtLeast(1)
    val clamped = page.coerceIn(1, safeTotal)
    val count = readerSpreadCount(safeTotal, safeStride)
    return ((clamped - 1) / safeStride).coerceIn(0, count - 1)
}

internal fun readerSpreadPages(index: Int, total: Int, stride: Int, rtl: Boolean): List<Int> {
    val safeTotal = total.coerceAtLeast(1)
    val safeStride = stride.coerceAtLeast(1)
    val count = readerSpreadCount(safeTotal, safeStride)
    val safeIndex = index.coerceIn(0, count - 1)
    val first = (safeIndex * safeStride + 1).coerceIn(1, safeTotal)
    val last = (first + safeStride - 1).coerceIn(first, safeTotal)
    return (first..last).let { if (rtl) it.reversed() else it }.toList()
}

internal fun readerSpreadStart(page: Int, total: Int, stride: Int): Int {
    val safeTotal = total.coerceAtLeast(1)
    val safeStride = stride.coerceAtLeast(1)
    val clamped = page.coerceIn(1, safeTotal)
    return ((clamped - 1) / safeStride) * safeStride + 1
}

internal fun readerStepDestination(current: Int, delta: Int, total: Int, stride: Int): Int? {
    val safeTotal = total.coerceAtLeast(1)
    val safeStride = stride.coerceAtLeast(1)
    val dest = readerSpreadStart(current, safeTotal, safeStride) + delta * safeStride
    return if (dest in 1..safeTotal) dest else null
}

internal fun readerPageOrder(page: Int, total: Int, stride: Int, ahead: Int, backwards: Boolean): List<Int> {
    if (total <= 0 || stride <= 0) return emptyList()
    val clamped = page.coerceIn(1, total)
    val first = readerSpreadStart(clamped, total, stride)
    val end = minOf(total, maxOf(first, first + stride - 1))
    val forward = (end + 1)..minOf(total, end + ahead)
    val back = (first - 1) downTo maxOf(1, first - ahead)
    return buildList {
        add(clamped)
        for (visible in first..end) if (visible != clamped) add(visible)
        if (ahead > 0) {
            if (backwards) {
                addAll(back)
                if (end < total) add(end + 1)
            } else {
                addAll(forward)
                if (first > 1) add(first - 1)
            }
        }
    }
}

internal fun shouldAutoRetryPrefetch(
    errorMessage: String?,
    attempts: Int,
    nowMs: Long,
    nextRetryAtMs: Long,
    urgent: Boolean
): Boolean {
    if (errorMessage.isNullOrBlank()) return false
    if ("配额" in errorMessage || "原图链接" in errorMessage || "尚未下载" in errorMessage || "登录" in errorMessage) {
        return false
    }
    val maxAttempts = if (urgent) 3 else 2
    return attempts < maxAttempts && nowMs >= nextRetryAtMs
}

/** Lifecycle and priority of each image are independent of its page composition. */
internal class ReaderPageWindow(
    private val context: Context,
    private val repository: GalleryRepository,
    private val loader: ImageLoader,
    private val scope: CoroutineScope,
    private val request: ReaderRequest,
    private val quality: PictureQuality
) {
    private class Slot {
        val state = mutableStateOf(Load<PageFile>(busy = true))
        var transfer: Job? = null
        var decode: Job? = null
        var mounted: Int = 0
        var autoRetries: Int = 0
        var nextRetryAt: Long = 0L
        var revision: Long = 0L
    }

    private val pages = mutableMapOf<Int, Slot>()
    private val decodeSlots = Semaphore(3)
    private val _readyCount = mutableIntStateOf(0)
    val readyCount: State<Int> = _readyCount
    private var ordered = listOf(request.start)
    private var visible = setOf(request.start)
    private var retained = (maxOf(1, request.start - 2)..minOf(request.gallery.pages, request.start + 6)).toSet()
    private var near = emptySet<Int>()
    private var size: PageDecodeSize? = null
    private var scrollingMode: Boolean = false
    private var indexWarmJob: Job? = null
    private var retryPumpJob: Job? = null

    fun observe(number: Int): State<Load<PageFile>> = slot(number).state

    fun mount(number: Int) {
        slot(number).mounted++
        if (number in visible) {
            present(number)
        } else {
            // Let pump() schedule offscreen pages in strict priority order so page 1 primes showKey cleanly
            // without a 6-way cold burst dropping page 3.
            pump()
        }
    }

    fun unmount(number: Int) {
        val slot = pages[number] ?: return
        slot.mounted = (slot.mounted - 1).coerceAtLeast(0)
        if (slot.mounted == 0 && number !in retained) forget(number, slot)
    }

    fun present(number: Int) {
        val item = slot(number)
        if (item.state.value.error == null) load(number)
    }

    fun update(
        number: Int,
        stride: Int,
        distance: Int,
        backwards: Boolean,
        spec: PageDecodeSize,
        scrolling: Boolean = false
    ) {
        val total = request.gallery.pages.coerceAtLeast(1)
        val safeStride = stride.coerceAtLeast(1)
        val clamped = number.coerceIn(1, total)
        val prefetch = when {
            request.offline || quality == PictureQuality.Standard -> distance
            quality == PictureQuality.Preferred -> minOf(distance, 4)
            else -> minOf(distance, 2)
        }
        val next = readerPageOrder(clamped, total, safeStride, prefetch, backwards)
        val groupStart = readerSpreadStart(clamped, total, safeStride)
        val visibleCount = minOf(safeStride, next.size, (total - groupStart + 1).coerceAtLeast(0))
        val nextVisible = next.take(visibleCount).toSet()
        val enteredScroll = scrolling && !scrollingMode
        scrollingMode = scrolling
        if (size != spec) pages.values.forEach { it.decode?.cancel(); it.decode = null }
        val newlyVisible = nextVisible - visible
        visible = nextVisible
        ordered = next
        near = if (spec.fit == Fit.Actual) emptySet() else next.subList(visibleCount, minOf(next.size, visibleCount + safeStride + 4)).toSet()
        size = spec
        val retainLow = (clamped - safeStride - 1).coerceAtLeast(1)
        val retainHigh = (clamped + safeStride + 1).coerceAtMost(total)
        retained = (next + (retainLow..retainHigh)).toSet()
        pages.toList().forEach { (id, slot) ->
            if (id !in retained && slot.mounted == 0) {
                forget(id, slot)
            } else if (id !in near && id !in visible && slot.decode != null) {
                slot.decode?.cancel()
                slot.decode = null
            }
        }
        if (enteredScroll) {
            pages.forEach { (_, slot) ->
                val page = slot.state.value.value
                if (page != null && page.aspect <= 0f) {
                    scope.launch {
                        val measured = measureAspect(page.file)
                        if (slot.state.value.value == page) {
                            slot.state.value = slot.state.value.copy(value = page.copy(aspect = measured))
                        }
                    }
                }
            }
        }
        visible.forEach {
            val s = slot(it)
            if (it in newlyVisible && s.state.value.error != null) {
                s.state.value = Load(busy = true)
            }
            present(it)
            warm(it)
        }
        if (!request.offline) {
            indexWarmJob?.cancel()
            indexWarmJob = scope.launch { repository.warmPageIndex(request.gallery, clamped) }
        }
        recount()
        pump()
    }

    fun retry(number: Int, reload: Boolean = false) {
        val slot = slot(number)
        slot.transfer?.cancel()
        slot.transfer = null
        slot.decode?.cancel()
        slot.decode = null
        slot.autoRetries = 0
        slot.nextRetryAt = 0L
        slot.revision++
        slot.state.value = if (reload) Load(slot.state.value.value, busy = true) else Load(busy = true)
        load(number, reload)
    }

    fun decodeFailed(number: Int, image: PageFile) {
        val slot = slot(number)
        if (slot.state.value.value == image && !slot.state.value.busy) {
            slot.state.value = Load(error = "无法显示本页图片，请重试。")
            recount()
        }
    }

    fun dispose() {
        indexWarmJob?.cancel()
        indexWarmJob = null
        retryPumpJob?.cancel()
        retryPumpJob = null
        ordered = emptyList()
        visible = emptySet()
        near = emptySet()
        retained = emptySet()
        pages.toList().forEach { (number, slot) -> forget(number, slot) }
        _readyCount.intValue = 0
    }

    private fun forget(number: Int, slot: Slot) {
        slot.transfer?.cancel()
        slot.decode?.cancel()
        pages.remove(number)
    }

    private fun recount() {
        _readyCount.intValue = ordered.count { pages[it]?.state?.value?.value != null }
    }

    private fun pump() {
        val visibleStillLoading = !request.offline && visible.any { id ->
            val s = pages[id]
            s != null && s.state.value.value == null && s.transfer?.isActive == true
        }
        val baseLimit = when {
            request.offline || quality == PictureQuality.Standard -> 5
            quality == PictureQuality.Preferred -> 2
            else -> 1
        }
        val activeBackground = pages.count { (number, slot) ->
            number !in visible && slot.transfer?.isActive == true
        }
        // Prioritize the visible page completely before launching new background prefetch transfers.
        var available = if (visibleStillLoading) 0 else (baseLimit - activeBackground).coerceAtLeast(0)
        val now = SystemClock.elapsedRealtime()
        var earliestRetryDelay = Long.MAX_VALUE

        // readerPageOrder always places the whole visible spread first.
        for (index in visible.size until ordered.size) {
            val number = ordered[index]
            warm(number)
            if (available <= 0) continue
            val state = slot(number)
            if (state.transfer?.isActive == true || state.state.value.value != null) continue
            val err = state.state.value.error
            if (err == null) {
                available--
                load(number)
            } else {
                val urgent = index - visible.size < 2
                if (shouldAutoRetryPrefetch(err, state.autoRetries, now, state.nextRetryAt, urgent)) {
                    state.autoRetries++
                    state.state.value = Load(busy = true)
                    available--
                    load(number)
                } else if (state.nextRetryAt > now &&
                    shouldAutoRetryPrefetch(err, state.autoRetries, state.nextRetryAt, state.nextRetryAt, urgent)
                ) {
                    earliestRetryDelay = minOf(earliestRetryDelay, state.nextRetryAt - now)
                }
            }
        }

        if (earliestRetryDelay < Long.MAX_VALUE && retryPumpJob?.isActive != true) {
            retryPumpJob = scope.launch {
                delay(earliestRetryDelay.coerceIn(300L, 4_000L))
                retryPumpJob = null
                pump()
            }
        }
    }

    private fun load(number: Int, reload: Boolean = false) {
        val item = slot(number)
        if (item.transfer?.isActive == true || (!reload && item.state.value.value != null)) return
        item.transfer = scope.launch {
            val outcome = readerResult {
                val file = repository.page(request.gallery, number, quality, request.offline, reload)
                val scrolling = scrollingMode
                val revision = item.revision
                withContext(Dispatchers.IO) {
                    PageFile(file, if (scrolling) measureAspect(file) else 0f, revision, pageMotion(file))
                }
            }
            item.state.value = outcome.fold(
                onSuccess = {
                    item.autoRetries = 0
                    item.nextRetryAt = 0L
                    Load(it)
                },
                onFailure = { error ->
                    val backoffMs = if (item.autoRetries == 0) 1_200L else 3_000L
                    item.nextRetryAt = SystemClock.elapsedRealtime() + backoffMs
                    Load(item.state.value.value, error = error.userMessage())
                }
            )
            item.transfer = null
            recount()
            if (number in visible) warm(number)
            pump()
        }
    }

    private fun warm(number: Int) {
        if (number !in near && number !in visible) return
        val slot = slot(number)
        val spec = size ?: return
        val page = slot.state.value.value ?: return
        // A mounted page already has an AsyncImage request. Warm only offscreen pages.
        if (slot.mounted > 0 || slot.decode != null) return
        slot.decode = scope.launch {
            try {
                val result = decodeSlots.withPermit { loader.execute(spec.request(context, page)) }
                if (result is ErrorResult && slot.decode === coroutineContext[Job]) slot.decode = null
            } catch (t: Throwable) {
                if (slot.decode === coroutineContext[Job]) slot.decode = null
                throw t
            }
        }
    }

    private suspend fun measureAspect(file: File): Float = withContext(Dispatchers.IO) {
        val dimensions = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeFile(file.path, dimensions)
        if (dimensions.outWidth > 0 && dimensions.outHeight > 0) {
            dimensions.outWidth.toFloat() / dimensions.outHeight
        } else 0.72f
    }

    private fun slot(number: Int) = pages.getOrPut(number, ::Slot)
}
