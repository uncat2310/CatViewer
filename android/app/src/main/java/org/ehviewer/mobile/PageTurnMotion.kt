package org.ehviewer.mobile

import android.animation.ValueAnimator
import androidx.compose.animation.core.Easing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.tween
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.awaitHorizontalTouchSlopOrCancellation
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.util.VelocityTracker
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.sign

// Both distance and velocity are measured in viewport widths, independent of density or refresh rate.
internal fun turnDirection(distance: Float, index: Int, count: Int): Int {
    val direction = distance.sign.toInt()
    return if (index + direction in 0 until count) direction else 0
}

internal fun shouldFinishTurn(progress: Float, velocity: Float): Boolean = when {
    velocity < -0.55f -> false
    velocity > 0.75f -> true
    else -> progress >= 0.22f
}

internal fun turnTilt(startY: Float, y: Float): Float =
    ((startY - 0.5f) * 0.46f + (startY - y) * 0.85f).coerceIn(-0.32f, 0.32f)

// Cubic Hermite interpolation matches the finger's release speed and stops without overshoot.
internal fun settleFraction(t: Float, slope: Float): Float =
    t * t * (3f - 2f * t) + slope * t * (1f - t) * (1f - t)

/** One owner for drags, taps and keys. Only the drawing layer observes continuous changes. */
internal class PageTurnMotion(
    private val scope: CoroutineScope,
    private val style: PageTurnStyle,
    private val rtl: Boolean,
    private val count: Int,
    private val index: () -> Int,
    private val prepare: (Int) -> Unit,
    private val settled: (Int, Int?) -> Unit
) {
    var direction by mutableIntStateOf(0)
        private set
    var progress by mutableFloatStateOf(0f)
        private set
    var tilt by mutableFloatStateOf(0.14f)
        private set
    private var animation: Job? = null
    private var completing = false
    private var pendingPage: Int? = null
    private var dragging = false
    private val canAnimate get() = style != PageTurnStyle.None && ValueAnimator.areAnimatorsEnabled()

    private fun finish(destination: Int, page: Int?) {
        completing = false
        direction = 0
        progress = 0f
        settled(destination, page)
    }

    fun jump(destination: Int, page: Int) {
        animation?.cancel()
        dragging = false
        prepare(destination)
        val delta = destination - index()
        if (abs(delta) != 1 || !canAnimate) {
            finish(destination, page)
            return
        }
        if (direction != delta) {
            progress = 0f
            tilt = 0.14f
            direction = delta
        }
        settle(delta, page)
    }

    private fun settle(delta: Int, page: Int? = null, speed: Float = 0f) {
        val destination = index() + delta
        val target = if (delta == 0) 0f else 1f
        val remaining = abs(target - progress)
        if (!canAnimate || remaining < 0.001f || direction == 0) {
            finish(destination, page)
            return
        }
        val base = when {
            delta == 0 -> 175
            style == PageTurnStyle.Curl -> 310
            else -> 245
        }
        val duration = (base * remaining / (1f + 0.12f * abs(speed))).toInt().coerceIn(85, base)
        completing = delta != 0
        pendingPage = page
        val slope = (speed * (target - progress).sign * duration / (1000f * remaining)).coerceIn(0f, 3f)
        val easing = Easing { settleFraction(it, slope) }
        animation = scope.launch {
            animate(progress, target, animationSpec = tween(duration, easing = easing)) { p, _ ->
                progress = p
            }
            // A cancelled animation never commits an obsolete page or resets a new gesture.
            finish(destination, page)
        }
    }

    suspend fun track(input: PointerInputScope, zoomed: () -> Boolean) = with(input) {
        val tracker = VelocityTracker()
        val logicalSign = if (rtl) 1f else -1f
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            if (zoomed()) return@awaitEachGesture
            var beyondSlop = 0f
            val start = awaitHorizontalTouchSlopOrCancellation(down.id) { change, dx ->
                if (!zoomed() && currentEvent.changes.size == 1) {
                    beyondSlop = dx
                    change.consume()
                }
            } ?: return@awaitEachGesture
            animation?.cancel()
            // Repeated swipes advance again. A reverse swipe picks up the moving sheet in place.
            if (completing && direction * beyondSlop * logicalSign > 0f) {
                finish(index() + direction, pendingPage)
            }
            completing = false
            dragging = true
            val animated = canAnimate
            val width = size.width.coerceAtLeast(1)
            val height = size.height.coerceAtLeast(1)
            val startY = down.position.y / height
            val initialTilt = if (direction == 0) turnTilt(startY, startY) else tilt
            val origin = progress * direction
            tracker.resetTracking()
            tracker.addPosition(down.uptimeMillis, down.position)
            var pointer = start
            while (dragging) {
                val dx = pointer.position.x - start.position.x + beyondSlop
                val offset = (origin + dx * logicalSign / width).coerceIn(-1f, 1f)
                val next = turnDirection(offset, index(), count)
                if (animated && next != direction) {
                    direction = next
                    if (next != 0) prepare(index() + next)
                }
                val targetTilt = turnTilt(startY, pointer.position.y / height)
                val blend = if (origin == 0f) 1f else (abs(dx) * 10f / width).coerceAtMost(1f)
                tilt = initialTilt + (targetTilt - initialTilt) * blend
                progress = if (next == 0) 0f else abs(offset)
                tracker.addPosition(pointer.uptimeMillis, pointer.position)
                pointer.consume()

                // After horizontal slop, keep vertical-only movements for the fold as well.
                val change = awaitPointerEvent().changes.singleOrNull()
                if (!dragging) break
                if (change == null || change.id != down.id || change.isConsumed || zoomed()) {
                    settle(0)
                    break
                }
                if (!change.pressed) {
                    val velocity = if (change.uptimeMillis - pointer.uptimeMillis > 100) 0f
                    else tracker.calculateVelocity().x * logicalSign * next / width
                    settle(if (shouldFinishTurn(progress, velocity)) next else 0, speed = velocity)
                    break
                }
                pointer = change
            }
            dragging = false
        }
    }
}
