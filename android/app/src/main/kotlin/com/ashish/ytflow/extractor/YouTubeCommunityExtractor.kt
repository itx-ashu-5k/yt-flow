package com.ashish.ytflow.extractor

import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import kotlin.math.abs

/**
 * Extracts photos, multi-photo carousels (e.g. 1/3 posts), and linked videos
 * from public YouTube Community Posts (`youtube.com/post/...` or `?lb=...`).
 */
internal object YouTubeCommunityExtractor {
    private val POST_PATH_REGEX = Regex(
        "youtube\\.com/(?:channel/[^/]+/)?post/([A-Za-z0-9_-]{8,64})",
        RegexOption.IGNORE_CASE,
    )
    private val LB_QUERY_REGEX = Regex(
        "[?&]lb=([A-Za-z0-9_-]{8,64})",
        RegexOption.IGNORE_CASE,
    )

    fun extractPostId(url: String): String? {
        POST_PATH_REGEX.find(url)?.groupValues?.getOrNull(1)?.let { return it }
        if (url.contains("youtube.com", ignoreCase = true) ||
            url.contains("youtu.be", ignoreCase = true)
        ) {
            LB_QUERY_REGEX.find(url)?.groupValues?.getOrNull(1)?.let { return it }
        }
        return null
    }

    fun isYouTubeHost(url: String): Boolean {
        return try {
            val host = URI(url).host?.lowercase()?.trimEnd('.') ?: return false
            host == "youtube.com" ||
                host.endsWith(".youtube.com") ||
                host == "youtu.be" ||
                host.endsWith(".youtu.be")
        } catch (_: Exception) {
            false
        }
    }

    fun extractCommunityPostMap(
        rawUrl: String,
        resolveVideoFallback: (String) -> Map<String, Any?>,
    ): Map<String, Any?> {
        val postId = extractPostId(rawUrl)
            ?: throw IllegalArgumentException("Could not find a valid YouTube post ID in this link.")
        val canonicalUrl = "https://www.youtube.com/post/$postId"
        val html = fetchPostPageHtml(canonicalUrl)
            ?: fetchPostPageHtml(rawUrl)
            ?: throw IllegalStateException("Could not load this YouTube Community post. Check connection and try again.")

        val parsed = parseCommunityPostHtml(html, canonicalUrl, postId)
            ?: throw IllegalStateException(
                "This YouTube Community post could not be parsed. It may be deleted or members-only.",
            )

        if (!parsed.attachedVideoId.isNullOrBlank() && parsed.imageUrls.isEmpty()) {
            return resolveVideoFallback("https://www.youtube.com/watch?v=${parsed.attachedVideoId}")
        }

        if (parsed.imageUrls.isEmpty()) {
            throw IllegalStateException(
                "This YouTube Community post only contains text or a poll (no photo or video to download).",
            )
        }

        val postItems = parsed.imageUrls.mapIndexed { idx, img ->
            val fmt = inferImageFormat(img.url)
            mapOf(
                "index" to idx,
                "mediaKind" to "image",
                "title" to if (parsed.imageUrls.size > 1) "${parsed.title} (${idx + 1})" else parsed.title,
                "url" to img.url,
                "audioUrl" to "",
                "needsMuxing" to false,
                "thumbnailUrl" to img.url,
                "width" to img.width,
                "height" to img.height,
                "resolution" to maxOf(img.width, img.height),
                "format" to fmt,
                "qualityLabel" to if (img.width > 0 && img.height > 0) "${img.width}x${img.height}" else "HD Photo",
                "estimatedBytes" to 0L,
            )
        }

        return mapOf(
            "kind" to "video",
            "id" to "ytpost_$postId",
            "platform" to "youtube",
            "mediaSubType" to if (postItems.size > 1) "carousel" else "photo",
            "title" to parsed.title,
            "url" to canonicalUrl,
            "uploader" to parsed.uploader,
            "durationSeconds" to 0L,
            "thumbnailUrl" to parsed.imageUrls.first().url,
            "viewCount" to 0L,
            "videoOptions" to emptyList<Map<String, Any?>>(),
            "audioOptions" to emptyList<Map<String, Any?>>(),
            "audioTracks" to emptyList<Map<String, Any?>>(),
            "postItems" to postItems,
        )
    }

