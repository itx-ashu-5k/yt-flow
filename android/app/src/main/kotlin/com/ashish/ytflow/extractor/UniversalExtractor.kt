package com.ashish.ytflow.extractor

import android.content.Context
import com.ashish.ytflow.download.HlsDownloader
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.TimeUnit
import kotlin.math.abs

data class RemoteProbeInfo(
    val finalUrl: String,
    val contentType: String,
    val fileName: String,
    val contentLength: Long,
    val isHtml: Boolean,
)

data class ParsedHtmlMediaBundle(
    val title: String,
    val uploader: String,
    val thumbnailUrl: String,
    val videoUrls: List<String>,
    val hlsUrls: List<String>,
    val audioUrls: List<String>,
    val imageUrls: List<String>,
    val fileUrls: List<String>,
)

/**
 * Option 1 + Option 2 Universal Web Link Extractor:
 * 1) Direct file probing via HEAD / Range GET (MP4, MP3, JPG, PDF, ZIP, APK, M3U8, etc.)
 * 2) Dedicated platform extractors (X/Twitter, Reddit, Pinterest, Vimeo, Dailymotion)
 * 3) Static HTML scanner (<video>, <audio>, <source>, og:video, JSON-LD, direct links)
 * 4) Headless WebView network sniffer fallback for JavaScript-rendered pages
 */
object UniversalExtractor {
    private const val UA_CHROME =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"

