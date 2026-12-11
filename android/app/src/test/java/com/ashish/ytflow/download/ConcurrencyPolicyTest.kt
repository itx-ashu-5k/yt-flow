package com.ashish.ytflow.download

import org.junit.Assert.assertEquals
import org.junit.Test

class ConcurrencyPolicyTest {

    @Test
    fun `effectiveConcurrencyLimit maps unlimited and bounds positive limits`() {
        assertEquals(64, DownloadForegroundService.effectiveConcurrencyLimit(0))
        assertEquals(64, DownloadForegroundService.effectiveConcurrencyLimit(-5))
        assertEquals(1, DownloadForegroundService.effectiveConcurrencyLimit(1))
        assertEquals(2, DownloadForegroundService.effectiveConcurrencyLimit(2))
        assertEquals(3, DownloadForegroundService.effectiveConcurrencyLimit(3))
        assertEquals(12, DownloadForegroundService.effectiveConcurrencyLimit(12))
        assertEquals(32, DownloadForegroundService.effectiveConcurrencyLimit(50))
    }
}
