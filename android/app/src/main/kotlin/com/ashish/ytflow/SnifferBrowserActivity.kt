package com.ashish.ytflow

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.text.TextUtils
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.CheckBox
import android.widget.EditText
import android.widget.FrameLayout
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
import com.ashish.ytflow.extractor.SocialMediaExtractor
import com.ashish.ytflow.extractor.SniffMediaKind
import com.ashish.ytflow.extractor.SniffedMediaCandidate
import com.ashish.ytflow.extractor.UniversalExtractor
import com.ashish.ytflow.extractor.WebViewSniffer
import com.ashish.ytflow.vault.PrivateVaultHelper
import org.json.JSONArray
import org.json.JSONObject
import java.net.URLEncoder
import java.util.Collections
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList

/**
 * Option 3: Built-in In-App Sniffer Browser.
 * Lets users browse/sign in/play any webpage interactively while capturing live video,
 * HLS (.m3u8), audio, and direct file downloads into YT Flow (Normal or Private Folder).
 */
class SnifferBrowserActivity : Activity() {
    companion object {
        const val EXTRA_INITIAL_URL = "initialUrl"
        private const val DEFAULT_HOME_URL = "https://www.google.com"
        private const val REQ_PERM = 4401
    }

    private lateinit var prefs: NativeUserPrefs
    private lateinit var urlInput: EditText
    private lateinit var progressBar: ProgressBar
    private lateinit var webView: WebView
    private lateinit var capturePill: Button
    private lateinit var sheetBackdrop: FrameLayout
    private lateinit var sheetListCol: LinearLayout
    private lateinit var sheetEmptyText: TextView
    private lateinit var privateCheckBox: CheckBox

    private val mainHandler = Handler(Looper.getMainLooper())
    private val captured = CopyOnWriteArrayList<SniffedMediaCandidate>()
    private val seenUrls = Collections.synchronizedSet(HashSet<String>())
    private var currentTitle = "Web Browser"
    private var currentPageUrl = DEFAULT_HOME_URL
    private var currentThumbUrl = ""
    private var isDark = false
    private var bgCard = 0
    private var softColor = 0
    private var borderColor = 0
    private var inkColor = 0
    private var mutedColor = 0
    private var privateMode = false
    private var hasVaultPin = false
    private var pendingDownloadAction: (() -> Unit)? = null

