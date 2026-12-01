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
        "https://raw.githubusercontent.com/itx-ashu-5k/yt-flow-releases/main/version.json"

    private val ALLOWED_HOSTS_PREFIXES = listOf(
        "https://raw.githubusercontent.com/itx-ashu-5k/yt-flow-releases/",
        "https://github.com/itx-ashu-5k/yt-flow-releases/releases/download/",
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
        val targetUrl = manifestUrl.ifBlank { DEFAULT_MANIFEST_URL }
        if (!isAllowedReleaseUrl(targetUrl)) {
            throw SecurityException("Untrusted update manifest URL")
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
            val hasUpdate = remoteCode > currentCode && latestVersion.isNotBlank() && validApk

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
}
