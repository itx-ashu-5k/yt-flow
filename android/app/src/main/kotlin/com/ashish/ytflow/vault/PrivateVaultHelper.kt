package com.ashish.ytflow.vault

import android.app.KeyguardManager
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import com.ashish.ytflow.download.ShareDbHelper
import org.json.JSONObject
import java.io.File
import java.nio.charset.StandardCharsets
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec

/** Pure-Kotlin cryptographic validation & PBKDF2 hashing core for YT Flow's 4-digit Vault PIN. */
object PrivateVaultCrypto {
    const val PIN_LENGTH = 4
    const val MAX_FAILED_ATTEMPTS = 5
    const val LOCKOUT_DURATION_MS = 30_000L
    private const val PBKDF2_ITERATIONS = 120_000
    private const val PBKDF2_KEY_BITS = 256
    private const val SALT_BYTES = 16

    fun isValidPin(pin: String): Boolean {
        return pin.length == PIN_LENGTH && pin.all { it in '0'..'9' }
    }

    fun normalizeSecurityAnswer(raw: String): String {
        return raw.trim().lowercase().replace(Regex("\\s+"), " ")
    }

    fun generateSaltBytes(): ByteArray {
        val salt = ByteArray(SALT_BYTES)
        SecureRandom().nextBytes(salt)
        return salt
    }

    fun hashSecret(
        secret: String,
        salt: ByteArray = generateSaltBytes(),
    ): Pair<String, String> {
        val spec = PBEKeySpec(
            secret.toCharArray(),
            salt,
            PBKDF2_ITERATIONS,
            PBKDF2_KEY_BITS,
        )
        val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
        val derived = try {
            factory.generateSecret(spec).encoded
        } finally {
            spec.clearPassword()
        }
        val b64 = Base64.getEncoder()
        return Pair(b64.encodeToString(salt), b64.encodeToString(derived))
    }

    fun verifySecret(
        secret: String,
        saltB64: String,
        expectedHashB64: String,
    ): Boolean {
        if (saltB64.isBlank() || expectedHashB64.isBlank()) return false
        return try {
            val decoder = Base64.getDecoder()
            val salt = decoder.decode(saltB64)
            val expected = decoder.decode(expectedHashB64)
            val (_, candidateHashB64) = hashSecret(secret, salt)
            val candidate = decoder.decode(candidateHashB64)
            MessageDigest.isEqual(expected, candidate)
        } catch (_: Exception) {
            false
        }
    }

    fun lockoutRemainingMs(lockoutUntilMs: Long, nowMs: Long = System.currentTimeMillis()): Long {
        val rem = lockoutUntilMs - nowMs
        return if (rem > 0L) rem else 0L
    }
}

/**
 * Manages YT Flow's PIN-locked Private Folder inside internal sandboxed storage (`filesDir/private_vault`),
 * encrypted PIN & Security Question hashes via Android Keystore, and safe recovery / wipe controls.
 */
object PrivateVaultHelper {
    private const val VAULT_ROOT_DIR = "private_vault"
    private const val PREF_NAME = "ytflow_private_vault"
    private const val KEY_VAULT_CFG = "vault_cfg_enc"
    private const val KEYSTORE_ALIAS = "ytflow_vault_aes_key"
    private const val ENC_PREFIX = "VENC1:"

    fun getVaultRootDir(context: Context): File {
        val root = File(context.applicationContext.filesDir, VAULT_ROOT_DIR)
        if (!root.exists()) {
            root.mkdirs()
        }
        ensureNoMediaMarker(root)
        return root
    }

    fun getVaultMediaDir(context: Context, mediaKind: String): File {
        val subDir = when (mediaKind.lowercase()) {
            "video" -> "videos"
            "image" -> "images"
            else -> "audio"
        }
        val dir = File(getVaultRootDir(context), subDir)
        if (!dir.exists()) {
            dir.mkdirs()
        }
        ensureNoMediaMarker(dir)
        return dir
    }

    private fun ensureNoMediaMarker(dir: File) {
        try {
            val marker = File(dir, ".nomedia")
            if (!marker.exists()) {
                marker.createNewFile()
            }
        } catch (_: Exception) {
        }
    }

    fun isDeviceScreenLockAvailable(context: Context): Boolean {
        val km = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        return km?.isDeviceSecure == true
    }

    @Synchronized
    fun hasPin(context: Context): Boolean {
        val cfg = loadConfig(context)
        return cfg.optString("pinHash").isNotBlank() && cfg.optString("pinSalt").isNotBlank()
    }