    private val client: OkHttpClient by lazy {
        YoutubeDownloaderImpl.instance.apiClient.newBuilder()
            .connectTimeout(18, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }

    fun looksLikeGenericHostUrl(raw: String): Boolean {
        val trimmed = raw.trim()
        if (trimmed.isEmpty() || trimmed.contains(' ')) return false
        if (trimmed.startsWith("https://", ignoreCase = true) ||
            trimmed.startsWith("http://", ignoreCase = true) ||
            trimmed.startsWith("www.", ignoreCase = true)
        ) {
            return true
        }
        // Match bare domains like example.com/video.mp4 or pin.it/abc
        return Regex("^[A-Za-z0-9-]+(\\.[A-Za-z0-9-]+)+(:\\d+)?(/.*)?$")
            .matches(trimmed) &&
            !trimmed.endsWith(".mp4", ignoreCase = true) &&
            !trimmed.endsWith(".mp3", ignoreCase = true) &&
            trimmed.contains("/")
    }

    fun normalizePublicUrl(raw: String): String? {
        var trimmed = raw.trim().trimEnd('.', ',', ')', ']', '"', '\'')
        if (trimmed.isEmpty()) return null
        if (!trimmed.startsWith("https://", ignoreCase = true) &&
            !trimmed.startsWith("http://", ignoreCase = true)
        ) {
            val embedded = Regex("https?://[^\\s\"'<>]+", RegexOption.IGNORE_CASE)
                .find(trimmed)?.value?.trimEnd('.', ',', ')', ']', '"', '\'')
            if (!embedded.isNullOrBlank()) {
                trimmed = embedded
            } else if (looksLikeGenericHostUrl(trimmed)) {
                trimmed = "https://$trimmed"
            } else {
                return null
            }
        }
        if (trimmed.startsWith("http://", ignoreCase = true)) {
            trimmed = "https://${trimmed.substring(7)}"
        }
        return if (SocialMediaExtractor.isSafePublicHttpsUrl(trimmed)) trimmed else null
    }

    fun parseContentDispositionFileName(header: String?): String {
        if (header.isNullOrBlank()) return ""
        val utfMatch = Regex("filename\\*=UTF-8''([^;\\s]+)", RegexOption.IGNORE_CASE).find(header)
        if (utfMatch != null) {
            return runCatching {
                URLDecoder.decode(utfMatch.groupValues[1], StandardCharsets.UTF_8.name())
            }.getOrDefault(utfMatch.groupValues[1]).trim('"', '\'', ' ')
        }
        val plainMatch = Regex("filename=\"?([^\";]+)\"?", RegexOption.IGNORE_CASE).find(header)
        return plainMatch?.groupValues?.get(1)?.trim('"', '\'', ' ') ?: ""
    }

    fun parseContentRangeTotal(header: String?): Long {
        if (header.isNullOrBlank()) return 0L
        val m = Regex("bytes\\s+\\d+-\\d+/(\\d+)", RegexOption.IGNORE_CASE).find(header)
        return m?.groupValues?.get(1)?.toLongOrNull() ?: 0L
    }

    fun extractUniversal(rawUrl: String, context: Context? = null): Map<String, Any?> {
        val url = normalizePublicUrl(rawUrl)
            ?: throw IllegalArgumentException("Invalid or unsafe website link.")

        val host = URI(url).host?.lowercase()?.trimEnd('.') ?: ""

        // Step 1: Dedicated popular platforms
        when {
            isTwitterHost(host) -> {
                runCatching { extractTwitter(url) }.getOrNull()?.let { return it }
            }
            isRedditHost(host) -> {
                runCatching { extractReddit(url) }.getOrNull()?.let { return it }
            }
            isPinterestHost(host) -> {
                runCatching { extractPinterest(url) }.getOrNull()?.let { return it }
            }
            isVimeoHost(host) -> {
                runCatching { extractVimeo(url) }.getOrNull()?.let { return it }
            }
            isDailymotionHost(host) -> {
                runCatching { extractDailymotion(url) }.getOrNull()?.let { return it }
            }
        }

        // Step 2: Probe link directly (handles direct MP4/MP3/Photo/PDF/ZIP/APK/M3U8 or HTML webpage)
        val probe = probeRemoteUrl(url)
        if (probe != null && !probe.isHtml) {
            buildDirectResourceMap(probe, refererUrl = url)?.let { return it }
        }

        val effectiveUrl = probe?.finalUrl ?: url
        val headers = mapOf("User-Agent" to UA_CHROME, "Referer" to effectiveUrl)

        // Step 3: Static HTML media & file scan
        val html = fetchBoundedText(effectiveUrl, headers)
        if (!html.isNullOrBlank()) {
            val parsed = parseHtmlMedia(html, effectiveUrl)
            val fromHtml = buildMapFromParsedHtml(parsed, effectiveUrl, headers)
            if (fromHtml != null) return fromHtml
        }

        // Step 4: Headless WebView Sniffer fallback for JavaScript-heavy pages
        if (context != null) {
            val sniff = WebViewSniffer.sniffPageHeadless(context, effectiveUrl)
            val fromSniff = buildMapFromSniffResult(sniff, effectiveUrl)
            if (fromSniff != null) return fromSniff
        }

        throw IllegalStateException(
            "No downloadable files were detected automatically on this page. Tap 'Open in Browser' to play or trigger the download directly.",
        )
    }

    fun resolveFreshUrl(pageUrl: String, isAudioOnly: Boolean): Pair<String?, String?> {
        val res = runCatching { extractUniversal(pageUrl, null) }.getOrNull() ?: return Pair(null, null)
        if (isAudioOnly) {
            @Suppress("UNCHECKED_CAST")
            val audios = res["audioOptions"] as? List<Map<String, Any?>>
            return Pair(null, audios?.firstOrNull()?.get("audioUrl") as? String)
        }
        @Suppress("UNCHECKED_CAST")
        val videos = res["videoOptions"] as? List<Map<String, Any?>>
        val best = videos?.firstOrNull()
        return Pair(best?.get("videoUrl") as? String, best?.get("audioUrl") as? String)
    }

    private fun probeRemoteUrl(url: String): RemoteProbeInfo? {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) return null
        // Try HEAD first
        runCatching {
            val headReq = Request.Builder()
                .url(url)
                .head()
                .header("User-Agent", UA_CHROME)
                .build()
            client.newCall(headReq).execute().use { resp ->
                if (resp.isSuccessful) {
                    val finalUrl = resp.request.url.toString()
                    if (!SocialMediaExtractor.isSafePublicHttpsUrl(finalUrl)) return null
                    val ct = resp.header("Content-Type").orEmpty()
                    val disp = resp.header("Content-Disposition").orEmpty()
                    val len = resp.header("Content-Length")?.toLongOrNull() ?: 0L
                    val isHtml = ct.lowercase().contains("text/html") ||
                        ct.lowercase().contains("application/xhtml")
                    return RemoteProbeInfo(
                        finalUrl = finalUrl,
                        contentType = ct,
                        fileName = parseContentDispositionFileName(disp),
                        contentLength = len,
                        isHtml = isHtml,
                    )
                }
            }
        }

        // Fallback to GET with Range: bytes=0-0 (many CDNs reject HEAD)
        return runCatching {
            val getReq = Request.Builder()
                .url(url)
                .get()
                .header("User-Agent", UA_CHROME)
                .header("Range", "bytes=0-0")
                .build()
            client.newCall(getReq).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val finalUrl = resp.request.url.toString()
                if (!SocialMediaExtractor.isSafePublicHttpsUrl(finalUrl)) return@use null
                val ct = resp.header("Content-Type").orEmpty()
                val disp = resp.header("Content-Disposition").orEmpty()
                val lenFromRange = parseContentRangeTotal(resp.header("Content-Range"))
                val len = if (lenFromRange > 0L) {
                    lenFromRange
                } else {
                    resp.header("Content-Length")?.toLongOrNull()
                        ?: (resp.body?.contentLength() ?: 0L).coerceAtLeast(0L)
                }
                val isHtml = ct.lowercase().contains("text/html") ||
                    ct.lowercase().contains("application/xhtml")
                RemoteProbeInfo(
                    finalUrl = finalUrl,
                    contentType = ct,
                    fileName = parseContentDispositionFileName(disp),
                    contentLength = len,
                    isHtml = isHtml,
                )
            }
        }.getOrNull()
    }

    private fun buildDirectResourceMap(
        probe: RemoteProbeInfo,
        refererUrl: String,
    ): Map<String, Any?>? {
        val url = probe.finalUrl
        val ct = probe.contentType.substringBefore(';').trim().lowercase()
        val classified = WebViewSniffer.classifyUrl(
            rawUrl = url,
            contentTypeHint = ct,
            allowImages = true,
            allowDocs = true,
        )

        val headers = mapOf("User-Agent" to UA_CHROME, "Referer" to refererUrl)
        val rawName = probe.fileName.ifBlank {
            runCatching {
                URI(url).path?.substringAfterLast('/', "")?.trim().orEmpty()
            }.getOrDefault("")
        }
        val cleanTitle = rawName.substringBeforeLast('.', rawName)
            .replace('_', ' ')
            .replace('-', ' ')
            .trim()
            .ifBlank { WebViewSniffer.deriveTitleFromUrl(url, "Web Download") }
        val host = runCatching { URI(url).host?.removePrefix("www.") ?: "Web" }.getOrDefault("Web")
        val id = "web_${abs(url.hashCode())}"

        if (classified?.first == SniffMediaKind.HLS) {
            val variants = runCatching {
                HlsDownloader.inspectHlsVariants(client, url, headers)
            }.getOrDefault(emptyList())
            val videoOpts = if (variants.isNotEmpty()) {
                variants.map { v ->
                    mapOf(
                        "resolution" to v.height,
                        "qualityLabel" to "${v.qualityLabel} (HLS)",
                        "format" to "MP4",
                        "codec" to "h264 (HLS)",
                        "fps" to 30,
                        "bitrateBps" to v.bandwidthBps,
                        "estimatedBytes" to 0L,
                        "isEstimatedSize" to true,
                        "needsMuxing" to false,
                        "isHls" to true,
                        "videoUrl" to v.url,
                        "audioUrl" to "",
                        "videoItag" to -2,
                        "audioItag" to -1,
                        "videoSizeBytes" to 0L,
                        "requestHeaders" to headers,
                    )
                }
            } else {
                listOf(
                    mapOf(
                        "resolution" to 720,
                        "qualityLabel" to "HLS Stream",
                        "format" to "MP4",
                        "codec" to "hls",
                        "fps" to 30,
                        "bitrateBps" to 0,
                        "estimatedBytes" to 0L,
                        "isEstimatedSize" to true,
                        "needsMuxing" to false,
                        "isHls" to true,
                        "videoUrl" to url,
                        "audioUrl" to "",
                        "videoItag" to -2,
                        "audioItag" to -1,
                        "videoSizeBytes" to 0L,
                        "requestHeaders" to headers,
                    ),
                )
            }
            return baseAnalysisMap(
                id = id,
                platform = "web",
                mediaSubType = "video",
                title = cleanTitle,
                url = url,
                uploader = host,
                videoOptions = videoOpts,
            )
        }

        if (classified?.first == SniffMediaKind.VIDEO) {
            val fmt = classified.second
            val videoOpt = mapOf(
                "resolution" to 720,
                "qualityLabel" to "Original $fmt",
                "format" to if (fmt == "WEBM") "WebM" else "MP4",
                "codec" to fmt.lowercase(),
                "fps" to 30,
                "bitrateBps" to 0,
                "estimatedBytes" to probe.contentLength,
                "isEstimatedSize" to (probe.contentLength <= 0L),
                "needsMuxing" to false,
                "isHls" to false,
                "videoUrl" to url,
                "audioUrl" to "",
                "videoItag" to -1,
                "audioItag" to -1,
                "videoSizeBytes" to probe.contentLength,
                "requestHeaders" to headers,
            )
            return baseAnalysisMap(
                id = id,
                platform = "web",
                mediaSubType = "video",
                title = cleanTitle,
                url = url,
                uploader = host,
                videoOptions = listOf(videoOpt),
            )
        }

        if (classified?.first == SniffMediaKind.AUDIO) {
            val fmt = classified.second
            val normFmt = when (fmt) {
                "M4A", "AAC" -> "M4A"
                "OPUS", "OGG" -> "OPUS"
                else -> "MP3"
            }
            val audioOpt = mapOf(
                "format" to normFmt,
                "bitrateKbps" to 192,
                "qualityLabel" to "$fmt Audio",
                "codec" to fmt.lowercase(),
                "estimatedBytes" to probe.contentLength,
                "isEstimatedSize" to (probe.contentLength <= 0L),
                "needsTranscode" to (normFmt == "MP3" && fmt != "MP3"),
                "audioUrl" to url,
                "audioItag" to -1,
                "sourceMime" to (ct.ifBlank { "audio/mpeg" }),
                "requestHeaders" to headers,
            )
            return baseAnalysisMap(
                id = id,
                platform = "web",
                mediaSubType = "audio",
                title = cleanTitle,
                url = url,
                uploader = host,
                audioOptions = listOf(audioOpt),
            )
        }

        if (classified?.first == SniffMediaKind.IMAGE) {
            val fmt = classified.second
            val slide = mapOf(
                "index" to 0,
                "mediaKind" to "image",
                "title" to cleanTitle,
                "url" to url,
                "audioUrl" to "",
                "needsMuxing" to false,
                "thumbnailUrl" to url,
                "width" to 0,
                "height" to 0,
                "resolution" to 0,
                "format" to fmt,
                "qualityLabel" to "Original Photo",
                "estimatedBytes" to probe.contentLength,
            )
            return baseAnalysisMap(
                id = id,
                platform = "web",
                mediaSubType = "photo",
                title = cleanTitle,
                url = url,
                uploader = host,
                thumbnailUrl = url,
                postItems = listOf(slide),
            )
        }

        // Generic File / Document / Archive / APK (or unknown binary with filename or size)
        val ext = rawName.substringAfterLast('.', "").lowercase()
            .ifBlank { WebViewSniffer.mimeToExt(ct) }
            .ifBlank { WebViewSniffer.extractExtensionFromUrl(url) }
            .ifBlank { "bin" }
        val fmt = ext.uppercase()
        val mime = ct.ifBlank { WebViewSniffer.defaultMimeForFormat(fmt, SniffMediaKind.FILE) }
        val displayFileName = if (rawName.contains('.')) rawName else "$cleanTitle.$ext"

        val fileOpt = mapOf(
            "title" to cleanTitle,
            "fileName" to displayFileName,
            "url" to url,
            "extension" to ext,
            "format" to fmt,
            "mimeType" to mime,
            "estimatedBytes" to probe.contentLength,
            "requestHeaders" to headers,
        )
        return baseAnalysisMap(
            id = id,
            platform = "web",
            mediaSubType = "file",
            title = cleanTitle,
            url = url,
            uploader = host,
            fileOptions = listOf(fileOpt),
        )
    }

    fun parseHtmlMedia(html: String, baseUrl: String): ParsedHtmlMediaBundle {
        val rawTitle = extractMetaContent(html, "og:title")
            ?: extractMetaContent(html, "twitter:title")
            ?: Regex("<title[^>]*>([\\s\\S]*?)</title>", RegexOption.IGNORE_CASE)
                .find(html)?.groupValues?.get(1)
            ?: "Web Media"
        val cleanTitle = decodeHtmlEntities(rawTitle).replace(Regex("\\s+"), " ").trim()
            .ifBlank { "Web Media" }

        val host = runCatching { URI(baseUrl).host?.removePrefix("www.") ?: "Web" }.getOrDefault("Web")
        val uploader = decodeHtmlEntities(
            extractMetaContent(html, "og:site_name") ?: host,
        ).trim().ifBlank { host }

        val rawThumb = extractMetaContent(html, "og:image")
            ?: extractMetaContent(html, "twitter:image")
            ?: ""
        val thumb = resolveSafeHttps(baseUrl, rawThumb) ?: ""

        val videos = LinkedHashSet<String>()
        val hls = LinkedHashSet<String>()
        val audios = LinkedHashSet<String>()
        val images = LinkedHashSet<String>()
        val files = LinkedHashSet<String>()

        fun registerCandidate(rawCandidate: String, forceKind: String? = null) {
            val unescaped = rawCandidate
                .replace("\\u002F", "/", ignoreCase = true)
                .replace("\\u0026", "&", ignoreCase = true)
                .replace("\\/", "/")
                .replace("&amp;", "&")
                .trim()
            val resolved = resolveSafeHttps(baseUrl, unescaped) ?: return
            if (WebViewSniffer.isTrackerOrNoiseUrl(resolved)) return
            val cls = WebViewSniffer.classifyUrl(
                rawUrl = resolved,
                contentTypeHint = when (forceKind) {
                    "video" -> "video/mp4"
                    "audio" -> "audio/mpeg"
                    "image" -> "image/jpeg"
                    else -> null
                },
                allowImages = (forceKind == "image"),
                allowDocs = true,
            )
            when (cls?.first) {
                SniffMediaKind.HLS -> hls.add(resolved)
                SniffMediaKind.VIDEO -> videos.add(resolved)
                SniffMediaKind.AUDIO -> audios.add(resolved)
                SniffMediaKind.IMAGE -> images.add(resolved)
                SniffMediaKind.FILE -> files.add(resolved)
                null -> Unit
            }
        }

        for (prop in listOf("og:video", "og:video:url", "og:video:secure_url", "twitter:player:stream")) {
            extractMetaContent(html, prop)?.let { registerCandidate(it, "video") }
        }
        extractMetaContent(html, "og:audio")?.let { registerCandidate(it, "audio") }

        // <video src>, <audio src>, <source src>
        val mediaTagRegex = Regex(
            "<(?:video|source|audio)[^>]+(?:src|data-src)=[\"']([^\"']+)[\"'][^>]*>",
            RegexOption.IGNORE_CASE,
        )
        for (m in mediaTagRegex.findAll(html)) {
            val tag = m.value.lowercase()
            val src = m.groupValues[1]
            val kindHint = when {
                tag.startsWith("<audio") || tag.contains("audio/") -> "audio"
                else -> "video"
            }
            registerCandidate(src, kindHint)
        }

        // JSON-LD contentUrl
        val ldRegex = Regex("\"(?:contentUrl|embedUrl|mediaUrl|video_url|audio_url)\"\\s*:\\s*\"([^\"]+)\"")
        for (m in ldRegex.findAll(html)) {
            registerCandidate(m.groupValues[1])
        }

        // Direct media/file URLs in HTML/href/scripts
        val urlExtRegex = Regex(
            "(https?:\\\\?/\\\\?/[^\\s\"'<>\\\\]+?\\.(?:mp4|webm|m3u8|mp3|m4a|wav|ogg|pdf|zip|rar|7z|apk)(?:\\?[^\\s\"'<>]*)?)",
            RegexOption.IGNORE_CASE,
        )
        for (m in urlExtRegex.findAll(html)) {
            registerCandidate(m.groupValues[1])
        }

        // Direct <a href="..."> relative links to documents/archives/media
        val hrefRegex = Regex(
            "<a[^>]+href=[\"']([^\"'#]+?\\.(?:mp4|webm|m3u8|mp3|m4a|wav|pdf|zip|rar|7z|apk|docx?)(?:\\?[^\"']*)?)[\"']",
            RegexOption.IGNORE_CASE,
        )
        for (m in hrefRegex.findAll(html)) {
            registerCandidate(m.groupValues[1])
        }

        // If nothing else was found, include high-res og:image as fallback photo
        if (videos.isEmpty() && hls.isEmpty() && audios.isEmpty() && files.isEmpty() && thumb.isNotBlank()) {
            // Only keep og:image when explicitly meaningful (or let WebView sniffer try first)
        }

        return ParsedHtmlMediaBundle(
            title = cleanTitle,
            uploader = uploader,
            thumbnailUrl = thumb,
            videoUrls = videos.take(8),
            hlsUrls = hls.take(4),
            audioUrls = audios.take(6),
            imageUrls = images.take(12),
            fileUrls = files.take(10),
        )
    }

    private fun buildMapFromParsedHtml(
        parsed: ParsedHtmlMediaBundle,
        pageUrl: String,
        headers: Map<String, String>,
    ): Map<String, Any?>? {
        if (parsed.videoUrls.isEmpty() &&
            parsed.hlsUrls.isEmpty() &&
            parsed.audioUrls.isEmpty() &&
            parsed.fileUrls.isEmpty() &&
            parsed.imageUrls.isEmpty()
        ) {
            return null
        }

        val videoOpts = mutableListOf<Map<String, Any?>>()
        parsed.videoUrls.forEachIndexed { idx, vUrl ->
            val ext = WebViewSniffer.extractExtensionFromUrl(vUrl).uppercase().ifBlank { "MP4" }
            videoOpts.add(
                mapOf(
                    "resolution" to (720 - idx * 120).coerceAtLeast(360),
                    "qualityLabel" to if (idx == 0) "Detected Video ($ext)" else "Stream ${idx + 1} ($ext)",
                    "format" to if (ext == "WEBM") "WebM" else "MP4",
                    "codec" to ext.lowercase(),
                    "fps" to 30,
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "isHls" to false,
                    "videoUrl" to vUrl,
                    "audioUrl" to "",
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                    "requestHeaders" to headers,
                ),
            )
        }
        for (hlsUrl in parsed.hlsUrls) {
            val variants = runCatching {
                HlsDownloader.inspectHlsVariants(client, hlsUrl, headers)
            }.getOrDefault(emptyList())
            for (v in variants) {
                videoOpts.add(
                    mapOf(
                        "resolution" to v.height,
                        "qualityLabel" to "${v.qualityLabel} (HLS)",
                        "format" to "MP4",
                        "codec" to "hls",
                        "fps" to 30,
                        "bitrateBps" to v.bandwidthBps,
                        "estimatedBytes" to 0L,
                        "isEstimatedSize" to true,
                        "needsMuxing" to false,
                        "isHls" to true,
                        "videoUrl" to v.url,
                        "audioUrl" to "",
                        "videoItag" to -2,
                        "audioItag" to -1,
                        "videoSizeBytes" to 0L,
                        "requestHeaders" to headers,
                    ),
                )
            }
        }

        val audioOpts = parsed.audioUrls.mapIndexed { idx, aUrl ->
            val ext = WebViewSniffer.extractExtensionFromUrl(aUrl).uppercase().ifBlank { "MP3" }
            val fmt = if (ext == "M4A" || ext == "AAC") "M4A" else "MP3"
            mapOf(
                "format" to fmt,
                "bitrateKbps" to 192,
                "qualityLabel" to if (idx == 0) "Original Audio ($ext)" else "Audio ${idx + 1} ($ext)",
                "codec" to ext.lowercase(),
                "estimatedBytes" to 0L,
                "isEstimatedSize" to true,
                "needsTranscode" to (fmt == "MP3" && ext != "MP3"),
                "audioUrl" to aUrl,
                "audioItag" to -1,
                "sourceMime" to WebViewSniffer.defaultMimeForFormat(ext, SniffMediaKind.AUDIO),
                "requestHeaders" to headers,
            )
        }

        val fileOpts = parsed.fileUrls.map { fUrl ->
            val ext = WebViewSniffer.extractExtensionFromUrl(fUrl).ifBlank { "bin" }
            val fmt = ext.uppercase()
            val fileTitle = WebViewSniffer.deriveTitleFromUrl(fUrl, parsed.title)
            mapOf(
                "title" to fileTitle,
                "fileName" to "$fileTitle.$ext",
                "url" to fUrl,
                "extension" to ext,
                "format" to fmt,
                "mimeType" to WebViewSniffer.defaultMimeForFormat(fmt, SniffMediaKind.FILE),
                "estimatedBytes" to 0L,
                "requestHeaders" to headers,
            )
        }

        val postItems = parsed.imageUrls.mapIndexed { idx, iUrl ->
            val ext = WebViewSniffer.extractExtensionFromUrl(iUrl).uppercase().ifBlank { "JPG" }
            mapOf(
                "index" to idx,
                "mediaKind" to "image",
                "title" to "${parsed.title} ${idx + 1}",
                "url" to iUrl,
                "audioUrl" to "",
                "needsMuxing" to false,
                "thumbnailUrl" to iUrl,
                "width" to 0,
                "height" to 0,
                "resolution" to 0,
                "format" to ext,
                "qualityLabel" to "Web Image",
                "estimatedBytes" to 0L,
            )
        }

        val subType = when {
            videoOpts.isNotEmpty() -> "video"
            audioOpts.isNotEmpty() -> "audio"
            fileOpts.isNotEmpty() -> "file"
            postItems.size > 1 -> "carousel"
            else -> "photo"
        }

        return baseAnalysisMap(
            id = "web_${abs(pageUrl.hashCode())}",
            platform = "web",
            mediaSubType = subType,
            title = parsed.title,
            url = pageUrl,
            uploader = parsed.uploader,
            thumbnailUrl = parsed.thumbnailUrl,
            videoOptions = videoOpts,
            audioOptions = audioOpts,
            postItems = postItems,
            fileOptions = fileOpts,
        )
    }

    private fun buildMapFromSniffResult(
        sniff: WebViewSniffResult,
        requestedUrl: String,
    ): Map<String, Any?>? {
        if (sniff.items.isEmpty()) return null
        val pageUrl = sniff.finalUrl.ifBlank { requestedUrl }
        val host = runCatching { URI(pageUrl).host?.removePrefix("www.") ?: "Web" }.getOrDefault("Web")
        val title = sniff.pageTitle.ifBlank { host }

        val videoOpts = mutableListOf<Map<String, Any?>>()
        val audioOpts = mutableListOf<Map<String, Any?>>()
        val fileOpts = mutableListOf<Map<String, Any?>>()
        val postItems = mutableListOf<Map<String, Any?>>()

        for (item in sniff.items) {
            val headers = buildMap {
                put("User-Agent", item.userAgent.ifBlank { UA_CHROME })
                if (item.referer.isNotBlank()) put("Referer", item.referer)
                if (item.cookie.isNotBlank()) put("Cookie", item.cookie)
            }
            when (item.mediaKind) {
                SniffMediaKind.HLS -> {
                    val variants = runCatching {
                        HlsDownloader.inspectHlsVariants(client, item.url, headers)
                    }.getOrDefault(emptyList())
                    if (variants.isNotEmpty()) {
                        for (v in variants) {
                            videoOpts.add(
                                mapOf(
                                    "resolution" to v.height,
                                    "qualityLabel" to "${v.qualityLabel} (HLS)",
                                    "format" to "MP4",
                                    "codec" to "hls",
                                    "fps" to 30,
                                    "bitrateBps" to v.bandwidthBps,
                                    "estimatedBytes" to 0L,
                                    "isEstimatedSize" to true,
                                    "needsMuxing" to false,
                                    "isHls" to true,
                                    "videoUrl" to v.url,
                                    "audioUrl" to "",
                                    "videoItag" to -2,
                                    "audioItag" to -1,
                                    "videoSizeBytes" to 0L,
                                    "requestHeaders" to headers,
                                ),
                            )
                        }
                    } else {
                        videoOpts.add(
                            mapOf(
                                "resolution" to 720,
                                "qualityLabel" to "HLS Stream",
                                "format" to "MP4",
                                "codec" to "hls",
                                "fps" to 30,
                                "bitrateBps" to 0,
                                "estimatedBytes" to 0L,
                                "isEstimatedSize" to true,
                                "needsMuxing" to false,
                                "isHls" to true,
                                "videoUrl" to item.url,
                                "audioUrl" to "",
                                "videoItag" to -2,
                                "audioItag" to -1,
                                "videoSizeBytes" to 0L,
                                "requestHeaders" to headers,
                            ),
                        )
                    }
                }
                SniffMediaKind.VIDEO -> {
                    videoOpts.add(
                        mapOf(
                            "resolution" to if (videoOpts.isEmpty()) 720 else 480,
                            "qualityLabel" to "${item.title.take(18)} • ${item.format}",
                            "format" to if (item.format == "WEBM") "WebM" else "MP4",
                            "codec" to item.format.lowercase(),
                            "fps" to 30,
                            "bitrateBps" to 0,
                            "estimatedBytes" to item.contentLength,
                            "isEstimatedSize" to (item.contentLength <= 0L),
                            "needsMuxing" to false,
                            "isHls" to false,
                            "videoUrl" to item.url,
                            "audioUrl" to "",
                            "videoItag" to -1,
                            "audioItag" to -1,
                            "videoSizeBytes" to item.contentLength,
                            "requestHeaders" to headers,
                        ),
                    )
                }
                SniffMediaKind.AUDIO -> {
                    val fmt = if (item.format == "M4A" || item.format == "AAC") "M4A" else "MP3"
                    audioOpts.add(
                        mapOf(
                            "format" to fmt,
                            "bitrateKbps" to 192,
                            "qualityLabel" to "Sniffed Audio (${item.format})",
                            "codec" to item.format.lowercase(),
                            "estimatedBytes" to item.contentLength,
                            "isEstimatedSize" to (item.contentLength <= 0L),
                            "needsTranscode" to (fmt == "MP3" && item.format != "MP3"),
                            "audioUrl" to item.url,
                            "audioItag" to -1,
                            "sourceMime" to item.mimeType,
                            "requestHeaders" to headers,
                        ),
                    )
                }
                SniffMediaKind.FILE -> {
                    val ext = item.format.lowercase()
                    fileOpts.add(
                        mapOf(
                            "title" to item.title,
                            "fileName" to item.fileName,
                            "url" to item.url,
                            "extension" to ext,
                            "format" to item.format,
                            "mimeType" to item.mimeType,
                            "estimatedBytes" to item.contentLength,
                            "requestHeaders" to headers,
                        ),
                    )
                }
                SniffMediaKind.IMAGE -> {
                    postItems.add(
                        mapOf(
                            "index" to postItems.size,
                            "mediaKind" to "image",
                            "title" to item.title,
                            "url" to item.url,
                            "audioUrl" to "",
                            "needsMuxing" to false,
                            "thumbnailUrl" to item.url,
                            "width" to 0,
                            "height" to 0,
                            "resolution" to 0,
                            "format" to item.format,
                            "qualityLabel" to "Web Image",
                            "estimatedBytes" to item.contentLength,
                        ),
                    )
                }
            }
        }

        val subType = when {
            videoOpts.isNotEmpty() -> "video"
            audioOpts.isNotEmpty() -> "audio"
            fileOpts.isNotEmpty() -> "file"
            postItems.size > 1 -> "carousel"
            else -> "photo"
        }

        return baseAnalysisMap(
            id = "sniff_${abs(pageUrl.hashCode())}",
            platform = "web",
            mediaSubType = subType,
            title = title,
            url = pageUrl,
            uploader = host,
            thumbnailUrl = sniff.thumbnailUrl,
            videoOptions = videoOpts,
            audioOptions = audioOpts,
            postItems = postItems,
            fileOptions = fileOpts,
        )
    }

    // ---- Popular Platform Extractors ----

    private fun extractTwitter(url: String): Map<String, Any?>? {
        val statusId = Regex("/status/(\\d+)").find(url)?.groupValues?.get(1) ?: return null
        val fxUrl = "https://api.fxtwitter.com/i/status/$statusId"
        val jsonStr = fetchBoundedText(fxUrl, mapOf("User-Agent" to UA_CHROME)) ?: return null
        val tweet = JSONObject(jsonStr).optJSONObject("tweet") ?: return null
        return parseFxTwitterTweet(tweet, url)
    }

    fun parseFxTwitterTweet(tweet: JSONObject, fallbackUrl: String): Map<String, Any?>? {
        val id = tweet.optString("id", abs(fallbackUrl.hashCode()).toString())
        val text = tweet.optString("text").trim().ifBlank { "X / Twitter Post" }
        val author = tweet.optJSONObject("author")?.optString("name")?.takeIf { it.isNotBlank() }
            ?: tweet.optJSONObject("author")?.optString("screen_name")
            ?: "X User"
        val media = tweet.optJSONObject("media") ?: return null
        val videosArr = media.optJSONArray("videos") ?: JSONArray()
        val photosArr = media.optJSONArray("photos") ?: JSONArray()

        val videoOpts = mutableListOf<Map<String, Any?>>()
        var thumb = ""
        if (videosArr.length() > 0) {
            val vObj = videosArr.optJSONObject(0)
            thumb = vObj?.optString("thumbnail_url") ?: ""
            val variants = vObj?.optJSONArray("variants") ?: JSONArray()
            val mp4List = mutableListOf<Pair<Int, String>>()
            for (i in 0 until variants.length()) {
                val vr = variants.optJSONObject(i) ?: continue
                if (vr.optString("content_type").equals("video/mp4", ignoreCase = true)) {
                    val vUrl = vr.optString("url")
                    val br = vr.optInt("bitrate", 0)
                    if (SocialMediaExtractor.isSafePublicHttpsUrl(vUrl)) {
                        mp4List.add(Pair(br, vUrl))
                    }
                }
            }
            val directVUrl = vObj?.optString("url").orEmpty()
            if (mp4List.isEmpty() && SocialMediaExtractor.isSafePublicHttpsUrl(directVUrl)) {
                mp4List.add(Pair(2_000_000, directVUrl))
            }
            mp4List.sortByDescending { it.first }
            val resTags = listOf(1080, 720, 480, 360)
            mp4List.forEachIndexed { idx, (br, vUrl) ->
                val res = resTags.getOrElse(idx) { 360 }
                videoOpts.add(
                    mapOf(
                        "resolution" to res,
                        "qualityLabel" to "${res}p",
                        "format" to "MP4",
                        "codec" to "h264",
                        "fps" to 30,
                        "bitrateBps" to br,
                        "estimatedBytes" to 0L,
                        "isEstimatedSize" to true,
                        "needsMuxing" to false,
                        "isHls" to false,
                        "videoUrl" to vUrl,
                        "audioUrl" to "",
                        "videoItag" to -1,
                        "audioItag" to -1,
                        "videoSizeBytes" to 0L,
                    ),
                )
            }
        }

        val postItems = mutableListOf<Map<String, Any?>>()
        for (i in 0 until photosArr.length()) {
            val pObj = photosArr.optJSONObject(i) ?: continue
            val pUrl = pObj.optString("url")
            if (!SocialMediaExtractor.isSafePublicHttpsUrl(pUrl)) continue
            if (thumb.isBlank()) thumb = pUrl
            postItems.add(
                mapOf(
                    "index" to postItems.size,
                    "mediaKind" to "image",
                    "title" to "$text ${postItems.size + 1}",
                    "url" to pUrl,
                    "audioUrl" to "",
                    "needsMuxing" to false,
                    "thumbnailUrl" to pUrl,
                    "width" to pObj.optInt("width", 0),
                    "height" to pObj.optInt("height", 0),
                    "resolution" to 0,
                    "format" to "JPG",
                    "qualityLabel" to "HD Photo",
                    "estimatedBytes" to 0L,
                ),
            )
        }

        if (videoOpts.isEmpty() && postItems.isEmpty()) return null
        val subType = when {
            videoOpts.isNotEmpty() -> "video"
            postItems.size > 1 -> "carousel"
            else -> "photo"
        }
        return baseAnalysisMap(
            id = "x_$id",
            platform = "x",
            mediaSubType = subType,
            title = text.take(120),
            url = fallbackUrl,
            uploader = author,
            thumbnailUrl = thumb,
            videoOptions = videoOpts,
            postItems = postItems,
        )
    }

    private fun extractReddit(url: String): Map<String, Any?>? {
        val clean = url.substringBefore('?').trimEnd('/')
        val jsonUrl = "$clean/.json?raw_json=1"
        val raw = fetchBoundedText(jsonUrl, mapOf("User-Agent" to "YTFlow/1.9 (Android)")) ?: return null
        return parseRedditPostJson(raw, url)
    }

    fun parseRedditPostJson(rawJson: String, pageUrl: String): Map<String, Any?>? {
        val rootArr = JSONArray(rawJson)
        val postData = rootArr.optJSONObject(0)
            ?.optJSONObject("data")
            ?.optJSONArray("children")
            ?.optJSONObject(0)
            ?.optJSONObject("data")
            ?: return null

        val id = postData.optString("id", abs(pageUrl.hashCode()).toString())
        val title = postData.optString("title", "Reddit Media").trim()
        val author = "r/${postData.optString("subreddit", "reddit")}"
        val thumb = resolveSafeHttps(pageUrl, postData.optString("thumbnail")) ?: ""

        val media = postData.optJSONObject("secure_media") ?: postData.optJSONObject("media")
        val redditVideo = media?.optJSONObject("reddit_video")
        if (redditVideo != null) {
            val fallback = redditVideo.optString("fallback_url").substringBefore('?')
            if (SocialMediaExtractor.isSafePublicHttpsUrl(fallback)) {
                val baseDir = fallback.substringBeforeLast('/')
                val h = redditVideo.optInt("height", 720).coerceAtLeast(360)
                val dur = redditVideo.optLong("duration", 0L)
                val dashAudioCandidates = listOf(
                    "$baseDir/CMAF_AUDIO_128.mp4",
                    "$baseDir/DASH_AUDIO_128.mp4",
                    "$baseDir/DASH_audio.mp4",
                )
                val audioUrl = dashAudioCandidates.firstOrNull { urlExists(it) } ?: ""
                val videoOpt = mapOf(
                    "resolution" to h,
                    "qualityLabel" to "${h}p",
                    "format" to "MP4",
                    "codec" to "h264",
                    "fps" to 30,
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to audioUrl.isNotBlank(),
                    "isHls" to false,
                    "videoUrl" to fallback,
                    "audioUrl" to audioUrl,
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                )
                return baseAnalysisMap(
                    id = "rd_$id",
                    platform = "reddit",
                    mediaSubType = "video",
                    title = title,
                    url = pageUrl,
                    uploader = author,
                    durationSeconds = dur,
                    thumbnailUrl = thumb,
                    videoOptions = listOf(videoOpt),
                )
            }
        }

        val postItems = mutableListOf<Map<String, Any?>>()
        val directUrl = postData.optString("url_overridden_by_dest").ifBlank { postData.optString("url") }
        if (SocialMediaExtractor.isSafePublicHttpsUrl(directUrl) &&
            WebViewSniffer.classifyUrl(directUrl, allowImages = true)?.first == SniffMediaKind.IMAGE
        ) {
            postItems.add(
                mapOf(
                    "index" to 0,
                    "mediaKind" to "image",
                    "title" to title,
                    "url" to directUrl,
                    "audioUrl" to "",
                    "needsMuxing" to false,
                    "thumbnailUrl" to directUrl,
                    "width" to 0,
                    "height" to 0,
                    "resolution" to 0,
                    "format" to WebViewSniffer.extractExtensionFromUrl(directUrl).uppercase().ifBlank { "JPG" },
                    "qualityLabel" to "Original Photo",
                    "estimatedBytes" to 0L,
                ),
            )
            return baseAnalysisMap(
                id = "rd_$id",
                platform = "reddit",
                mediaSubType = "photo",
                title = title,
                url = pageUrl,
                uploader = author,
                thumbnailUrl = directUrl,
                postItems = postItems,
            )
        }
        return null
    }

    private fun extractPinterest(url: String): Map<String, Any?>? {
        val html = fetchBoundedText(url, mapOf("User-Agent" to UA_CHROME)) ?: return null
        val title = decodeHtmlEntities(
            extractMetaContent(html, "og:title") ?: "Pinterest Pin",
        ).trim()
        val videoMatch = Regex("https://v[0-9a-z-]*\\.pinimg\\.com/[^\"'\\s<>]+?\\.mp4").find(html)?.value
        val m3u8Match = Regex("https://v[0-9a-z-]*\\.pinimg\\.com/[^\"'\\s<>]+?\\.m3u8").find(html)?.value
        val origImg = Regex("https://i\\.pinimg\\.com/originals/[^\"'\\s<>]+").find(html)?.value
            ?: extractMetaContent(html, "og:image")

        val videoOpts = mutableListOf<Map<String, Any?>>()
        if (!videoMatch.isNullOrBlank() && SocialMediaExtractor.isSafePublicHttpsUrl(videoMatch)) {
            videoOpts.add(
                mapOf(
                    "resolution" to 720,
                    "qualityLabel" to "Pin Video (MP4)",
                    "format" to "MP4",
                    "codec" to "h264",
                    "fps" to 30,
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "isHls" to false,
                    "videoUrl" to videoMatch,
                    "audioUrl" to "",
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                ),
            )
        } else if (!m3u8Match.isNullOrBlank() && SocialMediaExtractor.isSafePublicHttpsUrl(m3u8Match)) {
            videoOpts.add(
                mapOf(
                    "resolution" to 720,
                    "qualityLabel" to "Pin Video (HLS)",
                    "format" to "MP4",
                    "codec" to "hls",
                    "fps" to 30,
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "isHls" to true,
                    "videoUrl" to m3u8Match,
                    "audioUrl" to "",
                    "videoItag" to -2,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                ),
            )
        }

        val postItems = mutableListOf<Map<String, Any?>>()
        if (!origImg.isNullOrBlank() && SocialMediaExtractor.isSafePublicHttpsUrl(origImg)) {
            postItems.add(
                mapOf(
                    "index" to 0,
                    "mediaKind" to "image",
                    "title" to title,
                    "url" to origImg,
                    "audioUrl" to "",
                    "needsMuxing" to false,
                    "thumbnailUrl" to origImg,
                    "width" to 0,
                    "height" to 0,
                    "resolution" to 0,
                    "format" to "JPG",
                    "qualityLabel" to "Original Photo",
                    "estimatedBytes" to 0L,
                ),
            )
        }

        if (videoOpts.isEmpty() && postItems.isEmpty()) return null
        return baseAnalysisMap(
            id = "pin_${abs(url.hashCode())}",
            platform = "pinterest",
            mediaSubType = if (videoOpts.isNotEmpty()) "video" else "photo",
            title = title,
            url = url,
            uploader = "Pinterest",
            thumbnailUrl = origImg ?: "",
            videoOptions = videoOpts,
            postItems = postItems,
        )
    }

    private fun extractVimeo(url: String): Map<String, Any?>? {
        val vidId = Regex("vimeo\\.com/(?:video/)?(\\d+)").find(url)?.groupValues?.get(1) ?: return null
        val cfgUrl = "https://player.vimeo.com/video/$vidId/config"
        val raw = fetchBoundedText(cfgUrl, mapOf("User-Agent" to UA_CHROME, "Referer" to url)) ?: return null
        val obj = JSONObject(raw)
        val videoMeta = obj.optJSONObject("video")
        val title = videoMeta?.optString("title")?.takeIf { it.isNotBlank() } ?: "Vimeo Video"
        val author = videoMeta?.optJSONObject("owner")?.optString("name") ?: "Vimeo"
        val dur = videoMeta?.optLong("duration", 0L) ?: 0L
        val thumb = videoMeta?.optJSONObject("thumbs")?.optString("base") ?: ""

        val progArr = obj.optJSONObject("request")
            ?.optJSONObject("files")
            ?.optJSONArray("progressive")
            ?: return null

        val videoOpts = mutableListOf<Map<String, Any?>>()
        for (i in 0 until progArr.length()) {
            val f = progArr.optJSONObject(i) ?: continue
            val vUrl = f.optString("url")
            if (!SocialMediaExtractor.isSafePublicHttpsUrl(vUrl)) continue
            val h = f.optInt("height", 720)
            videoOpts.add(
                mapOf(
                    "resolution" to h,
                    "qualityLabel" to (f.optString("quality").takeIf { it.isNotBlank() } ?: "${h}p"),
                    "format" to "MP4",
                    "codec" to "h264",
                    "fps" to f.optInt("fps", 30),
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "isHls" to false,
                    "videoUrl" to vUrl,
                    "audioUrl" to "",
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                ),
            )
        }
        if (videoOpts.isEmpty()) return null
        videoOpts.sortByDescending { (it["resolution"] as? Int) ?: 0 }
        return baseAnalysisMap(
            id = "vimeo_$vidId",
            platform = "vimeo",
            mediaSubType = "video",
            title = title,
            url = url,
            uploader = author,
            durationSeconds = dur,
            thumbnailUrl = thumb,
            videoOptions = videoOpts,
        )
    }

    private fun extractDailymotion(url: String): Map<String, Any?>? {
        val vidId = Regex("(?:dailymotion\\.com/video/|dai\\.ly/)([A-Za-z0-9]+)")
            .find(url)?.groupValues?.get(1) ?: return null
        val metaUrl = "https://www.dailymotion.com/player/metadata/video/$vidId"
        val raw = fetchBoundedText(metaUrl, mapOf("User-Agent" to UA_CHROME)) ?: return null
        val obj = JSONObject(raw)
        val title = obj.optString("title", "Dailymotion Video")
        val author = obj.optJSONObject("owner")?.optString("screenname") ?: "Dailymotion"
        val dur = obj.optLong("duration", 0L)
        val thumb = obj.optString("poster_url", "")
        val autoQuals = obj.optJSONObject("qualities")?.optJSONArray("auto") ?: return null
        val hlsUrl = (0 until autoQuals.length())
            .mapNotNull { autoQuals.optJSONObject(it)?.optString("url") }
            .firstOrNull { SocialMediaExtractor.isSafePublicHttpsUrl(it) }
            ?: return null

        val variants = runCatching {
            HlsDownloader.inspectHlsVariants(client, hlsUrl, mapOf("User-Agent" to UA_CHROME, "Referer" to url))
        }.getOrDefault(emptyList())
        val videoOpts = variants.map { v ->
            mapOf(
                "resolution" to v.height,
                "qualityLabel" to "${v.qualityLabel} (HLS)",
                "format" to "MP4",
                "codec" to "hls",
                "fps" to 30,
                "bitrateBps" to v.bandwidthBps,
                "estimatedBytes" to 0L,
                "isEstimatedSize" to true,
                "needsMuxing" to false,
                "isHls" to true,
                "videoUrl" to v.url,
                "audioUrl" to "",
                "videoItag" to -2,
                "audioItag" to -1,
                "videoSizeBytes" to 0L,
                "requestHeaders" to mapOf("User-Agent" to UA_CHROME, "Referer" to url),
            )
        }.ifEmpty {
            listOf(
                mapOf(
                    "resolution" to 720,
                    "qualityLabel" to "HLS Stream",
                    "format" to "MP4",
                    "codec" to "hls",
                    "fps" to 30,
                    "bitrateBps" to 0,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "isHls" to true,
                    "videoUrl" to hlsUrl,
                    "audioUrl" to "",
                    "videoItag" to -2,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                    "requestHeaders" to mapOf("User-Agent" to UA_CHROME, "Referer" to url),
                ),
            )
        }
        return baseAnalysisMap(
            id = "dm_$vidId",
            platform = "dailymotion",
            mediaSubType = "video",
            title = title,
            url = url,
            uploader = author,
            durationSeconds = dur,
            thumbnailUrl = thumb,
            videoOptions = videoOpts,
        )
    }

    // ---- Shared Helpers ----

    private fun baseAnalysisMap(
        id: String,
        platform: String,
        mediaSubType: String,
        title: String,
        url: String,
        uploader: String,
        durationSeconds: Long = 0L,
        thumbnailUrl: String = "",
        videoOptions: List<Map<String, Any?>> = emptyList(),
        audioOptions: List<Map<String, Any?>> = emptyList(),
        postItems: List<Map<String, Any?>> = emptyList(),
        fileOptions: List<Map<String, Any?>> = emptyList(),
    ): Map<String, Any?> {
        return mapOf(
            "kind" to "video",
            "id" to id,
            "platform" to platform,
            "mediaSubType" to mediaSubType,
            "title" to title,
            "url" to url,
            "uploader" to uploader,
            "durationSeconds" to durationSeconds,
            "thumbnailUrl" to thumbnailUrl,
            "viewCount" to 0L,
            "videoOptions" to videoOptions,
            "audioOptions" to audioOptions,
            "audioTracks" to emptyList<Map<String, Any?>>(),
            "postItems" to postItems,
            "fileOptions" to fileOptions,
        )
    }

    private fun fetchBoundedText(
        url: String,
        headers: Map<String, String>,
        maxBytes: Int = 1_500_000,
    ): String? {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) return null
        return runCatching {
            val builder = Request.Builder().url(url)
            for ((k, v) in headers) builder.header(k, v)
            client.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                val body = resp.body ?: return@use null
                val stream = body.byteStream()
                val buf = ByteArray(maxBytes)
                var total = 0
                while (total < maxBytes) {
                    val read = stream.read(buf, total, maxBytes - total)
                    if (read <= 0) break
                    total += read
                }
                String(buf, 0, total, Charsets.UTF_8)
            }
        }.getOrNull()
    }

    private fun urlExists(url: String): Boolean {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) return false
        return runCatching {
            val req = Request.Builder().url(url).head().header("User-Agent", UA_CHROME).build()
            client.newCall(req).execute().use { it.isSuccessful }
        }.getOrDefault(false)
    }

    private fun resolveSafeHttps(baseUrl: String, candidate: String?): String? {
        val raw = candidate?.trim() ?: return null
        if (raw.isEmpty() || raw.startsWith("data:", ignoreCase = true) || raw.startsWith("blob:", ignoreCase = true)) {
            return null
        }
        return runCatching {
            var resolved = URI(baseUrl).resolve(raw).toString()
            if (resolved.startsWith("http://", ignoreCase = true)) {
                resolved = "https://${resolved.substring(7)}"
            }
            if (SocialMediaExtractor.isSafePublicHttpsUrl(resolved)) resolved else null
        }.getOrNull()
    }

    private fun extractMetaContent(html: String, key: String): String? {
        val esc = Regex.escape(key)
        val patterns = listOf(
            "<meta[^>]+(?:property|name)=[\"']$esc[\"'][^>]+content=[\"']([^\"']*)[\"']",
            "<meta[^>]+content=[\"']([^\"']*)[\"'][^>]+(?:property|name)=[\"']$esc[\"']",
        )
        for (p in patterns) {
            val m = Regex(p, RegexOption.IGNORE_CASE).find(html)
            val v = m?.groupValues?.get(1)?.trim()
            if (!v.isNullOrBlank()) return v
        }
        return null
    }

    private fun decodeHtmlEntities(raw: String): String {
        return raw
            .replace("&amp;", "&")
            .replace("&quot;", "\"")
            .replace("&#39;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
    }

    private fun isTwitterHost(h: String) =
        h == "x.com" || h.endsWith(".x.com") || h == "twitter.com" || h.endsWith(".twitter.com") ||
            h == "fxtwitter.com" || h == "vxtwitter.com"

    private fun isRedditHost(h: String) =
        h == "reddit.com" || h.endsWith(".reddit.com") || h == "redd.it" || h == "v.redd.it"

    private fun isPinterestHost(h: String) =
        h == "pin.it" || h.contains("pinterest.")

    private fun isVimeoHost(h: String) =
        h == "vimeo.com" || h == "player.vimeo.com"

    private fun isDailymotionHost(h: String) =
        h == "dailymotion.com" || h.endsWith(".dailymotion.com") || h == "dai.ly"
}
