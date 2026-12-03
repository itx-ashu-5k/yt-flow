package com.ashish.ytflow.pro

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import org.json.JSONObject
import java.nio.charset.StandardCharsets
import java.security.KeyFactory
import java.security.KeyStore
import java.security.Signature
import java.security.spec.X509EncodedKeySpec
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

data class ParsedProToken(
    val planCode: String,
    val expiresAtEpochSec: Long,
    val issuedAtEpochSec: Long,
    val keyId: String,
    val deviceCode: String,
)

/**
 * Verifies offline ECDSA P-256 ("SHA256withECDSA") signed YT Flow Pro license keys
 * using only the public X.509 SPKI key and persists tokens encrypted in Android Keystore.
 */
object ProLicenseHelper {
    // Public SPKI key matching local private signing key (safe for public repositories).
    private const val PUBLIC_SPKI_B64 =
        "MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAE3+OuyQU4x5/myGFaL7q52RwXlalZXwijUhF8oyuF3/HZAd+yi84N6E1a+xAnDx+BWXRP+CgyN/+iqIU5i4skJw=="

    private const val PREF_NAME = "ytflow_pro_store"
    private const val KEY_STORED_TOKEN = "stored_token"
    private const val KEY_MAX_SEEN_SEC = "max_seen_epoch_sec"
    private const val KEYSTORE_ALIAS = "ytflow_pro_aes_key"
    private const val ENC_PREFIX = "ENC1:"

    private val TOKEN_REGEX = Regex("""YTF1\.[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{20,}""")

    fun normalizeDeviceCode(raw: String): String {
        val cleaned = raw.trim().uppercase().replace(Regex("[^A-Z0-9-]"), "")
        if (cleaned.isEmpty()) return ""
        val normalized = if (cleaned.startsWith("YTF-")) {
            cleaned
        } else {
            "YTF-${cleaned.replace(Regex("^-+"), "")}"
        }
        if (normalized == "YTF-" || normalized.length < 6) return ""
        return if (normalized.length > 20) normalized.substring(0, 20) else normalized
    }

    fun matchesDevice(parsed: ParsedProToken, currentDeviceCode: String): Boolean {
        val tokenDevice = normalizeDeviceCode(parsed.deviceCode)
        val phoneDevice = normalizeDeviceCode(currentDeviceCode)
        return tokenDevice.isNotEmpty() && tokenDevice == phoneDevice
    }

    fun verifyTokenSignatureAndParse(rawKey: String): ParsedProToken {
        val trimmed = TOKEN_REGEX.find(rawKey)?.value ?: rawKey.trim()
        val parts = trimmed.split('.')
        if (parts.size != 3 || parts[0] != "YTF1" || parts[1].isBlank() || parts[2].isBlank()) {
            throw IllegalArgumentException("Invalid license key format.")
        }

        val sigBytes = try {
            Base64.getUrlDecoder().decode(parts[2])
        } catch (_: Exception) {
            throw IllegalArgumentException("Invalid license signature encoding.")
        }

        val spkiBytes = Base64.getDecoder().decode(PUBLIC_SPKI_B64)
        val pubKey = KeyFactory.getInstance("EC")
            .generatePublic(X509EncodedKeySpec(spkiBytes))

        val verifier = Signature.getInstance("SHA256withECDSA")
        verifier.initVerify(pubKey)
        verifier.update("YTF1.${parts[1]}".toByteArray(StandardCharsets.US_ASCII))
        if (!verifier.verify(sigBytes)) {
            throw SecurityException("License key signature verification failed.")
        }

        val payloadJson = try {
            val bytes = Base64.getUrlDecoder().decode(parts[1])
            JSONObject(String(bytes, StandardCharsets.UTF_8))
        } catch (_: Exception) {
            throw IllegalArgumentException("Corrupted license key payload.")
        }

        val plan = payloadJson.optString("p").trim()
        if (plan != "m" && plan != "y" && plan != "l") {
            throw IllegalArgumentException("Unknown Pro plan code in license key.")
        }
        val expSec = payloadJson.optLong("e", -1L)
        val issuedSec = payloadJson.optLong("i", 0L)
        val keyId = payloadJson.optString("id", "").trim()
        val deviceCode = normalizeDeviceCode(payloadJson.optString("d", ""))
        if (expSec < 0L || (plan != "l" && expSec == 0L)) {
            throw IllegalArgumentException("Invalid license expiry timestamp.")
        }
        if (deviceCode.isEmpty()) {
            throw IllegalArgumentException(
                "This key has no Device Lock ID. Only 1-Device Locked Pro keys (YTF-...) are accepted.",
            )
        }

        return ParsedProToken(
            planCode = plan,
            expiresAtEpochSec = expSec,
            issuedAtEpochSec = issuedSec,
            keyId = keyId,
            deviceCode = deviceCode,
        )
    }

    fun isTokenExpired(parsed: ParsedProToken, effectiveNowSec: Long): Boolean {
        if (parsed.planCode == "l" || parsed.expiresAtEpochSec == 0L) return false
        return effectiveNowSec > parsed.expiresAtEpochSec
    }

    fun planDisplayLabel(planCode: String): String {
        return when (planCode) {
            "m" -> "Monthly Pro"
            "y" -> "Yearly Pro"
            "l" -> "Lifetime Pro"
            else -> "YT Flow Pro"
        }
    }