    @Synchronized
    fun getStatus(context: Context): Map<String, Any?> {
        val cfg = loadConfig(context)
        val hasPinSet = cfg.optString("pinHash").isNotBlank() && cfg.optString("pinSalt").isNotBlank()
        val secQ = cfg.optString("secQuestion").trim()
        val hasSecQ = secQ.isNotEmpty() && cfg.optString("secAnswerHash").isNotBlank()
        val now = System.currentTimeMillis()
        var lockoutRemaining = PrivateVaultCrypto.lockoutRemainingMs(
            cfg.optLong("lockoutUntilMs", 0L),
            now,
        )
        var failedAttempts = cfg.optInt("failedAttempts", 0)
        if (lockoutRemaining == 0L && cfg.optLong("lockoutUntilMs", 0L) > 0L) {
            cfg.put("lockoutUntilMs", 0L)
            cfg.put("failedAttempts", 0)
            failedAttempts = 0
            saveConfig(context, cfg)
        }
        return mapOf(
            "hasPin" to hasPinSet,
            "hasSecurityQuestion" to hasSecQ,
            "securityQuestion" to secQ,
            "canUseDeviceLock" to isDeviceScreenLockAvailable(context),
            "failedAttempts" to failedAttempts,
            "lockoutRemainingMs" to lockoutRemaining,
            "maxAttempts" to PrivateVaultCrypto.MAX_FAILED_ATTEMPTS,
        )
    }

    @Synchronized
    fun setupPin(
        context: Context,
        pin: String,
        securityQuestion: String,
        securityAnswer: String,
    ): Map<String, Any?> {
        if (!PrivateVaultCrypto.isValidPin(pin)) {
            throw IllegalArgumentException("PIN must be exactly 4 digits.")
        }
        val cleanQ = securityQuestion.trim()
        val cleanA = PrivateVaultCrypto.normalizeSecurityAnswer(securityAnswer)
        if (cleanQ.length < 4) {
            throw IllegalArgumentException("Please choose a valid security question.")
        }
        if (cleanA.length < 2) {
            throw IllegalArgumentException("Security answer must be at least 2 characters.")
        }

        val (pinSalt, pinHash) = PrivateVaultCrypto.hashSecret(pin)
        val (ansSalt, ansHash) = PrivateVaultCrypto.hashSecret(cleanA)
        val cfg = JSONObject().apply {
            put("pinSalt", pinSalt)
            put("pinHash", pinHash)
            put("secQuestion", cleanQ)
            put("secAnswerSalt", ansSalt)
            put("secAnswerHash", ansHash)
            put("failedAttempts", 0)
            put("lockoutUntilMs", 0L)
        }
        saveConfig(context, cfg)
        return getStatus(context)
    }

    @Synchronized
    fun verifyPin(context: Context, pin: String): Map<String, Any?> {
        val cfg = loadConfig(context)
        val now = System.currentTimeMillis()
        val lockoutRem = PrivateVaultCrypto.lockoutRemainingMs(cfg.optLong("lockoutUntilMs", 0L), now)
        if (lockoutRem > 0L) {
            return mapOf(
                "ok" to false,
                "error" to "Too many incorrect attempts. Try again shortly.",
                "lockoutRemainingMs" to lockoutRem,
                "remainingAttempts" to 0,
            )
        }

        val salt = cfg.optString("pinSalt")
        val expectedHash = cfg.optString("pinHash")
        if (salt.isBlank() || expectedHash.isBlank()) {
            return mapOf(
                "ok" to false,
                "error" to "Private Vault PIN has not been set up yet.",
                "lockoutRemainingMs" to 0L,
                "remainingAttempts" to PrivateVaultCrypto.MAX_FAILED_ATTEMPTS,
            )
        }

        val ok = PrivateVaultCrypto.isValidPin(pin) &&
            PrivateVaultCrypto.verifySecret(pin, salt, expectedHash)
        if (ok) {
            cfg.put("failedAttempts", 0)
            cfg.put("lockoutUntilMs", 0L)
            saveConfig(context, cfg)
            return mapOf(
                "ok" to true,
                "lockoutRemainingMs" to 0L,
                "remainingAttempts" to PrivateVaultCrypto.MAX_FAILED_ATTEMPTS,
            )
        }

        val nextFailed = cfg.optInt("failedAttempts", 0) + 1
        var nextLockUntil = 0L
        var remLockMs = 0L
        if (nextFailed >= PrivateVaultCrypto.MAX_FAILED_ATTEMPTS) {
            nextLockUntil = now + PrivateVaultCrypto.LOCKOUT_DURATION_MS
            remLockMs = PrivateVaultCrypto.LOCKOUT_DURATION_MS
        }
        cfg.put("failedAttempts", nextFailed)
        cfg.put("lockoutUntilMs", nextLockUntil)
        saveConfig(context, cfg)

        val remaining = (PrivateVaultCrypto.MAX_FAILED_ATTEMPTS - nextFailed).coerceAtLeast(0)
        return mapOf(
            "ok" to false,
            "error" to if (remLockMs > 0L) {
                "Too many wrong PINs. Wait 30 seconds before trying again."
            } else {
                "Incorrect 4-digit PIN ($remaining attempt${if (remaining == 1) "" else "s"} left)."
            },
            "lockoutRemainingMs" to remLockMs,
            "remainingAttempts" to remaining,
        )
    }

