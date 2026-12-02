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
import android.graphics.drawable.Icon
import android.media.MediaMetadata
import android.media.session.MediaSession
import android.media.session.PlaybackState
import android.os.Build
import android.os.IBinder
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

        @Volatile
        var isRunning: Boolean = false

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
            // Must post a brief placeholder foreground notification if Android started us via startForegroundService
            val placeholder = buildMusicNotification(
                MusicNotificationSnapshot(
                    title = "YT Flow Music",
                    artist = "Ready",
                    isPlaying = false,
                    positionMs = 0L,
                    durationMs = 0L,
                    speed = 1.0f,
                ),
            )
            postForeground(placeholder)
            stopForegroundServiceCleanly()
            return START_NOT_STICKY
        }

        updateMediaSession(snap)
        postForeground(buildMusicNotification(snap))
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

    private fun updateMediaSession(snap: MusicNotificationSnapshot) {
        val session = mediaSession ?: return
        val meta = MediaMetadata.Builder()
            .putString(MediaMetadata.METADATA_KEY_TITLE, snap.title)
            .putString(MediaMetadata.METADATA_KEY_ARTIST, snap.artist)
            .putString(MediaMetadata.METADATA_KEY_ALBUM, "YT Flow")
            .apply {
                if (snap.durationMs > 0L) {
                    putLong(MediaMetadata.METADATA_KEY_DURATION, snap.durationMs)
                }
                val bmp = snap.artwork
                if (bmp != null && !bmp.isRecycled) {
                    putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, bmp)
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
                    PlaybackState.ACTION_STOP,
            )
            .setState(
                pbState,
                snap.positionMs,
                if (snap.isPlaying) snap.speed else 0f,
            )
            .build()
        session.setPlaybackState(state)
    }

    private fun buildMusicNotification(snap: MusicNotificationSnapshot): Notification {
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
            Icon.createWithResource(this, android.R.drawable.ic_media_previous),
            "Previous",
            actionPendingIntent(ACTION_PREVIOUS, 91),
        ).build()

        val toggleAction = Notification.Action.Builder(
            Icon.createWithResource(
                this,
                if (snap.isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
            ),
            if (snap.isPlaying) "Pause" else "Play",
            actionPendingIntent(ACTION_TOGGLE, 92),
        ).build()

        val nextAction = Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_media_next),
            "Next",
            actionPendingIntent(ACTION_NEXT, 93),
        ).build()

        val closeAction = Notification.Action.Builder(
            Icon.createWithResource(this, android.R.drawable.ic_menu_close_clear_cancel),
            "Close",
            actionPendingIntent(ACTION_CLOSE, 94),
        ).build()

        val style = Notification.MediaStyle()
            .setShowActionsInCompactView(0, 1, 2)
        mediaSession?.sessionToken?.let { style.setMediaSession(it) }

        val builder = Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_ytflow)
            .setContentTitle(snap.title)
            .setContentText(snap.artist)
            .setSubText("YT Flow Music")
            .setContentIntent(contentPi)
            .setOngoing(snap.isPlaying)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .addAction(prevAction)
            .addAction(toggleAction)
            .addAction(nextAction)
            .addAction(closeAction)
            .setStyle(style)

        val bmp = snap.artwork
        if (bmp != null && !bmp.isRecycled) {
            builder.setLargeIcon(bmp)
        }

        return builder.build()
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
