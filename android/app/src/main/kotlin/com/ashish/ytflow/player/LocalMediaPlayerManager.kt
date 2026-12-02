package com.ashish.ytflow.player

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.Surface
import io.flutter.plugin.common.EventChannel
import io.flutter.view.TextureRegistry
import java.io.ByteArrayOutputStream
import java.io.File

/**
 * Lightweight native Video & Music player using Android MediaPlayer + Flutter SurfaceTexture.
 * Supports content:// MediaStore URIs and private file paths with zero third-party APK bloat.
 */
class LocalMediaPlayerManager(
    private val context: Context,
    private val textureRegistry: TextureRegistry,
) {
    private val mainHandler = Handler(Looper.getMainLooper())
    private val audioManager = context.getSystemService(Context.AUDIO_SERVICE) as? AudioManager

    @Volatile
    private var eventSink: EventChannel.EventSink? = null

    private var mediaPlayer: MediaPlayer? = null
    private var textureEntry: TextureRegistry.SurfaceTextureEntry? = null
    private var videoSurface: Surface? = null
    private var focusRequest: AudioFocusRequest? = null

    private var sessionToken: Long = 0L
    private var isPrepared: Boolean = false
    private var currentIsVideo: Boolean = false
    private var currentSpeed: Float = 1.0f
    private var cachedWidth: Int = 0
    private var cachedHeight: Int = 0
    private var cachedDurationMs: Int = 0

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
                    emitState(eventType = "state")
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

    fun loadMedia(uriOrPath: String, isVideo: Boolean, speed: Float = 1.0f): Map<String, Any?> {
        if (uriOrPath.isBlank()) {
            throw IllegalArgumentException("Empty media path")
        }

        val token = ++sessionToken
        releaseInternal(abandonFocus = false)

        currentIsVideo = isVideo
        currentSpeed = speed.coerceIn(0.5f, 2.0f)
        isPrepared = false
        cachedWidth = 0
        cachedHeight = 0
        cachedDurationMs = 0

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

        if (uriOrPath.startsWith("content://")) {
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
            runCatching { readyMp.start() }
            applyPlaybackSpeed(readyMp, currentSpeed)
            startTicker()
            emitState(eventType = "prepared")
        }

        mp.setOnCompletionListener {
            if (token != sessionToken) return@setOnCompletionListener
            stopTicker()
            emitState(eventType = "completed", forcedPositionMs = cachedDurationMs)
        }

        mp.setOnErrorListener { _, what, extra ->
            if (token != sessionToken) return@setOnErrorListener true
            stopTicker()
            isPrepared = false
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

    fun play(): Map<String, Any?> {
        val mp = mediaPlayer ?: return currentStateMap("state")
        if (!isPrepared) return currentStateMap("state")
        val contentType = if (currentIsVideo) {
            AudioAttributes.CONTENT_TYPE_MOVIE
        } else {
            AudioAttributes.CONTENT_TYPE_MUSIC
        }
        requestAudioFocus(contentType)
        runCatching { mp.start() }
        if (currentSpeed != 1.0f) {
            applyPlaybackSpeed(mp, currentSpeed)
        }
        startTicker()
        emitState("state")
        return currentStateMap("state")
    }

    fun pause(): Map<String, Any?> {
        val mp = mediaPlayer ?: return currentStateMap("state")
        if (isPrepared && runCatching { mp.isPlaying }.getOrDefault(false)) {
            runCatching { mp.pause() }
        }
        stopTicker()
        emitState("state")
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
        }
        return currentStateMap("state")
    }

    fun setSpeed(speed: Float): Map<String, Any?> {
        currentSpeed = speed.coerceIn(0.5f, 2.0f)
        val mp = mediaPlayer
        if (mp != null && isPrepared) {
            applyPlaybackSpeed(mp, currentSpeed)
            emitState("state")
        }
        return currentStateMap("state")
    }

    fun dispose() {
        sessionToken++
        releaseInternal(abandonFocus = true)
        emitEvent(mapOf("type" to "disposed"))
    }

    fun extractArtworkBytes(uriOrPath: String): ByteArray? {
        if (uriOrPath.isBlank()) return null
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
            downsampleArtworkJpeg(raw, maxEdge = 360)
        } catch (_: Exception) {
            null
        } finally {
            runCatching { retriever.release() }
        }
    }

    private fun downsampleArtworkJpeg(rawBytes: ByteArray, maxEdge: Int): ByteArray? {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
        var sampleSize = 1
        var w = bounds.outWidth
        var h = bounds.outHeight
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
            val params: PlaybackParams = mp.playbackParams ?: PlaybackParams()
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

    private fun releaseInternal(abandonFocus: Boolean) {
        stopTicker()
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

    private fun emitEvent(payload: Map<String, Any?>) {
        mainHandler.post {
            eventSink?.success(payload)
        }
    }
}