    private val periodicDomScan = object : Runnable {
        override fun run() {
            if (!isFinishing && ::webView.isInitialized) {
                runDomScan()
                mainHandler.postDelayed(this, 3_500L)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        prefs = NativePrefsStore.load(this)
        hasVaultPin = PrivateVaultHelper.getStatus(this)["hasPin"] == true
        setupPalette()
        buildUi()
        val initialRaw = intent?.getStringExtra(EXTRA_INITIAL_URL).orEmpty().trim()
        val startUrl = UniversalExtractor.normalizePublicUrl(initialRaw) ?: DEFAULT_HOME_URL
        loadPage(startUrl)
        mainHandler.postDelayed(periodicDomScan, 3_500L)
    }

    override fun onBackPressed() {
        if (::sheetBackdrop.isInitialized && sheetBackdrop.visibility == View.VISIBLE) {
            sheetBackdrop.visibility = View.GONE
            return
        }
        if (::webView.isInitialized && webView.canGoBack()) {
            webView.goBack()
            return
        }
        super.onBackPressed()
    }

    override fun onDestroy() {
        mainHandler.removeCallbacks(periodicDomScan)
        if (::webView.isInitialized) {
            runCatching {
                webView.stopLoading()
                webView.loadUrl("about:blank")
                webView.destroy()
            }
        }
        super.onDestroy()
    }

    private fun setupPalette() {
        val night = resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        isDark = night == Configuration.UI_MODE_NIGHT_YES
        if (isDark) {
            bgCard = Color.parseColor("#111115")
            softColor = Color.parseColor("#1C1C22")
            borderColor = Color.parseColor("#2E2E38")
            inkColor = Color.parseColor("#F9FAFB")
            mutedColor = Color.parseColor("#9CA3AF")
        } else {
            bgCard = Color.parseColor("#FFFFFF")
            softColor = Color.parseColor("#F4F4F6")
            borderColor = Color.parseColor("#E4E4E7")
            inkColor = Color.parseColor("#09090B")
            mutedColor = Color.parseColor("#64646D")
        }
    }

    private fun dp(v: Int): Int = TypedValue.applyDimension(
        TypedValue.COMPLEX_UNIT_DIP,
        v.toFloat(),
        resources.displayMetrics,
    ).toInt()

    @SuppressLint("SetJavaScriptEnabled")
    private fun buildUi() {
        val root = FrameLayout(this).apply {
            fitsSystemWindows = true
            setBackgroundColor(bgCard)
        }

        val mainCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }

        // Top Browser Bar
        val topBar = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(dp(8), dp(8), dp(8), dp(8))
            setBackgroundColor(bgCard)
        }

        val closeBtn = TextView(this).apply {
            text = "✕"
            textSize = 18f
            setTextColor(inkColor)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            setOnClickListener { finish() }
        }
        val backBtn = TextView(this).apply {
            text = "←"
            textSize = 19f
            setTextColor(inkColor)
            setPadding(dp(8), dp(6), dp(8), dp(6))
            setOnClickListener {
                if (webView.canGoBack()) webView.goBack() else finish()
            }
        }
        urlInput = EditText(this).apply {
            hint = "Enter website URL or search..."
            setTextColor(inkColor)
            setHintTextColor(mutedColor)
            textSize = 13.5f
            isSingleLine = true
            imeOptions = EditorInfo.IME_ACTION_GO
            setPadding(dp(12), dp(8), dp(12), dp(8))
            background = GradientDrawable().apply {
                setColor(softColor)
                cornerRadius = dp(10).toFloat()
                setStroke(dp(1), borderColor)
            }
            setOnEditorActionListener { _, actionId, _ ->
                if (actionId == EditorInfo.IME_ACTION_GO || actionId == EditorInfo.IME_ACTION_DONE) {
                    navigateFromInput(text.toString())
                    true
                } else {
                    false
                }
            }
        }
        val reloadBtn = TextView(this).apply {
            text = "↻"
            textSize = 20f
            setTextColor(inkColor)
            setPadding(dp(10), dp(6), dp(10), dp(6))
            setOnClickListener { webView.reload() }
        }

        topBar.addView(closeBtn)
        topBar.addView(backBtn)
        topBar.addView(
            urlInput,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                leftMargin = dp(4)
                rightMargin = dp(4)
            },
        )
        topBar.addView(reloadBtn)
        mainCol.addView(topBar)

