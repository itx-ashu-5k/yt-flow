package com.ashish.ytflow.download

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import java.io.File

data class NativeUserPrefs(
    val defaultVideoRes: Int = 720,
    val defaultVideoFormat: String = "MP4",
    val defaultAudioFormat: String = "MP3",
    val defaultAudioBitrate: Int = 192,
    val locationMode: String = "media_library",
    val wifiOnly: Boolean = false,
    val notificationsEnabled: Boolean = true,
    val maxConcurrentDownloads: Int = 3,
)

object NativePrefsStore {
    private const val PREF_NAME = "ytflow_native_prefs"

    fun save(
        context: Context,
        defaultVideoRes: Int,
        defaultVideoFormat: String,
        defaultAudioFormat: String,
        defaultAudioBitrate: Int,
        locationMode: String,
        wifiOnly: Boolean,
        notificationsEnabled: Boolean,
        maxConcurrentDownloads: Int = 3,
    ) {
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .putInt("defaultVideoRes", defaultVideoRes)
            .putString("defaultVideoFormat", defaultVideoFormat)
            .putString("defaultAudioFormat", defaultAudioFormat)
            .putInt("defaultAudioBitrate", defaultAudioBitrate)
            .putString("locationMode", locationMode)
            .putBoolean("wifiOnly", wifiOnly)
            .putBoolean("notificationsEnabled", notificationsEnabled)
            .putInt("maxConcurrentDownloads", maxConcurrentDownloads)
            .apply()
    }

    fun saveTaskAudioTrack(context: Context, taskId: String, trackKey: String) {
        if (taskId.isBlank() || trackKey.isBlank()) return
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .putString("task_track_$taskId", trackKey)
            .apply()
    }

    fun loadTaskAudioTrack(context: Context, taskId: String): String {
        if (taskId.isBlank()) return ""
        return context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
            .getString("task_track_$taskId", "") ?: ""
    }

    fun clearTaskAudioTrack(context: Context, taskId: String) {
        if (taskId.isBlank()) return
        context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE).edit()
            .remove("task_track_$taskId")
            .apply()
    }

    fun load(context: Context): NativeUserPrefs {
        val p = context.getSharedPreferences(PREF_NAME, Context.MODE_PRIVATE)
        return NativeUserPrefs(
            defaultVideoRes = p.getInt("defaultVideoRes", 720),
            defaultVideoFormat = p.getString("defaultVideoFormat", "MP4") ?: "MP4",
            defaultAudioFormat = p.getString("defaultAudioFormat", "MP3") ?: "MP3",
            defaultAudioBitrate = p.getInt("defaultAudioBitrate", 192),
            locationMode = p.getString("locationMode", "downloads") ?: "downloads",
            wifiOnly = p.getBoolean("wifiOnly", false),
            notificationsEnabled = p.getBoolean("notificationsEnabled", true),
            maxConcurrentDownloads = p.getInt("maxConcurrentDownloads", 3),
        )
    }
}

