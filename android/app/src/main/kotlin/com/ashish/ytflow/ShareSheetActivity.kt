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
import android.widget.CheckBox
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
import com.ashish.ytflow.pro.ProLicenseHelper
import com.ashish.ytflow.vault.PrivateVaultHelper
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
    private lateinit var toggleRow: LinearLayout
    private lateinit var videoTabBtn: Button
    private lateinit var audioTabBtn: Button
    private lateinit var trackSectionLabel: TextView
    private lateinit var trackChipsScroll: HorizontalScrollView
    private lateinit var trackChipsRow: LinearLayout
    private lateinit var chipsRow: LinearLayout
    private lateinit var playlistContainer: LinearLayout
    private lateinit var summaryText: TextView
    private lateinit var privateRow: LinearLayout
    private lateinit var privateCheckBox: CheckBox
    private lateinit var privateSubText: TextView
    private lateinit var downloadBtn: Button

    private var currentSharedUrl = ""
    private var selectedKind = "video"
    private var analyzedKind = "video"
    private var privateMode = false
    private var pageUrl = ""
    private var mediaTitle = ""
    private var mediaUploader = ""
    private var mediaThumbUrl = ""
    private var videoOptions: List<Map<String, Any?>> = emptyList()
    private var audioOptions: List<Map<String, Any?>> = emptyList()
    private var audioTracks: List<Map<String, Any?>> = emptyList()
    private var playlistItems: List<Map<String, Any?>> = emptyList()
    private var postItems: List<Map<String, Any?>> = emptyList()
    private var fileOptions: List<Map<String, Any?>> = emptyList()
    private val selectedPlaylistIndices = LinkedHashSet<Int>()
    private var selectedVideoIdx = 0
    private var selectedAudioIdx = 0
    private var selectedTrackIdx = 0
    private var isProActive = false
    private var pendingAction: (() -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        ExtractorService.init(applicationContext)
        prefs = NativePrefsStore.load(this)
        isProActive = ProLicenseHelper.isProActive(this)
        setupColors()
        buildUi()
        window?.setLayout(
            WindowManager.LayoutParams.MATCH_PARENT,
            WindowManager.LayoutParams.MATCH_PARENT,
        )
        handleIncomingIntent(intent)
    }

    override fun onResume() {
        super.onResume()
        val updatedPro = ProLicenseHelper.isProActive(this)
        if (updatedPro != isProActive) {
            isProActive = updatedPro
            if (::contentContainer.isInitialized && contentContainer.visibility == View.VISIBLE) {
                refreshOptionChips()
            }
        }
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
            Toast.makeText(this, "No supported link found", Toast.LENGTH_SHORT).show()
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
        val browserFallbackBtn = Button(this).apply {
            text = "Open Browser"
            isAllCaps = false
            textSize = 13.5f
            background = GradientDrawable().apply {
                setColor(softColor)
                cornerRadius = dp(12).toFloat()
                setStroke(dp(1), borderColor)
            }
            setTextColor(inkColor)
            setOnClickListener {
                val bIntent = Intent(this@ShareSheetActivity, SnifferBrowserActivity::class.java).apply {
                    if (currentSharedUrl.isNotBlank()) {
                        putExtra(SnifferBrowserActivity.EXTRA_INITIAL_URL, currentSharedUrl)
                    }
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(bIntent)
                finish()
            }
        }
        val retryBtn = Button(this).apply {
            text = "Retry"
            isAllCaps = false
            textSize = 13.5f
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
            textSize = 13.5f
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
            LinearLayout.LayoutParams(0, dp(44), 1f).apply { rightMargin = dp(8) },
        )
        errBtns.addView(
            browserFallbackBtn,
            LinearLayout.LayoutParams(0, dp(44), 1.2f).apply { rightMargin = dp(8) },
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
        toggleRow = LinearLayout(this).apply {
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

        // Audio Language selector (visible when video has multiple audio/dubbed tracks)
        trackSectionLabel = TextView(this).apply {
            text = "Audio Language"
            setTextColor(inkColor)
            textSize = 12.5f
            typeface = Typeface.DEFAULT_BOLD
            setPadding(0, dp(2), 0, dp(6))
            visibility = View.GONE
        }
        contentContainer.addView(
            trackSectionLabel,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )
        trackChipsScroll = HorizontalScrollView(this).apply {
            isHorizontalScrollBarEnabled = false
            visibility = View.GONE
        }
        trackChipsRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, 0, 0, dp(8))
        }
        trackChipsScroll.addView(trackChipsRow)
        contentContainer.addView(
            trackChipsScroll,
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

        // Selective playlist checklist container (visible when playlist is shared)
        playlistContainer = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            visibility = View.GONE
            setPadding(0, dp(4), 0, dp(8))
        }
        contentContainer.addView(
            playlistContainer,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        summaryText = TextView(this).apply {
            setTextColor(mutedColor)
            textSize = 12.5f
            setPadding(0, dp(4), 0, dp(10))
        }
        contentContainer.addView(
            summaryText,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ),
        )

        val hasVaultPin = PrivateVaultHelper.hasPin(this)
        privateRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = GradientDrawable().apply {
                setColor(softColor)
                cornerRadius = dp(12).toFloat()
                setStroke(dp(1), borderColor)
            }
        }
        privateCheckBox = CheckBox(this).apply {
            isChecked = false
            isClickable = false
            isFocusable = false
        }
        val privateTextCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(6), 0, 0, 0)
        }
        val privateTitle = TextView(this).apply {
            text = "Save to Private Folder 🔒"
            setTextColor(inkColor)
            textSize = 13f
            typeface = Typeface.DEFAULT_BOLD
        }
        privateSubText = TextView(this).apply {
            text = if (hasVaultPin) {
                "Hidden from Gallery & History (PIN locked)"
            } else {
                "Tap to set a 4-digit Vault PIN first"
            }
            setTextColor(mutedColor)
            textSize = 11.5f
        }
        privateTextCol.addView(privateTitle)
        privateTextCol.addView(privateSubText)
        privateRow.addView(privateCheckBox)
        privateRow.addView(
            privateTextCol,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
        )
        privateRow.setOnClickListener {
            if (!PrivateVaultHelper.hasPin(this)) {
                Toast.makeText(
                    this,
                    "Set your 4-digit Private Folder PIN first.",
                    Toast.LENGTH_SHORT,
                ).show()
                startActivity(
                    Intent(this, MainActivity::class.java).apply {
                        putExtra("openVaultScreen", true)
                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                    },
                )
                finish()
                return@setOnClickListener
            }
            privateMode = !privateMode
            privateCheckBox.isChecked = privateMode
            privateSubText.text = if (privateMode) {
                "Will save directly into your PIN-locked Private Folder"
            } else {
                "Hidden from Gallery & History (PIN locked)"
            }
        }
        contentContainer.addView(
            privateRow,
            LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply { bottomMargin = dp(12) },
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
                    pageUrl = (result["url"] as? String) ?: url
                    mediaTitle = (result["title"] as? String) ?: "YT Flow Video"
                    mediaUploader = (result["uploader"] as? String) ?: "Unknown"
                    mediaThumbUrl = (result["thumbnailUrl"] as? String) ?: ""
                    val dur = (result["durationSeconds"] as? Number)?.toLong() ?: 0L
                    val platform = (result["platform"] as? String) ?: "youtube"
                    val subType = (result["mediaSubType"] as? String) ?: "video"
                    @Suppress("UNCHECKED_CAST")
                    videoOptions = (result["videoOptions"] as? List<Map<String, Any?>>) ?: emptyList()
                    @Suppress("UNCHECKED_CAST")
                    audioOptions = (result["audioOptions"] as? List<Map<String, Any?>>) ?: emptyList()
                    @Suppress("UNCHECKED_CAST")
                    audioTracks = (result["audioTracks"] as? List<Map<String, Any?>>) ?: emptyList()
                    @Suppress("UNCHECKED_CAST")
                    postItems = (result["postItems"] as? List<Map<String, Any?>>) ?: emptyList()
                    @Suppress("UNCHECKED_CAST")
                    fileOptions = (result["fileOptions"] as? List<Map<String, Any?>>) ?: emptyList()
                    selectedTrackIdx = 0
                    playlistItems = emptyList()
                    selectedPlaylistIndices.clear()

                    if ((subType == "carousel" || (videoOptions.isEmpty() && postItems.size > 1)) &&
                        postItems.isNotEmpty()
                    ) {
                        analyzedKind = "carousel"
                        for (i in postItems.indices) {
                            selectedPlaylistIndices.add(i)
                        }
                        val sub = "${postItems.size} items • ${platform.replaceFirstChar { it.uppercase() }}"
                        subtitleText.text = "$mediaUploader • $sub"
                    } else if (videoOptions.isEmpty() && audioOptions.isEmpty() && postItems.isNotEmpty()) {
                        analyzedKind = "photo"
                        val itemFmt = (postItems.first()["format"] as? String) ?: "JPG"
                        val label = "${platform.replaceFirstChar { it.uppercase() }} Photo • $itemFmt"
                        subtitleText.text = "$mediaUploader • $label"
                    } else if (videoOptions.isEmpty() && audioOptions.isEmpty() && fileOptions.isNotEmpty()) {
                        analyzedKind = "file"
                        val f = fileOptions.first()
                        val fmt = (f["format"] as? String) ?: "FILE"
                        val sz = (f["estimatedBytes"] as? Number)?.toLong() ?: 0L
                        subtitleText.text = "$mediaUploader • $fmt${if (sz > 0L) " • ${formatBytes(sz, false)}" else ""}"
                    } else {
                        analyzedKind = "video"
                        if (videoOptions.isEmpty() && audioOptions.isNotEmpty()) {
                            selectedKind = "audio"
                        }
                        pickDefaultSelections()
                        val rightMeta = if (dur > 0L) {
                            formatDuration(dur)
                        } else {
                            val platLabel = platform.replaceFirstChar { it.uppercase() }
                            val typeLabel = subType.replaceFirstChar { it.uppercase() }
                            "$platLabel $typeLabel"
                        }
                        subtitleText.text = "$mediaUploader • $rightMeta"
                    }
                    loadThumbnailAsync(mediaThumbUrl)
                    titleText.text = mediaTitle
                    showContent()
                } else if (kind == "playlist") {
                    analyzedKind = "playlist"
                    pageUrl = (result["url"] as? String) ?: url
                    mediaTitle = (result["title"] as? String) ?: "Playlist"
                    mediaUploader = (result["uploader"] as? String) ?: "Playlist"
                    mediaThumbUrl = (result["thumbnailUrl"] as? String) ?: ""
                    @Suppress("UNCHECKED_CAST")
                    playlistItems = (result["items"] as? List<Map<String, Any?>>) ?: emptyList()
                    postItems = emptyList()
                    audioTracks = emptyList()
                    selectedPlaylistIndices.clear()
                    for (i in playlistItems.indices) {
                        selectedPlaylistIndices.add(i)
                    }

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
        val targetRes = if (!isProActive && prefs.defaultVideoRes >= 1440) 1080 else prefs.defaultVideoRes
        val vIdx = videoOptions.indexOfFirst {
            (it["resolution"] as? Number)?.toInt() == targetRes &&
                (it["format"] as? String).equals(prefs.defaultVideoFormat, ignoreCase = true)
        }
        selectedVideoIdx = when {
            vIdx >= 0 -> vIdx
            videoOptions.isNotEmpty() -> {
                val resMatch = videoOptions.indexOfFirst {
                    (it["resolution"] as? Number)?.toInt() == targetRes
                }
                if (resMatch >= 0) {
                    resMatch
                } else {
                    val freeFallback = if (!isProActive) {
                        videoOptions.indexOfFirst {
                            ((it["resolution"] as? Number)?.toInt() ?: 0) <= 1080
                        }
                    } else {
                        -1
                    }
                    if (freeFallback >= 0) freeFallback else 0
                }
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
        isProActive = ProLicenseHelper.isProActive(this)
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
        trackChipsRow.removeAllViews()
        playlistContainer.removeAllViews()

        if (analyzedKind == "file") {
            toggleRow.visibility = View.GONE
            trackSectionLabel.visibility = View.GONE
            trackChipsScroll.visibility = View.GONE
            playlistContainer.visibility = View.GONE
            val fileOpt = fileOptions.firstOrNull()
            if (fileOpt != null) {
                val fmt = (fileOpt["format"] as? String) ?: "FILE"
                val sz = (fileOpt["estimatedBytes"] as? Number)?.toLong() ?: 0L
                val fileName = (fileOpt["fileName"] as? String) ?: mediaTitle
                chipsRow.addView(createChip("$fmt File", true) {})
                summaryText.text = "$fileName • ${if (sz > 0L) formatBytes(sz, false) else "Ready to download"}"
                downloadBtn.text = "Download File ($fmt)"
                downloadBtn.isEnabled = true
            } else {
                summaryText.text = "File unavailable"
                downloadBtn.isEnabled = false
            }
            return
        }

        if (analyzedKind == "photo") {
            toggleRow.visibility = View.GONE
            trackSectionLabel.visibility = View.GONE
            trackChipsScroll.visibility = View.GONE
            playlistContainer.visibility = View.GONE
            val photo = postItems.firstOrNull()
            if (photo != null) {
                val fmt = (photo["format"] as? String) ?: "JPG"
                val qLabel = (photo["qualityLabel"] as? String) ?: "HD Photo"
                chipsRow.addView(createChip("$qLabel • $fmt", true) {})
                summaryText.text = "Saves cleanly to Download/YT Flow/Images"
                downloadBtn.text = "Download Photo ($fmt)"
                downloadBtn.isEnabled = true
            } else {
                summaryText.text = "Photo unavailable"
                downloadBtn.isEnabled = false
            }
            return
        }

        if (analyzedKind == "playlist" || analyzedKind == "carousel") {
            val isCarousel = analyzedKind == "carousel"
            toggleRow.visibility = if (isCarousel) View.GONE else View.VISIBLE
            trackSectionLabel.visibility = View.GONE
            trackChipsScroll.visibility = View.GONE
            playlistContainer.visibility = View.VISIBLE

            val activeItems = if (isCarousel) postItems else playlistItems
            val requiresPro = !isCarousel && !isProActive

            val info = TextView(this).apply {
                text = when {
                    isCarousel -> "Select slides to save into Images / Video"
                    selectedKind == "video" -> "Batch preset: ${prefs.defaultVideoRes}p ${prefs.defaultVideoFormat}"
                    else -> "Batch preset: ${prefs.defaultAudioFormat} (${prefs.defaultAudioBitrate} kbps)"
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

            val headerBar = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(0, dp(2), 0, dp(6))
            }
            val countLabel = TextView(this).apply {
                text = "${selectedPlaylistIndices.size} of ${activeItems.size} selected"
                setTextColor(mutedColor)
                textSize = 12.5f
                typeface = Typeface.DEFAULT_BOLD
            }
            val toggleAllBtn = TextView(this).apply {
                val allChecked = selectedPlaylistIndices.size == activeItems.size &&
                    activeItems.isNotEmpty()
                text = if (allChecked) "Deselect All" else "Select All"
                setTextColor(inkColor)
                textSize = 12.5f
                typeface = Typeface.DEFAULT_BOLD
                setPadding(dp(10), dp(4), dp(4), dp(4))
                setOnClickListener {
                    if (allChecked) {
                        selectedPlaylistIndices.clear()
                    } else {
                        for (i in activeItems.indices) selectedPlaylistIndices.add(i)
                    }
                    refreshOptionChips()
                }
            }
            headerBar.addView(
                countLabel,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
            )
            headerBar.addView(toggleAllBtn)
            playlistContainer.addView(headerBar)

            val listScroll = ScrollView(this).apply {
                isNestedScrollingEnabled = true
            }
            val itemsCol = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
            }
            activeItems.forEachIndexed { idx, item ->
                val rowBox = LinearLayout(this).apply {
                    orientation = LinearLayout.HORIZONTAL
                    gravity = Gravity.CENTER_VERTICAL
                    setPadding(dp(8), dp(6), dp(8), dp(6))
                    background = GradientDrawable().apply {
                        setColor(softColor)
                        cornerRadius = dp(10).toFloat()
                        setStroke(dp(1), borderColor)
                    }
                }
                val cb = CheckBox(this).apply {
                    isChecked = selectedPlaylistIndices.contains(idx)
                    setOnCheckedChangeListener { _, checked ->
                        if (checked) {
                            selectedPlaylistIndices.add(idx)
                        } else {
                            selectedPlaylistIndices.remove(idx)
                        }
                        countLabel.text =
                            "${selectedPlaylistIndices.size} of ${activeItems.size} selected"
                        downloadBtn.text = if (requiresPro) {
                            "Unlock Pro • Playlists (${selectedPlaylistIndices.size})"
                        } else {
                            "Download Selected (${selectedPlaylistIndices.size})"
                        }
                        downloadBtn.isEnabled = selectedPlaylistIndices.isNotEmpty()
                    }
                }
                val itemTitle = TextView(this).apply {
                    text = if (isCarousel) {
                        val mk = (item["mediaKind"] as? String) ?: "image"
                        val fmt = (item["format"] as? String) ?: "JPG"
                        val tag = if (mk == "video") "Video ($fmt)" else "Photo ($fmt)"
                        "Slide ${idx + 1} • $tag"
                    } else {
                        (item["title"] as? String) ?: "Playlist Video"
                    }
                    setTextColor(inkColor)
                    textSize = 13f
                    maxLines = 1
                    ellipsize = TextUtils.TruncateAt.END
                }
                rowBox.setOnClickListener { cb.toggle() }
                rowBox.addView(cb)
                rowBox.addView(
                    itemTitle,
                    LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
                )
                itemsCol.addView(
                    rowBox,
                    LinearLayout.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.WRAP_CONTENT,
                    ).apply { bottomMargin = dp(6) },
                )
            }
            listScroll.addView(itemsCol)
            playlistContainer.addView(
                listScroll,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    dp(190),
                ),
            )

            summaryText.text = when {
                isCarousel -> "Queues selected slides directly into YT Flow folders"
                isProActive -> "Queues selected items directly in background"
                else -> "Batch Playlist downloads require YT Flow Pro"
            }
            downloadBtn.text = if (requiresPro) {
                "Unlock Pro • Playlists (${selectedPlaylistIndices.size})"
            } else {
                "Download Selected (${selectedPlaylistIndices.size})"
            }
            downloadBtn.isEnabled = selectedPlaylistIndices.isNotEmpty()
            return
        }

        toggleRow.visibility = View.VISIBLE
        playlistContainer.visibility = View.GONE
        if (audioTracks.size > 1) {
            trackSectionLabel.visibility = View.VISIBLE
            trackChipsScroll.visibility = View.VISIBLE
            audioTracks.forEachIndexed { idx, track ->
                val baseLabel = (track["label"] as? String) ?: "Track ${idx + 1}"
                val locked = !isProActive && track["isOriginal"] != true
                val label = if (locked) "$baseLabel 🔒" else baseLabel
                trackChipsRow.addView(createChip(label, idx == selectedTrackIdx) {
                    selectedTrackIdx = idx
                    refreshOptionChips()
                })
            }
        } else {
            trackSectionLabel.visibility = View.GONE
            trackChipsScroll.visibility = View.GONE
        }

        val activeTrack = if (audioTracks.size > 1) audioTracks.getOrNull(selectedTrackIdx) else null
        val trackLocked = !isProActive && activeTrack != null && activeTrack["isOriginal"] != true
        val trackSuffix = if (activeTrack != null && activeTrack["isOriginal"] != true) {
            " • ${activeTrack["label"]}"
        } else {
            ""
        }

        if (selectedKind == "video") {
            videoOptions.forEachIndexed { idx, opt ->
                val res = (opt["resolution"] as? Number)?.toInt() ?: 0
                val locked = !isProActive && res >= 1440
                val label = "${opt["qualityLabel"]} • ${opt["format"]}${if (locked) " 🔒" else ""}"
                chipsRow.addView(createChip(label, idx == selectedVideoIdx) {
                    selectedVideoIdx = idx
                    refreshOptionChips()
                })
            }
            val cur = videoOptions.getOrNull(selectedVideoIdx)
            if (cur != null) {
                val res = (cur["resolution"] as? Number)?.toInt() ?: 0
                val needsPro = trackLocked || (!isProActive && res >= 1440)
                val baseBytes = (cur["estimatedBytes"] as? Number)?.toLong() ?: 0L
                val vBytes = (cur["videoSizeBytes"] as? Number)?.toLong() ?: -1L
                val isWebM = (cur["format"] as? String).equals("WebM", true)
                val trackAudioBytes = if (activeTrack != null) {
                    (activeTrack[if (isWebM) "opusBytes" else "m4aBytes"] as? Number)?.toLong()
                        ?: (activeTrack["bestBytes"] as? Number)?.toLong()
                        ?: 0L
                } else {
                    0L
                }
                val bytes = if (activeTrack != null && vBytes > 0L && trackAudioBytes > 0L) {
                    vBytes + trackAudioBytes
                } else {
                    baseBytes
                }
                val est = (cur["isEstimatedSize"] as? Boolean) ?: true
                summaryText.text = if (needsPro) {
                    "YT Flow Pro unlocks 1440p/4K & Multi-Audio Languages"
                } else {
                    "${cur["qualityLabel"]} • ${cur["format"]} (${cur["codec"]})$trackSuffix • ${formatBytes(bytes, est)}"
                }
                downloadBtn.text = if (needsPro) {
                    "Unlock Pro (${cur["qualityLabel"]}$trackSuffix)"
                } else {
                    "Download ${cur["qualityLabel"]} ${cur["format"]}$trackSuffix"
                }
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
                summaryText.text = if (trackLocked) {
                    "YT Flow Pro unlocks Dubbed Audio Languages"
                } else {
                    "${cur["format"]} • ${cur["qualityLabel"]}$trackSuffix • ${formatBytes(bytes, est)}"
                }
                downloadBtn.text = if (trackLocked) {
                    "Unlock Pro (${activeTrack?.get("label")})"
                } else {
                    "Download ${cur["format"]} (${cur["qualityLabel"]})$trackSuffix"
                }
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
        isProActive = ProLicenseHelper.isProActive(this)
        if (!isProActive) {
            val activeTrack = if (audioTracks.size > 1) audioTracks.getOrNull(selectedTrackIdx) else null
            val trackLocked = activeTrack != null && activeTrack["isOriginal"] != true
            val selectedRes = (videoOptions.getOrNull(selectedVideoIdx)?.get("resolution") as? Number)?.toInt() ?: 0
            val resLocked = selectedKind == "video" && selectedRes >= 1440
            if (analyzedKind == "playlist" || trackLocked || resLocked) {
                val openProIntent = Intent(this, MainActivity::class.java).apply {
                    putExtra("openProScreen", true)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                }
                startActivity(openProIntent)
                finish()
                return
            }
        }
        ensurePermissionsThen {
            when (analyzedKind) {
                "playlist" -> enqueuePlaylistAndClose()
                "carousel" -> enqueueCarouselAndClose(selectedPlaylistIndices.toList().sorted())
                "photo" -> enqueueCarouselAndClose(listOf(0))
                "file" -> enqueueFileAndClose()
                else -> enqueueSingleAndClose()
            }
        }
    }

    private fun headersMapToJson(rawHeaders: Any?): String {
        val map = rawHeaders as? Map<*, *> ?: return ""
        val obj = org.json.JSONObject()
        for ((k, v) in map) {
            val ks = k?.toString()?.trim().orEmpty()
            val vs = v?.toString()?.trim().orEmpty()
            if (ks.isNotBlank() && vs.isNotBlank()) obj.put(ks, vs)
        }
        return if (obj.length() > 0) obj.toString() else ""
    }

    private fun enqueueFileAndClose() {
        val opt = fileOptions.firstOrNull() ?: return
        val now = System.currentTimeMillis()
        val id = UUID.randomUUID().toString()
        val fmt = (opt["format"] as? String) ?: "BIN"
        val mime = (opt["mimeType"] as? String) ?: "application/octet-stream"
        val url = (opt["url"] as? String) ?: return
        val sz = (opt["estimatedBytes"] as? Number)?.toLong() ?: 0L
        val title = (opt["title"] as? String)?.takeIf { it.isNotBlank() } ?: mediaTitle
        val isPrivateTask = privateMode && PrivateVaultHelper.hasPin(this)
        val resolvedLoc = if (isPrivateTask) "private_vault" else prefs.locationMode
        val spec = DownloadTaskSpec(
            id = id,
            title = title,
            uploader = mediaUploader,
            pageUrl = pageUrl,
            thumbnailUrl = mediaThumbUrl,
            mediaKind = "file",
            format = fmt,
            qualityLabel = fmt,
            resolution = 0,
            bitrateKbps = 0,
            videoUrl = url,
            audioUrl = "",
            needsMuxing = false,
            needsTranscode = false,
            videoItag = -1,
            audioItag = -1,
            expectedBytes = sz,
            locationMode = resolvedLoc,
            wifiOnly = prefs.wifiOnly,
            notificationsEnabled = prefs.notificationsEnabled,
            isPrivate = isPrivateTask,
            requestHeadersJson = headersMapToJson(opt["requestHeaders"]),
        )
        dispatchSpec(spec, mime, now)
        Toast.makeText(
            this,
            if (isPrivateTask) "Saving privately into Private Folder..." else "Download started in background",
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    private fun enqueueSingleAndClose() {
        val now = System.currentTimeMillis()
        val id = UUID.randomUUID().toString()
        val spec: DownloadTaskSpec
        val mime: String

        val chosenTrack = if (audioTracks.size > 1) audioTracks.getOrNull(selectedTrackIdx) else null
        val trackKey = (chosenTrack?.get("trackKey") as? String) ?: ""
        val trackTag = if (chosenTrack != null && chosenTrack["isOriginal"] != true) {
            (chosenTrack["label"] as? String) ?: ""
        } else {
            ""
        }

        if (selectedKind == "video") {
            val opt = videoOptions.getOrNull(selectedVideoIdx) ?: return
            val fmt = (opt["format"] as? String) ?: "MP4"
            mime = if (fmt.equals("WebM", true)) "video/webm" else "video/mp4"
            val baseLabel = (opt["qualityLabel"] as? String) ?: "720p"
            val qLabel = if (trackTag.isNotEmpty()) "$baseLabel • $trackTag" else baseLabel

            var chosenAudioUrl = (opt["audioUrl"] as? String) ?: ""
            var chosenAudioItag = (opt["audioItag"] as? Number)?.toInt() ?: -1
            var expBytes = (opt["estimatedBytes"] as? Number)?.toLong() ?: 0L

            if (chosenTrack != null && ((opt["needsMuxing"] as? Boolean) == true)) {
                val prefUrlKey = if (fmt.equals("WebM", true)) "opusAudioUrl" else "m4aAudioUrl"
                val prefItagKey = if (fmt.equals("WebM", true)) "opusAudioItag" else "m4aAudioItag"
                val prefBytesKey = if (fmt.equals("WebM", true)) "opusBytes" else "m4aBytes"
                val trackUrl = (chosenTrack[prefUrlKey] as? String)?.takeIf { it.isNotBlank() }
                    ?: (chosenTrack["bestAudioUrl"] as? String)
                    ?: ""
                if (trackUrl.isNotBlank()) {
                    chosenAudioUrl = trackUrl
                    chosenAudioItag = (chosenTrack[prefItagKey] as? Number)?.toInt()?.takeIf { it > 0 }
                        ?: (chosenTrack["bestAudioItag"] as? Number)?.toInt()
                        ?: chosenAudioItag
                    val vSize = (opt["videoSizeBytes"] as? Number)?.toLong() ?: 0L
                    val aSize = (chosenTrack[prefBytesKey] as? Number)?.toLong()?.takeIf { it > 0L }
                        ?: (chosenTrack["bestBytes"] as? Number)?.toLong()
                        ?: 0L
                    if (vSize > 0L && aSize > 0L) expBytes = vSize + aSize
                }
            }

            val isPrivateTask = privateMode && PrivateVaultHelper.hasPin(this)
            val resolvedLoc = if (isPrivateTask) "private_vault" else prefs.locationMode
            spec = DownloadTaskSpec(
                id = id,
                title = mediaTitle,
                uploader = mediaUploader,
                pageUrl = pageUrl,
                thumbnailUrl = mediaThumbUrl,
                mediaKind = "video",
                format = fmt,
                qualityLabel = qLabel,
                resolution = (opt["resolution"] as? Number)?.toInt() ?: 720,
                bitrateKbps = 0,
                videoUrl = (opt["videoUrl"] as? String) ?: "",
                audioUrl = chosenAudioUrl,
                needsMuxing = (opt["needsMuxing"] as? Boolean) ?: false,
                needsTranscode = false,
                videoItag = (opt["videoItag"] as? Number)?.toInt() ?: -1,
                audioItag = chosenAudioItag,
                expectedBytes = expBytes,
                locationMode = resolvedLoc,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
                audioTrackKey = trackKey,
                isPrivate = isPrivateTask,
                requestHeadersJson = headersMapToJson(opt["requestHeaders"]),
            )
        } else {
            val opt = audioOptions.getOrNull(selectedAudioIdx) ?: return
            val fmt = (opt["format"] as? String) ?: "MP3"
            mime = when (fmt.uppercase()) {
                "MP3" -> "audio/mpeg"
                "M4A" -> "audio/mp4"
                else -> "audio/webm"
            }
            val baseLabel = (opt["qualityLabel"] as? String) ?: "192 kbps"
            val qLabel = if (trackTag.isNotEmpty()) "$baseLabel • $trackTag" else baseLabel

            var chosenAudioUrl = (opt["audioUrl"] as? String) ?: ""
            var chosenAudioItag = (opt["audioItag"] as? Number)?.toInt() ?: -1
            if (chosenTrack != null) {
                val trackUrl = when (fmt.uppercase()) {
                    "M4A" -> (chosenTrack["m4aAudioUrl"] as? String)?.takeIf { it.isNotBlank() }
                        ?: (chosenTrack["bestAudioUrl"] as? String)
                    "OPUS" -> (chosenTrack["opusAudioUrl"] as? String)?.takeIf { it.isNotBlank() }
                        ?: (chosenTrack["bestAudioUrl"] as? String)
                    else -> (chosenTrack["bestAudioUrl"] as? String)
                } ?: ""
                if (trackUrl.isNotBlank()) {
                    chosenAudioUrl = trackUrl
                    chosenAudioItag = when (fmt.uppercase()) {
                        "M4A" -> (chosenTrack["m4aAudioItag"] as? Number)?.toInt()?.takeIf { it > 0 }
                            ?: (chosenTrack["bestAudioItag"] as? Number)?.toInt()
                            ?: chosenAudioItag
                        "OPUS" -> (chosenTrack["opusAudioItag"] as? Number)?.toInt()?.takeIf { it > 0 }
                            ?: (chosenTrack["bestAudioItag"] as? Number)?.toInt()
                            ?: chosenAudioItag
                        else -> (chosenTrack["bestAudioItag"] as? Number)?.toInt() ?: chosenAudioItag
                    }
                }
            }

            val isPrivateTask = privateMode && PrivateVaultHelper.hasPin(this)
            val resolvedLoc = if (isPrivateTask) "private_vault" else prefs.locationMode
            spec = DownloadTaskSpec(
                id = id,
                title = mediaTitle,
                uploader = mediaUploader,
                pageUrl = pageUrl,
                thumbnailUrl = mediaThumbUrl,
                mediaKind = "audio",
                format = fmt,
                qualityLabel = qLabel,
                resolution = 0,
                bitrateKbps = (opt["bitrateKbps"] as? Number)?.toInt() ?: 192,
                videoUrl = "",
                audioUrl = chosenAudioUrl,
                needsMuxing = false,
                needsTranscode = (opt["needsTranscode"] as? Boolean) ?: false,
                videoItag = -1,
                audioItag = chosenAudioItag,
                expectedBytes = (opt["estimatedBytes"] as? Number)?.toLong() ?: 0L,
                locationMode = resolvedLoc,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
                audioTrackKey = trackKey,
                isPrivate = isPrivateTask,
            )
        }

        dispatchSpec(spec, mime, now)
        Toast.makeText(
            this,
            if (spec.isPrivate) "Saving to Private Folder..." else "Downloading in background...",
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    private fun enqueuePlaylistAndClose() {
        val baseNow = System.currentTimeMillis()
        val chosen = selectedPlaylistIndices.toList().sorted()
        val isPrivateTask = privateMode && PrivateVaultHelper.hasPin(this)
        val resolvedLoc = if (isPrivateTask) "private_vault" else prefs.locationMode
        var queuedCount = 0
        chosen.forEachIndexed { idx, itemIdx ->
            val item = playlistItems.getOrNull(itemIdx) ?: return@forEachIndexed
            queuedCount++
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
                locationMode = resolvedLoc,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
                isPrivate = isPrivateTask,
            )
            dispatchSpec(spec, mime, baseNow + idx)
        }
        Toast.makeText(
            this,
            if (isPrivateTask) {
                "Queued $queuedCount items to Private Folder"
            } else {
                "Queued $queuedCount items in background"
            },
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    private fun enqueueCarouselAndClose(indices: List<Int>) {
        val baseNow = System.currentTimeMillis()
        val isPrivateTask = privateMode && PrivateVaultHelper.hasPin(this)
        val resolvedLoc = if (isPrivateTask) "private_vault" else prefs.locationMode
        var queuedCount = 0
        for (slideIdx in indices) {
            val item = postItems.getOrNull(slideIdx) ?: continue
            val mk = (item["mediaKind"] as? String) ?: "image"
            val fmt = (item["format"] as? String) ?: if (mk == "video") "MP4" else "JPG"
            val mime = when {
                mk == "video" -> "video/mp4"
                fmt.equals("PNG", true) -> "image/png"
                fmt.equals("WEBP", true) -> "image/webp"
                else -> "image/jpeg"
            }
            val itemTitle = if (postItems.size > 1) {
                "$mediaTitle • Slide ${slideIdx + 1}"
            } else {
                mediaTitle
            }
            val spec = DownloadTaskSpec(
                id = UUID.randomUUID().toString(),
                title = itemTitle,
                uploader = mediaUploader,
                pageUrl = pageUrl,
                thumbnailUrl = (item["thumbnailUrl"] as? String) ?: mediaThumbUrl,
                mediaKind = mk,
                format = fmt,
                qualityLabel = (item["qualityLabel"] as? String) ?: "HD",
                resolution = (item["resolution"] as? Number)?.toInt() ?: 0,
                bitrateKbps = 0,
                videoUrl = (item["url"] as? String) ?: "",
                audioUrl = (item["audioUrl"] as? String) ?: "",
                needsMuxing = (item["needsMuxing"] as? Boolean) ?: false,
                needsTranscode = false,
                videoItag = -1,
                audioItag = -1,
                expectedBytes = 0L,
                locationMode = resolvedLoc,
                wifiOnly = prefs.wifiOnly,
                notificationsEnabled = prefs.notificationsEnabled,
                audioTrackKey = "social_slide:$slideIdx",
                isPrivate = isPrivateTask,
            )
            dispatchSpec(spec, mime, baseNow + queuedCount)
            queuedCount++
        }
        Toast.makeText(
            this,
            if (isPrivateTask) {
                if (queuedCount > 1) "Queued $queuedCount items to Private Folder" else "Saving to Private Folder..."
            } else {
                if (queuedCount > 1) "Queued $queuedCount items in background" else "Downloading in background..."
            },
            Toast.LENGTH_SHORT,
        ).show()
        finish()
    }

    private fun dispatchSpec(spec: DownloadTaskSpec, mime: String, nowMs: Long) {
        NativePrefsStore.saveTaskAudioTrack(this, spec.id, spec.audioTrackKey)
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
                "isPrivate" to spec.isPrivate,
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
            putExtra(DownloadForegroundService.EXTRA_AUDIO_TRACK_KEY, spec.audioTrackKey)
            putExtra(DownloadForegroundService.EXTRA_IS_PRIVATE, spec.isPrivate)
            putExtra(DownloadForegroundService.EXTRA_REQUEST_HEADERS_JSON, spec.requestHeadersJson)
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
