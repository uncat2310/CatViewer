package org.ehviewer.mobile

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PageTurnMotionTest {
    @Test fun gesturesStayInsideTheBook() {
        assertEquals(0, turnDirection(-0.5f, 0, 8))
        assertEquals(0, turnDirection(0.5f, 7, 8))
        assertEquals(0, turnDirection(1f, 0, 1))
        assertEquals(0, turnDirection(0f, 3, 8))
        assertEquals(-1, turnDirection(-0.5f, 3, 8))
        assertEquals(1, turnDirection(0.5f, 3, 8))
    }

    @Test fun releaseUsesDistanceAndSignedVelocity() {
        assertFalse(shouldFinishTurn(0.08f, 0.1f))
        assertTrue(shouldFinishTurn(0.08f, 1.2f))
        assertTrue(shouldFinishTurn(0.4f, 0f))
        assertFalse(shouldFinishTurn(0.4f, -1.2f))
    }

    @Test fun curveCannotOvershootOrReverseAtAnyReleaseSpeed() {
        for (slope in listOf(0f, 0.5f, 1f, 2f, 3f)) {
            assertEquals(0f, settleFraction(0f, slope), 0f)
            assertEquals(1f, settleFraction(1f, slope), 0f)
            var previous = 0f
            for (sample in 1..240) {
                val value = settleFraction(sample / 240f, slope)
                assertTrue(value >= previous - 0.000001f && value <= 1.000001f)
                previous = value
            }
        }
    }

    @Test fun verticalMovementChangesTiltAndEndpointsLieFlat() {
        val up = turnTilt(0.5f, 0.2f)
        assertTrue(up > 0f)
        assertEquals(-up, turnTilt(0.5f, 0.8f), 0.00001f)
        assertEquals(0f, foldAngle(0f, up, 900f, 1950f), 0f)
        assertEquals(0f, foldAngle(1f, up, 1920f, 1200f), 0f)
        assertTrue(foldAngle(0.5f, up, 900f, 1950f) in 0.01f..up)
        assertEquals(up, foldAngle(0.5f, up, 1920f, 1200f), 0.00001f)
    }
}
