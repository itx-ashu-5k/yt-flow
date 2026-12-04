package com.ashish.ytflow.media

import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import androidx.core.content.FileProvider
import com.ashish.ytflow.vault.PrivateVaultHelper
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.UUID

data class SavedMediaResult(
    val uriString: String,
    val displayPath: String,
    val fileSize: Long,
)

object MediaStorageHelper {
    private const val APP_FOLDER = "YT Flow"

    fun sanitizeFileName(raw: String, maxLen: Int = 80): String {
        val cleaned = raw
            .replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1F]"), " ")
            .replace(Regex("\\s+"), " ")
            .trim()
            .trim('.')
        val base = if (cleaned.isEmpty()) "yt_flow_media" else cleaned
        return if (base.length > maxLen) base.substring(0, maxLen).trim() else base
    }

    fun detectImageFormat(
        file: File,
        fallbackExt: String = "jpg",
        fallbackMime: String = "image/jpeg",
    ): Pair<String, String> {
        return try {
            val header = ByteArray(12)
            val read = FileInputStream(file).use { it.read(header) }
            when {
                read >= 3 &&
                    header[0] == 0xFF.toByte() &&
                    header[1] == 0xD8.toByte() &&
                    header[2] == 0xFF.toByte() -> Pair("jpg", "image/jpeg")
                read >= 8 &&
                    header[0] == 0x89.toByte() &&
                    header[1] == 0x50.toByte() &&
                    header[2] == 0x4E.toByte() &&
                    header[3] == 0x47.toByte() -> Pair("png", "image/png")
                read >= 12 &&
                    header[0] == 0x52.toByte() &&
                    header[1] == 0x49.toByte() &&
                    header[2] == 0x46.toByte() &&
                    header[3] == 0x46.toByte() &&
                    header[8] == 0x57.toByte() &&
                    header[9] == 0x45.toByte() &&
                    header[10] == 0x42.toByte() &&
                    header[11] == 0x50.toByte() -> Pair("webp", "image/webp")
                else -> Pair(fallbackExt, fallbackMime)
            }
        } catch (_: Exception) {
            Pair(fallbackExt, fallbackMime)
        }
    }

    fun readImageBytes(context: Context, uriOrPath: String, maxBytes: Int = 24 * 1024 * 1024): ByteArray? {
        if (uriOrPath.isBlank()) return null
        return try {
            val stream = if (uriOrPath.startsWith("content://")) {
                context.contentResolver.openInputStream(Uri.parse(uriOrPath))
            } else {
                val f = File(uriOrPath)
                if (f.exists() && f.length() <= maxBytes) FileInputStream(f) else null
            } ?: return null
            stream.use { input ->
                val buffer = input.readBytes()
                if (buffer.size <= maxBytes) buffer else null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun saveCompletedFile(
        context: Context,
        sourceFile: File,
        title: String,
        extension: String,
        mimeType: String,
        mediaKind: String,
        locationMode: String,
        artist: String? = null,
        album: String? = null,
    ): SavedMediaResult {
        val cleanTitle = sanitizeFileName(title)
        val uniqueSuffix = (System.currentTimeMillis() % 100000).toString()
        val fileName = "$cleanTitle ($uniqueSuffix).$extension"
        val isVideo = mediaKind == "video"
        val isImage = mediaKind == "image"

        if (locationMode == "private_vault") {
            val destDir = PrivateVaultHelper.getVaultMediaDir(context, mediaKind)
            val hiddenName = "ytf_${UUID.randomUUID().toString().replace("-", "").take(16)}.$extension"
            val destFile = File(destDir, hiddenName)
            sourceFile.inputStream().use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            }
            return SavedMediaResult(
                uriString = destFile.absolutePath,
                displayPath = "Private Folder",
                fileSize = destFile.length(),
            )
        }

        if (locationMode == "app_private") {
            val subDir = when {
                isVideo -> "videos"
                isImage -> "images"
                else -> "audio"
            }
            val destDir = File(context.getExternalFilesDir(null) ?: context.filesDir, "YTFlow/$subDir")
            destDir.mkdirs()
            val destFile = File(destDir, fileName)
            sourceFile.inputStream().use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            }
            return SavedMediaResult(
                uriString = destFile.absolutePath,
                displayPath = destFile.absolutePath,
                fileSize = destFile.length(),
            )
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val resolver = context.contentResolver
            val subFolder = when {
                isVideo -> "Video"
                isImage -> "Images"
                else -> "Music"
            }
            val (collection, relPath) = when {
                locationMode == "downloads" -> Pair(
                    MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                    "${Environment.DIRECTORY_DOWNLOADS}/$APP_FOLDER/$subFolder",
                )
                isVideo -> Pair(
                    MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                    "${Environment.DIRECTORY_MOVIES}/$APP_FOLDER",
                )
                isImage -> Pair(
                    MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                    "${Environment.DIRECTORY_PICTURES}/$APP_FOLDER",
                )
                else -> Pair(
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY),
                    "${Environment.DIRECTORY_MUSIC}/$APP_FOLDER",
                )
            }

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relPath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
                if (!isVideo && !isImage && locationMode != "downloads") {
                    put(
                        MediaStore.Audio.Media.TITLE,
                        title.trim().takeIf { it.isNotEmpty() } ?: cleanTitle,
                    )
                    if (!artist.isNullOrBlank()) {
                        put(MediaStore.Audio.Media.ARTIST, artist.trim())
                    }
                    put(
                        MediaStore.Audio.Media.ALBUM,
                        album?.takeIf { it.isNotBlank() }
                            ?: title.trim().takeIf { it.isNotEmpty() }
                            ?: APP_FOLDER,
                    )
                }
            }

            val itemUri = resolver.insert(collection, values)
                ?: throw IllegalStateException("Could not create MediaStore entry")

            try {
                resolver.openOutputStream(itemUri)?.use { out ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(out, bufferSize = 64 * 1024)
                    }
                } ?: throw IllegalStateException("Could not open MediaStore output stream")

                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                resolver.update(itemUri, doneValues, null, null)

                return SavedMediaResult(
                    uriString = itemUri.toString(),
                    displayPath = "$relPath/$fileName",
                    fileSize = sourceFile.length(),
                )
            } catch (e: Exception) {
                try {
                    resolver.delete(itemUri, null, null)
                } catch (_: Exception) {
                }
                throw e
            }
        } else {
            @Suppress("DEPRECATION")
            val baseDir = when {
                locationMode == "downloads" -> Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_DOWNLOADS,
                )
                isVideo -> Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_MOVIES,
                )
                isImage -> Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_PICTURES,
                )
                else -> Environment.getExternalStoragePublicDirectory(
                    Environment.DIRECTORY_MUSIC,
                )
            }
            val subFolder = when {
                isVideo -> "Video"
                isImage -> "Images"
                else -> "Music"
            }
            val destDir = if (locationMode == "downloads") {
                File(baseDir, "$APP_FOLDER/$subFolder")
            } else {
                File(baseDir, APP_FOLDER)
            }
            destDir.mkdirs()
            val destFile = File(destDir, fileName)
            sourceFile.inputStream().use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            }
            MediaScannerConnection.scanFile(
                context,
                arrayOf(destFile.absolutePath),
                arrayOf(mimeType),
                null,
            )
            return SavedMediaResult(
                uriString = destFile.absolutePath,
                displayPath = destFile.absolutePath,
                fileSize = destFile.length(),
            )
        }
    }

    fun resolveUri(context: Context, uriOrPath: String): Uri? {
        return if (uriOrPath.startsWith("content://")) {
            Uri.parse(uriOrPath)
        } else {
            val file = File(uriOrPath)
            if (!file.exists()) return null
            FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
        }
    }

    fun openFile(context: Context, uriOrPath: String, mimeType: String): Boolean {
        val uri = resolveUri(context, uriOrPath) ?: return false
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeType)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        return try {
            context.startActivity(Intent.createChooser(intent, "Open with").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            true
        } catch (_: Exception) {
            false
        }
    }

    fun shareFile(context: Context, uriOrPath: String, mimeType: String, title: String): Boolean {
        val uri = resolveUri(context, uriOrPath) ?: return false
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mimeType
            putExtra(Intent.EXTRA_STREAM, uri)
            putExtra(Intent.EXTRA_SUBJECT, title)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        return try {
            context.startActivity(Intent.createChooser(intent, "Share media").apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            })
            true
        } catch (_: Exception) {
            false
        }
    }

    fun deleteFile(context: Context, uriOrPath: String): Boolean {
        return try {
            if (uriOrPath.startsWith("content://")) {
                val deleted = context.contentResolver.delete(Uri.parse(uriOrPath), null, null)
                deleted > 0
            } else {
                val file = File(uriOrPath)
                if (file.exists()) file.delete() else true
            }
        } catch (_: Exception) {
            false
        }
    }

    fun movePrivateFileToPublic(
        context: Context,
        privatePath: String,
        title: String,
        format: String,
        mimeType: String,
        mediaKind: String,
        targetLocationMode: String,
        artist: String? = null,
    ): SavedMediaResult {
        val srcFile = File(privatePath)
        if (!srcFile.exists()) {
            throw IllegalStateException("Private file no longer exists on device.")
        }
        val resolvedMode = if (targetLocationMode == "private_vault" || targetLocationMode.isBlank()) {
            "downloads"
        } else {
            targetLocationMode
        }
        val extFromFile = srcFile.extension.lowercase().takeIf { it.isNotBlank() }
        val extFromFmt = when (format.uppercase()) {
            "MP4" -> "mp4"
            "WEBM" -> "webm"
            "MP3" -> "mp3"
            "M4A" -> "m4a"
            "OPUS" -> "webm"
            "PNG" -> "png"
            "WEBP" -> "webp"
            else -> if (mediaKind == "video") "mp4" else if (mediaKind == "image") "jpg" else "mp3"
        }
        val result = saveCompletedFile(
            context = context,
            sourceFile = srcFile,
            title = title,
            extension = extFromFile ?: extFromFmt,
            mimeType = mimeType,
            mediaKind = mediaKind,
            locationMode = resolvedMode,
            artist = artist,
            album = title,
        )
        runCatching { srcFile.delete() }
        return result
    }

    fun fileExists(context: Context, uriOrPath: String): Boolean {
        if (uriOrPath.isBlank()) return false
        return try {
            if (uriOrPath.startsWith("content://")) {
                context.contentResolver.query(
                    Uri.parse(uriOrPath),
                    arrayOf(MediaStore.MediaColumns._ID),
                    null,
                    null,
                    null,
                )?.use { cursor ->
                    cursor.moveToFirst()
                } ?: false
            } else {
                File(uriOrPath).exists()
            }
        } catch (_: Exception) {
            false
        }
    }

    fun getTempCacheBytes(context: Context): Long {
        val partsDir = File(context.cacheDir, "ytflow_parts")
        if (!partsDir.exists()) return 0L
        return partsDir.walkTopDown().filter { it.isFile }.sumOf { it.length() }
    }

    fun clearTempCache(context: Context): Long {
        val partsDir = File(context.cacheDir, "ytflow_parts")
        if (!partsDir.exists()) return 0L
        val cleared = getTempCacheBytes(context)
        partsDir.deleteRecursively()
        return cleared
    }

    fun getFreeStorageBytes(context: Context): Long {
        return try {
            val target = context.getExternalFilesDir(null) ?: context.filesDir
            val stat = StatFs(target.absolutePath)
            stat.availableBytes
        } catch (_: Exception) {
            0L
        }
    }
}