    @Synchronized
    fun changePin(
        context: Context,
        oldPin: String,
        newPin: String,
    ): Map<String, Any?> {
        if (!PrivateVaultCrypto.isValidPin(newPin)) {
            throw IllegalArgumentException("New PIN must be exactly 4 digits.")
        }
        val check = verifyPin(context, oldPin)
        if (check["ok"] != true) {
            return check
        }
        val cfg = loadConfig(context)
        val (newSalt, newHash) = PrivateVaultCrypto.hashSecret(newPin)
        cfg.put("pinSalt", newSalt)
        cfg.put("pinHash", newHash)
        cfg.put("failedAttempts", 0)
        cfg.put("lockoutUntilMs", 0L)
        saveConfig(context, cfg)
        return mapOf("ok" to true, "status" to getStatus(context))
    }

    @Synchronized
    fun updateSecurityQuestion(
        context: Context,
        currentPin: String,
        securityQuestion: String,
        securityAnswer: String,
    ): Map<String, Any?> {
        val check = verifyPin(context, currentPin)
        if (check["ok"] != true) {
            return check
        }
        val cleanQ = securityQuestion.trim()
        val cleanA = PrivateVaultCrypto.normalizeSecurityAnswer(securityAnswer)
        if (cleanQ.length < 4 || cleanA.length < 2) {
            throw IllegalArgumentException("Security question and answer must be valid.")
        }
        val cfg = loadConfig(context)
        val (ansSalt, ansHash) = PrivateVaultCrypto.hashSecret(cleanA)
        cfg.put("secQuestion", cleanQ)
        cfg.put("secAnswerSalt", ansSalt)
        cfg.put("secAnswerHash", ansHash)
        saveConfig(context, cfg)
        return mapOf("ok" to true, "status" to getStatus(context))
    }

    @Synchronized
    fun resetPinAfterDeviceLock(context: Context, newPin: String): Map<String, Any?> {
        if (!PrivateVaultCrypto.isValidPin(newPin)) {
            throw IllegalArgumentException("New PIN must be exactly 4 digits.")
        }
        val cfg = loadConfig(context)
        val (newSalt, newHash) = PrivateVaultCrypto.hashSecret(newPin)
        cfg.put("pinSalt", newSalt)
        cfg.put("pinHash", newHash)
        cfg.put("failedAttempts", 0)
        cfg.put("lockoutUntilMs", 0L)
        saveConfig(context, cfg)
        return mapOf("ok" to true, "status" to getStatus(context))
    }

