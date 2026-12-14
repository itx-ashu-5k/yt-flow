package com.ashish.ytflow.player

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class MusicNotificationContrastTest {

    @Test
    fun `relativeLuminance distinguishes pure white vs pure black`() {
        assertTrue(MusicPlaybackService.relativeLuminance(0xFFFFFFFF.toInt()) > 0.99)
        assertTrue(MusicPlaybackService.relativeLuminance(0xFF000000.toInt()) < 0.01)
    }

    @Test
    fun `computeContrastScrimAlpha applies heavier scrim on bright covers to preserve white text contrast`() {
        val darkScrim = MusicPlaybackService.computeContrastScrimAlpha(0.15)
        val brightScrim = MusicPlaybackService.computeContrastScrimAlpha(0.85)
        assertEquals(72, darkScrim)
        assertEquals(196, brightScrim)
        assertTrue(brightScrim > darkScrim)
    }
}
