package com.ashish.ytflow.vault

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class PrivateVaultCryptoTest {

    @Test
    fun `validates exact 4-digit numeric PINs`() {
        assertTrue(PrivateVaultCrypto.isValidPin("0000"))
        assertTrue(PrivateVaultCrypto.isValidPin("2580"))
        assertTrue(PrivateVaultCrypto.isValidPin("9999"))

        assertFalse(PrivateVaultCrypto.isValidPin(""))
        assertFalse(PrivateVaultCrypto.isValidPin("123"))
        assertFalse(PrivateVaultCrypto.isValidPin("12345"))
        assertFalse(PrivateVaultCrypto.isValidPin("12a4"))
        assertFalse(PrivateVaultCrypto.isValidPin(" 123"))
    }

    @Test
    fun `hashes and verifies secret with unique random salt`() {
        val (salt1, hash1) = PrivateVaultCrypto.hashSecret("4829")
        val (salt2, hash2) = PrivateVaultCrypto.hashSecret("4829")

        assertNotEquals(salt1, salt2)
        assertNotEquals(hash1, hash2)

        assertTrue(PrivateVaultCrypto.verifySecret("4829", salt1, hash1))
        assertTrue(PrivateVaultCrypto.verifySecret("4829", salt2, hash2))
        assertFalse(PrivateVaultCrypto.verifySecret("4820", salt1, hash1))
        assertFalse(PrivateVaultCrypto.verifySecret("", salt1, hash1))
    }

    @Test
    fun `normalizes security answers consistently`() {
        val normalized = PrivateVaultCrypto.normalizeSecurityAnswer("  Bruno   The Dog ")
        assertEquals("bruno the dog", normalized)

        val (salt, hash) = PrivateVaultCrypto.hashSecret(normalized)
        assertTrue(
            PrivateVaultCrypto.verifySecret(
                PrivateVaultCrypto.normalizeSecurityAnswer("BRUNO the dog"),
                salt,
                hash,
            ),
        )
        assertFalse(
            PrivateVaultCrypto.verifySecret(
                PrivateVaultCrypto.normalizeSecurityAnswer("Max"),
                salt,
                hash,
            ),
        )
    }

    @Test
    fun `computes lockout cooldown safely`() {
        assertEquals(0L, PrivateVaultCrypto.lockoutRemainingMs(0L, nowMs = 1_000_000L))
        assertEquals(0L, PrivateVaultCrypto.lockoutRemainingMs(999_999L, nowMs = 1_000_000L))
        assertEquals(15_000L, PrivateVaultCrypto.lockoutRemainingMs(1_015_000L, nowMs = 1_000_000L))
    }
}
