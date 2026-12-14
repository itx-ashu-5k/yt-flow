package com.ashish.ytflow.player

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
import android.os.SystemClock
import androidx.core.content.ContextCompat
import com.ashish.ytflow.MainActivity
import com.ashish.ytflow.R

data class MusicNotificationSnapshot(
    val title: String,
    val artist: String,
    val isPlaying: Boolean,
    val positionMs: Long,
    val durationMs: Long,
    val speed: Float,
    val artwork: Bitmap? = null,
)

/**
 * Native MediaStyle + MediaSession Foreground Service showing song metadata, artwork,
 * and lock-screen / shade controls (Previous, Play/Pause, Next, Close) for background music.
 */
class MusicPlaybackService : Service() {

    companion object {
        const val ACTION_UPDATE = "com.ashish.ytflow.music.UPDATE"
        const val ACTION_PREVIOUS = "com.ashish.ytflow.music.PREVIOUS"
        const val ACTION_TOGGLE = "com.ashish.ytflow.music.TOGGLE"
        const val ACTION_NEXT = "com.ashish.ytflow.music.NEXT"
        const val ACTION_CLOSE = "com.ashish.ytflow.music.CLOSE"

        private const val CHANNEL_ID = "ytflow_music_playback"
        private const val NOTIF_ID = 4402
        internal const val NOTIFICATION_BG_COLOR = 0xFF14141C.toInt()

        @Volatile
        var isRunning: Boolean = false

        internal fun relativeLuminance(argb: Int): Double {
            val r = ((argb ushr 16) and 0xFF) / 255.0
            val g = ((argb ushr 8) and 0xFF) / 255.0
            val b = (argb and 0xFF) / 255.0
            return 0.2126 * r + 0.7152 * g + 0.0722 * b
        }

        /**
         * Returns the alpha (0..255) for a protective dark scrim so Android 13+/MIUI/HyperOS
         * media cards always preserve crisp white text & control contrast even over light covers.
         */
        internal fun computeContrastScrimAlpha(avgLuminance: Double): Int {
            val l = avgLuminance.coerceIn(0.0, 1.0)
            return when {
                l >= 0.72 -> 196
                l >= 0.50 -> 168
                l >= 0.30 -> 132
                else -> 72
            }
        }

        fun sync(context: Context, snapshot: MusicNotificationSnapshot?) {
            if (snapshot == null) {
                stop(context)
                return
            }
            val intent = Intent(context, MusicPlaybackService::class.java).apply {
                action = ACTION_UPDATE
            }
            if (isRunning) {
                context.startService(intent)
            } else {
                ContextCompat.startForegroundService(context, intent)
            }
        }

        fun stop(context: Context) {
            if (!isRunning) return
            context.stopService(Intent(context, MusicPlaybackService::class.java))
        }
    }

