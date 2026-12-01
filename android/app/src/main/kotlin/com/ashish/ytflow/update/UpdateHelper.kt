package com.ashish.ytflow.update

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import com.ashish.ytflow.extractor.YoutubeDownloaderImpl
import okhttp3.CacheControl
import okhttp3.Request
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.io.IOException

/**
 * Handles HTTPS version manifest checks and signed APK downloads from YT Flow's
 * public release channel while keeping app source code in its private repository.
 */
object UpdateHelper {
    const val DEFAULT_MANIFEST_URL =
        "https://raw.githubusercontent.com/itx-ashu-5k/yt-flow/main/version.json"

    private val ALLOWED_HOSTS_PREFIXES = listOf(
        "https://raw.githubusercontent.com/itx-ashu-5k/yt-flow/",
        "https://github.com/itx-ashu-5k/yt-flow/releases/download/",
        "https://api.github.com/repos/itx-ashu-5k/yt-flow/releases/",
    )

    private fun isAllowedReleaseUrl(url: String): Boolean {
        return url.startsWith("https://", ignoreCase = true) &&
            ALLOWED_HOSTS_PREFIXES.any { url.startsWith(it, ignoreCase = false) }
    }

    fun canRequestPackageInstalls(context: Context): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    fun checkForUpdate(context: Context, manifestUrl: String): Map<String, Any?> {
        val requestedUrl = manifestUrl.ifBlank { DEFAULT_MANIFEST_URL }
        if (!isAllowedReleaseUrl(requestedUrl)) {
            throw SecurityException("Untrusted update manifest URL")
        }
        // Bust Fastly/GitHub raw CDN max-age=300 caching so new releases appear immediately.
        val targetUrl = if (requestedUrl.contains('?')) {
            requestedUrl
        } else {
            "$requestedUrl?cb=${System.currentTimeMillis() / 1000L}"
        }

        val pInfo = context.packageManager.getPackageInfo(context.packageName, 0)
        val currentCode = PackageInfoCompat.getLongVersionCode(pInfo)
        val currentVersion = pInfo.versionName ?: "1.0.0"

        val req = Request.Builder()
            .url(targetUrl)
            .cacheControl(CacheControl.FORCE_NETWORK)
            .header("User-Agent", YoutubeDownloaderImpl.DESKTOP_USER_AGENT)
            .build()

        YoutubeDownloaderImpl.instance.apiClient.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw IOException("HTTP ${resp.code} checking for updates")
            }
            val body = resp.body?.string() ?: throw IOException("Empty update manifest")
            val json = JSONObject(body)

            val latestVersion = json.optString("latestVersion").trim()
            val remoteCode = json.optLong("versionCode", 0L)
            val changelog = json.optString("changelog").trim()
            val apkUrl = selectBestApkUrl(json)

            val validApk = apkUrl.isNotBlank() && isAllowedReleaseUrl(apkUrl)
            val hasUpdate = isUpdateAvailable(
                currentVersion = currentVersion,
                currentCode = currentCode,
                latestVersion = latestVersion,
                remoteCode = remoteCode,
                validApk = validApk,
            )