class ShareDbHelper private constructor(context: Context) : SQLiteOpenHelper(
    context.applicationContext,
    File(context.applicationContext.filesDir, "yt_flow.db").absolutePath,
    null,
    2,
) {
    companion object {
        @Volatile
        private var instance: ShareDbHelper? = null

        fun getInstance(context: Context): ShareDbHelper {
            return instance ?: synchronized(this) {
                instance ?: ShareDbHelper(context).also { instance = it }
            }
        }
    }

    override fun onConfigure(db: SQLiteDatabase) {
        super.onConfigure(db)
        db.enableWriteAheadLogging()
    }

    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS downloads (
                id TEXT PRIMARY KEY,
                title TEXT NOT NULL,
                uploader TEXT NOT NULL,
                page_url TEXT NOT NULL,
                thumbnail_url TEXT NOT NULL,
                media_kind TEXT NOT NULL,
                format TEXT NOT NULL,
                quality_label TEXT NOT NULL,
                resolution INTEGER NOT NULL,
                bitrate_kbps INTEGER NOT NULL,
                video_url TEXT NOT NULL,
                audio_url TEXT NOT NULL,
                needs_muxing INTEGER NOT NULL,
                needs_transcode INTEGER NOT NULL,
                video_itag INTEGER NOT NULL,
                audio_itag INTEGER NOT NULL,
                status TEXT NOT NULL,
                progress REAL NOT NULL,
                downloaded_bytes INTEGER NOT NULL,
                total_bytes INTEGER NOT NULL,
                phase_text TEXT NOT NULL,
                saved_uri TEXT NOT NULL,
                display_path TEXT NOT NULL,
                mime_type TEXT NOT NULL,
                error_message TEXT NOT NULL,
                created_at_ms INTEGER NOT NULL,
                updated_at_ms INTEGER NOT NULL,
                is_private INTEGER NOT NULL DEFAULT 0
            )
            """.trimIndent(),
        )
        db.execSQL(
            "CREATE INDEX IF NOT EXISTS idx_downloads_created ON downloads(created_at_ms DESC)",
        )
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) {
        if (oldVersion < 2) {
            ensureIsPrivateColumn(db)
        }
    }

    private fun ensureIsPrivateColumn(db: SQLiteDatabase) {
        try {
            val hasColumn = db.rawQuery("PRAGMA table_info(downloads)", null).use { cursor ->
                var found = false
                val nameIdx = cursor.getColumnIndex("name")
                while (cursor.moveToNext()) {
                    if (nameIdx >= 0 && cursor.getString(nameIdx) == "is_private") {
                        found = true
                        break
                    }
                }
                found
            }
            if (!hasColumn) {
                db.execSQL("ALTER TABLE downloads ADD COLUMN is_private INTEGER NOT NULL DEFAULT 0")
            }
        } catch (_: Exception) {
        }
    }

    fun insertQueuedTask(
        spec: DownloadTaskSpec,
        mimeType: String,
        nowMs: Long,
    ) {
        try {
            val db = writableDatabase
            ensureIsPrivateColumn(db)
            val cv = ContentValues().apply {
                put("id", spec.id)
                put("title", spec.title)
                put("uploader", spec.uploader)
                put("page_url", spec.pageUrl)
                put("thumbnail_url", spec.thumbnailUrl)
                put("media_kind", spec.mediaKind)
                put("format", spec.format)
                put("quality_label", spec.qualityLabel)
                put("resolution", spec.resolution)
                put("bitrate_kbps", spec.bitrateKbps)
                put("video_url", spec.videoUrl)
                put("audio_url", spec.audioUrl)
                put("needs_muxing", if (spec.needsMuxing) 1 else 0)
                put("needs_transcode", if (spec.needsTranscode) 1 else 0)
                put("video_itag", spec.videoItag)
                put("audio_itag", spec.audioItag)
                put("status", "queued")
                put("progress", 0.0)
                put("downloaded_bytes", 0L)
                put("total_bytes", spec.expectedBytes)
                put("phase_text", if (spec.isPrivate) "Queued (Private)..." else "Queued...")
                put("saved_uri", "")
                put("display_path", "")
                put("mime_type", mimeType)
                put("error_message", "")
                put("created_at_ms", nowMs)
                put("updated_at_ms", nowMs)
                put("is_private", if (spec.isPrivate) 1 else 0)
            }
            db.insertWithOnConflict("downloads", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
        } catch (_: Exception) {
        }
    }

    fun updateTaskStatus(
        id: String,
        status: String,
        progress: Double,
        downloadedBytes: Long,
        totalBytes: Long,
        phaseText: String,
        savedUri: String? = null,
        displayPath: String? = null,
        mimeType: String? = null,
    ) {
        try {
            val db = writableDatabase
            if (status == "cancelled") {
                db.delete("downloads", "id = ?", arrayOf(id))
                return
            }
            val cv = ContentValues().apply {
                put("status", status)
                put("progress", progress)
                put("downloaded_bytes", downloadedBytes)
                if (totalBytes > 0) put("total_bytes", totalBytes)
                put("phase_text", phaseText)
                if (status == "failed") put("error_message", phaseText)
                if (savedUri != null) put("saved_uri", savedUri)
                if (displayPath != null) put("display_path", displayPath)
                if (mimeType != null) put("mime_type", mimeType)
                put("updated_at_ms", System.currentTimeMillis())
            }
            db.update("downloads", cv, "id = ?", arrayOf(id))
        } catch (_: Exception) {
        }
    }

    fun deletePrivateCompletedRecords() {
        try {
            val db = writableDatabase
            ensureIsPrivateColumn(db)
            db.delete("downloads", "is_private = 1 AND status = 'completed'", null)
        } catch (_: Exception) {
        }
    }
}
