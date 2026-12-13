package org.ehviewer.mobile

import android.graphics.Canvas
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Shader
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.nativeCanvas
import androidx.compose.ui.graphics.toArgb
import androidx.core.graphics.withSave
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin

// The two halves of a half-cylinder have the same projected widths, in reverse order.
// Precompute the unit arc once. Four short sections are enough across the narrow curved rim.
private const val SEGMENTS = 4
private const val STEP = (PI / (2 * SEGMENTS)).toFloat()
private val projected = FloatArray(SEGMENTS + 1) { sin(it * STEP) - 1f }
private const val BACK_OFFSET = (PI - 2).toFloat()

internal fun foldAngle(progress: Float, tilt: Float, width: Float, height: Float): Float {
    val envelope = 4f * progress * (1f - progress)
    return tilt * envelope * min(1f, 1.65f * width / height.coerceAtLeast(1f))
}

private fun shading(colors: List<Color>) = Paint().apply {
    shader = LinearGradient(0f, 0f, 1f, 0f, colors.map { it.toArgb() }.toIntArray(), null, Shader.TileMode.CLAMP)
}

private fun Canvas.band(x: Float, width: Float, reach: Float, paint: Paint) = withSave {
    translate(x, 0f)
    scale(width, 1f)
    drawRect(0f, -reach, 1f, reach, paint)
}

/**
 * Work in coordinates normal to the fold. The inner graphics layer replays the same display
 * list for the front and reverse, without capturing a bitmap or decoding a second image.
 */
internal fun Modifier.turnSheet(
    motion: PageTurnMotion,
    style: PageTurnStyle,
    rtl: Boolean,
    forward: Boolean,
    paper: Color
): Modifier = drawWithCache {
    val dark = paper.luminance() < 0.5f
    val reverse = Paint().apply {
        color = paper.copy(alpha = if (dark) 0.76f else 0.83f).toArgb()
    }
    val shadow = shading(listOf(Color.Black.copy(alpha = 0.27f), Color.Black.copy(alpha = 0.08f), Color.Transparent))
    val rim = shading(listOf(
        Color.Transparent, Color.Black.copy(alpha = 0.12f),
        Color.White.copy(alpha = if (dark) 0.18f else 0.36f), Color.Black.copy(alpha = 0.32f)
    ))
    val reach = size.width + size.height
    val shadowWidth = min(size.width, size.height) * 0.046f
    onDrawWithContent {
        val p = if (forward) motion.progress else 1f - motion.progress
        if (p <= 0f) {
            drawContent()
        } else if (p < 1f) {
            val canvas = drawContext.canvas.nativeCanvas
            val w = size.width
            val h = size.height
            val x = w * (1f - p)
            val strength = (min(p, 1f - p) * 12f).coerceAtMost(1f)
            shadow.alpha = (255 * strength).toInt()
            if (style == PageTurnStyle.Cover) {
                canvas.withSave {
                    translate(if (rtl) w * p else -w * p, 0f)
                    drawContent()
                    band(if (rtl) 0f else w, if (rtl) -shadowWidth else shadowWidth, reach, shadow)
                }
            } else {
                val angle = foldAngle(p, motion.tilt, w, h) * (180f / PI.toFloat())
                val radius = min(w, h) * 0.105f * 4f * p * (1f - p)
                canvas.withSave {
                    if (rtl) {
                        translate(w, 0f)
                        scale(-1f, 1f)
                    }
                    translate(x, h / 2f)
                    rotate(angle)
                    band(0f, shadowWidth + radius * 0.6f, reach, shadow)
                    drawPaper(this, x, angle, rtl, radius, reach, reverse)
                    band(-radius * 1.6f, radius * 1.6f, reach, rim)
                }
            }
        }
    }
}

private fun ContentDrawScope.drawPaper(
    canvas: Canvas, x: Float, angle: Float, rtl: Boolean, radius: Float, reach: Float, reverse: Paint
) {
    val w = size.width
    val h = size.height
    fun section(left: Float, right: Float, source: Float, scale: Float, back: Boolean) {
        canvas.withSave {
            if (!clipRect(left, -reach, right, reach)) return@withSave
            translate(left - source * scale, 0f)
            scale(scale, 1f)
            rotate(-angle)
            translate(-x, -h / 2f)
            if (rtl) {
                translate(w, 0f)
                scale(-1f, 1f)
            }
            drawContent()
            if (back) drawRect(0f, 0f, w, h, reverse)
        }
    }
    section(-reach, -radius, -reach, 1f, false)
    section(-reach, -radius, reach + BACK_OFFSET * radius, -1f, true)
    for (i in 0 until SEGMENTS) {
        val left = projected[i] * radius
        val right = projected[i + 1] * radius
        val scale = (projected[i + 1] - projected[i]) / STEP
        section(left, right, (i * STEP - 1f) * radius, scale, false)
        section(left, right, (PI.toFloat() - 1f - i * STEP) * radius, -scale, true)
    }
}
