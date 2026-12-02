package com.ashish.ytflow.pro

import android.annotation.SuppressLint
import android.content.Context
import android.provider.Settings
import java.nio.charset.StandardCharsets
import java.security.MessageDigest
import java.util.UUID

/**
 * Produces a permanent, read-only, reinstall-safe referral code per phone & signing key.
 */
object DeviceIdentityHelper {
    private const val PREF_FILE = "ytflow_device_identity"
    private const val KEY_FALLBACK_SEED = "fallback_seed"
    private const val SALT = "ytflow:device-ref:v1:"
    private const val ALPHABET = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
    private const val CODE_LENGTH = 8
    private const val LEGACY_BUGGY_ANDROID_ID = "9774d56d682e549c"

    fun computeReferralCodeFromSeed(rawSeed: String): String {
        val cleaned = rawSeed.trim().lowercase()
        if (cleaned.isEmpty()) return ""
        val digest = MessageDigest.getInstance("SHA-256")
            .digest("$SALT$cleaned".toByteArray(StandardCharsets.UTF_8))
        val suffix = buildString(CODE_LENGTH) {
            for (i in 0 until CODE_LENGTH) {
                val byteVal = digest[i].toInt() and 0xFF
                append(ALPHABET[byteVal % ALPHABET.length])
            }
        }
        return "YTF-$suffix"
    }

    @SuppressLint("HardwareIds")
    fun getDeviceReferralCode(context: Context): String {
        val androidId = try {
            Settings.Secure.getString(
                context.contentResolver,
                Settings.Secure.ANDROID_ID,
            )?.trim().orEmpty()
        } catch (_: Exception) {
            ""
        }

        val usableSeed = if (androidId.length >= 8 && androidId != LEGACY_BUGGY_ANDROID_ID) {
            androidId
        } else {
            val prefs = context.getSharedPreferences(PREF_FILE, Context.MODE_PRIVATE)
            val existing = prefs.getString(KEY_FALLBACK_SEED, null).orEmpty()
            if (existing.isNotEmpty()) {
                existing
            } else {
                val created = UUID.randomUUID().toString()
                prefs.edit().putString(KEY_FALLBACK_SEED, created).apply()
                created
            }
        }
        return computeReferralCodeFromSeed(usableSeed)
    }
}