        progressBar = ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal).apply {
            max = 100
            visibility = View.GONE
        }
        mainCol.addView(
            progressBar,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(3)),
        )

        webView = WebView(this).apply {
            settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = true
                mediaPlaybackRequiresUserGesture = false
                useWideViewPort = true
                loadWithOverviewMode = true
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                userAgentString = WebViewSniffer.DESKTOP_CHROME_UA
            }
            CookieManager.getInstance().setAcceptCookie(true)
            CookieManager.getInstance().setAcceptThirdPartyCookies(this, true)

            webChromeClient = object : WebChromeClient() {
                override fun onProgressChanged(view: WebView?, newProgress: Int) {
                    progressBar.progress = newProgress
                    progressBar.visibility = if (newProgress in 1..99) View.VISIBLE else View.GONE
                }

                override fun onReceivedTitle(view: WebView?, title: String?) {
                    if (!title.isNullOrBlank()) currentTitle = title.trim()
                }
            }

            webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(
                    view: WebView?,
                    request: WebResourceRequest?,
                ): Boolean {
                    val next = request?.url?.toString() ?: return true
                    val upgraded = if (next.startsWith("http://", ignoreCase = true)) {
                        "https://${next.substring(7)}"
                    } else {
                        next
                    }
                    if (!SocialMediaExtractor.isSafePublicHttpsUrl(upgraded)) {
                        return true
                    }
                    if (upgraded != next) {
                        view?.loadUrl(upgraded)
                        return true
                    }
                    return false
                }

                override fun shouldInterceptRequest(
                    view: WebView?,
                    request: WebResourceRequest?,
                ): WebResourceResponse? {
                    val u = request?.url?.toString() ?: return null
                    if (!SocialMediaExtractor.isSafePublicHttpsUrl(u)) {
                        return WebResourceResponse("text/plain", "utf-8", null)
                    }
                    val ref = request.requestHeaders?.get("Referer") ?: currentPageUrl
                    captureCandidate(
                        rawUrl = u,
                        mimeHint = null,
                        fileNameHint = null,
                        bytesHint = 0L,
                        referer = ref,
                        allowDocs = false,
                    )
                    return null
                }

                override fun onPageFinished(view: WebView?, url: String?) {
                    if (!url.isNullOrBlank()) {
                        currentPageUrl = url
                        urlInput.setText(url)
                    }
                    runDomScan()
                }
            }

            setDownloadListener { url, _, contentDisposition, mimetype, contentLength ->
                val dispName = UniversalExtractor.parseContentDispositionFileName(contentDisposition)
                val added = captureCandidate(
                    rawUrl = url,
                    mimeHint = mimetype,
                    fileNameHint = dispName.ifBlank { null },
                    bytesHint = contentLength.coerceAtLeast(0L),
                    referer = currentPageUrl,
                    allowDocs = true,
                    forceAcceptFile = true,
                )
                if (added != null) {
                    openCapturedSheet()
                } else {
                    Toast.makeText(
                        this@SnifferBrowserActivity,
                        "Unsupported or unsafe download URL",
                        Toast.LENGTH_SHORT,
                    ).show()
                }
            }
        }
        mainCol.addView(
            webView,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f),
        )
        root.addView(mainCol)

        // Floating Capture Pill
        capturePill = Button(this).apply {
            text = "⬇ Download Media (0)"
            isAllCaps = false
            textSize = 13.5f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(if (isDark) Color.parseColor("#09090B") else Color.WHITE)
            setPadding(dp(16), dp(10), dp(16), dp(10))
            background = GradientDrawable().apply {
                setColor(inkColor)
                cornerRadius = dp(24).toFloat()
            }
            elevation = dp(6).toFloat()
            setOnClickListener { openCapturedSheet() }
        }
        root.addView(
            capturePill,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                gravity = Gravity.BOTTOM or Gravity.END
                bottomMargin = dp(20)
                rightMargin = dp(16)
            },
        )

        // Bottom Sheet Overlay for Detected Resources
        sheetBackdrop = FrameLayout(this).apply {
            visibility = View.GONE
            setBackgroundColor(Color.argb(150, 0, 0, 0))
            setOnClickListener { visibility = View.GONE }
        }
        val sheetCard = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            isClickable = true
            isFocusable = true
            setPadding(dp(16), dp(14), dp(16), dp(18))
            background = GradientDrawable().apply {
                setColor(bgCard)
                cornerRadii = floatArrayOf(
                    dp(20).toFloat(), dp(20).toFloat(),
                    dp(20).toFloat(), dp(20).toFloat(),
                    0f, 0f, 0f, 0f,
                )
                setStroke(dp(1), borderColor)
            }
        }
        val sheetHeader = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
        }
        val sheetTitle = TextView(this).apply {
            text = "Captured Media & Files"
            textSize = 16f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(inkColor)
        }
        val sheetClose = TextView(this).apply {
            text = "Close"
            textSize = 13.5f
            setTextColor(mutedColor)
            setPadding(dp(12), dp(4), dp(4), dp(4))
            setOnClickListener { sheetBackdrop.visibility = View.GONE }
        }
        sheetHeader.addView(
            sheetTitle,
            LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f),
        )
        sheetHeader.addView(sheetClose)
        sheetCard.addView(sheetHeader)

        privateCheckBox = CheckBox(this).apply {
            text = "🔒 Save to PIN-Locked Private Folder"
            setTextColor(inkColor)
            textSize = 13f
            visibility = if (hasVaultPin) View.VISIBLE else View.GONE
            setOnCheckedChangeListener { _, checked -> privateMode = checked }
        }
        sheetCard.addView(privateCheckBox)

        sheetEmptyText = TextView(this).apply {
            text = "Play a video, audio track, or tap a Download link on the page — YT Flow will automatically capture it here."
            setTextColor(mutedColor)
            textSize = 13f
            setPadding(0, dp(16), 0, dp(16))
        }
        sheetCard.addView(sheetEmptyText)

        val scroll = ScrollView(this)
        sheetListCol = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
        }
        scroll.addView(sheetListCol)
        sheetCard.addView(
            scroll,
            LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(280)),
        )

        sheetBackdrop.addView(
            sheetCard,
            FrameLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT,
            ).apply {
                gravity = Gravity.BOTTOM
            },
        )
        root.addView(sheetBackdrop)

        setContentView(root)
    }

    private fun navigateFromInput(rawInput: String) {
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) return
        val normalized = UniversalExtractor.normalizePublicUrl(trimmed)
        if (normalized != null) {
            loadPage(normalized)
        } else {
            val encoded = URLEncoder.encode(trimmed, "UTF-8")
            loadPage("https://www.google.com/search?q=$encoded")
        }
    }

    private fun loadPage(url: String) {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) {
            Toast.makeText(this, "Only public HTTPS links are allowed", Toast.LENGTH_SHORT).show()
            return
        }
        currentPageUrl = url
        urlInput.setText(url)
        webView.loadUrl(url)
    }

    private fun runDomScan() {
        webView.evaluateJavascript(WebViewSniffer.DOM_SCAN_JS) { raw ->
            try {
                val cleaned = raw
                    ?.trim()
                    ?.removeSurrounding("\"")
                    ?.replace("\\\"", "\"")
                    ?.replace("\\\\", "\\")
                    ?: return@evaluateJavascript
                val obj = JSONObject(cleaned)
                val t = obj.optString("title").trim()
                if (t.isNotBlank()) currentTitle = t
                val og = obj.optString("ogImage").trim()
                if (og.startsWith("https://")) currentThumbUrl = og
                val arr = obj.optJSONArray("media") ?: JSONArray()
                for (i in 0 until arr.length()) {
                    val m = arr.optJSONObject(i) ?: continue
                    val u = m.optString("url")
                    val kind = m.optString("kind")
                    val mime = if (kind == "audio") "audio/mpeg" else "video/mp4"
                    captureCandidate(
                        rawUrl = u,
                        mimeHint = mime,
                        fileNameHint = null,
                        bytesHint = 0L,
                        referer = currentPageUrl,
                        allowDocs = true,
                    )
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun captureCandidate(
        rawUrl: String,
        mimeHint: String?,
        fileNameHint: String?,
        bytesHint: Long,
        referer: String,
        allowDocs: Boolean,
        forceAcceptFile: Boolean = false,
    ): SniffedMediaCandidate? {
        val normUrl = rawUrl.trim().let {
            if (it.startsWith("http://", ignoreCase = true)) "https://${it.substring(7)}" else it
        }
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(normUrl)) return null
        var classified = WebViewSniffer.classifyUrl(
            rawUrl = normUrl,
            contentTypeHint = mimeHint,
            allowImages = forceAcceptFile,
            allowDocs = allowDocs,
        )
        if (classified == null && forceAcceptFile) {
            val ext = fileNameHint?.substringAfterLast('.', "")
                ?.takeIf { it.isNotBlank() }
                ?: WebViewSniffer.mimeToExt(mimeHint.orEmpty()).ifBlank { "bin" }
            classified = Pair(SniffMediaKind.FILE, ext.uppercase().ifBlank { "FILE" })
        }
        classified ?: return null
        if (!seenUrls.add(normUrl)) {
            return captured.firstOrNull { it.url == normUrl }
        }

        val fmt = classified.second
        val mime = mimeHint?.takeIf { it.isNotBlank() }
            ?: WebViewSniffer.defaultMimeForFormat(fmt, classified.first)
        val title = fileNameHint?.substringBeforeLast('.', fileNameHint)?.trim()
            ?.takeIf { it.isNotBlank() }
            ?: WebViewSniffer.deriveTitleFromUrl(normUrl, currentTitle.ifBlank { "Web Download" })
        val fName = fileNameHint?.takeIf { it.isNotBlank() } ?: "$title.${fmt.lowercase()}"
        val cookie = runCatching { CookieManager.getInstance().getCookie(normUrl).orEmpty() }.getOrDefault("")

        val candidate = SniffedMediaCandidate(
            url = normUrl,
            mediaKind = classified.first,
            format = fmt,
            mimeType = mime,
            title = title,
            fileName = fName,
            contentLength = bytesHint,
            referer = referer,
            userAgent = WebViewSniffer.DESKTOP_CHROME_UA,
            cookie = cookie,
        )
        captured.add(0, candidate)
        mainHandler.post {
            capturePill.text = "⬇ Download Media (${captured.size})"
            if (sheetBackdrop.visibility == View.VISIBLE) {
                populateCapturedSheet()
            }
        }
        return candidate
    }

    private fun openCapturedSheet() {
        runDomScan()
        populateCapturedSheet()
        sheetBackdrop.visibility = View.VISIBLE
    }

    private fun populateCapturedSheet() {
        sheetListCol.removeAllViews()
        if (captured.isEmpty()) {
            sheetEmptyText.visibility = View.VISIBLE
            return
        }
        sheetEmptyText.visibility = View.GONE

        for (item in captured) {
            val row = LinearLayout(this).apply {
                orientation = LinearLayout.HORIZONTAL
                gravity = Gravity.CENTER_VERTICAL
                setPadding(dp(10), dp(10), dp(10), dp(10))
                background = GradientDrawable().apply {
                    setColor(softColor)
                    cornerRadius = dp(12).toFloat()
                    setStroke(dp(1), borderColor)
                }
            }
            val metaCol = LinearLayout(this).apply {
                orientation = LinearLayout.VERTICAL
            }
            val badge = when (item.mediaKind) {
                SniffMediaKind.HLS -> "HLS VIDEO"
                SniffMediaKind.VIDEO -> "VIDEO"
                SniffMediaKind.AUDIO -> "AUDIO"
                SniffMediaKind.IMAGE -> "PHOTO"
                SniffMediaKind.FILE -> "FILE"
            }
            val titleTv = TextView(this).apply {
                text = item.title
                setTextColor(inkColor)
                textSize = 13.5f
                typeface = Typeface.DEFAULT_BOLD
                maxLines = 1
                ellipsize = TextUtils.TruncateAt.END
            }
            val sizePart = if (item.contentLength > 0L) {
                " • ${formatBytes(item.contentLength)}"
            } else {
                ""
            }
            val subTv = TextView(this).apply {
                text = "$badge • ${item.format}$sizePart"
                setTextColor(mutedColor)
                textSize = 11.5f
                maxLines = 1
            }
            metaCol.addView(titleTv)
            metaCol.addView(subTv)

            val dlBtn = Button(this).apply {
                text = "Download"
                isAllCaps = false
                textSize = 12.5f
                typeface = Typeface.DEFAULT_BOLD
                setTextColor(if (isDark) Color.parseColor("#09090B") else Color.WHITE)
                background = GradientDrawable().apply {
                    setColor(inkColor)
                    cornerRadius = dp(10).toFloat()
                }
                setPadding(dp(12), dp(6), dp(12), dp(6))
                setOnClickListener {
                    ensurePermissionsThen { enqueueCapturedItem(item) }
                }
            }

            row.addView(
                metaCol,
                LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply {
                    rightMargin = dp(8)
                },
            )
            row.addView(dlBtn)
            sheetListCol.addView(
                row,
                LinearLayout.LayoutParams(
                    ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT,
                ).apply { bottomMargin = dp(8) },
            )
        }
    }

    private fun enqueueCapturedItem(item: SniffedMediaCandidate) {
        val isPrivate = privateMode && hasVaultPin
        val id = UUID.randomUUID().toString()
        val now = System.currentTimeMillis()
        val host = runCatching { Uri.parse(currentPageUrl).host?.removePrefix("www.") ?: "Web" }
            .getOrDefault("Web")
        val mediaKindStr = when (item.mediaKind) {
            SniffMediaKind.VIDEO, SniffMediaKind.HLS -> "video"
            SniffMediaKind.AUDIO -> "audio"
            SniffMediaKind.IMAGE -> "image"
            SniffMediaKind.FILE -> "file"
        }
        val headersJson = JSONObject().apply {
            if (item.userAgent.isNotBlank()) put("User-Agent", item.userAgent)
            if (item.referer.isNotBlank()) put("Referer", item.referer)
            if (item.cookie.isNotBlank()) put("Cookie", item.cookie)
        }.toString()

        val spec = DownloadTaskSpec(
            id = id,
            title = item.title,
            uploader = host,
            pageUrl = currentPageUrl,
            thumbnailUrl = currentThumbUrl,
            mediaKind = mediaKindStr,
            format = item.format,
            qualityLabel = if (item.mediaKind == SniffMediaKind.HLS) "HLS Stream" else item.format,
            resolution = if (mediaKindStr == "video") 720 else 0,
            bitrateKbps = if (mediaKindStr == "audio") 192 else 0,
            videoUrl = if (mediaKindStr == "audio") "" else item.url,
            audioUrl = if (mediaKindStr == "audio") item.url else "",
            needsMuxing = false,
            needsTranscode = false,
            videoItag = if (item.mediaKind == SniffMediaKind.HLS) -2 else -1,
            audioItag = -1,
            expectedBytes = item.contentLength,
            locationMode = if (isPrivate) "private_vault" else prefs.locationMode,
            wifiOnly = prefs.wifiOnly,
            notificationsEnabled = prefs.notificationsEnabled,
            isPrivate = isPrivate,
            requestHeadersJson = headersJson,
        )
        ShareDbHelper.getInstance(this).insertQueuedTask(spec, item.mimeType, now)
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
                "mimeType" to item.mimeType,
                "createdAtMs" to now,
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
            putExtra(DownloadForegroundService.EXTRA_IS_PRIVATE, spec.isPrivate)
            putExtra(DownloadForegroundService.EXTRA_REQUEST_HEADERS_JSON, spec.requestHeadersJson)
        }
        ContextCompat.startForegroundService(this, svc)

        sheetBackdrop.visibility = View.GONE
        Toast.makeText(
            this,
            if (isPrivate) "Downloading privately into Private Folder..." else "Download started in YT Flow",
            Toast.LENGTH_SHORT,
        ).show()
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
            pendingDownloadAction = onReady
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
            val act = pendingDownloadAction
            pendingDownloadAction = null
            act?.invoke()
        }
    }

    private fun formatBytes(bytes: Long): String {
        if (bytes <= 0) return ""
        return when {
            bytes < 1024 * 1024 -> "${bytes / 1024} KB"
            bytes < 1024L * 1024L * 1024L -> "%.1f MB".format(bytes / (1024.0 * 1024.0))
            else -> "%.2f GB".format(bytes / (1024.0 * 1024.0 * 1024.0))
        }
    }
}
