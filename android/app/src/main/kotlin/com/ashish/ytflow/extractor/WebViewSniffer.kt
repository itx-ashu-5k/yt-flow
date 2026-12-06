package com.ashish.ytflow.extractor

import android.annotation.SuppressLint
import android.content.Context
import android.os.Handler
import android.os.Looper
import android.webkit.CookieManager
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

enum class SniffMediaKind {
    VIDEO,
    HLS,
    AUDIO,
    IMAGE,
    FILE,
}

data class SniffedMediaCandidate(
    val url: String,
    val mediaKind: SniffMediaKind,
    val format: String,
    val mimeType: String,
    val title: String,
    val fileName: String,
    val contentLength: Long = 0L,
    val referer: String = "",
    val userAgent: String = "",
    val cookie: String = "",
)

data class WebViewSniffResult(
    val pageTitle: String,
    val finalUrl: String,
    val thumbnailUrl: String,
    val items: List<SniffedMediaCandidate>,
)

/**
 * Shared WebView media sniffer used by both:
 * 1) Background headless page extraction fallback (Option 2)
 * 2) Interactive in-app SnifferBrowserActivity (Option 3)
 */
object WebViewSniffer {
    const val DESKTOP_CHROME_UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36"

    private val TRACKER_HOSTS = setOf(
        "doubleclick.net",
        "googlesyndication.com",
        "google-analytics.com",
        "googletagmanager.com",
        "facebook.net",
        "scorecardresearch.com",
        "quantserve.com",
        "adservice.google.com",
        "criteo.com",
        "outbrain.com",
        "taboola.com",
    )

    private val VIDEO_EXTS = setOf("mp4", "m4v", "webm", "mov", "mkv", "avi", "3gp")
    private val HLS_EXTS = setOf("m3u8")
    private val AUDIO_EXTS = setOf("mp3", "m4a", "aac", "ogg", "opus", "wav", "flac")
    private val IMAGE_EXTS = setOf("jpg", "jpeg", "png", "webp", "gif", "heic")
    private val DOC_EXTS = setOf(
        "pdf", "zip", "rar", "7z", "tar", "gz", "apk",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx",
        "txt", "csv", "json", "epub",
    )

    val DOM_SCAN_JS = """
        (function() {
          try {
            var out = {
              title: document.title || '',
              ogImage: '',
              media: []
            };
            var ogImg = document.querySelector('meta[property="og:image"], meta[name="twitter:image"]');
            if (ogImg && ogImg.content) out.ogImage = ogImg.content;
            var metaVideos = document.querySelectorAll('meta[property="og:video"], meta[property="og:video:url"], meta[property="og:video:secure_url"], meta[name="twitter:player:stream"]');
            metaVideos.forEach(function(m) {
              if (m && m.content) out.media.push({kind:'video', url: m.content, title: document.title || ''});
            });
            document.querySelectorAll('video, video source').forEach(function(el) {
              var s = el.currentSrc || el.src || el.getAttribute('src') || el.getAttribute('data-src');
              if (s && s.indexOf('blob:') !== 0) {
                out.media.push({kind:'video', url: s, title: document.title || ''});
              }
            });
            document.querySelectorAll('audio, audio source').forEach(function(el) {
              var s = el.currentSrc || el.src || el.getAttribute('src') || el.getAttribute('data-src');
              if (s && s.indexOf('blob:') !== 0) {
                out.media.push({kind:'audio', url: s, title: document.title || ''});
              }
            });
            return JSON.stringify(out);
          } catch (e) {
            return '{}';
          }
        })();
    """.trimIndent()

    fun isTrackerOrNoiseUrl(url: String): Boolean {
        return try {
            val host = URI(url).host?.lowercase()?.trimEnd('.') ?: return true
            if (TRACKER_HOSTS.any { host == it || host.endsWith(".$it") }) return true
            val lower = url.lowercase()
            // Skip tiny HLS/DASH chunk segments from cluttering media picker
            if (Regex("\\.(ts|m4s|key)(\\?|#|$)").containsMatchIn(lower) ||
                lower.contains("segment_") ||
                lower.contains("chunk_")
            ) {
                return true
            }
            if (lower.contains("favicon") ||
                lower.contains("sprite") ||
                lower.contains("emoji") ||
                lower.contains("/pixel") ||
                lower.contains("1x1.")
            ) {
                return true
            }
            false
        } catch (_: Exception) {
            true
        }
    }

