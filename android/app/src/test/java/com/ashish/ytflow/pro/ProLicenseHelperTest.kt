package com.ashish.ytflow.pro

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ProLicenseHelperTest {
    companion object {
        // Real ECDSA P-256 signed test key whose expiry is fixed in 2020-01-01 (safe for public test).
        private const val EXPIRED_TEST_VECTOR =
            "YTF1.eyJwIjoibSIsImUiOjE1Nzc4MzY4MDAsImkiOjE1NzUxNTg0MDAsImlkIjoidGVzdDAwMDEifQ.MEUCIQC1oCkxzs1g7ca2wg6X1_IziCmwk0fU0IPOUc9gQ7EVHwIgMHrQucYOK36jIK82912wWpRrd-v9kV-NKkVlyP6oUOo"
    }

    @Test
    fun `verifies Python ECDSA P-256 signature and checks expiry`() {
        val parsed = ProLicenseHelper.verifyTokenSignatureAndParse(EXPIRED_TEST_VECTOR)
        assertEquals("m", parsed.planCode)
        assertEquals(1577836800L, parsed.expiresAtEpochSec)
        assertEquals("test0001", parsed.keyId)

        assertFalse(ProLicenseHelper.isTokenExpired(parsed, 1575160000L))
        assertTrue(ProLicenseHelper.isTokenExpired(parsed, 1800000000L))
    }

    @Test(expected = Exception::class)
    fun `rejects tampered license payload`() {
        val tampered = EXPIRED_TEST_VECTOR.replace("eyJwIjoibSIs", "eyJwIjoibCIs")
        ProLicenseHelper.verifyTokenSignatureAndParse(tampered)
    }

    @Test
    fun `extracts token cleanly from wrapped Telegram message text`() {
        val wrapped = "Thanks for supporting YT Flow!\nHere is your key:\n$EXPIRED_TEST_VECTOR\nTap 1-Tap Activate inside YT Flow."
        val parsed = ProLicenseHelper.verifyTokenSignatureAndParse(wrapped)
        assertEquals("test0001", parsed.keyId)
    }
}
