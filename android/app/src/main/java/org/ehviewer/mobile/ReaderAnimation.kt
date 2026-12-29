package org.ehviewer.mobile

import android.graphics.ImageDecoder
import android.graphics.drawable.AnimatedImageDrawable
import android.os.Build
import androidx.annotation.RequiresApi
import coil.decode.DecodeResult
import coil.decode.Decoder
import coil.decode.GifDecoder
import coil.drawable.ScaleDrawable
import coil.request.CachePolicy
import coil.request.ImageRequest
import kotlinx.coroutines.runInterruptible
import java.io.File
import kotlin.math.roundToInt

// Cached and downloaded pages don't have meaningful extensions. Never probe by decoding every frame.
internal enum class PageMotion { Gif, WebP }

internal fun pageMotion(prefix: ByteArray, length: Int = prefix.size): PageMotion? {
    if (length < 6 || length > prefix.size) return null
    return when {
        prefix[0] == 0x47.toByte() && imageExtension(prefix) == "gif" -> PageMotion.Gif
        length >= 21 && prefix[0] == 0x52.toByte() && imageExtension(prefix) == "webp" &&
            String(prefix, 12, 4, Charsets.US_ASCII) == "VP8X" && prefix[20].toInt() and 2 != 0 -> PageMotion.WebP
        else -> null
    }
}

internal fun pageMotion(file: File): PageMotion? = file.inputStream().use {
    val header = ByteArray(21)
    pageMotion(header, it.read(header))
}

internal fun PageMotion.supported(sdk: Int): Boolean = this == PageMotion.Gif || sdk >= 28

// Keep animation out of the shared cover loader and the static prefetch cache. A drawable belongs
// to exactly one visible page, including both sides of a double-page spread.
internal fun ImageRequest.Builder.enablePageAnimation(spec: PageDecodeSize) {
    memoryCachePolicy(CachePolicy.DISABLED)
    allowRgb565(false)
    decoderFactory(
        if (Build.VERSION.SDK_INT >= 28) nativeMotionDecoder(spec)
        else GifDecoder.Factory()
    )
}

internal fun PageDecodeSize.frameScale(w: Int, h: Int): Double {
    if (w < 1 || h < 1) return 1.0
    val desired = when (fit) {
        Fit.Actual -> 1.0
        Fit.Width -> width.toDouble() / w
        Fit.Screen -> minOf(width.toDouble() / w, height.toDouble() / h)
    }
    return minOf(1.0, desired, 2560.0 / maxOf(w, h))
}

// File-backed decoding preserves the file's loop count and avoids staging a second copy in RAM.
@RequiresApi(28)
private fun nativeMotionDecoder(spec: PageDecodeSize) = Decoder.Factory { result, options, _ ->
    val file = result.source.fileOrNull()?.toFile() ?: return@Factory null
    Decoder {
        var sampled = false
        val drawable = runInterruptible {
            ImageDecoder.decodeDrawable(ImageDecoder.createSource(file)) { decoder, info, _ ->
                val size = info.size
                val scale = spec.frameScale(size.width, size.height)
                if (scale < 1.0) {
                    sampled = true
                    decoder.setTargetSize(
                        (size.width * scale).roundToInt().coerceAtLeast(1),
                        (size.height * scale).roundToInt().coerceAtLeast(1)
                    )
                }
            }
        }
        val scaled = if (drawable is AnimatedImageDrawable) ScaleDrawable(drawable, options.scale) else drawable
        DecodeResult(scaled, isSampled = sampled)
    }
}
