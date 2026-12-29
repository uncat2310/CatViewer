package org.ehviewer.mobile

import android.graphics.drawable.Animatable
import android.util.Base64
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.filters.SdkSuppress
import androidx.test.platform.app.InstrumentationRegistry
import coil.imageLoader
import coil.request.SuccessResult
import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

@RunWith(AndroidJUnit4::class)
class ReaderAnimationDeviceTest {
    private val instrumentation = InstrumentationRegistry.getInstrumentation()
    private val context = instrumentation.targetContext

    @Test fun cachedGifPlaysAfterStillPrefetch() = checkPage(
        "R0lGODlhEAAQAIEAAPoUFAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQABgAAACwAAAAAEAAQAAAIHQABCBxIsKDBgwgTKlzIsKHDhxAjSpxIsaLFgQEBACH5BAENAAIALAAAAAAIABAAgQ/mD/oUFAAAAAAAAAgVAAEIHEiwoMGDCBMqXMiwocOHCAMCACH5BAEZAAEALAAAAAAQABAAgRYX7QAAAAAAAAAAAAgdAAEIHEiwoMGDCBMqXMiwocOHECNKnEixosWBAQEAOw==", PageMotion.Gif
    )

    @Test @SdkSuppress(minSdkVersion = 28)
    fun cachedAnimatedWebPPlaysAfterStillPrefetch() = checkPage(
        "UklGRroAAABXRUJQVlA4WAoAAAACAAAADwAADwAAQU5JTQYAAAAAAAAAAABBTk1GKgAAAAAAAAAAAA8AAA8AADwAAAJWUDhMEQAAAC8PwAMAB1CK6pei/4GI6H8AAEFOTUYqAAAAAAAAAAAABwAADwAAggAAAFZQOEwRAAAALwfAAwAHUPM+9KH/gYjofwAAQU5NRioAAAAAAAAAAAAPAAAPAAD6AAAAVlA4TBEAAAAvD8ADAAfQi1q0vf+BiOh/AAA=", PageMotion.WebP
    )

    private fun checkPage(encoded: String, expected: PageMotion) {
        val file = File.createTempFile("test-animation-", ".image", context.cacheDir)
        val data = Base64.decode(encoded, Base64.DEFAULT)
        try {
            file.writeBytes(data)
            val page = PageFile(file, 1f, 0L, pageMotion(file))
            assertEquals(expected, page.motion)
            val spec = PageDecodeSize(128, 128, Fit.Screen)
            fun load(playing: Boolean) = runBlocking {
                val result = context.imageLoader.execute(spec.request(context, page, animate = playing))
                (result as SuccessResult).drawable
            }
            assertFalse(load(false) is Animatable)
            val first = load(true) as Animatable
            val second = load(true) as Animatable
            assertNotSame(first, second)
            instrumentation.runOnMainSync {
                first.start()
                assertTrue(first.isRunning)
                first.stop()
                assertFalse(first.isRunning)
            }
            assertFalse(load(false) is Animatable)
            assertArrayEquals(data, file.readBytes())
        } finally {
            file.delete()
        }
    }
}
