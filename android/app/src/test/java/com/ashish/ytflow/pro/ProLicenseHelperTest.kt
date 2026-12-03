package com.ashish.ytflow.pro

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProLicenseHelperTest {
    companion object {
        // Real ECDSA P-256 signed 1-device-locked test key whose expiry is fixed in 2020-01-01.
        private const val EXPIRED_LOCKED_VECTOR =
            "YTF1.eyJwIjoibSIsImUiOjE1Nzc4MzY4MDAsImkiOjE1NzUxNTg0MDAsImlkIjoidGVzdDAwMDEiLCJkIjoiWVRGLVRFU1QwMDAxIn0.MEQCIBcpBGon5s9bbD_bEwwCsE54XwL_2UqChi3B6HqMD3SuAiAYzabZGrlGaslM2BuFXTleLrWNOSuZYJXPIVxTRYSdOg"

        // Legacy unlocked key without "d" must be rejected under strict Option 1 device locking.
        private const val LEGACY_UNLOCKED_VECTOR =
            "YTF1.eyJwIjoibSIsImUiOjE1Nzc4MzY4MDAsImkiOjE1NzUxNTg0MDAsImlkIjoidGVzdDAwMDEifQ.MEUCIQC1oCkxzs1g7ca2wg6X1_IziCmwk0fU0IPOUc9gQ7EVHwIgMHrQucYOK36jIK82912wWpRrd-v9kV-NKkVlyP6oUOo"
    }

    @Test
    fun `verifies Python ECDSA P-256 signature, device lock, and expiry`() {
        val parsed = ProLicenseHelper.verifyTokenSignatureAndParse(EXPIRED_LOCKED_VECTOR)
        assertEquals("m", parsed.planCode)
        assertEquals(1577836800L, parsed.expiresAtEpochSec)
        assertEquals("test0001", parsed.keyId)
        assertEquals("YTF-TEST0001", parsed.deviceCode)

        assertTrue(ProLicenseHelper.matchesDevice(parsed, "YTF-TEST0001"))
        assertTrue(ProLicenseHelper.matchesDevice(parsed, "ytf-test0001"))
        assertFalse(ProLicenseHelper.matchesDevice(parsed, "YTF-OTHER999"))

        assertFalse(ProLicenseHelper.isTokenExpired(parsed, 1575160000L))
        assertTrue(ProLicenseHelper.isTokenExpired(parsed, 1800000000L))
    }

    @Test(expected = Exception::class)
    fun `rejects tampered license payload`() {
        val tampered = EXPIRED_LOCKED_VECTOR.replace("eyJwIjoibSIs", "eyJwIjoibCIs")
        ProLicenseHelper.verifyTokenSignatureAndParse(tampered)
    }

    @Test(expected = IllegalArgumentException::class)
    fun `rejects legacy unlocked key without device lock ID`() {
        ProLicenseHelper.verifyTokenSignatureAndParse(LEGACY_UNLOCKED_VECTOR)
    }

    @Test
    fun `extracts token cleanly from wrapped Telegram message text`() {
        val wrapped = "Thanks for supporting YT Flow!\nHere is your key:\n$EXPIRED_LOCKED_VECTOR\nTap 1-Tap Activate inside YT Flow."
        val parsed = ProLicenseHelper.verifyTokenSignatureAndParse(wrapped)
        assertEquals("test0001", parsed.keyId)
        assertEquals("YTF-TEST0001", parsed.deviceCode)
    }
}
