package com.ashish.ytflow.pro

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DeviceIdentityHelperTest {
    @Test
    fun `deterministic referral code stays identical for same device seed`() {
        val first = DeviceIdentityHelper.computeReferralCodeFromSeed("a1b2c3d4e5f60708")
        val second = DeviceIdentityHelper.computeReferralCodeFromSeed("  A1B2C3D4E5F60708 ")
        assertEquals(first, second)
        assertTrue(first.matches(Regex("^YTF-[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$")))
    }

    @Test
    fun `different device seeds produce distinct referral codes`() {
        val a = DeviceIdentityHelper.computeReferralCodeFromSeed("device_seed_alpha_01")
        val b = DeviceIdentityHelper.computeReferralCodeFromSeed("device_seed_beta_02")
        assertNotEquals(a, b)
    }

    @Test
    fun `blank device seed returns empty code`() {
        assertEquals("", DeviceIdentityHelper.computeReferralCodeFromSeed("   "))
    }
}
