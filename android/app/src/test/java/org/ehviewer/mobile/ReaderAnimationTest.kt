package org.ehviewer.mobile

import java.util.Base64
import org.junit.Assert.*
import org.junit.Test

class ReaderAnimationTest {
    @Test fun recognizeMotionByContentNotCacheExtension() {
        val gif = "GIF89a".toByteArray()
        val webP = Base64.getDecoder().decode("UklGRroAAABXRUJQVlA4WAoAAAACAAAA")
        assertEquals(PageMotion.Gif, pageMotion(gif))
        assertEquals(PageMotion.Gif, pageMotion("GIF87a".toByteArray()))
        assertEquals(PageMotion.WebP, pageMotion(webP))
        assertNull(pageMotion(gif, 5))
        assertNull(pageMotion(webP, 20))
        assertNull(pageMotion(webP, 100))
        webP[20] = 0
        assertNull(pageMotion(webP))
        assertNull(pageMotion(byteArrayOf(-1, -40, -1, -32)))
        assertNull(pageMotion(ByteArray(0)))
    }

    @Test fun devicesChooseCompatiblePlayback() {
        assertTrue(PageMotion.Gif.supported(26))
        assertTrue(PageMotion.Gif.supported(28))
        assertFalse(PageMotion.WebP.supported(27))
        assertTrue(PageMotion.WebP.supported(28))
    }

    @Test fun motionResolutionUsesTheViewportWithinMemoryLimits() {
        val screen = PageDecodeSize(1080, 2200, Fit.Screen)
        assertEquals(0.5, screen.frameScale(2160, 3000), 0.0001)
        assertEquals(1.0, screen.frameScale(100, 100), 0.0001)
        assertEquals(0.256, screen.copy(fit = Fit.Width).frameScale(800, 10000), 0.0001)
        assertEquals(0.64, screen.copy(fit = Fit.Actual).frameScale(4000, 1000), 0.0001)
    }
}