    fun extractExtensionFromUrl(url: String): String {
        return try {
            val path = URI(url).path ?: ""
            val seg = path.substringAfterLast('/', "")
            val ext = seg.substringAfterLast('.', "").lowercase().trim()
            if (ext.length in 2..6 && ext.all { it.isLetterOrDigit() }) ext else ""
        } catch (_: Exception) {
            ""
        }
    }

    fun classifyUrl(
        rawUrl: String,
        contentTypeHint: String? = null,
        allowImages: Boolean = false,
        allowDocs: Boolean = true,
    ): Pair<SniffMediaKind, String>? {
        val url = rawUrl.trim()
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) return null
        if (isTrackerOrNoiseUrl(url)) return null

        val mime = contentTypeHint?.substringBefore(';')?.trim()?.lowercase() ?: ""
        val ext = extractExtensionFromUrl(url)

        return when {
            ext in HLS_EXTS || mime.contains("mpegurl") -> Pair(SniffMediaKind.HLS, "MP4")
            ext in VIDEO_EXTS || mime.startsWith("video/") -> {
                val fmt = when {
                    ext.isNotBlank() -> ext.uppercase()
                    mime.contains("webm") -> "WEBM"
                    mime.contains("x-matroska") -> "MKV"
                    else -> "MP4"
                }
                Pair(SniffMediaKind.VIDEO, fmt)
            }
            ext in AUDIO_EXTS || mime.startsWith("audio/") -> {
                val fmt = when {
                    ext.isNotBlank() -> ext.uppercase()
                    mime.contains("mpeg") -> "MP3"
                    mime.contains("mp4") -> "M4A"
                    mime.contains("ogg") -> "OGG"
                    mime.contains("webm") -> "OPUS"
                    else -> "MP3"
                }
                Pair(SniffMediaKind.AUDIO, fmt)
            }
            allowDocs && (ext in DOC_EXTS || isDownloadableDocumentMime(mime)) -> {
                val fmt = ext.ifBlank { mimeToExt(mime) }.uppercase().ifBlank { "FILE" }
                Pair(SniffMediaKind.FILE, fmt)
            }
            allowImages && (ext in IMAGE_EXTS || mime.startsWith("image/")) -> {
                val fmt = when {
                    ext == "jpeg" || mime == "image/jpeg" -> "JPG"
                    ext.isNotBlank() -> ext.uppercase()
                    mime == "image/png" -> "PNG"
                    mime == "image/webp" -> "WEBP"
                    else -> "JPG"
                }
                Pair(SniffMediaKind.IMAGE, fmt)
            }
            else -> null
        }
    }

    fun isDownloadableDocumentMime(mime: String): Boolean {
        if (mime.isBlank()) return false
        return mime == "application/pdf" ||
            mime == "application/zip" ||
            mime == "application/x-zip-compressed" ||
            mime == "application/x-rar-compressed" ||
            mime == "application/vnd.rar" ||
            mime == "application/x-7z-compressed" ||
            mime == "application/vnd.android.package-archive" ||
            mime == "application/octet-stream" ||
            mime == "application/msword" ||
            mime.startsWith("application/vnd.openxmlformats-officedocument") ||
            mime == "application/epub+zip"
    }

    fun mimeToExt(mimeRaw: String): String {
        val mime = mimeRaw.substringBefore(';').trim().lowercase()
        return when (mime) {
            "video/mp4" -> "mp4"
            "video/webm" -> "webm"
            "video/x-matroska" -> "mkv"
            "video/quicktime" -> "mov"
            "audio/mpeg" -> "mp3"
            "audio/mp4", "audio/x-m4a", "audio/aac" -> "m4a"
            "audio/ogg", "application/ogg" -> "ogg"
            "audio/webm" -> "webm"
            "audio/flac" -> "flac"
            "audio/wav", "audio/x-wav" -> "wav"
            "image/jpeg" -> "jpg"
            "image/png" -> "png"
            "image/webp" -> "webp"
            "image/gif" -> "gif"
            "application/pdf" -> "pdf"
            "application/zip", "application/x-zip-compressed" -> "zip"
            "application/vnd.rar", "application/x-rar-compressed" -> "rar"
            "application/x-7z-compressed" -> "7z"
            "application/vnd.android.package-archive" -> "apk"
            "application/msword" -> "doc"
            "application/vnd.openxmlformats-officedocument.wordprocessingml.document" -> "docx"
            "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet" -> "xlsx"
            "text/plain" -> "txt"
            "text/csv" -> "csv"
            else -> ""
        }
    }

    fun defaultMimeForFormat(format: String, kind: SniffMediaKind): String {
        val upper = format.uppercase()
        return when (upper) {
            "MP4", "M4V" -> "video/mp4"
            "WEBM" -> if (kind == SniffMediaKind.AUDIO) "audio/webm" else "video/webm"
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
            else -> when (kind) {
                SniffMediaKind.VIDEO, SniffMediaKind.HLS -> "video/mp4"
                SniffMediaKind.AUDIO -> "audio/mpeg"
                SniffMediaKind.IMAGE -> "image/jpeg"
                SniffMediaKind.FILE -> "application/octet-stream"
            }
        }
    }

    fun deriveTitleFromUrl(url: String, fallback: String): String {
        return try {
            val seg = URI(url).path?.substringAfterLast('/', "")?.trim().orEmpty()
            val decoded = java.net.URLDecoder.decode(seg, "UTF-8")
            val base = decoded.substringBeforeLast('.', decoded).replace('_', ' ').replace('-', ' ').trim()
            if (base.length >= 3 && !base.all { it.isDigit() }) {
                base.take(72)
            } else {
                fallback
            }
        } catch (_: Exception) {
            fallback
        }
    }

    /**
     * Background headless WebView sniffer (Option 2 fallback when static HTML has no media links).
     */
    @SuppressLint("SetJavaScriptEnabled")
    fun sniffPageHeadless(
        context: Context,
        targetUrl: String,
        timeoutMs: Long = 7_500L,
    ): WebViewSniffResult {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(targetUrl)) {
            return WebViewSniffResult("", targetUrl, "", emptyList())
        }
        if (Looper.myLooper() == Looper.getMainLooper()) {
            // Never deadlock main thread if mistakenly invoked there
            return WebViewSniffResult("", targetUrl, "", emptyList())
        }

        val handler = Handler(Looper.getMainLooper())
        val doneLatch = CountDownLatch(1)
        val settled = AtomicBoolean(false)
        val candidates = CopyOnWriteArrayList<SniffedMediaCandidate>()
        val seenUrls = java.util.Collections.synchronizedSet(HashSet<String>())
        var capturedTitle = ""
        var capturedThumb = ""
        var finalPageUrl = targetUrl
        var webViewRef: WebView? = null

        fun addCandidate(rawUrl: String, mimeHint: String?, reqReferer: String?) {
            val normalized = rawUrl.trim().let {
                if (it.startsWith("http://", ignoreCase = true)) "https://${it.substring(7)}" else it
            }
            val classified = classifyUrl(
                rawUrl = normalized,
                contentTypeHint = mimeHint,
                allowImages = false,
                allowDocs = true,
            ) ?: return
            if (!seenUrls.add(normalized)) return

            val cookieStr = runCatching {
                CookieManager.getInstance().getCookie(normalized).orEmpty()
            }.getOrDefault("")
            val fmt = classified.second
            val mime = mimeHint?.takeIf { it.isNotBlank() }
                ?: defaultMimeForFormat(fmt, classified.first)
            val fallbackTitle = capturedTitle.ifBlank { "Web Media" }
            val fileTitle = deriveTitleFromUrl(normalized, fallbackTitle)

            candidates.add(
                SniffedMediaCandidate(
                    url = normalized,
                    mediaKind = classified.first,
                    format = fmt,
                    mimeType = mime,
                    title = fileTitle,
                    fileName = "$fileTitle.${fmt.lowercase()}",
                    referer = reqReferer?.takeIf { it.isNotBlank() } ?: finalPageUrl,
                    userAgent = DESKTOP_CHROME_UA,
                    cookie = cookieStr,
                ),
            )
            // Once a playable video or HLS is found, settle shortly after to catch paired qualities
            if ((classified.first == SniffMediaKind.VIDEO || classified.first == SniffMediaKind.HLS) &&
                settled.compareAndSet(false, true)
            ) {
                handler.postDelayed({ doneLatch.countDown() }, 1_800L)
            }
        }

        handler.post {
            try {
                val wv = WebView(context.applicationContext)
                webViewRef = wv
                wv.settings.apply {
                    javaScriptEnabled = true
                    domStorageEnabled = true
                    mediaPlaybackRequiresUserGesture = false
                    allowFileAccess = false
                    allowContentAccess = false
                    mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                    userAgentString = DESKTOP_CHROME_UA
                    loadsImagesAutomatically = false
                }
                CookieManager.getInstance().setAcceptCookie(true)
                wv.webChromeClient = object : WebChromeClient() {
                    override fun onReceivedTitle(view: WebView?, title: String?) {
                        if (!title.isNullOrBlank()) capturedTitle = title.trim()
                    }
                }
                wv.webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): Boolean {
                        val next = request?.url?.toString() ?: return true
                        return !SocialMediaExtractor.isSafePublicHttpsUrl(next)
                    }

                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val url = request?.url?.toString() ?: return null
                        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) {
                            return WebResourceResponse("text/plain", "utf-8", null)
                        }
                        val ref = request.requestHeaders?.get("Referer")
                        addCandidate(url, null, ref)
                        return null
                    }

                    override fun onPageFinished(view: WebView?, url: String?) {
                        if (!url.isNullOrBlank()) finalPageUrl = url
                        view?.evaluateJavascript(DOM_SCAN_JS) { jsonRaw ->
                            try {
                                val cleaned = jsonRaw
                                    ?.trim()
                                    ?.removeSurrounding("\"")
                                    ?.replace("\\\"", "\"")
                                    ?.replace("\\\\", "\\")
                                    ?: "{}"
                                val obj = JSONObject(cleaned)
                                val t = obj.optString("title").trim()
                                if (t.isNotBlank()) capturedTitle = t
                                val og = obj.optString("ogImage").trim()
                                if (og.startsWith("https://")) capturedThumb = og
                                val arr = obj.optJSONArray("media") ?: JSONArray()
                                for (i in 0 until arr.length()) {
                                    val m = arr.optJSONObject(i) ?: continue
                                    val u = m.optString("url")
                                    val kindHint = m.optString("kind")
                                    val mime = if (kindHint == "audio") "audio/mpeg" else "video/mp4"
                                    addCandidate(u, mime, finalPageUrl)
                                }
                            } catch (_: Exception) {
                            }
                            if (candidates.isNotEmpty() && settled.compareAndSet(false, true)) {
                                handler.postDelayed({ doneLatch.countDown() }, 1_200L)
                            }
                        }
                    }
                }
                wv.loadUrl(targetUrl)
            } catch (_: Exception) {
                doneLatch.countDown()
            }
        }

        try {
            doneLatch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } finally {
            handler.post {
                runCatching {
                    webViewRef?.stopLoading()
                    webViewRef?.loadUrl("about:blank")
                    webViewRef?.removeAllViews()
                    webViewRef?.destroy()
                }
                webViewRef = null
            }
        }

        return WebViewSniffResult(
            pageTitle = capturedTitle,
            finalUrl = finalPageUrl,
            thumbnailUrl = capturedThumb,
            items = candidates.toList(),
        )
    }
}