    fun isProActive(context: Context): Boolean {
        return getStatus(context)["isPro"] == true
    }

    fun getStatus(context: Context): Map<String, Any?> {
        val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val nowSec = System.currentTimeMillis() / 1000L
        val maxSeenSec = maxOf(nowSec, prefs.getLong(KEY_MAX_SEEN_SEC, 0L))
        if (maxSeenSec > prefs.getLong(KEY_MAX_SEEN_SEC, 0L)) {
            prefs.edit().putLong(KEY_MAX_SEEN_SEC, maxSeenSec).apply()
        }

        val encodedStored = prefs.getString(KEY_STORED_TOKEN, null)
        if (encodedStored.isNullOrBlank()) {
            return freeStatusMap()
        }

        val rawToken = decryptToken(encodedStored) ?: return freeStatusMap()
        return try {
            val parsed = verifyTokenSignatureAndParse(rawToken)
            val currentDevice = DeviceIdentityHelper.getDeviceReferralCode(context)
            if (!matchesDevice(parsed, currentDevice)) {
                return freeStatusMap()
            }
            val expired = isTokenExpired(parsed, maxSeenSec)
            if (expired) {
                mapOf(
                    "isPro" to false,
                    "isExpired" to true,
                    "planCode" to parsed.planCode,
                    "planLabel" to planDisplayLabel(parsed.planCode),
                    "expiresAtMs" to parsed.expiresAtEpochSec * 1000L,
                    "keyId" to parsed.keyId,
                    "deviceCode" to parsed.deviceCode,
                )
            } else {
                mapOf(
                    "isPro" to true,
                    "isExpired" to false,
                    "planCode" to parsed.planCode,
                    "planLabel" to planDisplayLabel(parsed.planCode),
                    "expiresAtMs" to if (parsed.expiresAtEpochSec == 0L) 0L else parsed.expiresAtEpochSec * 1000L,
                    "keyId" to parsed.keyId,
                    "deviceCode" to parsed.deviceCode,
                )
            }
        } catch (_: Exception) {
            freeStatusMap()
        }
    }

    fun activateKey(context: Context, rawKey: String): Map<String, Any?> {
        val parsed = verifyTokenSignatureAndParse(rawKey)
        val currentDevice = DeviceIdentityHelper.getDeviceReferralCode(context)
        if (!matchesDevice(parsed, currentDevice)) {
            throw SecurityException(
                "This license key is locked to Device ${parsed.deviceCode} " +
                    "(your Device ID is $currentDevice). Each key works on 1 device only.",
            )
        }
        val prefs = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        val nowSec = System.currentTimeMillis() / 1000L
        val effectiveNowSec = maxOf(nowSec, prefs.getLong(KEY_MAX_SEEN_SEC, 0L))

        if (isTokenExpired(parsed, effectiveNowSec)) {
            throw IllegalStateException("This Pro license key has expired. Please renew your plan.")
        }

        val sealed = encryptToken(rawKey.trim())
        prefs.edit()
            .putString(KEY_STORED_TOKEN, sealed)
            .putLong(KEY_MAX_SEEN_SEC, effectiveNowSec)
            .apply()
        return getStatus(context)
    }

    fun clearKey(context: Context): Map<String, Any?> {
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(KEY_STORED_TOKEN)
            .apply()
        return freeStatusMap()
    }

    private fun freeStatusMap(): Map<String, Any?> = mapOf(
        "isPro" to false,
        "isExpired" to false,
        "planCode" to "",
        "planLabel" to "Free",
        "expiresAtMs" to 0L,
        "keyId" to "",
        "deviceCode" to "",
    )

    private fun getOrCreateAesKey(): SecretKey? {
        return try {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val existing = ks.getKey(KEYSTORE_ALIAS, null) as? SecretKey
            if (existing != null) return existing
            val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            gen.init(
                KeyGenParameterSpec.Builder(
                    KEYSTORE_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            gen.generateKey()
        } catch (_: Exception) {
            null
        }
    }

    private fun encryptToken(plain: String): String {
        return try {
            val key = getOrCreateAesKey() ?: return plain
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val iv = cipher.iv
            val encrypted = cipher.doFinal(plain.toByteArray(StandardCharsets.UTF_8))
            val combined = ByteArray(1 + iv.size + encrypted.size)
            combined[0] = iv.size.toByte()
            System.arraycopy(iv, 0, combined, 1, iv.size)
            System.arraycopy(encrypted, 0, combined, 1 + iv.size, encrypted.size)
            ENC_PREFIX + Base64.getEncoder().encodeToString(combined)
        } catch (_: Exception) {
            plain
        }
    }

    private fun decryptToken(stored: String): String? {
        if (!stored.startsWith(ENC_PREFIX)) return stored
        return try {
            val key = getOrCreateAesKey() ?: return null
            val raw = Base64.getDecoder().decode(stored.substring(ENC_PREFIX.length))
            val ivLen = raw[0].toInt() and 0xFF
            if (ivLen <= 0 || 1 + ivLen >= raw.size) return null
            val iv = raw.copyOfRange(1, 1 + ivLen)
            val encrypted = raw.copyOfRange(1 + ivLen, raw.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            String(cipher.doFinal(encrypted), StandardCharsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }
}
