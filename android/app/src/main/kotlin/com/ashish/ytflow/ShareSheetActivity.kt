package com.ashish.ytflow

import android.Manifest
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.BitmapFactory
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.ScrollView
import android.widget.TextView
import android.widget.Toast
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import com.ashish.ytflow.download.DownloadEventBus
import com.ashish.ytflow.download.DownloadForegroundService
import com.ashish.ytflow.download.DownloadTaskSpec
import com.ashish.ytflow.download.NativePrefsStore
import com.ashish.ytflow.download.NativeUserPrefs
import com.ashish.ytflow.download.ShareDbHelper
import com.ashish.ytflow.extractor.ExtractorService
import com.ashish.ytflow.extractor.YoutubeDownloaderImpl
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.util.UUID

/**
 * Full-width translucent bottom-sheet overlay shown directly over YouTube when sharing a link.
 * Never switches away from YouTube and never adds duplicate tasks to Android Recents.
 */
class ShareSheetActivity : Activity() {
    companion object {
        private const val REQ_PERM = 3301
    }

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var analyzeJob: Job? = null
    private lateinit var prefs: NativeUserPrefs

    private var isDark = false
    private var bgCardColor = 0
    private var softColor = 0
    private var borderColor = 0
    private var inkColor = 0
    private var mutedColor = 0
    private var dangerColor = Color.parseColor("#EF4444")

    private lateinit var loadingContainer: LinearLayout
    private lateinit var errorContainer: LinearLayout
    private lateinit var errorText: TextView
    private lateinit var contentContainer: LinearLayout

    private lateinit var thumbView: ImageView
    private lateinit var titleText: TextView
    private lateinit var subtitleText: TextView
    private lateinit var videoTabBtn: Button
    private lateinit var audioTabBtn: Button
    private lateinit var chipsRow: LinearLayout
    private lateinit var summaryText: TextView
    private lateinit var downloadBtn: Button

