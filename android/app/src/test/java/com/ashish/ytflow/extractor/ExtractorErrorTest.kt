package com.ashish.ytflow.extractor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class ExtractorErrorTest {

    @Test
    fun `humanizeExtractionError ignores null strings and surfaces fallback or friendly message`() {
        val primaryNpe = NullPointerException()
        val fallbackLiteralNull = IllegalStateException("null")
        val msg = ExtractorService.humanizeExtractionError(primaryNpe, fallbackLiteralNull)
        assertFalse(msg.equals("null", ignoreCase = true))
        assertEquals("Could not load video streams. Check network connection and retry.", msg)

        val fallbackReal = IllegalStateException("Video unavailable in your region")
        val combined = ExtractorService.humanizeExtractionError(primaryNpe, fallbackReal)
        assertEquals("Video unavailable in your region", combined)
    }
}
