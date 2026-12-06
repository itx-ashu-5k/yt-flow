package com.ashish.ytflow.download

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import com.ashish.ytflow.MainActivity
import com.ashish.ytflow.R
import com.ashish.ytflow.audio.Mp3Transcoder
import com.ashish.ytflow.extractor.ExtractorService
import com.ashish.ytflow.extractor.YoutubeDownloaderImpl
import com.ashish.ytflow.media.MediaMuxerHelper
import com.ashish.ytflow.media.MediaStorageHelper
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

data class DownloadTaskSpec(
    val id: String,
    val title: String,
    val uploader: String,
    val pageUrl: String,
    val thumbnailUrl: String,
    val mediaKind: String, // "video" or "audio"
    val format: String, // "MP4", "WebM", "MP3", "M4A", "OPUS"
    val qualityLabel: String,
    val resolution: Int,
    val bitrateKbps: Int,
    var videoUrl: String,
    var audioUrl: String,
    val needsMuxing: Boolean,
    val needsTranscode: Boolean,
    val videoItag: Int,
    val audioItag: Int,
    val expectedBytes: Long,
    val locationMode: String,
    val wifiOnly: Boolean,
    val notificationsEnabled: Boolean,
    val audioTrackKey: String = "",
    val isPrivate: Boolean = false,
    val requestHeadersJson: String = "",
)

class DownloadForegroundService : Service() {

    companion object {
        const val ACTION_ENQUEUE = "com.ashish.ytflow.action.ENQUEUE"
        const val ACTION_PAUSE = "com.ashish.ytflow.action.PAUSE"
        const val ACTION_RESUME = "com.ashish.ytflow.action.RESUME"
        const val ACTION_CANCEL = "com.ashish.ytflow.action.CANCEL"
        const val ACTION_UPDATE_PREFS = "com.ashish.ytflow.action.UPDATE_PREFS"

        const val EXTRA_ID = "id"
        const val EXTRA_TITLE = "title"
        const val EXTRA_UPLOADER = "uploader"
        const val EXTRA_PAGE_URL = "pageUrl"
        const val EXTRA_THUMBNAIL_URL = "thumbnailUrl"
        const val EXTRA_MEDIA_KIND = "mediaKind"
        const val EXTRA_FORMAT = "format"
        const val EXTRA_QUALITY_LABEL = "qualityLabel"
        const val EXTRA_RESOLUTION = "resolution"
        const val EXTRA_BITRATE_KBPS = "bitrateKbps"
        const val EXTRA_VIDEO_URL = "videoUrl"
        const val EXTRA_AUDIO_URL = "audioUrl"
        const val EXTRA_NEEDS_MUXING = "needsMuxing"
        const val EXTRA_NEEDS_TRANSCODE = "needsTranscode"
        const val EXTRA_VIDEO_ITAG = "videoItag"
        const val EXTRA_AUDIO_ITAG = "audioItag"
        const val EXTRA_EXPECTED_BYTES = "expectedBytes"
        const val EXTRA_LOCATION_MODE = "locationMode"
        const val EXTRA_WIFI_ONLY = "wifiOnly"
        const val EXTRA_NOTIFICATIONS_ENABLED = "notificationsEnabled"
        const val EXTRA_AUDIO_TRACK_KEY = "audioTrackKey"
        const val EXTRA_IS_PRIVATE = "isPrivate"
        const val EXTRA_REQUEST_HEADERS_JSON = "requestHeadersJson"

        private const val CHANNEL_PROGRESS = "yt_flow_progress"
        private const val CHANNEL_ALERTS = "yt_flow_alerts"
        private const val FG_NOTIFICATION_ID = 4101
    }

    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val queueSemaphore = Semaphore(2)
    private val tasks = ConcurrentHashMap<String, DownloadTaskSpec>()
    private val activeJobs = ConcurrentHashMap<String, Job>()
    private val pauseFlags = ConcurrentHashMap<String, AtomicBoolean>()
    private val cancelFlags = ConcurrentHashMap<String, AtomicBoolean>()
    private val refreshTimestamps = ConcurrentHashMap<String, Long>()

    @Volatile
    private var globalWifiOnly = false

    @Volatile
    private var globalNotificationsEnabled = true

    override fun onCreate() {
        super.onCreate()
        ExtractorService.init(applicationContext)
        createNotificationChannels()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) return START_NOT_STICKY