            return mapOf(
                "hasUpdate" to hasUpdate,
                "currentVersion" to currentVersion,
                "currentVersionCode" to currentCode,
                "latestVersion" to latestVersion,
                "versionCode" to remoteCode,
                "changelog" to changelog,
                "apkUrl" to if (validApk) apkUrl else "",
                "canInstallPackages" to canRequestPackageInstalls(context),
            )
        }
    }

    fun downloadAndInstallUpdate(
        context: Context,
        apkUrl: String,
        onProgress: (Int) -> Unit,
    ): String {
        if (!isAllowedReleaseUrl(apkUrl)) {
            throw SecurityException("Untrusted APK release URL")
        }

        val updatesDir = File(context.cacheDir, "updates").apply { mkdirs() }
        val apkFile = File(updatesDir, "ytflow_update.apk")
        val urlMarker = File(updatesDir, "last_url.txt")

        val alreadyDownloaded = apkFile.exists() &&
            apkFile.length() > 1_000_000L &&
            urlMarker.exists() &&
            runCatching { urlMarker.readText().trim() == apkUrl }.getOrDefault(false)

        if (!alreadyDownloaded) {
            cleanupStaleFiles(updatesDir)
            val tmpFile = File(updatesDir, "ytflow_update.apk.tmp")
            val req = Request.Builder()
                .url(apkUrl)
                .header("User-Agent", YoutubeDownloaderImpl.DESKTOP_USER_AGENT)
                .build()

            YoutubeDownloaderImpl.instance.mediaClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    throw IOException("HTTP ${resp.code} downloading update APK")
                }
                val body = resp.body ?: throw IOException("Empty APK download body")
                val total = body.contentLength()
                var downloaded = 0L
                var lastPct = -1

                onProgress(0)
                body.byteStream().use { input ->
                    FileOutputStream(tmpFile).use { output ->
                        val buffer = ByteArray(64 * 1024)
                        while (true) {
                            val read = input.read(buffer)
                            if (read < 0) break
                            output.write(buffer, 0, read)
                            downloaded += read.toLong()
                            if (total > 0L) {
                                val pct = ((downloaded * 100L) / total).toInt().coerceIn(0, 99)
                                if (pct != lastPct) {
                                    lastPct = pct
                                    onProgress(pct)
                                }
                            }
                        }
                        output.flush()
                    }
                }
            }

            if (apkFile.exists()) apkFile.delete()
            if (!tmpFile.renameTo(apkFile)) {
                tmpFile.copyTo(apkFile, overwrite = true)
                tmpFile.delete()
            }
            urlMarker.writeText(apkUrl)
        }

        onProgress(100)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !context.packageManager.canRequestPackageInstalls()
        ) {
            val permIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:${context.packageName}"),
            ).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(permIntent)
            return "needs_permission"
        }

        val apkUri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            apkFile,
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        context.startActivity(installIntent)
        return "installer_launched"
    }

    private fun selectBestApkUrl(json: JSONObject): String {
        val apksObj = json.optJSONObject("apks")
        if (apksObj != null) {
            for (abi in Build.SUPPORTED_ABIS) {
                val matched = apksObj.optString(abi).trim()
                if (matched.isNotBlank()) return matched
            }
            val universal = apksObj.optString("universal").trim()
            if (universal.isNotBlank()) return universal
        }
        return json.optString("apkUrl").trim()
    }

    private fun cleanupStaleFiles(updatesDir: File) {
        updatesDir.listFiles()?.forEach { f ->
            if (f.name.endsWith(".tmp") || f.name.endsWith(".apk")) {
                f.delete()
            }
        }
    }

    private const val GITHUB_LATEST_RELEASE_API =
        "https://api.github.com/repos/itx-ashu-5k/yt-flow/releases/latest"

    /**
     * Checks [manifestUrl] (`version.json` with CDN cache-busting), and automatically
     * falls back to the live GitHub Releases API if `raw.githubusercontent.com` fails
     * or returns stale/no-update data during a forced manual refresh.
     */
    fun checkForUpdateWithFallback(
        context: Context,
        manifestUrl: String,
        forceFresh: Boolean = false,
    ): Map<String, Any?> {
        var primaryError: Exception? = null
        var primaryResult: Map<String, Any?>? = null
        try {
            primaryResult = checkForUpdate(context, manifestUrl)
            if (primaryResult["hasUpdate"] == true || !forceFresh) {
                return primaryResult
            }
        } catch (e: Exception) {
            primaryError = e
        }

        return try {
            val fallback = checkGitHubReleaseFallback(context)
            if (fallback["hasUpdate"] == true || primaryResult == null) {
                fallback
            } else {
                primaryResult
            }
        } catch (fallbackErr: Exception) {
            if (primaryResult != null) return primaryResult
            throw (primaryError ?: fallbackErr)
        }
    }

    internal fun checkGitHubReleaseFallback(context: Context): Map<String, Any?> {
        val pInfo = context.packageManager.getPackageInfo(context.packageName, 0)
        val currentCode = PackageInfoCompat.getLongVersionCode(pInfo)
        val currentVersion = pInfo.versionName ?: "1.0.0"

        val client = okhttp3.OkHttpClient.Builder()
            .connectTimeout(12, java.util.concurrent.TimeUnit.SECONDS)
            .readTimeout(12, java.util.concurrent.TimeUnit.SECONDS)
            .build()
        val request = okhttp3.Request.Builder()
            .url(GITHUB_LATEST_RELEASE_API)
            .header("Accept", "application/vnd.github+json")
            .header("User-Agent", "YTFlow-Android")
            .cacheControl(okhttp3.CacheControl.FORCE_NETWORK)
            .build()

        client.newCall(request).execute().use { resp ->
            if (!resp.isSuccessful) {
                throw java.io.IOException("GitHub API returned HTTP ${resp.code}")
            }
            val bodyStr = resp.body?.string() ?: throw java.io.IOException("Empty release response")
            val json = org.json.JSONObject(bodyStr)
            val tag = json.optString("tag_name").trim().removePrefix("v").removePrefix("V")
            val changelog = json.optString("body").trim()
            val assets = json.optJSONArray("assets") ?: org.json.JSONArray()

            val apksObj = org.json.JSONObject()
            for (i in 0 until assets.length()) {
                val asset = assets.optJSONObject(i) ?: continue
                val name = asset.optString("name").lowercase()
                val dlUrl = asset.optString("browser_download_url").trim()
                if (!name.endsWith(".apk") || dlUrl.isBlank()) continue
                when {
                    name.contains("arm64-v8a") -> apksObj.put("arm64-v8a", dlUrl)
                    name.contains("armeabi-v7a") -> apksObj.put("armeabi-v7a", dlUrl)
                    name.contains("x86_64") -> apksObj.put("x86_64", dlUrl)
                    name.contains("universal") -> apksObj.put("universal", dlUrl)
                }
            }
            val synthetic = org.json.JSONObject().put("apks", apksObj)
            val apkUrl = selectBestApkUrl(synthetic)
            val validApk = apkUrl.isNotBlank() && isAllowedReleaseUrl(apkUrl)
            val semverNewer = compareSemVer(tag, currentVersion) > 0
            val baseLocalCode = normalizeLocalVersionCode(currentCode)
            val syntheticCode = if (semverNewer) baseLocalCode + 1L else baseLocalCode
            val hasUpdate = semverNewer && tag.isNotBlank() && validApk

            return mapOf(
                "hasUpdate" to hasUpdate,
                "currentVersion" to currentVersion,
                "currentVersionCode" to currentCode,
                "latestVersion" to tag,
                "versionCode" to syntheticCode,
                "changelog" to changelog,
                "apkUrl" to if (validApk) apkUrl else "",
                "canInstallPackages" to canRequestPackageInstalls(context),
            )
        }
    }

    /**
     * Strips Flutter `--split-per-abi` ABI prefix (`1000`, `2000`, `3000`, `4000`) when
     * comparing against raw pubspec build numbers so `arm64-v8a` (`2008`) matches `8`.
     */
    internal fun normalizeLocalVersionCode(rawCode: Long, remoteCode: Long = 0L): Long {
        if (rawCode >= 1000L && (remoteCode <= 0L || remoteCode < 1000L)) {
            val prefix = rawCode / 1000L
            val mod = rawCode % 1000L
            if (prefix in 1L..4L && mod > 0L) {
                return mod
            }
        }
        return rawCode
    }

    internal fun compareSemVer(remoteVersion: String, localVersion: String): Int {
        fun parseParts(raw: String): List<Int> {
            val cleaned = raw.trim()
                .removePrefix("v")
                .removePrefix("V")
                .substringBefore('+')
                .substringBefore('-')
            if (cleaned.isBlank()) return emptyList()
            return cleaned.split('.').map { seg ->
                seg.takeWhile { it.isDigit() }.toIntOrNull() ?: 0
            }
        }

        val a = parseParts(remoteVersion)
        val b = parseParts(localVersion)
        if (a.isEmpty() || b.isEmpty()) return 0
        val len = maxOf(a.size, b.size)
        for (i in 0 until len) {
            val av = a.getOrElse(i) { 0 }
            val bv = b.getOrElse(i) { 0 }
            if (av != bv) return av.compareTo(bv)
        }
        return 0
    }

    internal fun isUpdateAvailable(
        currentVersion: String,
        currentCode: Long,
        latestVersion: String,
        remoteCode: Long,
        validApk: Boolean,
    ): Boolean {
        if (!validApk || latestVersion.isBlank()) return false
        val semverCmp = compareSemVer(latestVersion, currentVersion)
        if (semverCmp > 0) return true
        if (semverCmp < 0) return false
        val normalizedLocal = normalizeLocalVersionCode(currentCode, remoteCode)
        return remoteCode > normalizedLocal
    }
}
