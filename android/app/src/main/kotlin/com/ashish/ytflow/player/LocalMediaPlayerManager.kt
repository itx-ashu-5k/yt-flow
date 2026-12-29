package com.ashish.ytflow.player

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Surface
import androidx.core.content.ContextCompat
import com.ashish.ytflow.extractor.CookieStore
import com.ashish.ytflow.extractor.YoutubeDownloaderImpl
import io.flutter.plugin.common.EventChannel
import io.flutter.view.TextureRegistry
import okhttp3.Call
import okhttp3.Request
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.URI
import kotlin.math.min
import kotlin.math.roundToInt

/**
 * Unified native Video & Music player backed by Android MediaPlayer + Flutter SurfaceTexture,
 * paired with MediaStyle background Music notifications and earphone-disconnect auto-pause.
 */
class LocalMediaPlayerManager(
    private val context: Context,
    private val textureRegistry: TextureRegistry,
    private val onScreenWakeLockChanged: ((Boolean) -> Unit)? = null,
) {
    companion object {
        @Volatile
        private var activeManager: LocalMediaPlayerManager? = null

        @Volatile
        var currentMusicSnapshot: MusicNotificationSnapshot? = null
            private set

        fun shouldKeepScreenOn(isVideo: Boolean, isPrepared: Boolean, isPlaying: Boolean): Boolean {
            return isVideo && isPrepared && isPlaying
        }

        fun handleExternalCommand(command: String) {
            val mgr = activeManager ?: return
            mgr.mainHandler.post {
                when (command) {
                    "toggle" -> mgr.toggleFromExternal()
                    "play" -> mgr.play()
                    "pause" -> mgr.pause()
                    "previous" -> mgr.emitAction("previous")
                    "next" -> mgr.emitAction("next")
                    "close" -> {
                        mgr.dispose()
                        mgr.emitAction("close")
                    }
                }
            }
        }

        fun handleExternalSeek(positionMs: Long) {
            val mgr = activeManager ?: return
            mgr.mainHandler.post {
                mgr.seekTo(positionMs.coerceIn(0L, Int.MAX_VALUE.toLong()).toInt())
            }
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private var mediaPlayer: MediaPlayer? = null
    private var activeDataSource: OkHttpMediaDataSource? = null
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var videoSurface: Surface? = null
    private var focusRequest: AudioFocusRequest? = null
    private var noisyReceiverRegistered = false

    private var sessionToken: Long = 0L
    private var isPrepared: Boolean = false
    private var currentIsVideo: Boolean = false
    private var currentIsPrivate: Boolean = false
    private var currentTitle: String = "YT Flow Media"
    private var currentArtist: String = "YT Flow"
    private var currentArtwork: Bitmap? = null
    private var currentSpeed: Float = 1.0f
    private var cachedWidth: Int = 0
    private var cachedHeight: Int = 0
    private var cachedDurationMs: Int = 0

    init {
        activeManager = this
    }

    private val noisyReceiver = object : BroadcastReceiver() {
        override fun onReceive(ctx: Context?, intent: Intent?) {
            if (intent?.action == AudioManager.ACTION_AUDIO_BECOMING_NOISY) {
                if (isPrepared && runCatching { mediaPlayer?.isPlaying == true }.getOrDefault(false)) {
                    pause()
                    emitEvent(mapOf("type" to "noisy_pause"))
                }
            }
        }
    }

    private val progressTicker = object : Runnable {
        override fun run() {
            val mp = mediaPlayer
            if (mp != null && isPrepared) {
                emitState(eventType = "progress")
                if (runCatching { mp.isPlaying }.getOrDefault(false)) {
                    mainHandler.postDelayed(this, 250L)
                }
            }
        }
    }

    private val audioFocusListener = AudioManager.OnAudioFocusChangeListener { change ->
        val mp = mediaPlayer ?: return@OnAudioFocusChangeListener
        when (change) {
            AudioManager.AUDIOFOCUS_LOSS,
            AudioManager.AUDIOFOCUS_LOSS_TRANSIENT, -> {
                if (isPrepared && runCatching { mp.isPlaying }.getOrDefault(false)) {
                    runCatching { mp.pause() }
                    stopTicker()
                    updateScreenKeepAwake(false)
                    emitState(eventType = "state")
                    syncMusicNotification()
                }
            }
        }
    }

    fun attachEventSink(sink: EventChannel.EventSink?) {
        eventSink = sink
        if (sink != null && mediaPlayer != null) {
            emitState(eventType = "state")
        }
    }

    fun emitExpandAction() {
        emitAction("expand")
    }

    private fun emitAction(action: String) {
        emitEvent(mapOf("type" to "action", "action" to action))
    }

    fun getMediaVolumeNormalized(): Double {
        val am = audioManager ?: return 0.5
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val cur = am.getStreamVolume(AudioManager.STREAM_MUSIC).coerceIn(0, max)
        return cur.toDouble() / max.toDouble()
    }

    fun setMediaVolumeNormalized(fraction: Double): Double {
        val am = audioManager ?: return 0.5
        val max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
        val clamped = fraction.coerceIn(0.0, 1.0)
        val target = (clamped * max).roundToInt().coerceIn(0, max)
        runCatching { am.setStreamVolume(AudioManager.STREAM_MUSIC, target, 0) }
        return clamped
    }

    fun loadMedia(
        uriOrPath: String,
        isVideo: Boolean,
        speed: Float = 1.0f,
        title: String = "YT Flow Media",
        artist: String = "YT Flow",
        isPrivate: Boolean = false,
    ): Map<String, Any?> {
        if (uriOrPath.isBlank()) {
            throw IllegalArgumentException("Empty media path")
        }

        val token = ++sessionToken
        releaseInternal(abandonFocus = false)

        currentIsVideo = isVideo
        currentIsPrivate = isPrivate
        currentTitle = title.ifBlank { "YT Flow Media" }
        currentArtist = artist.ifBlank { "YT Flow" }
        currentArtwork = null
        currentSpeed = speed.coerceIn(0.5f, 2.0f)
        isPrepared = false
        cachedWidth = 0
        cachedHeight = 0
        cachedDurationMs = 0

        if (isVideo) {
            clearMusicNotification()
        }

        val mp = MediaPlayer()
        mediaPlayer = mp

        val contentType = if (isVideo) {
            AudioAttributes.CONTENT_TYPE_MOVIE
        } else {
            AudioAttributes.CONTENT_TYPE_MUSIC
        }
        mp.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(contentType)
                .build(),
        )

        var assignedTextureId: Long? = null
        if (isVideo) {
            val entry = textureRegistry.createSurfaceTexture()
            val surface = Surface(entry.surfaceTexture())
            textureEntry = entry
            videoSurface = surface
            mp.setSurface(surface)
            assignedTextureId = entry.id()
        }

        if (uriOrPath.startsWith("https://", ignoreCase = true)) {
            if (uriOrPath.contains(".m3u8", ignoreCase = true)) {
                val headers = buildStreamHeaders(uriOrPath)
                mp.setDataSource(context, Uri.parse(uriOrPath), headers)
            } else {
                val ds = OkHttpMediaDataSource(uriOrPath)
                activeDataSource = ds
                mp.setDataSource(ds)
            }
        } else if (uriOrPath.startsWith("content://")) {
            mp.setDataSource(context, Uri.parse(uriOrPath))
        } else {
            val file = File(uriOrPath)
            if (!file.exists()) {
                releaseInternal(abandonFocus = true)
                throw IllegalStateException("Media file no longer exists on device.")
            }
            mp.setDataSource(file.absolutePath)
        }

        mp.setOnVideoSizeChangedListener { _, width, height ->
            if (token != sessionToken) return@setOnVideoSizeChangedListener
            cachedWidth = width
            cachedHeight = height
            emitState(eventType = "state")
        }

        mp.setOnPreparedListener { readyMp ->
            if (token != sessionToken) return@setOnPreparedListener
            isPrepared = true
            cachedWidth = runCatching { readyMp.videoWidth }.getOrDefault(0)
            cachedHeight = runCatching { readyMp.videoHeight }.getOrDefault(0)
            cachedDurationMs = runCatching { readyMp.duration }.getOrDefault(0).coerceAtLeast(0)
            requestAudioFocus(contentType)
            registerNoisyReceiver()
            runCatching { readyMp.start() }
            applyPlaybackSpeed(readyMp, currentSpeed)
            startTicker()
            syncScreenKeepAwake()
            emitState(eventType = "prepared")
            syncMusicNotification()
        }

        mp.setOnCompletionListener {
            if (token != sessionToken) return@setOnCompletionListener
            stopTicker()
            updateScreenKeepAwake(false)
            emitState(eventType = "completed", forcedPositionMs = cachedDurationMs)
            syncMusicNotification(forcedPositionMs = cachedDurationMs.toLong())
        }

        mp.setOnErrorListener { _, what, extra ->
            if (token != sessionToken) return@setOnErrorListener true
            stopTicker()
            isPrepared = false
            updateScreenKeepAwake(false)
            clearMusicNotification()
            emitEvent(
                mapOf(
                    "type" to "error",
                    "message" to "Could not play this media format cleanly (code $what/$extra).",
                ),
            )
            true
        }

        mp.prepareAsync()

        return mapOf(
            "textureId" to assignedTextureId,
            "isVideo" to isVideo,
        )
    }

    private fun toggleFromExternal() {
        val mp = mediaPlayer ?: return
        if (!isPrepared) return
        if (runCatching { mp.isPlaying }.getOrDefault(false)) {
            pause()
        } else {
            play()
        }
    }

    fun play(): Map<String, Any?> {
        val mp = mediaPlayer ?: return currentStateMap("state")
        if (!isPrepared) return currentStateMap("state")
        val contentType = if (currentIsVideo) {
            AudioAttributes.CONTENT_TYPE_MOVIE
        } else {
            AudioAttributes.CONTENT_TYPE_MUSIC
        }
        requestAudioFocus(contentType)
        registerNoisyReceiver()
        runCatching { mp.start() }
        if (currentSpeed != 1.0f) {
            applyPlaybackSpeed(mp, currentSpeed)
        }
        startTicker()
        syncScreenKeepAwake()
        emitState("state")
        syncMusicNotification()
        return currentStateMap("state")
    }

    fun pause(): Map<String, Any?> {
        val mp = mediaPlayer ?: return currentStateMap("state")
        if (isPrepared && runCatching { mp.isPlaying }.getOrDefault(false)) {
            runCatching { mp.pause() }
        }
        stopTicker()
        updateScreenKeepAwake(false)
        emitState("state")
        syncMusicNotification()
        return currentStateMap("state")
    }

    fun pauseIfVideo() {
        if (currentIsVideo) {
            pause()
        }
    }

    fun seekTo(positionMs: Int): Map<String, Any?> {
        val mp = mediaPlayer ?: return currentStateMap("state")
        if (isPrepared) {
            val target = positionMs.coerceIn(0, cachedDurationMs.coerceAtLeast(0))
            runCatching { mp.seekTo(target) }
            emitState("state", forcedPositionMs = target)
            syncMusicNotification(forcedPositionMs = target.toLong())
        }
        return currentStateMap("state")
    }

    fun setSpeed(speed: Float): Map<String, Any?> {
        currentSpeed = speed.coerceIn(0.5f, 2.0f)
        val mp = mediaPlayer
        if (mp != null && isPrepared) {
            applyPlaybackSpeed(mp, currentSpeed)
            emitState("state")
            syncMusicNotification()
        }
        return currentStateMap("state")
    }

    fun dispose() {
        sessionToken++
        releaseInternal(abandonFocus = true)
        clearMusicNotification()
        emitEvent(mapOf("type" to "disposed"))
        if (activeManager === this) {
            // Keep reference valid while activity lives; cleared in destroy
        }
    }

    fun destroyManager() {
        dispose()
        if (activeManager === this) {
            activeManager = null
        }
    }

    fun extractArtworkBytes(uriOrPath: String): ByteArray? {
        if (uriOrPath.isBlank() ||
            uriOrPath.startsWith("http://", ignoreCase = true) ||
            uriOrPath.startsWith("https://", ignoreCase = true)
        ) {
            return null
        }
        val retriever = MediaMetadataRetriever()
        return try {
            if (uriOrPath.startsWith("content://")) {
                retriever.setDataSource(context, Uri.parse(uriOrPath))
            } else {
                val f = File(uriOrPath)
                if (!f.exists()) return null
                retriever.setDataSource(f.absolutePath)
            }
            val raw = retriever.embeddedPicture ?: return null
            val jpegBytes = downsampleArtworkJpeg(raw, maxEdge = 360) ?: return null
            if (!currentIsVideo && !currentIsPrivate) {
                val bmp = BitmapFactory.decodeByteArray(jpegBytes, 0, jpegBytes.size)
                if (bmp != null) {
                    mainHandler.post {
                        if (!currentIsVideo && !currentIsPrivate && mediaPlayer != null) {
                            currentArtwork = bmp
                            syncMusicNotification()
                        }
                    }
                }
            }
            jpegBytes
        } catch (_: Exception) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun syncMusicNotification(forcedPositionMs: Long? = null) {
        if (currentIsVideo || mediaPlayer == null || !isPrepared) {
            return
        }
        val mp = mediaPlayer ?: return
        val playing = runCatching { mp.isPlaying }.getOrDefault(false)
        val pos = forcedPositionMs ?: runCatching { mp.currentPosition.toLong() }.getOrDefault(0L)
        val snap = MusicNotificationSnapshot(
            title = if (currentIsPrivate) "Private Audio" else currentTitle,
            artist = if (currentIsPrivate) "YT Flow • Private Folder" else currentArtist,
            isPlaying = playing,
            positionMs = pos.coerceAtLeast(0L),
            durationMs = cachedDurationMs.toLong().coerceAtLeast(0L),
            speed = currentSpeed,
            artwork = if (currentIsPrivate) null else currentArtwork,
        )
        currentMusicSnapshot = snap
        runCatching { MusicPlaybackService.sync(context, snap) }
    }

    private fun clearMusicNotification() {
        currentMusicSnapshot = null
        currentArtwork = null
        runCatching { MusicPlaybackService.stop(context) }
    }

    private fun downsampleArtworkJpeg(rawBytes: ByteArray, maxEdge: Int): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
        var sampleSize = 1
        val w = bounds.outWidth
        val h = bounds.outHeight
        if (w <= 0 || h <= 0) return null
        while (w / sampleSize > maxEdge * 2 || h / sampleSize > maxEdge * 2) {
            sampleSize *= 2
        }
        val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
        val decoded = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, decodeOpts)
            ?: return null
        val scale = minOf(maxEdge.toFloat() / decoded.width, maxEdge.toFloat() / decoded.height, 1.0f)
        val finalBmp = if (scale < 0.99f) {
            Bitmap.createScaledBitmap(
                decoded,
                (decoded.width * scale).toInt().coerceAtLeast(1),
                (decoded.height * scale).toInt().coerceAtLeast(1),
                true,
            )
        } else {
            decoded
        }
        return try {
            val out = ByteArrayOutputStream()
            finalBmp.compress(Bitmap.CompressFormat.JPEG, 82, out)
            out.toByteArray()
        } finally {
            if (finalBmp !== decoded) {
                decoded.recycle()
            }
            finalBmp.recycle()
        }
    }

    private fun applyPlaybackSpeed(mp: MediaPlayer, speed: Float) {
        val wasPlaying = runCatching { mp.isPlaying }.getOrDefault(false)
        runCatching {
            val params: PlaybackParams = mp.playbackParams
            params.speed = speed
            mp.playbackParams = params
            if (!wasPlaying && runCatching { mp.isPlaying }.getOrDefault(false)) {
                mp.pause()
            }
        }
    }

    private fun requestAudioFocus(contentType: Int) {
        val am = audioManager ?: return
        val existing = focusRequest
        if (existing != null) {
            am.requestAudioFocus(existing)
            return
        }
        val req = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(contentType)
                    .build(),
            )
            .setOnAudioFocusChangeListener(audioFocusListener, mainHandler)
            .build()
        focusRequest = req
        am.requestAudioFocus(req)
    }

    private fun registerNoisyReceiver() {
        if (noisyReceiverRegistered) return
        runCatching {
            ContextCompat.registerReceiver(
                context,
                noisyReceiver,
                IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY),
                ContextCompat.RECEIVER_NOT_EXPORTED,
            )
            noisyReceiverRegistered = true
        }
    }

    private fun unregisterNoisyReceiver() {
        if (!noisyReceiverRegistered) return
        runCatching { context.unregisterReceiver(noisyReceiver) }
        noisyReceiverRegistered = false
    }

    private fun releaseInternal(abandonFocus: Boolean) {
        stopTicker()
        unregisterNoisyReceiver()
        updateScreenKeepAwake(false)
        isPrepared = false
        val mp = mediaPlayer
        mediaPlayer = null
        if (mp != null) {
            runCatching {
                if (mp.isPlaying) mp.stop()
            }
            runCatching { mp.reset() }
            runCatching { mp.release() }
        }
        val ds = activeDataSource
        activeDataSource = null
        ds?.let { runCatching { it.close() } }
        videoSurface?.let { runCatching { it.release() } }
        videoSurface = null
        textureEntry?.let { runCatching { it.release() } }
        textureEntry = null

        if (abandonFocus) {
            focusRequest?.let { req ->
                runCatching { audioManager?.abandonAudioFocusRequest(req) }
            }
            focusRequest = null
        }
    }

    private fun syncScreenKeepAwake() {
        val playing = runCatching { mediaPlayer?.isPlaying == true }.getOrDefault(false)
        updateScreenKeepAwake(shouldKeepScreenOn(currentIsVideo, isPrepared, playing))
    }

    private fun updateScreenKeepAwake(keepOn: Boolean) {
        mainHandler.post {
            onScreenWakeLockChanged?.invoke(keepOn)
        }
    }

    private fun startTicker() {
        stopTicker()
        mainHandler.postDelayed(progressTicker, 250L)
    }

    private fun stopTicker() {
        mainHandler.removeCallbacks(progressTicker)
    }

    private fun emitState(eventType: String, forcedPositionMs: Int? = null) {
        emitEvent(currentStateMap(eventType, forcedPositionMs))
    }

    private fun currentStateMap(eventType: String, forcedPositionMs: Int? = null): Map<String, Any?> {
        val mp = mediaPlayer
        val pos = forcedPositionMs ?: if (mp != null && isPrepared) {
            runCatching { mp.currentPosition }.getOrDefault(0).coerceAtLeast(0)
        } else {
            0
        }
        val playing = mp != null && isPrepared && runCatching { mp.isPlaying }.getOrDefault(false)
        return mapOf(
            "type" to eventType,
            "isPrepared" to isPrepared,
            "isPlaying" to playing,
            "isVideo" to currentIsVideo,
            "textureId" to textureEntry?.id(),
            "positionMs" to pos,
            "durationMs" to cachedDurationMs,
            "videoWidth" to cachedWidth,
            "videoHeight" to cachedHeight,
            "speed" to currentSpeed.toDouble(),
        )
    }

    private fun buildStreamHeaders(url: String): Map<String, String> {
        val headers = linkedMapOf(
            "User-Agent" to YoutubeDownloaderImpl.DESKTOP_USER_AGENT,
        )
        val host = runCatching { URI(url).host?.lowercase() }.getOrNull().orEmpty()
        if (host.isNotEmpty()) {
            val cookie = runCatching { CookieStore.getCookieHeaderForHost(host) }.getOrNull()
            if (!cookie.isNullOrBlank()) {
                headers["Cookie"] = cookie
            }
        }
        return headers
    }

    private inner class OkHttpMediaDataSource(
        private val url: String,
    ) : MediaDataSource() {
        private val chunkSize = 512 * 1024 // 512 KiB rolling read cache
        private var cachedStart: Long = -1L
        private var cachedData: ByteArray = ByteArray(0)
        private var totalSize: Long = -1L
        private var closed = false
        private var activeCall: Call? = null

        @Synchronized
        override fun getSize(): Long {
            if (closed) return -1L
            if (totalSize >= 0L) return totalSize
            fetchWindow(0L)
            return totalSize
        }

        @Synchronized
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (closed || size <= 0 || position < 0L) return if (closed) -1 else 0
            if (totalSize >= 0L && position >= totalSize) return -1

            val needsFetch = cachedStart < 0L ||
                position < cachedStart ||
                position >= cachedStart + cachedData.size
            if (needsFetch) {
                if (!fetchWindow(position)) {
                    return -1
                }
                if (cachedData.isEmpty() || position >= cachedStart + cachedData.size) {
                    return -1
                }
            }

            val localOffset = (position - cachedStart).toInt()
            val available = (cachedData.size - localOffset).coerceAtLeast(0)
            if (available <= 0) return -1
            val toCopy = min(size, min(available, buffer.size - offset))
            if (toCopy <= 0) return 0
            System.arraycopy(cachedData, localOffset, buffer, offset, toCopy)
            return toCopy
        }

        private fun fetchWindow(startPos: Long): Boolean {
            if (closed) return false
            val endPos = if (totalSize > 0L) {
                min(totalSize - 1L, startPos + chunkSize - 1L)
            } else {
                startPos + chunkSize - 1L
            }
            if (endPos < startPos) return false

            val reqBuilder = Request.Builder()
                .url(url)
                .header("Range", "bytes=$startPos-$endPos")
                .header("User-Agent", YoutubeDownloaderImpl.DESKTOP_USER_AGENT)
            val host = runCatching { URI(url).host?.lowercase() }.getOrNull().orEmpty()
            if (host.isNotEmpty()) {
                val cookie = runCatching { CookieStore.getCookieHeaderForHost(host) }.getOrNull()
                if (!cookie.isNullOrBlank()) {
                    reqBuilder.header("Cookie", cookie)
                }
            }

            val call = YoutubeDownloaderImpl.instance.mediaClient.newCall(reqBuilder.build())
            activeCall = call
            return try {
                call.execute().use { resp ->
                    if (!resp.isSuccessful && resp.code != 206) {
                        return false
                    }
                    val contentRange = resp.header("Content-Range")
                    if (!contentRange.isNullOrBlank()) {
                        val slashIdx = contentRange.lastIndexOf('/')
                        if (slashIdx >= 0) {
                            val totalStr = contentRange.substring(slashIdx + 1).trim()
                            totalStr.toLongOrNull()?.takeIf { it > 0L }?.let { totalSize = it }
                        }
                    } else if (resp.code == 200) {
                        val len = resp.body?.contentLength() ?: -1L
                        if (len > 0L) totalSize = len
                    }

                    val bodyBytes = resp.body?.bytes() ?: ByteArray(0)
                    cachedStart = if (resp.code == 200) 0L else startPos
                    cachedData = bodyBytes
                    if (totalSize < 0L && bodyBytes.size < chunkSize) {
                        totalSize = cachedStart + bodyBytes.size
                    }
                    true
                }
            } catch (_: Exception) {
                false
            } finally {
                if (activeCall === call) {
                    activeCall = null
                }
            }
        }

        @Synchronized
        override fun close() {
            closed = true
            activeCall?.cancel()
            activeCall = null
            cachedData = ByteArray(0)
            cachedStart = -1L
        }
    }

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}