        when (intent.action) {
            ACTION_ENQUEUE -> {
                val spec = parseSpec(intent) ?: return START_NOT_STICKY
                globalWifiOnly = spec.wifiOnly
                globalNotificationsEnabled = spec.notificationsEnabled
                NativePrefsStore.saveTaskAudioTrack(this, spec.id, spec.audioTrackKey)
                tasks[spec.id] = spec
                pauseFlags[spec.id] = AtomicBoolean(false)
                cancelFlags[spec.id] = AtomicBoolean(false)
                ensureForeground(
                    notificationTitle(spec),
                    0,
                    if (spec.isPrivate) "Queued (Private)..." else "Queued...",
                )
                startTaskJob(spec)
            }
            ACTION_PAUSE -> {
                val id = intent.getStringExtra(EXTRA_ID) ?: return START_NOT_STICKY
                pauseFlags.getOrPut(id) { AtomicBoolean(false) }.set(true)
            }
            ACTION_RESUME -> {
                val spec = parseSpec(intent)
                val existing = spec?.also { tasks[it.id] = it } ?: tasks[intent.getStringExtra(EXTRA_ID)]
                if (existing != null) {
                    globalWifiOnly = intent.getBooleanExtra(EXTRA_WIFI_ONLY, globalWifiOnly)
                    globalNotificationsEnabled = intent.getBooleanExtra(
                        EXTRA_NOTIFICATIONS_ENABLED,
                        globalNotificationsEnabled,
                    )
                    pauseFlags.getOrPut(existing.id) { AtomicBoolean(false) }.set(false)
                    cancelFlags.getOrPut(existing.id) { AtomicBoolean(false) }.set(false)
                    ensureForeground(notificationTitle(existing), 0, "Resuming...")
                    startTaskJob(existing)
                }
            }
            ACTION_CANCEL -> {
                val id = intent.getStringExtra(EXTRA_ID) ?: return START_NOT_STICKY
                cancelFlags.getOrPut(id) { AtomicBoolean(false) }.set(true)
                if (activeJobs[id]?.isActive != true) {
                    cleanupTaskFiles(id)
                    tasks.remove(id)
                    emitStatus(id, "cancelled", 0.0, 0L, 0L, 0L, "Cancelled")
                    checkStopSelf()
                }
            }
            ACTION_UPDATE_PREFS -> {
                globalWifiOnly = intent.getBooleanExtra(EXTRA_WIFI_ONLY, globalWifiOnly)
                globalNotificationsEnabled = intent.getBooleanExtra(
                    EXTRA_NOTIFICATIONS_ENABLED,
                    globalNotificationsEnabled,
                )
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        serviceScope.cancel()
        super.onDestroy()
    }

    private fun startTaskJob(spec: DownloadTaskSpec) {
        if (activeJobs[spec.id]?.isActive == true) return
        val job = serviceScope.launch {
            queueSemaphore.withPermit {
                runTask(spec)
            }
            activeJobs.remove(spec.id)
            checkStopSelf()
        }
        activeJobs[spec.id] = job
    }

    private suspend fun runTask(spec: DownloadTaskSpec) {
        val id = spec.id
        val isPaused = { pauseFlags[id]?.get() == true }
        val isCancelled = { cancelFlags[id]?.get() == true }

        try {
            if (isCancelled()) {
                cleanupTaskFiles(id)
                emitStatus(id, "cancelled", 0.0, 0L, spec.expectedBytes, 0L, "Cancelled")
                return
            }

            if (globalWifiOnly && !isOnWifiOrUnmetered()) {
                emitStatus(
                    id,
                    "paused",
                    0.0,
                    getExistingPartBytes(id),
                    spec.expectedBytes,
                    0L,
                    "Waiting for Wi-Fi connection",
                )
                return
            }

            val partsDir = File(cacheDir, "ytflow_parts").apply { mkdirs() }
            val videoPart = File(partsDir, "${id}_v.part")
            val audioPart = File(partsDir, "${id}_a.part")
            val imagePart = File(partsDir, "${id}_img.part")
            val mergedTemp = File(partsDir, "${id}_out.${outputExtension(spec)}")

            // Refresh URLs if empty (e.g., queued from playlist/carousel item!)
            if ((spec.mediaKind == "video" && spec.videoUrl.isBlank()) ||
                (spec.mediaKind == "image" && spec.videoUrl.isBlank()) ||
                (spec.mediaKind == "file" && spec.videoUrl.isBlank()) ||
                (spec.mediaKind == "audio" && spec.audioUrl.isBlank())
            ) {
                emitStatus(id, "downloading", 0.0, 0L, spec.expectedBytes, 0L, "Resolving media streams...")
                refreshTaskUrls(spec)
            }

            if (spec.mediaKind == "file") {
                val ok = downloadWithResume(
                    spec = spec,
                    isVideoStream = true,
                    destFile = videoPart,
                    isPaused = isPaused,
                    isCancelled = isCancelled,
                ) { dl, total, speed ->
                    val frac = if (total > 0) dl.toDouble() / total else 0.0
                    emitProgressAndNotify(
                        spec,
                        "downloading",
                        frac.coerceIn(0.0, 0.98),
                        dl,
                        maxOf(spec.expectedBytes, total),
                        speed,
                        "Downloading ${spec.format} file...",
                    )
                }
                if (!ok) return

                val saved = MediaStorageHelper.saveCompletedFile(
                    context = this,
                    sourceFile = videoPart,
                    title = spec.title,
                    extension = outputExtension(spec),
                    mimeType = outputMime(spec),
                    mediaKind = "file",
                    locationMode = spec.locationMode,
                    artist = spec.uploader,
                    album = spec.title,
                )
                cleanupTaskFiles(id)
                emitCompleted(spec, saved.uriString, saved.displayPath, saved.fileSize)
            } else if (spec.mediaKind == "image") {
                val ok = downloadWithResume(
                    spec = spec,
                    isVideoStream = true,
                    destFile = imagePart,
                    isPaused = isPaused,
                    isCancelled = isCancelled,
                ) { dl, total, speed ->
                    val frac = if (total > 0) dl.toDouble() / total else 0.0
                    emitProgressAndNotify(
                        spec,
                        "downloading",
                        frac.coerceIn(0.0, 0.98),
                        dl,
                        maxOf(spec.expectedBytes, total),
                        speed,
                        "Downloading photo...",
                    )
                }
                if (!ok) return

                val (detectedExt, detectedMime) = MediaStorageHelper.detectImageFormat(
                    imagePart,
                    fallbackExt = outputExtension(spec),
                    fallbackMime = outputMime(spec),
                )
                val saved = MediaStorageHelper.saveCompletedFile(
                    context = this,
                    sourceFile = imagePart,
                    title = spec.title,
                    extension = detectedExt,
                    mimeType = detectedMime,
                    mediaKind = "image",
                    locationMode = spec.locationMode,
                    artist = spec.uploader,
                    album = spec.title,
                )
                cleanupTaskFiles(id)
                emitCompleted(
                    spec,
                    saved.uriString,
                    saved.displayPath,
                    saved.fileSize,
                    overrideMime = detectedMime,
                )
            } else if (spec.mediaKind == "video") {
                if (spec.needsMuxing) {
                    val mWeight = 0.10
                    val pairPauseStop = AtomicBoolean(false)
                    val vDl = AtomicLong(SegmentedDownloader.getSavedBytes(videoPart))
                    val vTot = AtomicLong(0L)
                    val vSpd = AtomicLong(0L)
                    val aDl = AtomicLong(SegmentedDownloader.getSavedBytes(audioPart))
                    val aTot = AtomicLong(0L)
                    val aSpd = AtomicLong(0L)
                    val lastPairEmitMs = AtomicLong(0L)
                    val emitLock = Any()

                    fun reportPairProgress() {
                        val now = System.currentTimeMillis()
                        synchronized(emitLock) {
                            if (now - lastPairEmitMs.get() < 250L) return
                            lastPairEmitMs.set(now)
                            val totalDl = vDl.get() + aDl.get()
                            val knownTotal = maxOf(spec.expectedBytes, vTot.get() + aTot.get())
                            val frac = if (knownTotal > 0L) {
                                (totalDl.toDouble() / knownTotal.toDouble()).coerceIn(0.0, 1.0)
                            } else {
                                0.0
                            }
                            val overall = (frac * 0.90).coerceIn(0.0, 0.90)
                            emitProgressAndNotify(
                                spec,
                                "downloading",
                                overall,
                                totalDl,
                                knownTotal,
                                vSpd.get() + aSpd.get(),
                                "Downloading video & audio...",
                            )
                        }
                    }

                    val bothDownloaded = coroutineScope {
                        val vJob = async(Dispatchers.IO) {
                            try {
                                val res = downloadWithResume(
                                    spec = spec,
                                    isVideoStream = true,
                                    destFile = videoPart,
                                    isPaused = { isPaused() || pairPauseStop.get() },
                                    isCancelled = { isCancelled() || pairPauseStop.get() },
                                    emitPauseOnStop = false,
                                ) { dl, total, speed ->
                                    vDl.set(dl)
                                    vTot.set(total)
                                    vSpd.set(speed)
                                    reportPairProgress()
                                }
                                if (!res) pairPauseStop.set(true)
                                res
                            } catch (t: Throwable) {
                                pairPauseStop.set(true)
                                throw t
                            }
                        }

                        val aJob = async(Dispatchers.IO) {
                            try {
                                val res = downloadWithResume(
                                    spec = spec,
                                    isVideoStream = false,
                                    destFile = audioPart,
                                    isPaused = { isPaused() || pairPauseStop.get() },
                                    isCancelled = { isCancelled() || pairPauseStop.get() },
                                    emitPauseOnStop = false,
                                ) { dl, total, speed ->
                                    aDl.set(dl)
                                    aTot.set(total)
                                    aSpd.set(speed)
                                    reportPairProgress()
                                }
                                if (!res) pairPauseStop.set(true)
                                res
                            } catch (t: Throwable) {
                                pairPauseStop.set(true)
                                throw t
                            }
                        }

                        val vOk = vJob.await()
                        val aOk = aJob.await()
                        vOk && aOk
                    }
                    if (!bothDownloaded) {
                        if (isCancelled()) {
                            cleanupTaskFiles(id)
                            emitStatus(id, "cancelled", 0.0, 0L, spec.expectedBytes, 0L, "Cancelled")
                        } else {
                            val savedSoFar = getExistingPartBytes(id)
                            val combinedTotal = maxOf(spec.expectedBytes, savedSoFar)
                            val frac = if (combinedTotal > 0L) {
                                (savedSoFar.toDouble() / combinedTotal).coerceIn(0.0, 0.99)
                            } else {
                                0.0
                            }
                            val reason = if (globalWifiOnly && !isOnWifiOrUnmetered()) {
                                "Waiting for Wi-Fi connection"
                            } else {
                                "Paused"
                            }
                            emitStatus(id, "paused", frac, savedSoFar, combinedTotal, 0L, reason)
                        }
                        return
                    }

                    emitProgressAndNotify(
                        spec,
                        "merging",
                        0.90,
                        videoPart.lengthIfExists() + audioPart.lengthIfExists(),
                        videoPart.lengthIfExists() + audioPart.lengthIfExists(),
                        0L,
                        "Merging ${spec.format}...",
                    )

                    MediaMuxerHelper.muxVideoAndAudio(
                        videoFile = videoPart,
                        audioFile = audioPart,
                        outputFile = mergedTemp,
                        isWebM = spec.format.equals("WebM", ignoreCase = true),
                        isCancelled = { isCancelled() || isPaused() },
                    ) { muxFrac ->
                        val overall = (0.90 + muxFrac * mWeight).coerceIn(0.90, 0.99)
                        emitProgressAndNotify(
                            spec,
                            "merging",
                            overall,
                            mergedTemp.lengthIfExists(),
                            maxOf(spec.expectedBytes, videoPart.lengthIfExists() + audioPart.lengthIfExists()),
                            0L,
                            "Merging ${spec.format}...",
                        )
                    }

                    val saved = MediaStorageHelper.saveCompletedFile(
                        context = this,
                        sourceFile = mergedTemp,
                        title = spec.title,
                        extension = outputExtension(spec),
                        mimeType = outputMime(spec),
                        mediaKind = "video",
                        locationMode = spec.locationMode,
                        artist = spec.uploader,
                        album = spec.title,
                    )
                    cleanupTaskFiles(id)
                    emitCompleted(spec, saved.uriString, saved.displayPath, saved.fileSize)
                } else if (spec.videoItag == -2 || spec.videoUrl.contains(".m3u8", ignoreCase = true)) {
                    val hlsHeaders = parseRequestHeaders(spec)
                    val ok = try {
                        HlsDownloader.downloadHls(
                            client = YoutubeDownloaderImpl.instance.mediaClient,
                            m3u8Url = spec.videoUrl,
                            headers = hlsHeaders,
                            destFile = mergedTemp,
                            isPaused = { isPaused() || (globalWifiOnly && !isOnWifiOrUnmetered()) },
                            isCancelled = isCancelled,
                        ) { dl, total, speed ->
                            val frac = if (total > 0) dl.toDouble() / total else 0.0
                            emitProgressAndNotify(
                                spec,
                                "downloading",
                                frac.coerceIn(0.0, 0.98),
                                dl,
                                maxOf(spec.expectedBytes, total),
                                speed,
                                "Downloading HLS stream...",
                            )
                        }
                    } catch (e: InterruptedException) {
                        if (isCancelled()) throw e
                        val reason = if (globalWifiOnly && !isOnWifiOrUnmetered()) {
                            "Waiting for Wi-Fi connection"
                        } else {
                            "Paused"
                        }
                        emitStatus(id, "paused", 0.0, 0L, spec.expectedBytes, 0L, reason)
                        false
                    }
                    if (!ok) return

                    val saved = MediaStorageHelper.saveCompletedFile(
                        context = this,
                        sourceFile = mergedTemp,
                        title = spec.title,
                        extension = "mp4",
                        mimeType = "video/mp4",
                        mediaKind = "video",
                        locationMode = spec.locationMode,
                        artist = spec.uploader,
                        album = spec.title,
                    )
                    cleanupTaskFiles(id)
                    emitCompleted(spec, saved.uriString, saved.displayPath, saved.fileSize)
                } else {
                    val ok = downloadWithResume(
                        spec = spec,
                        isVideoStream = true,
                        destFile = videoPart,
                        isPaused = isPaused,
                        isCancelled = isCancelled,
                    ) { dl, total, speed ->
                        val frac = if (total > 0) dl.toDouble() / total else 0.0
                        emitProgressAndNotify(
                            spec,
                            "downloading",
                            frac.coerceIn(0.0, 0.98),
                            dl,
                            maxOf(spec.expectedBytes, total),
                            speed,
                            "Downloading ${spec.qualityLabel}...",
                        )
                    }
                    if (!ok) return

                    val saved = MediaStorageHelper.saveCompletedFile(
                        context = this,
                        sourceFile = videoPart,
                        title = spec.title,
                        extension = outputExtension(spec),
                        mimeType = outputMime(spec),
                        mediaKind = "video",
                        locationMode = spec.locationMode,
                        artist = spec.uploader,
                        album = spec.title,
                    )
                    cleanupTaskFiles(id)
                    emitCompleted(spec, saved.uriString, saved.displayPath, saved.fileSize)
                }
            } else {
                // Audio download
                val dlWeight = if (spec.needsTranscode) 0.70 else 0.98
                val ok = downloadWithResume(
                    spec = spec,
                    isVideoStream = false,
                    destFile = audioPart,
                    isPaused = isPaused,
                    isCancelled = isCancelled,
                ) { dl, total, speed ->
                    val frac = if (total > 0) dl.toDouble() / total else 0.0
                    emitProgressAndNotify(
                        spec,
                        "downloading",
                        (frac * dlWeight).coerceIn(0.0, dlWeight),
                        dl,
                        maxOf(spec.expectedBytes, total),
                        speed,
                        "Downloading audio...",
                    )
                }
                if (!ok) return

                val finalSourceFile: File
                if (spec.needsTranscode) {
                    emitProgressAndNotify(
                        spec,
                        "encoding",
                        0.72,
                        audioPart.lengthIfExists(),
                        maxOf(spec.expectedBytes, audioPart.lengthIfExists()),
                        0L,
                        "Encoding ${spec.bitrateKbps} kbps MP3...",
                    )
                    val artBytes = YoutubeDownloaderImpl.instance.fetchAlbumArtJpegBytes(
                        url = spec.thumbnailUrl,
                        pageUrl = spec.pageUrl,
                    )
                    Mp3Transcoder.transcodeToMp3(
                        inputFile = audioPart,
                        outputFile = mergedTemp,
                        bitrateKbps = spec.bitrateKbps.coerceIn(64, 320),
                        title = spec.title,
                        artist = spec.uploader,
                        artworkBytes = artBytes,
                        isCancelled = { isCancelled() || isPaused() },
                    ) { encFrac ->
                        val overall = (0.72 + encFrac * 0.27).coerceIn(0.72, 0.99)
                        emitProgressAndNotify(
                            spec,
                            "encoding",
                            overall,
                            mergedTemp.lengthIfExists(),
                            maxOf(spec.expectedBytes, mergedTemp.lengthIfExists()),
                            0L,
                            "Encoding ${spec.bitrateKbps} kbps MP3...",
                        )
                    }
                    finalSourceFile = mergedTemp
                } else {
                    finalSourceFile = audioPart
                }

                val saved = MediaStorageHelper.saveCompletedFile(
                    context = this,
                    sourceFile = finalSourceFile,
                    title = spec.title,
                    extension = outputExtension(spec),
                    mimeType = outputMime(spec),
                    mediaKind = "audio",
                    locationMode = spec.locationMode,
                    artist = spec.uploader,
                    album = spec.title,
                )
                cleanupTaskFiles(id)
                emitCompleted(spec, saved.uriString, saved.displayPath, saved.fileSize)
            }
        } catch (e: InterruptedException) {
            if (isCancelled()) {
                cleanupTaskFiles(id)
                emitStatus(id, "cancelled", 0.0, 0L, spec.expectedBytes, 0L, "Cancelled")
            } else if (isPaused() || (globalWifiOnly && !isOnWifiOrUnmetered())) {
                val savedSoFar = getExistingPartBytes(id)
                val combinedTotal = maxOf(spec.expectedBytes, savedSoFar)
                val frac = if (combinedTotal > 0L) {
                    (savedSoFar.toDouble() / combinedTotal).coerceIn(0.0, 0.99)
                } else {
                    0.0
                }
                val reason = if (globalWifiOnly && !isOnWifiOrUnmetered()) {
                    "Waiting for Wi-Fi connection"
                } else {
                    "Paused"
                }
                emitStatus(
                    id,
                    "paused",
                    frac,
                    savedSoFar,
                    combinedTotal,
                    0L,
                    reason,
                )
            }
        } catch (e: Exception) {
            val msg = e.message?.takeIf { it.isNotBlank() } ?: "Download failed"
            emitStatus(
                id,
                "failed",
                0.0,
                getExistingPartBytes(id),
                spec.expectedBytes,
                0L,
                msg,
            )
            postAlertNotification(
                title = notificationTitle(spec),
                message = if (spec.isPrivate) "Download failed. Open YT Flow to retry." else "Download failed: $msg",
                isError = true,
                isPrivate = spec.isPrivate,
            )
        } finally {
            if (isCancelled() || !isPaused()) {
                // Keep spec in map only if paused so notification Resume works cleanly
                if (!isPaused()) {
                    tasks.remove(id)
                }
            }
        }
    }

    private fun refreshTaskUrlsThreadSafe(spec: DownloadTaskSpec) {
        synchronized(spec) {
            val now = System.currentTimeMillis()
            val last = refreshTimestamps[spec.id] ?: 0L
            if (now - last < 5_000L &&
                (spec.videoUrl.isNotBlank() || spec.audioUrl.isNotBlank())
            ) {
                return
            }
            refreshTaskUrls(spec)
            refreshTimestamps[spec.id] = System.currentTimeMillis()
        }
    }

    private fun downloadWithResume(
        spec: DownloadTaskSpec,
        isVideoStream: Boolean,
        destFile: File,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        emitPauseOnStop: Boolean = true,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        val wifiBlocked = { globalWifiOnly && !isOnWifiOrUnmetered() }
        val effectivePaused = { isPaused() || wifiBlocked() }
        val reqHeaders = parseRequestHeaders(spec)
        return try {
            SegmentedDownloader.download(
                client = YoutubeDownloaderImpl.instance.mediaClient,
                destFile = destFile,
                getUrl = { if (isVideoStream) spec.videoUrl else spec.audioUrl },
                refreshUrl = { refreshTaskUrlsThreadSafe(spec) },
                isPaused = effectivePaused,
                isCancelled = isCancelled,
                requestHeaders = reqHeaders,
                onProgress = onProgress,
            )
        } catch (e: InterruptedException) {
            if (isCancelled()) {
                throw e
            }
            if (emitPauseOnStop && effectivePaused()) {
                val savedSoFar = getExistingPartBytes(spec.id)
                val combinedTotal = maxOf(spec.expectedBytes, savedSoFar)
                val frac = if (combinedTotal > 0L) {
                    (savedSoFar.toDouble() / combinedTotal).coerceIn(0.0, 0.99)
                } else {
                    0.0
                }
                val reason = if (wifiBlocked()) "Waiting for Wi-Fi connection" else "Paused"
                emitStatus(spec.id, "paused", frac, savedSoFar, combinedTotal, 0L, reason)
            }
            false
        }
    }

    private fun refreshTaskUrls(spec: DownloadTaskSpec) {
        val (freshVideo, freshAudio) = ExtractorService.resolveFreshStreams(
            pageUrl = spec.pageUrl,
            targetHeight = spec.resolution,
            targetFormat = spec.format,
            isAudioOnly = spec.mediaKind == "audio",
            preferredVideoItag = spec.videoItag,
            preferredAudioItag = spec.audioItag,
            preferredAudioTrackKey = spec.audioTrackKey,
        )
        if (!freshVideo.isNullOrBlank()) spec.videoUrl = freshVideo
        if (!freshAudio.isNullOrBlank()) spec.audioUrl = freshAudio
    }

    private fun emitProgressAndNotify(
        spec: DownloadTaskSpec,
        status: String,
        progress: Double,
        downloadedBytes: Long,
        totalBytes: Long,
        speedBps: Long,
        phaseText: String,
    ) {
        emitStatus(
            spec.id,
            status,
            progress,
            downloadedBytes,
            totalBytes,
            speedBps,
            phaseText,
        )
        val pct = (progress * 100).toInt().coerceIn(0, 100)
        if (globalNotificationsEnabled) {
            updateForegroundNotification(spec, pct, phaseText)
        }
    }

    private fun emitCompleted(
        spec: DownloadTaskSpec,
        savedUri: String,
        displayPath: String,
        fileSize: Long,
        overrideMime: String? = null,
    ) {
        val mime = overrideMime ?: outputMime(spec)
        if (!DownloadEventBus.hasActiveDownloadSink()) {
            ShareDbHelper.getInstance(this).updateTaskStatus(
                id = spec.id,
                status = "completed",
                progress = 1.0,
                downloadedBytes = fileSize,
                totalBytes = fileSize,
                phaseText = "Completed",
                savedUri = savedUri,
                displayPath = displayPath,
                mimeType = mime,
            )
        }
        DownloadEventBus.emitDownloadEvent(
            mapOf(
                "id" to spec.id,
                "status" to "completed",
                "progress" to 1.0,
                "downloadedBytes" to fileSize,
                "totalBytes" to fileSize,
                "speedBps" to 0L,
                "phaseText" to "Completed",
                "savedUri" to savedUri,
                "displayPath" to displayPath,
                "mimeType" to mime,
            ),
        )
        postAlertNotification(
            title = notificationTitle(spec),
            message = if (spec.isPrivate) "Saved securely inside Private Folder" else "Saved to $displayPath",
            isError = false,
            isPrivate = spec.isPrivate,
        )
    }

    private fun emitStatus(
        id: String,
        status: String,
        progress: Double,
        downloadedBytes: Long,
        totalBytes: Long,
        speedBps: Long,
        phaseText: String,
    ) {
        if (!DownloadEventBus.hasActiveDownloadSink() &&
            (status == "paused" || status == "failed" || status == "cancelled")
        ) {
            ShareDbHelper.getInstance(this).updateTaskStatus(
                id = id,
                status = status,
                progress = progress,
                downloadedBytes = downloadedBytes,
                totalBytes = totalBytes,
                phaseText = phaseText,
            )
        }
        DownloadEventBus.emitDownloadEvent(
            mapOf(
                "id" to id,
                "status" to status,
                "progress" to progress,
                "downloadedBytes" to downloadedBytes,
                "totalBytes" to totalBytes,
                "speedBps" to speedBps,
                "phaseText" to phaseText,
            ),
        )
    }

    private fun ensureForeground(title: String, pct: Int, text: String) {
        val notif = buildProgressNotification(null, title, pct, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                FG_NOTIFICATION_ID,
                notif,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(FG_NOTIFICATION_ID, notif)
        }
    }

    private fun notificationTitle(spec: DownloadTaskSpec): String {
        return if (spec.isPrivate) "Private Download" else spec.title
    }

    private fun updateForegroundNotification(spec: DownloadTaskSpec, pct: Int, phaseText: String) {
        if (!hasNotificationPermission()) return
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val displayPhase = if (spec.isPrivate) "Saving privately" else phaseText
        nm.notify(
            FG_NOTIFICATION_ID,
            buildProgressNotification(spec, notificationTitle(spec), pct, "$displayPhase • $pct%"),
        )
    }

    private fun buildProgressNotification(
        spec: DownloadTaskSpec?,
        title: String,
        pct: Int,
        contentText: String,
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val builder = NotificationCompat.Builder(this, CHANNEL_PROGRESS)
            .setSmallIcon(R.drawable.ic_stat_ytflow)
            .setContentTitle(title)
            .setContentText(contentText)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(openPending)
            .setProgress(100, pct, pct == 0)

        if (spec != null) {
            val pauseIntent = Intent(this, DownloadForegroundService::class.java).apply {
                action = ACTION_PAUSE
                putExtra(EXTRA_ID, spec.id)
            }
            val pausePending = PendingIntent.getService(
                this,
                spec.id.hashCode(),
                pauseIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            builder.addAction(0, "Pause", pausePending)

            val cancelIntent = Intent(this, DownloadForegroundService::class.java).apply {
                action = ACTION_CANCEL
                putExtra(EXTRA_ID, spec.id)
            }
            val cancelPending = PendingIntent.getService(
                this,
                spec.id.hashCode() + 1,
                cancelIntent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            builder.addAction(0, "Cancel", cancelPending)
        }

        return builder.build()
    }

    private fun postAlertNotification(
        title: String,
        message: String,
        isError: Boolean,
        isPrivate: Boolean = false,
    ) {
        if (!globalNotificationsEnabled || !hasNotificationPermission()) return
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_CLEAR_TOP or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val pending = PendingIntent.getActivity(
            this,
            title.hashCode(),
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val headerTitle = when {
            isPrivate && isError -> "YT Flow • Private Error"
            isPrivate -> "YT Flow • Private Folder"
            isError -> "YT Flow • Error"
            else -> "YT Flow • Downloaded"
        }
        val bodyText = if (isPrivate) message else "$title — $message"
        val notif = NotificationCompat.Builder(this, CHANNEL_ALERTS)
            .setSmallIcon(R.drawable.ic_stat_ytflow)
            .setContentTitle(headerTitle)
            .setContentText(bodyText)
            .setAutoCancel(true)
            .setContentIntent(pending)
            .build()
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify((System.currentTimeMillis() and 0x7FFFFFFF).toInt(), notif)
    }

    private fun hasNotificationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.POST_NOTIFICATIONS,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun createNotificationChannels() {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val progress = NotificationChannel(
            CHANNEL_PROGRESS,
            "Active Downloads",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Shows progress for ongoing YT Flow downloads"
            setShowBadge(false)
        }
        val alerts = NotificationChannel(
            CHANNEL_ALERTS,
            "Download Alerts",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "Notifies when downloads finish or fail"
        }
        nm.createNotificationChannel(progress)
        nm.createNotificationChannel(alerts)
    }

    private fun checkStopSelf() {
        if (activeJobs.isEmpty()) {
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
        }
    }

    private fun cleanupTaskFiles(id: String) {
        refreshTimestamps.remove(id)
        NativePrefsStore.clearTaskAudioTrack(this, id)
        val partsDir = File(cacheDir, "ytflow_parts")
        if (!partsDir.exists()) return
        val vPart = File(partsDir, "${id}_v.part")
        val aPart = File(partsDir, "${id}_a.part")
        val iPart = File(partsDir, "${id}_img.part")
        SegmentedDownloader.cleanupMetaFiles(vPart)
        SegmentedDownloader.cleanupMetaFiles(aPart)
        SegmentedDownloader.cleanupMetaFiles(iPart)
        vPart.delete()
        aPart.delete()
        iPart.delete()
        File(partsDir, "${id}_out.mp4").delete()
        File(partsDir, "${id}_out.webm").delete()
        File(partsDir, "${id}_out.mp3").delete()
    }

    private fun getExistingPartBytes(id: String): Long {
        val partsDir = File(cacheDir, "ytflow_parts")
        return SegmentedDownloader.getSavedBytes(File(partsDir, "${id}_v.part")) +
            SegmentedDownloader.getSavedBytes(File(partsDir, "${id}_a.part")) +
            SegmentedDownloader.getSavedBytes(File(partsDir, "${id}_img.part"))
    }

    private fun isOnWifiOrUnmetered(): Boolean {
        val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = cm.activeNetwork ?: return false
        val caps = cm.getNetworkCapabilities(network) ?: return false
        return caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) ||
            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    }

    private fun parseRequestHeaders(spec: DownloadTaskSpec): Map<String, String> {
        val out = linkedMapOf<String, String>()
        if (spec.requestHeadersJson.isNotBlank()) {
            runCatching {
                val obj = org.json.JSONObject(spec.requestHeadersJson)
                val keys = obj.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    val v = obj.optString(k)
                    if (v.isNotBlank()) out[k] = v
                }
            }
        }
        if (!out.containsKey("Referer") &&
            spec.pageUrl.startsWith("https://", ignoreCase = true) &&
            !spec.pageUrl.contains("youtube.com", ignoreCase = true) &&
            !spec.pageUrl.contains("youtu.be", ignoreCase = true)
        ) {
            out["Referer"] = spec.pageUrl
        }
        return out
    }

    private fun outputExtension(spec: DownloadTaskSpec): String {
        val upper = spec.format.trim().uppercase()
        return when (upper) {
            "MP4" -> "mp4"
            "WEBM" -> "webm"
            "MP3" -> "mp3"
            "M4A" -> "m4a"
            "OPUS" -> "webm"
            "JPG", "JPEG" -> "jpg"
            "PNG" -> "png"
            "WEBP" -> "webp"
            else -> when {
                upper.length in 2..6 && upper.all { it.isLetterOrDigit() } -> upper.lowercase()
                spec.mediaKind == "video" -> "mp4"
                spec.mediaKind == "image" -> "jpg"
                spec.mediaKind == "audio" -> "mp3"
                else -> "bin"
            }
        }
    }

    private fun outputMime(spec: DownloadTaskSpec): String {
        val upper = spec.format.trim().uppercase()
        return when (upper) {
            "MP4", "M4V" -> "video/mp4"
            "WEBM" -> if (spec.mediaKind == "video") "video/webm" else "audio/webm"
            "MKV" -> "video/x-matroska"
            "MOV" -> "video/quicktime"
            "MP3" -> "audio/mpeg"
            "M4A", "AAC" -> "audio/mp4"
            "OPUS" -> "audio/webm"
            "OGG" -> "audio/ogg"
            "WAV" -> "audio/wav"
            "FLAC" -> "audio/flac"
            "JPG", "JPEG" -> "image/jpeg"
            "PNG" -> "image/png"
            "WEBP" -> "image/webp"
            "GIF" -> "image/gif"
            "PDF" -> "application/pdf"
            "ZIP" -> "application/zip"
            "RAR" -> "application/vnd.rar"
            "7Z" -> "application/x-7z-compressed"
            "APK" -> "application/vnd.android.package-archive"
            "DOC" -> "application/msword"
            "DOCX" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
            "TXT" -> "text/plain"
            else -> when (spec.mediaKind) {
                "video" -> "video/mp4"
                "image" -> "image/jpeg"
                "audio" -> "audio/mpeg"
                else -> "application/octet-stream"
            }
        }
    }

    private fun parseSpec(intent: Intent): DownloadTaskSpec? {
        val id = intent.getStringExtra(EXTRA_ID) ?: return null
        val rawLocationMode = intent.getStringExtra(EXTRA_LOCATION_MODE) ?: "downloads"
        val isPrivate = intent.getBooleanExtra(EXTRA_IS_PRIVATE, false) ||
            rawLocationMode == "private_vault"
        return DownloadTaskSpec(
            id = id,
            title = intent.getStringExtra(EXTRA_TITLE) ?: "YT Flow Media",
            uploader = intent.getStringExtra(EXTRA_UPLOADER) ?: "Unknown",
            pageUrl = intent.getStringExtra(EXTRA_PAGE_URL) ?: "",
            thumbnailUrl = intent.getStringExtra(EXTRA_THUMBNAIL_URL) ?: "",
            mediaKind = intent.getStringExtra(EXTRA_MEDIA_KIND) ?: "video",
            format = intent.getStringExtra(EXTRA_FORMAT) ?: "MP4",
            qualityLabel = intent.getStringExtra(EXTRA_QUALITY_LABEL) ?: "720p",
            resolution = intent.getIntExtra(EXTRA_RESOLUTION, 0),
            bitrateKbps = intent.getIntExtra(EXTRA_BITRATE_KBPS, 192),
            videoUrl = intent.getStringExtra(EXTRA_VIDEO_URL) ?: "",
            audioUrl = intent.getStringExtra(EXTRA_AUDIO_URL) ?: "",
            needsMuxing = intent.getBooleanExtra(EXTRA_NEEDS_MUXING, false),
            needsTranscode = intent.getBooleanExtra(EXTRA_NEEDS_TRANSCODE, false),
            videoItag = intent.getIntExtra(EXTRA_VIDEO_ITAG, -1),
            audioItag = intent.getIntExtra(EXTRA_AUDIO_ITAG, -1),
            expectedBytes = intent.getLongExtra(EXTRA_EXPECTED_BYTES, 0L),
            locationMode = if (isPrivate) "private_vault" else rawLocationMode,
            wifiOnly = intent.getBooleanExtra(EXTRA_WIFI_ONLY, false),
            notificationsEnabled = intent.getBooleanExtra(EXTRA_NOTIFICATIONS_ENABLED, true),
            audioTrackKey = intent.getStringExtra(EXTRA_AUDIO_TRACK_KEY)?.takeIf { it.isNotBlank() }
                ?: NativePrefsStore.loadTaskAudioTrack(this, id),
            isPrivate = isPrivate,
            requestHeadersJson = intent.getStringExtra(EXTRA_REQUEST_HEADERS_JSON) ?: "",
        )
    }

    private fun File.lengthIfExists(): Long = if (exists()) length() else 0L
}
