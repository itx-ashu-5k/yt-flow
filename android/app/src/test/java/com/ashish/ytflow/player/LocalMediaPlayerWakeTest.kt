package com.ashish.ytflow.player

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalMediaPlayerWakeTest {

    @Test
    fun `keeps screen awake only when video is prepared and actively playing`() {
        assertTrue(
            LocalMediaPlayerManager.shouldKeepScreenOn(
                isVideo = true,
                isPrepared = true,
                isPlaying = true,
            ),
        )
        assertFalse(
            LocalMediaPlayerManager.shouldKeepScreenOn(
                isVideo = true,
                isPrepared = true,
                isPlaying = false,
            ),
        )
        assertFalse(
            LocalMediaPlayerManager.shouldKeepScreenOn(
                isVideo = true,
                isPrepared = false,
                isPlaying = true,
            ),
        )
        assertFalse(
            LocalMediaPlayerManager.shouldKeepScreenOn(
                isVideo = false,
                isPrepared = true,
                isPlaying = true,
            ),
        )
    }
}