    private var currentSharedUrl = ""
    private var selectedKind = "video"
    private var analyzedKind = "video"
    private var pageUrl = ""
    private var mediaTitle = ""
    private var mediaUploader = ""
    private var mediaThumbUrl = ""
    private var videoOptions: List<Map<String, Any?>> = emptyList()
    private var audioOptions: List<Map<String, Any?>> = emptyList()
    private var playlistItems: List<Map<String, Any?>> = emptyList()
    private var selectedVideoIdx = 0
    private var selectedAudioIdx = 0
    private var pendingAction: (() -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = NativePrefsStore.load(this)
        setupColors()
        buildUi()
        window?.setLayout(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
        )
        handleIncomingIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent)
    }

    override fun onDestroy() {
        scope.cancel()
        super.onDestroy()
    }

    private fun handleIncomingIntent(incoming: Intent?) {
        val sharedUrl = extractSharedUrl(incoming)
        if (sharedUrl.isNullOrBlank()) {
            Toast.makeText(this, "No valid YouTube link found", Toast.LENGTH_SHORT).show()
            finish()
            return
        }
        currentSharedUrl = sharedUrl
        analyzeSharedLink(sharedUrl)
    }

    private fun setupColors() {
        val nightFlags = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        isDark = nightFlags == Configuration.UI_MODE_NIGHT_YES
        if (isDark) {
            bgCardColor = Color.parseColor("#141418")
            softColor = Color.parseColor("#1E1E25")
            borderColor = Color.parseColor("#2E2E38")
            inkColor = Color.parseColor("#F9FAFB")
            mutedColor = Color.parseColor("#9CA3AF")
        } else {
            bgCardColor = Color.parseColor("#FFFFFF")
            softColor = Color.parseColor("#F3F3F5")
            borderColor = Color.parseColor("#E4E4E7")
            inkColor = Color.parseColor("#09090B")
            mutedColor = Color.parseColor("#64646D")
        }
    }

    private fun dp(value: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        value.toFloat(),
        resources.displayMetrics,
    ).toInt()

    private fun buildUi() {
        val backdrop = FrameLayout(this).apply {
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT,
            )
            setBackgroundColor(Color.argb(if (isDark) 165 else 135, 0, 0, 0))
            setOnClickListener { finish() }
        }

        val outer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
            background = GradientDrawable().apply {
                setColor(bgCardColor)
                cornerRadii = floatArrayOf(
                    dp(24).toFloat(), dp(24).toFloat(),
                    dp(24).toFloat(), dp(24).toFloat(),
                    0f, 0f, 0f, 0f,
                )
                setStroke(dp(1), borderColor)
            }
            setPadding(dp(18), dp(12), dp(18), dp(22))
        }

        // Drag handle
        val handle = View(this).apply {
            background = GradientDrawable().apply {
                setColor(borderColor)
                cornerRadius = dp(3).toFloat()
            }
        }
        outer.addView(
            handle,
            LinearLayout.LayoutParams(dp(44), dp(4)).apply {
                gravity = Gravity.CENTER_HORIZONTAL
                bottomMargin = dp(12)
            },
        )

        // Header row (always full width)
        val header = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val headerTitle = TextView(this).apply {
            text = "YT Flow • Quick Download"
            setTextColor(inkColor)
            textSize = 16.5f
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
        }
        header.addView(
            headerTitle,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
        )
        val closeBtn = TextView(this).apply {
            text = "✕"
            setTextColor(mutedColor)
            textSize = 18f
            setPadding(dp(12), dp(4), dp(4), dp(4))
            setOnClickListener { finish() }
        }
        header.addView(
            closeBtn,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        outer.addView(
            header,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Loading container
        loadingContainer = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(0, dp(24), 0, dp(24))
        }
        loadingContainer.addView(
            ProgressBar(this),
            LinearLayout.LayoutParams(dp(26), dp(26)).apply { rightMargin = dp(14) },
        )
        val loadingLabel = TextView(this).apply {
            text = "Fetching video & audio streams..."
            setTextColor(mutedColor)
            textSize = 14f
        }
        loadingContainer.addView(
            loadingLabel,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
        )
        outer.addView(
            loadingContainer,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Error container
        errorContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(0, dp(16), 0, dp(4))
        }
        errorText = TextView(this).apply {
            setTextColor(dangerColor)
            textSize = 13.5f
            setPadding(dp(14), dp(12), dp(14), dp(12))
            background = GradientDrawable().apply {
                setColor(Color.argb(28, 239, 68, 68))
                cornerRadius = dp(12).toFloat()
                setStroke(dp(1), Color.argb(90, 239, 68, 68))
            }
        }
        errorContainer.addView(
            errorText,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        val errBtns = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(12), 0, 0)
        }
        val retryBtn = Button(this).apply {
            text = "Retry"
            isAllCaps = false
            textSize = 14f
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply {
                setColor(inkColor)
                cornerRadius = dp(12).toFloat()
            }
            setTextColor(if (isDark) Color.parseColor("#08080A") else Color.WHITE)
            setOnClickListener {
                if (currentSharedUrl.isNotBlank()) {
                    analyzeSharedLink(currentSharedUrl)
                }
            }
        }
        val dismissBtn = Button(this).apply {
            text = "Close"
            isAllCaps = false
            textSize = 14f
            background = GradientDrawable().apply {
                setColor(softColor)
                cornerRadius = dp(12).toFloat()
                setStroke(dp(1), borderColor)
            }
            setTextColor(inkColor)
            setOnClickListener { finish() }
        }
        errBtns.addView(
            dismissBtn,
            LinearLayout.LayoutParams(0, dp(44), 1f).apply { rightMargin = dp(10) },
        )
        errBtns.addView(
            retryBtn,
            LinearLayout.LayoutParams(0, dp(44), 1f),
        )
        errorContainer.addView(
            errBtns,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        outer.addView(
            errorContainer,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Content container (hidden until loaded)
        contentContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(0, dp(14), 0, 0)
        }

        // Media preview row
        val previewRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        thumbView = ImageView(this).apply {
            scaleType = ImageView.ScaleType.CENTER_CROP
            background = GradientDrawable().apply {
                setColor(softColor)
                cornerRadius = dp(12).toFloat()
            }
            clipToOutline = true
        }
        previewRow.addView(
            thumbView,
            LinearLayout.LayoutParams(dp(104), dp(60)).apply { rightMargin = dp(12) },
        )
        val metaCol = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL }
        titleText = TextView(this).apply {
            setTextColor(inkColor)
            textSize = 14.5f
            typeface = Typeface.DEFAULT_BOLD
            maxLines = 2
            ellipsize = TextUtils.TruncateAt.END
        }
        subtitleText = TextView(this).apply {
            setTextColor(mutedColor)
            textSize = 12f
            maxLines = 1
            ellipsize = TextUtils.TruncateAt.END
            setPadding(0, dp(4), 0, 0)
        }
        metaCol.addView(titleText)
        metaCol.addView(subtitleText)
        previewRow.addView(
            metaCol,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
        )
        contentContainer.addView(
            previewRow,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Video / Audio toggle row
        val toggleRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(14), 0, dp(10))
        }
        videoTabBtn = Button(this).apply {
            text = "Video (MP4/WebM)"
            isAllCaps = false
            textSize = 13.5f
            setOnClickListener {
                selectedKind = "video"
                refreshOptionChips()
            }
        }
        audioTabBtn = Button(this).apply {
            text = "Audio (MP3/M4A)"
            isAllCaps = false
            textSize = 13.5f
            setOnClickListener {
                selectedKind = "audio"
                refreshOptionChips()
            }
        }
        toggleRow.addView(
            videoTabBtn,
            LinearLayout.LayoutParams(0, dp(42), 1f).apply { rightMargin = dp(8) },
        )
        toggleRow.addView(
            audioTabBtn,
            LinearLayout.LayoutParams(0, dp(42), 1f),
        )
        contentContainer.addView(
            toggleRow,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        // Horizontal chips scroll
        val chipsScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
        }
        chipsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(2), 0, dp(8))
        }
        chipsScroll.addView(chipsRow)
        contentContainer.addView(
            chipsScroll,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        summaryText = TextView(this).apply {
            setTextColor(mutedColor)
            textSize = 12.5f
            setPadding(0, dp(4), 0, dp(14))
        }
        contentContainer.addView(
            summaryText,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        downloadBtn = Button(this).apply {
            text = "Download Now"
            isAllCaps = false
            textSize = 15f
            typeface = Typeface.DEFAULT_BOLD
            background = GradientDrawable().apply {
                setColor(inkColor)
                cornerRadius = dp(14).toFloat()
            }
            setTextColor(if (isDark) Color.parseColor("#08080A") else Color.WHITE)
            setOnClickListener { onDownloadClicked() }
        }
        contentContainer.addView(
            downloadBtn,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(48)),
        )

        outer.addView(
            contentContainer,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        val scroll = ScrollView(this).apply {
            isFillViewport = false
            addView(
                outer,
                FrameLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ),
            )
        }
        backdrop.addView(
            scroll,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.BOTTOM,
            ),
        )
        setContentView(backdrop)
    }

    private fun analyzeSharedLink(url: String) {
        analyzeJob?.cancel()
        loadingContainer.visibility = View.VISIBLE
        errorContainer.visibility = View.GONE
        contentContainer.visibility = View.GONE

        analyzeJob = scope.launch {
            try {
                val result = withContext(Dispatchers.IO) {
                    ExtractorService.analyzeInput(url)
                }
                val kind = result["kind"] as? String
                if (kind == "video") {
                    analyzedKind = "video"
                    pageUrl = (result["url"] as? String) ?: url
                    mediaTitle = (result["title"] as? String) ?: "YT Flow Video"
                    mediaUploader = (result["uploader"] as? String) ?: "Unknown"
                    mediaThumbUrl = (result["thumbnailUrl"] as? String) ?: ""
                    val dur = (result["durationSeconds"] as? Number)?.toLong() ?: 0L
                    @Suppress("UNCHECKED_CAST")
                    videoOptions = (result["videoOptions"] as? List<Map<String, Any?>>) ?: emptyList()
                    @Suppress("UNCHECKED_CAST")
                    audioOptions = (result["audioOptions"] as? List<Map<String, Any?>>) ?: emptyList()

                    pickDefaultSelections()
                    titleText.text = mediaTitle
                    subtitleText.text = "$mediaUploader • ${formatDuration(dur)}"
                    loadThumbnailAsync(mediaThumbUrl)
                    showContent()
                } else if (kind == "playlist") {
                    analyzedKind = "playlist"
                    pageUrl = (result["url"] as? String) ?: url
                    mediaTitle = (result["title"] as? String) ?: "Playlist"
                    mediaUploader = (result["uploader"] as? String) ?: "Playlist"
                    mediaThumbUrl = (result["thumbnailUrl"] as? String) ?: ""
                    @Suppress("UNCHECKED_CAST")
                    playlistItems = (result["items"] as? List<Map<String, Any?>>) ?: emptyList()

                    titleText.text = mediaTitle
                    subtitleText.text = "$mediaUploader • ${playlistItems.size} videos"
                    loadThumbnailAsync(mediaThumbUrl)
                    showContent()
                } else {
                    showError("Could not find downloadable streams for this link.")
                }
            } catch (e: Exception) {
                showError(e.message ?: "Failed to analyze link. Check network and retry.")
            }
        }
    }

    private fun pickDefaultSelections() {
        val vIdx = videoOptions.indexOfFirst {
            (it["resolution"] as? Number)?.toInt() == prefs.defaultVideoRes &&
                (it["format"] as? String).equals(prefs.defaultVideoFormat, ignoreCase = true)
        }
        selectedVideoIdx = when {
            vIdx >= 0 -> vIdx
            videoOptions.isNotEmpty() -> {
                val resMatch = videoOptions.indexOfFirst {
                    (it["resolution"] as? Number)?.toInt() == prefs.defaultVideoRes
                }
                if (resMatch >= 0) resMatch else 0
            }
            else -> 0
        }

        val aIdx = audioOptions.indexOfFirst {
            (it["format"] as? String).equals(prefs.defaultAudioFormat, ignoreCase = true) &&
                (it["bitrateKbps"] as? Number)?.toInt() == prefs.defaultAudioBitrate
        }
        selectedAudioIdx = when {
            aIdx >= 0 -> aIdx
            audioOptions.isNotEmpty() -> {
                val fmtMatch = audioOptions.indexOfFirst {
                    (it["format"] as? String).equals(prefs.defaultAudioFormat, ignoreCase = true)
                }
                if (fmtMatch >= 0) fmtMatch else 0
            }
            else -> 0
        }
    }

    private fun showContent() {
        loadingContainer.visibility = View.GONE
        errorContainer.visibility = View.GONE
        contentContainer.visibility = View.VISIBLE
        refreshOptionChips()
    }

    private fun showError(message: String) {
        loadingContainer.visibility = View.GONE
        contentContainer.visibility = View.GONE
        errorContainer.visibility = View.VISIBLE
        errorText.text = message
    }

    private fun refreshOptionChips() {
        styleToggleButton(videoTabBtn, selectedKind == "video")
        styleToggleButton(audioTabBtn, selectedKind == "audio")
        chipsRow.removeAllViews()

        if (analyzedKind == "playlist") {
            val info = TextView(this).apply {
                text = if (selectedKind == "video") {
                    "Batch preset: ${prefs.defaultVideoRes}p ${prefs.defaultVideoFormat}"
                } else {
                    "Batch preset: ${prefs.defaultAudioFormat} (${prefs.defaultAudioBitrate} kbps)"
                }
                setTextColor(inkColor)
                textSize = 13f
                setPadding(dp(12), dp(8), dp(12), dp(8))
                background = GradientDrawable().apply {
                    setColor(softColor)
                    cornerRadius = dp(10).toFloat()
                    setStroke(dp(1), borderColor)
                }
            }
            chipsRow.addView(info)
            summaryText.text = "Queues ${playlistItems.size} playlist items in background"
            downloadBtn.text = "Download All (${playlistItems.size})"
            downloadBtn.isEnabled = playlistItems.isNotEmpty()
            return
        }

        if (selectedKind == "video") {
            videoOptions.forEachIndexed { idx, opt ->
                val label = "${opt["qualityLabel"]} • ${opt["format"]}"
                chipsRow.addView(createChip(label, idx == selectedVideoIdx) {
                    selectedVideoIdx = idx
                    refreshOptionChips()
                })
            }
            val cur = videoOptions.getOrNull(selectedVideoIdx)
            if (cur != null) {
                val bytes = (cur["estimatedBytes"] as? Number)?.toLong() ?: 0L
                val est = (cur["isEstimatedSize"] as? Boolean) ?: true
                summaryText.text = "${cur["qualityLabel"]} • ${cur["format"]} (${cur["codec"]}) • ${formatBytes(bytes, est)}"
                downloadBtn.text = "Download ${cur["qualityLabel"]} ${cur["format"]}"
                downloadBtn.isEnabled = true
            } else {
                summaryText.text = "No video streams available"
                downloadBtn.isEnabled = false
            }
        } else {
            audioOptions.forEachIndexed { idx, opt ->
                val label = "${opt["format"]} ${opt["qualityLabel"]}"
                chipsRow.addView(createChip(label, idx == selectedAudioIdx) {
                    selectedAudioIdx = idx
                    refreshOptionChips()
                })
            }
            val cur = audioOptions.getOrNull(selectedAudioIdx)
            if (cur != null) {
                val bytes = (cur["estimatedBytes"] as? Number)?.toLong() ?: 0L
                val est = (cur["isEstimatedSize"] as? Boolean) ?: true
                summaryText.text = "${cur["format"]} • ${cur["qualityLabel"]} • ${formatBytes(bytes, est)}"
                downloadBtn.text = "Download ${cur["format"]} (${cur["qualityLabel"]})"
                downloadBtn.isEnabled = true
            } else {
                summaryText.text = "No audio streams available"
                downloadBtn.isEnabled = false
            }
        }
    }

    private fun styleToggleButton(btn: Button, selected: Boolean) {
        btn.background = GradientDrawable().apply {
            setColor(if (selected) inkColor else softColor)
            cornerRadius = dp(12).toFloat()
            if (!selected) setStroke(dp(1), borderColor)
        }
        btn.setTextColor(
            if (selected) {
                if (isDark) Color.parseColor("#08080A") else Color.WHITE
            } else {
                mutedColor
            },
        )
        btn.typeface = if (selected) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
    }

    private fun createChip(label: String, selected: Boolean, onClick: () -> Unit): TextView {
        return TextView(this).apply {
            text = label
            textSize = 13f
            typeface = if (selected) Typeface.DEFAULT_BOLD else Typeface.DEFAULT
            setTextColor(
                if (selected) {
                    if (isDark) Color.parseColor("#08080A") else Color.WHITE
                } else {
                    inkColor
                },
            )
            setPadding(dp(14), dp(9), dp(14), dp(9))
            background = GradientDrawable().apply {
                setColor(if (selected) inkColor else softColor)
                cornerRadius = dp(12).toFloat()
                if (!selected) setStroke(dp(1), borderColor)
            }
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { rightMargin = dp(8) }
            setOnClickListener { onClick() }
        }
    }

    private fun onDownloadClicked() {
        ensurePermissionsThen {
            if (analyzedKind == "playlist") {
                enqueuePlaylistAndClose()
            } else {
                enqueueSingleAndClose()
            }
        }
    }

    private fun enqueueSingleAndClose() {
        val now = System.currentTimeMillis()
        val id = UUID.randomUUID().toString()
        val spec: DownloadTaskSpec
        val mime: String

        if (selectedKind == "video") {
            val opt = videoOptions.getOrNull(selectedVideoIdx) ?: return
            val fmt = (opt["format"] as? String) ?: "MP4"
            mime = if (fmt.equals("WebM", true)) "video/webm" else "video/mp4"
            spec = DownloadTaskSpec(
                id = id,
                title = mediaTitle,
                uploader = mediaUploader,
                pageUrl = pageUrl,
                thumbnailUrl = mediaThumbUrl,
                mediaKind = "video",
                format = fmt,
                qualityLabel = (opt["qualityLabel"] as? String) ?: "720p",
                resolution = (opt["resolution"] as? Number)?.toInt() ?: 720,
                bitrateKbps = 0,
                videoUrl = (opt["videoUrl"] as? String) ?: "",
                audioUrl = (opt["audioUrl"] as? String) ?: "",
                needsMuxing = (opt["needsMuxing"] as? Boolean) ?: false,
                needsTranscode = false,
                videoItag = (opt["videoItag"] as? Number)?.toInt() ?: -1,
                audioItag = (opt["audioItag"] as? Number)?.toInt() ?: -1,
                expectedBytes = (opt["estimatedBytes"] as? Number)?.toLong() ?: 0L,
                locationMode = prefs.locationMode,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
            )
        } else {
            val opt = audioOptions.getOrNull(selectedAudioIdx) ?: return
            val fmt = (opt["format"] as? String) ?: "MP3"
            mime = when (fmt.uppercase()) {
                "MP3" -> "audio/mpeg"
                "M4A" -> "audio/mp4"
                else -> "audio/webm"
            }
            spec = DownloadTaskSpec(
                id = id,
                title = mediaTitle,
                uploader = mediaUploader,
                pageUrl = pageUrl,
                thumbnailUrl = mediaThumbUrl,
                mediaKind = "audio",
                format = fmt,
                qualityLabel = (opt["qualityLabel"] as? String) ?: "192 kbps",
                resolution = 0,
                bitrateKbps = (opt["bitrateKbps"] as? Number)?.toInt() ?: 192,
                videoUrl = "",
                audioUrl = (opt["audioUrl"] as? String) ?: "",
                needsMuxing = false,
                needsTranscode = (opt["needsTranscode"] as? Boolean) ?: false,
                videoItag = -1,
                audioItag = (opt["audioItag"] as? Number)?.toInt() ?: -1,
                expectedBytes = (opt["estimatedBytes"] as? Number)?.toLong() ?: 0L,
                locationMode = prefs.locationMode,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
            )
        }

        dispatchSpec(spec, mime, now)
        Toast.makeText(this, "Downloading in background...", Toast.LENGTH_SHORT).show()
        finish()
    }

    private fun enqueuePlaylistAndClose() {
        val baseNow = System.currentTimeMillis()
        playlistItems.forEachIndexed { idx, item ->
            val fmt = if (selectedKind == "video") prefs.defaultVideoFormat else prefs.defaultAudioFormat
            val res = if (selectedKind == "video") prefs.defaultVideoRes else 0
            val kbps = if (selectedKind == "audio") prefs.defaultAudioBitrate else 0
            val qLabel = if (selectedKind == "video") {
                if (res >= 2160) "4K (2160p)" else "${res}p"
            } else {
                "$kbps kbps"
            }
            val mime = when {
                selectedKind == "video" -> if (fmt.equals("WebM", true)) "video/webm" else "video/mp4"
                fmt.equals("MP3", true) -> "audio/mpeg"
                fmt.equals("M4A", true) -> "audio/mp4"
                else -> "audio/webm"
            }
            val spec = DownloadTaskSpec(
                id = UUID.randomUUID().toString(),
                title = (item["title"] as? String) ?: "Playlist Video",
                uploader = (item["uploader"] as? String) ?: mediaUploader,
                pageUrl = (item["url"] as? String) ?: "",
                thumbnailUrl = (item["thumbnailUrl"] as? String) ?: "",
                mediaKind = selectedKind,
                format = fmt,
                qualityLabel = qLabel,
                resolution = res,
                bitrateKbps = kbps,
                videoUrl = "",
                audioUrl = "",
                needsMuxing = selectedKind == "video",
                needsTranscode = selectedKind == "audio" && fmt.equals("MP3", true),
                videoItag = -1,
                audioItag = -1,
                expectedBytes = 0L,
                locationMode = prefs.locationMode,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
            )
            dispatchSpec(spec, mime, baseNow + idx)
        }
        Toast.makeText(
            this,
            "Queued ${playlistItems.size} items in background",
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    private fun dispatchSpec(spec: DownloadTaskSpec, mime: String, nowMs: Long) {
        ShareDbHelper.getInstance(this).insertQueuedTask(spec, mime, nowMs)
        DownloadEventBus.emitDownloadEvent(
            mapOf(
                "action" to "external_enqueue",
                "id" to spec.id,
                "title" to spec.title,
                "uploader" to spec.uploader,
                "pageUrl" to spec.pageUrl,
                "thumbnailUrl" to spec.thumbnailUrl,
                "mediaKind" to spec.mediaKind,
                "format" to spec.format,
                "qualityLabel" to spec.qualityLabel,
                "resolution" to spec.resolution,
                "bitrateKbps" to spec.bitrateKbps,
                "needsMuxing" to spec.needsMuxing,
                "needsTranscode" to spec.needsTranscode,
                "totalBytes" to spec.expectedBytes,
                "mimeType" to mime,
                "createdAtMs" to nowMs,
            ),
        )
        val svc = Intent(this, DownloadForegroundService::class.java).apply {
            action = DownloadForegroundService.ACTION_ENQUEUE
            putExtra(DownloadForegroundService.EXTRA_ID, spec.id)
            putExtra(DownloadForegroundService.EXTRA_TITLE, spec.title)
            putExtra(DownloadForegroundService.EXTRA_UPLOADER, spec.uploader)
            putExtra(DownloadForegroundService.EXTRA_PAGE_URL, spec.pageUrl)
            putExtra(DownloadForegroundService.EXTRA_THUMBNAIL_URL, spec.thumbnailUrl)
            putExtra(DownloadForegroundService.EXTRA_MEDIA_KIND, spec.mediaKind)
            putExtra(DownloadForegroundService.EXTRA_FORMAT, spec.format)
            putExtra(DownloadForegroundService.EXTRA_QUALITY_LABEL, spec.qualityLabel)
            putExtra(DownloadForegroundService.EXTRA_RESOLUTION, spec.resolution)
            putExtra(DownloadForegroundService.EXTRA_BITRATE_KBPS, spec.bitrateKbps)
            putExtra(DownloadForegroundService.EXTRA_VIDEO_URL, spec.videoUrl)
            putExtra(DownloadForegroundService.EXTRA_AUDIO_URL, spec.audioUrl)
            putExtra(DownloadForegroundService.EXTRA_NEEDS_MUXING, spec.needsMuxing)
            putExtra(DownloadForegroundService.EXTRA_NEEDS_TRANSCODE, spec.needsTranscode)
            putExtra(DownloadForegroundService.EXTRA_VIDEO_ITAG, spec.videoItag)
            putExtra(DownloadForegroundService.EXTRA_AUDIO_ITAG, spec.audioItag)
            putExtra(DownloadForegroundService.EXTRA_EXPECTED_BYTES, spec.expectedBytes)
            putExtra(DownloadForegroundService.EXTRA_LOCATION_MODE, spec.locationMode)
            putExtra(DownloadForegroundService.EXTRA_WIFI_ONLY, spec.wifiOnly)
            putExtra(DownloadForegroundService.EXTRA_NOTIFICATIONS_ENABLED, spec.notificationsEnabled)
        }
        ContextCompat.startForegroundService(this, svc)
    }

    private fun ensurePermissionsThen(onReady: () -> Unit) {
        val missing = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            missing.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (Build.VERSION.SDK_INT <= Build.VERSION_CODES.P &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.WRITE_EXTERNAL_STORAGE)
            != PackageManager.PERMISSION_GRANTED
        ) {
            missing.add(Manifest.permission.WRITE_EXTERNAL_STORAGE)
        }
        if (missing.isEmpty()) {
            onReady()
        } else {
            pendingAction = onReady
            ActivityCompat.requestPermissions(this, missing.toTypedArray(), REQ_PERM)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_PERM) {
            val action = pendingAction
            pendingAction = null
            action?.invoke()
        }
    }

    private fun loadThumbnailAsync(url: String) {
        if (url.isBlank()) return
        scope.launch {
            val bytes = withContext(Dispatchers.IO) {
                YoutubeDownloaderImpl.instance.fetchThumbnailBytes(url, maxBytes = 1024 * 1024)
            }
            if (bytes != null) {
                val bmp = BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
                if (bmp != null) {
                    thumbView.setImageBitmap(bmp)
                }
            }
        }
    }

    private fun extractSharedUrl(intent: Intent?): String? {
        if (intent == null) return null
        val candidates = mutableListOf<String>()
        intent.getStringExtra(Intent.EXTRA_TEXT)?.let { candidates.add(it) }
        intent.getStringExtra(Intent.EXTRA_SUBJECT)?.let { candidates.add(it) }
        intent.dataString?.let { candidates.add(it) }
        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).text?.toString()?.let { candidates.add(it) }
                clip.getItemAt(i).uri?.toString()?.let { candidates.add(it) }
            }
        }
        val urlRegex = Regex("https?://[^\\s\"'<>]+")
        for (raw in candidates) {
            val match = urlRegex.find(raw)
            if (match != null) {
                return match.value.trimEnd('.', ',', ')', ']', '"', '\'')
            }
        }
        return candidates.firstOrNull { it.isNotBlank() }?.trim()
    }

    private fun formatDuration(sec: Long): String {
        if (sec <= 0) return "0:00"
        val h = sec / 3600
        val m = (sec % 3600) / 60
        val s = sec % 60
        return if (h > 0) "%d:%02d:%02d".format(h, m, s) else "%d:%02d".format(m, s)
    }

    private fun formatBytes(bytes: Long, est: Boolean): String {
        if (bytes <= 0) return "Unknown size"
        val p = if (est) "~" else ""
        return when {
            bytes < 1024 * 1024 -> "$p${bytes / 1024} KB"
            bytes < 1024L * 1024L * 1024L -> "$p%.1f MB".format(bytes / (1024.0 * 1024.0))
            else -> "$p%.2f GB".format(bytes / (1024.0 * 1024.0 * 1024.0))
        }
    }
}