    internal data class CommunityImage(
        val url: String,
        val width: Int,
        val height: Int,
    )

    internal data class ParsedCommunityPost(
        val id: String,
        val title: String,
        val uploader: String,
        val imageUrls: List<CommunityImage>,
        val attachedVideoId: String? = null,
    )

    internal fun parseCommunityPostHtml(
        html: String,
        canonicalUrl: String,
        postId: String,
    ): ParsedCommunityPost? {
        val initialData = extractYtInitialDataJson(html)
        if (initialData != null) {
            val renderer = findObjectByKey(initialData, "backstagePostRenderer")
                ?: findObjectByKey(initialData, "sharedPostRenderer")
            if (renderer != null) {
                val uploader = extractRunsOrSimpleText(renderer.optJSONObject("authorText"))
                    .ifBlank { "YouTube Creator" }
                val rawBody = extractRunsOrSimpleText(renderer.optJSONObject("contentText"))
                val cleanTitle = rawBody
                    .replace(Regex("\\s+"), " ")
                    .trim()
                    .take(100)
                    .ifBlank { "$uploader • Community Post" }

                val attachment = renderer.optJSONObject("backstageAttachment")
                val images = mutableListOf<CommunityImage>()
                var videoId: String? = null

                if (attachment != null) {
                    val multi = attachment.optJSONObject("postMultiImageRenderer")
                    if (multi != null) {
                        val arr = multi.optJSONArray("images") ?: JSONArray()
                        for (i in 0 until arr.length()) {
                            val imgRenderer = arr.optJSONObject(i)?.optJSONObject("backstageImageRenderer")
                            pickHighestThumb(imgRenderer?.optJSONObject("image"))?.let { images.add(it) }
                        }
                    }
                    if (images.isEmpty()) {
                        val single = attachment.optJSONObject("backstageImageRenderer")
                        pickHighestThumb(single?.optJSONObject("image"))?.let { images.add(it) }
                    }
                    val videoObj = attachment.optJSONObject("videoRenderer")
                    if (videoObj != null) {
                        videoId = videoObj.optString("videoId").takeIf { it.isNotBlank() }
                    }
                }

                return ParsedCommunityPost(
                    id = postId,
                    title = cleanTitle,
                    uploader = uploader,
                    imageUrls = images.distinctBy { it.url },
                    attachedVideoId = videoId,
                )
            }
        }

        // Regex fallback for yt3.ggpht / yt3.googleusercontent community images if JSON wrapper shifts
        val fallbackImgs = Regex(
            "(https?:\\\\?/\\\\?/yt3\\.(?:ggpht|googleusercontent)\\.com/[^\"'\\s<>\\\\]+)",
            RegexOption.IGNORE_CASE,
        )
            .findAll(html)
            .map { normalizeImageUrl(it.groupValues[1]) }
            .filter { it.isNotBlank() && !it.contains("s48-") && !it.contains("s68-") && !it.contains("s88-") }
            .distinct()
            .take(10)
            .map { CommunityImage(it, 0, 0) }
            .toList()

        if (fallbackImgs.isNotEmpty()) {
            return ParsedCommunityPost(
                id = postId,
                title = "YouTube Community Post (${abs(canonicalUrl.hashCode())})",
                uploader = "YouTube",
                imageUrls = fallbackImgs,
            )
        }
        return null
    }

    internal fun extractYtInitialDataJson(html: String): JSONObject? {
        val markers = listOf(
            "var ytInitialData =",
            "window[\"ytInitialData\"] =",
            "ytInitialData =",
        )
        for (marker in markers) {
            val idx = html.indexOf(marker)
            if (idx < 0) continue
            val braceStart = html.indexOf('{', idx + marker.length)
            if (braceStart < 0) continue
            val jsonSlice = extractBalancedBraces(html, braceStart) ?: continue
            val parsed = runCatching { JSONObject(jsonSlice) }.getOrNull()
            if (parsed != null) return parsed
        }
        return null
    }