    @Synchronized
    fun resetPinWithSecurityAnswer(
        context: Context,
        securityAnswer: String,
        newPin: String,
    ): Map<String, Any?> {
        if (!PrivateVaultCrypto.isValidPin(newPin)) {
            throw IllegalArgumentException("New PIN must be exactly 4 digits.")
        }
        val cfg = loadConfig(context)
        val now = System.currentTimeMillis()
        val lockoutRem = PrivateVaultCrypto.lockoutRemainingMs(cfg.optLong("lockoutUntilMs", 0L), now)
        if (lockoutRem > 0L) {
            return mapOf(
                "ok" to false,
                "error" to "Too many wrong attempts. Please wait a few seconds.",
                "lockoutRemainingMs" to lockoutRem,
            )
        }

        val salt = cfg.optString("secAnswerSalt")
        val expected = cfg.optString("secAnswerHash")
        if (salt.isBlank() || expected.isBlank()) {
            return mapOf(
                "ok" to false,
                "error" to "No security question was configured for this vault.",
                "lockoutRemainingMs" to 0L,
            )
        }

        val normalized = PrivateVaultCrypto.normalizeSecurityAnswer(securityAnswer)
        if (PrivateVaultCrypto.verifySecret(normalized, salt, expected)) {
            val (newSalt, newHash) = PrivateVaultCrypto.hashSecret(newPin)
            cfg.put("pinSalt", newSalt)
            cfg.put("pinHash", newHash)
            cfg.put("failedAttempts", 0)
            cfg.put("lockoutUntilMs", 0L)
            saveConfig(context, cfg)
            return mapOf("ok" to true, "status" to getStatus(context))
        }

        val nextFailed = cfg.optInt("failedAttempts", 0) + 1
        var nextLockUntil = 0L
        var remLockMs = 0L
        if (nextFailed >= PrivateVaultCrypto.MAX_FAILED_ATTEMPTS) {
            nextLockUntil = now + PrivateVaultCrypto.LOCKOUT_DURATION_MS
            remLockMs = PrivateVaultCrypto.LOCKOUT_DURATION_MS
        }
        cfg.put("failedAttempts", nextFailed)
        cfg.put("lockoutUntilMs", nextLockUntil)
        saveConfig(context, cfg)
        val remaining = (PrivateVaultCrypto.MAX_FAILED_ATTEMPTS - nextFailed).coerceAtLeast(0)
        return mapOf(
            "ok" to false,
            "error" to if (remLockMs > 0L) {
                "Too many wrong answers. Wait 30 seconds before trying again."
            } else {
                "Incorrect security answer ($remaining attempt${if (remaining == 1) "" else "s"} left)."
            },
            "lockoutRemainingMs" to remLockMs,
            "remainingAttempts" to remaining,
        )
    }

    @Synchronized
    fun wipeVaultAndResetPin(
        context: Context,
        keepPin: Boolean = false,
    ): Map<String, Any?> {
        val root = File(context.applicationContext.filesDir, VAULT_ROOT_DIR)
        if (root.exists()) {
            root.deleteRecursively()
        }
        getVaultRootDir(context)
        ShareDbHelper.getInstance(context).deletePrivateCompletedRecords()
        if (!keepPin) {
            context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
                .edit()
                .remove(KEY_VAULT_CFG)
                .apply()
        }
        return mapOf("ok" to true, "status" to getStatus(context))
    }

    private fun loadConfig(context: Context): JSONObject {
        val raw = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .getString(KEY_VAULT_CFG, "") ?: ""
        if (raw.isBlank()) return JSONObject()
        val json = decryptString(raw) ?: return JSONObject()
        return try {
            JSONObject(json)
        } catch (_: Exception) {
            JSONObject()
        }
    }

    private fun saveConfig(context: Context, cfg: JSONObject) {
        val encrypted = encryptString(cfg.toString())
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString(KEY_VAULT_CFG, encrypted)
            .apply()
    }

    private fun getOrCreateAesKey(): SecretKey? {
        return try {
            val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            val existing = ks.getKey(KEYSTORE_ALIAS, null) as? SecretKey
            if (existing != null) return existing
            val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
            keyGen.init(
                KeyGenParameterSpec.Builder(
                    KEYSTORE_ALIAS,
                    KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT,
                )
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
            keyGen.generateKey()
        } catch (_: Exception) {
            null
        }
    }

    private fun encryptString(plaintext: String): String {
        val key = getOrCreateAesKey() ?: return plaintext
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, key)
            val iv = cipher.iv
            val enc = cipher.doFinal(plaintext.toByteArray(StandardCharsets.UTF_8))
            val combined = ByteArray(iv.size + enc.size)
            System.arraycopy(iv, 0, combined, 0, iv.size)
            System.arraycopy(enc, 0, combined, iv.size, enc.size)
            ENC_PREFIX + Base64.getEncoder().encodeToString(combined)
        } catch (_: Exception) {
            plaintext
        }
    }

    private fun decryptString(stored: String): String? {
        if (!stored.startsWith(ENC_PREFIX)) return stored
        val key = getOrCreateAesKey() ?: return null
        return try {
            val combined = Base64.getDecoder().decode(stored.removePrefix(ENC_PREFIX))
            if (combined.size <= 12) return null
            val iv = combined.copyOfRange(0, 12)
            val enc = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, iv))
            String(cipher.doFinal(enc), StandardCharsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }
}