    private var mediaSession: MediaSession? = null
    private var cachedSourceArtworkRef: Bitmap? = null
    private var cachedReadableArtwork: Bitmap? = null
    private var cachedFallbackArtwork: Bitmap? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createNotificationChannel()
        val session = MediaSession(this, "YtFlowMusicSession").apply {
            setCallback(object : MediaSession.Callback() {
                override fun onPlay() {
                    LocalMediaPlayerManager.handleExternalCommand("play")
                }

                override fun onPause() {
                    LocalMediaPlayerManager.handleExternalCommand("pause")
                }

                override fun onSkipToNext() {
                    LocalMediaPlayerManager.handleExternalCommand("next")
                }

                override fun onSkipToPrevious() {
                    LocalMediaPlayerManager.handleExternalCommand("previous")
                }

                override fun onSeekTo(pos: Long) {
                    LocalMediaPlayerManager.handleExternalSeek(pos)
                }

                override fun onStop() {
                    LocalMediaPlayerManager.handleExternalCommand("close")
                    stopForegroundServiceCleanly()
                }
            })
            isActive = true
        }
        mediaSession = session
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_PREVIOUS -> LocalMediaPlayerManager.handleExternalCommand("previous")
            ACTION_TOGGLE -> LocalMediaPlayerManager.handleExternalCommand("toggle")
            ACTION_NEXT -> LocalMediaPlayerManager.handleExternalCommand("next")
            ACTION_CLOSE -> {
                LocalMediaPlayerManager.handleExternalCommand("close")
                stopForegroundServiceCleanly()
                return START_NOT_STICKY
            }
        }

        val snap = LocalMediaPlayerManager.currentMusicSnapshot
        if (snap == null) {
            val placeholder = buildMusicNotification(
                MusicNotificationSnapshot(
                    title = "YT Flow Music",
                    artist = "Ready",
                    isPlaying = false,
                    positionMs = 0L,
                    durationMs = 0L,
                    speed = 1.0f,
                ),
                preparedArt = resolveReadableArtwork(null),
            )
            postForeground(placeholder)
            stopForegroundServiceCleanly()
            return START_NOT_STICKY
        }

        val readableArt = resolveReadableArtwork(snap.artwork)
        updateMediaSession(snap, readableArt)
        postForeground(buildMusicNotification(snap, readableArt))
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        LocalMediaPlayerManager.handleExternalCommand("close")
        stopForegroundServiceCleanly()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        isRunning = false
        mediaSession?.isActive = false
        mediaSession?.release()
        mediaSession = null
        cachedSourceArtworkRef = null
        cachedReadableArtwork = null
        cachedFallbackArtwork = null
        super.onDestroy()
    }

    private fun stopForegroundServiceCleanly() {
        isRunning = false
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun postForeground(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIF_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK,
            )
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    private fun createNotificationChannel() {
        val mgr = getSystemService(NotificationManager::class.java) ?: return
        val channel = NotificationChannel(
            CHANNEL_ID,
            "Music Playback",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "Controls and currently playing audio info for YT Flow"
            setShowBadge(false)
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
        }
        mgr.createNotificationChannel(channel)
    }

    private fun resolveReadableArtwork(rawArtwork: Bitmap?): Bitmap {
        if (rawArtwork == null || rawArtwork.isRecycled) {
            val existing = cachedFallbackArtwork
            if (existing != null && !existing.isRecycled) return existing
            return createDarkFallbackArtwork().also { cachedFallbackArtwork = it }
        }
        if (cachedSourceArtworkRef === rawArtwork) {
            val cached = cachedReadableArtwork
            if (cached != null && !cached.isRecycled) return cached
        }
        val darkened = applyProtectiveDarkScrim(rawArtwork)
        cachedSourceArtworkRef = rawArtwork
        cachedReadableArtwork = darkened
        return darkened
    }

    private fun sampleAverageLuminance(bmp: Bitmap): Double {
        val w = bmp.width
        val h = bmp.height
        if (w <= 0 || h <= 0) return 0.5
        val steps = 10
        var sum = 0.0
        var count = 0
        for (iy in 0 until steps) {
            val y = ((iy + 0.5) * h / steps).toInt().coerceIn(0, h - 1)
            for (ix in 0 until steps) {
                val x = ((ix + 0.5) * w / steps).toInt().coerceIn(0, w - 1)
                sum += relativeLuminance(bmp.getPixel(x, y))
                count++
            }
        }
        return if (count > 0) sum / count else 0.5
    }

    private fun applyProtectiveDarkScrim(source: Bitmap): Bitmap {
        val size = 256
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        canvas.drawColor(NOTIFICATION_BG_COLOR)
        canvas.drawBitmap(source, null, RectF(0f, 0f, size.toFloat(), size.toFloat()), paint)

        val avgLum = sampleAverageLuminance(source)
        val baseAlpha = computeContrastScrimAlpha(avgLum)
        canvas.drawColor(Color.argb(baseAlpha, 14, 14, 22))

        val gradientPaint = Paint().apply {
            shader = LinearGradient(
                0f,
                0f,
                0f,
                size.toFloat(),
                intArrayOf(
                    Color.argb(145, 10, 10, 16),
                    Color.argb(40, 10, 10, 16),
                    Color.argb(165, 10, 10, 16),
                ),
                floatArrayOf(0f, 0.45f, 1f),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), gradientPaint)
        return out
    }

    private fun createDarkFallbackArtwork(): Bitmap {
        val size = 256
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bmp)

        val bgPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            shader = LinearGradient(
                0f,
                0f,
                size.toFloat(),
                size.toFloat(),
                Color.parseColor("#111118"),
                Color.parseColor("#242436"),
                Shader.TileMode.CLAMP,
            )
        }
        canvas.drawRect(0f, 0f, size.toFloat(), size.toFloat(), bgPaint)

        val ringPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE
            strokeWidth = 3f
            color = Color.argb(45, 255, 255, 255)
        }
        canvas.drawCircle(128f, 128f, 74f, ringPaint)
        canvas.drawCircle(128f, 128f, 52f, ringPaint)

        val notePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            color = Color.argb(230, 255, 255, 255)
            style = Paint.Style.FILL
        }
        val noteHead = RectF(94f, 134f, 126f, 164f)
        canvas.drawOval(noteHead, notePaint)
        val path = Path().apply {
            moveTo(120f, 148f)
            lineTo(120f, 88f)
            lineTo(158f, 80f)
            lineTo(158f, 98f)
            lineTo(128f, 105f)
            lineTo(128f, 148f)
            close()
        }
        canvas.drawPath(path, notePaint)
        return bmp
    }

    private fun updateMediaSession(snap: MusicNotificationSnapshot, readableArt: Bitmap) {
        val session = mediaSession ?: return
        val meta = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, snap.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, snap.artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, "YT Flow")
            .putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, readableArt)
            .putBitmap(MediaMetadata.METADATA_KEY_ART, readableArt)
            .putBitmap(MediaMetadata.METADATA_KEY_DISPLAY_ICON, readableArt)
            .apply {
                if (snap.durationMs > 0L) {
                    putLong(MediaMetadata.METADATA_KEY_DURATION, snap.durationMs)
                }
            }
            .build()
        session.setMetadata(meta)

        val pbState = if (snap.isPlaying) {
            PlaybackState.STATE_PLAYING
        } else {
            PlaybackState.STATE_PAUSED
        }
        val state = PlaybackState.Builder()
            .setActions(
                PlaybackState.ACTION_PLAY or
                    PlaybackState.ACTION_PAUSE or
                    PlaybackState.ACTION_PLAY_PAUSE or
                    PlaybackState.ACTION_SKIP_TO_PREVIOUS or
                    PlaybackState.ACTION_SKIP_TO_NEXT or
                    PlaybackState.ACTION_SEEK_TO or
                    PlaybackState.ACTION_STOP,
            )
            .setState(
                pbState,
                snap.positionMs,
                if (snap.isPlaying) snap.speed else 0f,
                SystemClock.elapsedRealtime(),
            )
            .build()
        session.setPlaybackState(state)
    }

    private fun buildMusicNotification(
        snap: MusicNotificationSnapshot,
        preparedArt: Bitmap,
    ): Notification {
        val openIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("openPlayerScreen", true)
        }
        val contentPi = PendingIntent.getActivity(
            this,
            90,
            openIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val prevAction = Notification.Action.Builder(
            Icon.createWithResource(this, R.drawable.ic_player_prev),
            "Previous",
            actionPendingIntent(ACTION_PREVIOUS, 91),
        ).build()

        val toggleAction = Notification.Action.Builder(
            Icon.createWithResource(
                this,
                if (snap.isPlaying) R.drawable.ic_player_pause else R.drawable.ic_player_play,
            ),
            if (snap.isPlaying) "Pause" else "Play",
            actionPendingIntent(ACTION_TOGGLE, 92),
        ).build()

        val nextAction = Notification.Action.Builder(
            Icon.createWithResource(this, R.drawable.ic_player_next),
            "Next",
            actionPendingIntent(ACTION_NEXT, 93),
        ).build()

        val closeAction = Notification.Action.Builder(
            Icon.createWithResource(this, R.drawable.ic_player_close),
            "Close",
            actionPendingIntent(ACTION_CLOSE, 94),
        ).build()

        val style = Notification.MediaStyle()
            .setShowActionsInCompactView(0, 1, 2)
        mediaSession?.sessionToken?.let { style.setMediaSession(it) }

        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_music)
            .setContentTitle(snap.title)
            .setContentText(snap.artist)
            .setLargeIcon(preparedArt)
            .setColor(NOTIFICATION_BG_COLOR)
            .setColorized(true)
            .setContentIntent(contentPi)
            .setOngoing(snap.isPlaying)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .addAction(prevAction)
            .addAction(toggleAction)
            .addAction(nextAction)
            .addAction(closeAction)
            .setStyle(style)
            .build()
    }

    private fun actionPendingIntent(action: String, requestCode: Int): PendingIntent {
        val intent = Intent(this, MusicPlaybackService::class.java).apply {
            this.action = action
        }
        return PendingIntent.getService(
            this,
            requestCode,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