    private fun extractBalancedBraces(source: String, startIndex: Int): String? {
        var depth = 0
        var inString = false
        var escaped = false
        for (i in startIndex until source.length) {
            val ch = source[i]
            if (escaped) {
                escaped = false
                continue
            }
            if (ch == '\\' && inString) {
                escaped = true
                continue
            }
            if (ch == '"') {
                inString = !inString
                continue
            }
            if (!inString) {
                if (ch == '{') {
                    depth++
                } else if (ch == '}') {
                    depth--
                    if (depth == 0) {
                        return source.substring(startIndex, i + 1)
                    }
                }
            }
        }
        return null
    }

    private fun findObjectByKey(node: Any?, targetKey: String): JSONObject? {
        when (node) {
            is JSONObject -> {
                if (node.has(targetKey)) {
                    node.optJSONObject(targetKey)?.let { return it }
                }
                val keys = node.keys()
                while (keys.hasNext()) {
                    val k = keys.next()
                    findObjectByKey(node.opt(k), targetKey)?.let { return it }
                }
            }
            is JSONArray -> {
                for (i in 0 until node.length()) {
                    findObjectByKey(node.opt(i), targetKey)?.let { return it }
                }
            }
        }
        return null
    }

    private fun extractRunsOrSimpleText(obj: JSONObject?): String {
        if (obj == null) return ""
        val simple = obj.optString("simpleText").trim()
        if (simple.isNotEmpty()) return simple
        val runs = obj.optJSONArray("runs") ?: return ""
        val sb = StringBuilder()
        for (i in 0 until runs.length()) {
            val t = runs.optJSONObject(i)?.optString("text").orEmpty()
            sb.append(t)
        }
        return sb.toString().trim()
    }

    private fun pickHighestThumb(imageObj: JSONObject?): CommunityImage? {
        val thumbs = imageObj?.optJSONArray("thumbnails") ?: return null
        var bestUrl = ""
        var bestW = 0
        var bestH = 0
        var bestArea = -1L
        for (i in 0 until thumbs.length()) {
            val item = thumbs.optJSONObject(i) ?: continue
            val u = normalizeImageUrl(item.optString("url"))
            if (u.isBlank()) continue
            val w = item.optInt("width", 0)
            val h = item.optInt("height", 0)
            val area = w.toLong() * h.toLong()
            if (area >= bestArea) {
                bestArea = area
                bestUrl = u
                bestW = w
                bestH = h
            }
        }
        if (bestUrl.isBlank()) return null
        return CommunityImage(bestUrl, bestW, bestH)
    }

    private fun normalizeImageUrl(raw: String): String {
        var u = raw.replace("\\/", "/").replace("\\u0026", "&").trim()
        if (u.startsWith("//")) u = "https:$u"
        if (u.startsWith("http://", ignoreCase = true)) u = "https://${u.substring(7)}"
        return if (SocialMediaExtractor.isSafePublicHttpsUrl(u)) u else ""
    }

    private fun inferImageFormat(url: String): String {
        val lower = url.lowercase()
        return when {
            lower.contains(".png") -> "PNG"
            lower.contains(".webp") -> "WEBP"
            else -> "JPG"
        }
    }

    private fun fetchPostPageHtml(url: String): String? {
        if (!SocialMediaExtractor.isSafePublicHttpsUrl(url)) return null
        return runCatching {
            val req = Request.Builder()
                .url(url)
                .header("User-Agent", YoutubeDownloaderImpl.DESKTOP_USER_AGENT)
                .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
                .header("Accept-Language", "en-US,en;q=0.9")
                .header("Cookie", "PREF=f2=8000000; SOCS=CAI; CONSENT=YES+cb")
                .build()
            YoutubeDownloaderImpl.instance.apiClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return@use null
                resp.body?.string()
            }
        }.getOrNull()
    }
}
