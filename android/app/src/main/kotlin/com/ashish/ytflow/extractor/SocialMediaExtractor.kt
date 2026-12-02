package com.ashish.ytflow.extractor

import okhttp3.Cookie
import okhttp3.CookieJar
import okhttp3.FormBody
import okhttp3.HttpUrl
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Request
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.InetAddress
import java.net.URI
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.concurrent.ConcurrentHashMap
import java.util.regex.Pattern
import kotlin.math.max
import kotlin.math.min

/**
 * Unauthenticated public extractor for Instagram (Reels, Video Posts, Photo Posts, Carousels)
 * and Facebook (Reels, Watch Videos, Photo Posts, Multi-Photo Albums).
 *
 * Uses Android's built-in OkHttp + org.json with zero extra native libraries or logins.
 */
object SocialMediaExtractor {
    private const val DESKTOP_CHROME_UA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"
    private const val MOBILE_CHROME_UA =
        "Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Mobile Safari/537.36"
    private const val IG_APP_ID = "936619743392459"
    private const val IG_ASBD_ID = "129477"
    private const val DEFAULT_LSD = "AVqbxe3J_YA"

    private val INSTAGRAM_HOSTS = setOf(
        "instagram.com",
        "www.instagram.com",
        "m.instagram.com",
        "instagr.am",
        "www.instagr.am",
        "ddinstagram.com",
        "www.ddinstagram.com",
    )

    private val FACEBOOK_HOSTS = setOf(
        "facebook.com",
        "www.facebook.com",
        "m.facebook.com",
        "mbasic.facebook.com",
        "web.facebook.com",
        "fb.watch",
        "www.fb.watch",
        "fb.com",
        "www.fb.com",
        "l.facebook.com",
        "lm.facebook.com",
    )

    private val IG_SHORTCODE_REGEX = Regex(
        "instagram\\.com/(?:[^/]+/)?(?:reels?|p|tv)/([A-Za-z0-9_-]{5,32})",
        RegexOption.IGNORE_CASE,
    )
    private val IG_SHARE_REGEX = Regex(
        "instagram\\.com/share/(?:reel/|p/|s/)?([A-Za-z0-9_-]{5,48})",
        RegexOption.IGNORE_CASE,
    )
    private val FB_VIDEO_ID_REGEXES = listOf(
        Regex("/reels?/([0-9]{6,24})", RegexOption.IGNORE_CASE),
        Regex("/videos/(?:[^/]+/)?([0-9]{6,24})", RegexOption.IGNORE_CASE),
        Regex("[?&]v=([0-9]{6,24})"),
        Regex("[?&]fbid=([0-9]{6,24})"),
        Regex("[?&]story_fbid=([A-Za-z0-9_-]{6,48})"),
    )

    internal data class ParsedPostMedia(
        val id: String,
        val platform: String, // "instagram" or "facebook"
        val subType: String, // "reel", "video", "photo", "carousel"
        val title: String,
        val uploader: String,
        val pageUrl: String,
        val thumbnailUrl: String,
        val durationSeconds: Long,
        val hdVideoUrl: String = "",
        val hdWidth: Int = 0,
        val hdHeight: Int = 0,
        val sdVideoUrl: String = "",
        val sdWidth: Int = 0,
        val sdHeight: Int = 0,
        val audioOnlyUrl: String = "",
        val audioBitrateBps: Int = 0,
        val imageItems: List<ParsedSlideItem> = emptyList(),
        val carouselItems: List<ParsedSlideItem> = emptyList(),
    )

    internal data class ParsedSlideItem(
        val index: Int,
        val mediaKind: String, // "image" or "video"
        val url: String,
        val audioUrl: String = "",
        val needsMuxing: Boolean = false,
        val thumbnailUrl: String,
        val width: Int,
        val height: Int,
        val format: String, // "JPG", "PNG", "MP4"
        val qualityLabel: String,
    )

    /** Ephemeral per-call cookie jar so anonymous CSRF cookies flow within a single extraction only. */
    private class EphemeralCookieJar : CookieJar {
        private val store = ConcurrentHashMap<String, List<Cookie>>()

        override fun saveFromResponse(url: HttpUrl, cookies: List<Cookie>) {
            val host = url.host.lowercase()
            val merged = (store[host].orEmpty().filter { existing ->
                cookies.none { it.name == existing.name }
            } + cookies).filter { it.expiresAt > System.currentTimeMillis() }
            store[host] = merged
        }

        override fun loadForRequest(url: HttpUrl): List<Cookie> {
            val reqHost = url.host.lowercase()
            val out = mutableListOf<Cookie>()
            for ((cookieHost, list) in store) {
                if (reqHost == cookieHost || reqHost.endsWith(".$cookieHost")) {
                    out.addAll(list)
                }
            }
            return out
        }

        fun cookieValue(domainSuffix: String, name: String): String? {
            for ((host, list) in store) {
                if (host == domainSuffix || host.endsWith(".$domainSuffix")) {
                    list.firstOrNull { it.name == name }?.let { return it.value }
                }
            }
            return null
        }
    }

    fun looksLikeSocialHostPrefix(raw: String): Boolean {
        val lower = raw.trim().lowercase()
        val prefixes = listOf(
            "instagram.com/",
            "www.instagram.com/",
            "m.instagram.com/",
            "instagr.am/",
            "facebook.com/",
            "www.facebook.com/",
            "m.facebook.com/",
            "mbasic.facebook.com/",
            "web.facebook.com/",
            "fb.watch/",
            "fb.com/",
        )
        return prefixes.any { lower.startsWith(it) }
    }

    fun detectPlatform(url: String): String? {
        return try {
            val host = URI(url).host?.lowercase()?.trimEnd('.') ?: return null
            when {
                host in INSTAGRAM_HOSTS || host.endsWith(".instagram.com") -> "instagram"
                host in FACEBOOK_HOSTS || host.endsWith(".facebook.com") -> "facebook"
                else -> null
            }
        } catch (_: Exception) {
            null
        }
    }

    fun unwrapSocialRedirectUrl(rawUrl: String): String {
        return try {
            val uri = URI(rawUrl)
            val host = uri.host?.lowercase() ?: return rawUrl
            if (host == "l.facebook.com" || host == "lm.facebook.com") {
                val uParam = extractQueryParam(rawUrl, "u")?.let {
                    URLDecoder.decode(it, StandardCharsets.UTF_8.name())
                }
                if (!uParam.isNullOrBlank() && isSafePublicHttpsUrl(uParam)) {
                    return uParam
                }
            }
            rawUrl
        } catch (_: Exception) {
            rawUrl
        }
    }

    fun isSafePublicHttpsUrl(rawUrl: String): Boolean {
        val trimmed = rawUrl.trim()
        if (!trimmed.startsWith("https://", ignoreCase = true)) return false
        return try {
            val uri = URI(trimmed)
            val host = uri.host?.lowercase() ?: return false
            !isPrivateOrLocalHost(host)
        } catch (_: Exception) {
            false
        }
    }

    fun isPrivateOrLocalHost(hostRaw: String): Boolean {
        val host = hostRaw.trim().trimStart('[').trimEnd(']').lowercase()
        if (host.isEmpty()) return true
        if (host == "localhost" || host == "127.0.0.1" || host == "::1" || host == "0.0.0.0") {
            return true
        }
        // Reject RFC1918 / link-local / loopback IPv4 literals without needing DNS
        val ipv4Match = Regex("^(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})\\.(\\d{1,3})$").matchEntire(host)
        if (ipv4Match != null) {
            val a = ipv4Match.groupValues[1].toIntOrNull() ?: return true
            val b = ipv4Match.groupValues[2].toIntOrNull() ?: return true
            if (a == 127 || a == 10 || a == 0) return true
            if (a == 169 && b == 254) return true
            if (a == 172 && b in 16..31) return true
            if (a == 192 && b == 168) return true
            if (a == 100 && b in 64..127) return true
        }
        return try {
            val addr = InetAddress.getByName(host)
            addr.isLoopbackAddress ||
                addr.isLinkLocalAddress ||
                addr.isSiteLocalAddress ||
                addr.isAnyLocalAddress
        } catch (_: Exception) {
            false
        }
    }

    fun extractInstagramShortcode(url: String): String? {
        IG_SHORTCODE_REGEX.find(url)?.groupValues?.getOrNull(1)?.let { return it }
        try {
            val uri = URI(url)
            val host = uri.host?.lowercase() ?: ""
            if (host == "instagr.am" || host == "www.instagr.am") {
                val segs = uri.path.split('/').filter { it.isNotBlank() }
                if (segs.size >= 2 && segs[0].lowercase() in setOf("p", "reel", "reels", "tv")) {
                    return segs[1]
                }
                if (segs.size == 1 && segs[0].length >= 5) {
                    return segs[0]
                }
            }
        } catch (_: Exception) {
        }
        return null
    }

    fun isInstagramStoryUrl(url: String): Boolean {
        return Regex("instagram\\.com/stories/", RegexOption.IGNORE_CASE).containsMatchIn(url)
    }

    fun extractSocialMap(rawUrl: String): Map<String, Any?> {
        val unwrapped = unwrapSocialRedirectUrl(rawUrl)
        val platform = detectPlatform(unwrapped)
            ?: throw IllegalArgumentException("Unsupported social link.")

        val parsed = when (platform) {
            "instagram" -> extractInstagramPost(unwrapped)
            "facebook" -> extractFacebookPost(unwrapped)
            else -> throw IllegalArgumentException("Unsupported platform.")
        }
        return toAnalyzerResultMap(parsed)
    }

    fun resolveFreshSocialStreams(
        pageUrl: String,
        targetHeight: Int,
        isAudioOnly: Boolean,
        itemIndex: Int = -1,
    ): Pair<String?, String?> {
        val parsed = when (detectPlatform(unwrapSocialRedirectUrl(pageUrl))) {
            "instagram" -> extractInstagramPost(unwrapSocialRedirectUrl(pageUrl))
            "facebook" -> extractFacebookPost(unwrapSocialRedirectUrl(pageUrl))
            else -> return Pair(null, null)
        }

        if (itemIndex >= 0) {
            val slide = parsed.carouselItems.firstOrNull { it.index == itemIndex }
                ?: parsed.imageItems.firstOrNull { it.index == itemIndex }
            if (slide != null) {
                return if (slide.mediaKind == "image") {
                    Pair(slide.url, null)
                } else {
                    Pair(slide.url, slide.audioUrl.takeIf { it.isNotBlank() })
                }
            }
        }

        if (isAudioOnly) {
            val audioSource = parsed.audioOnlyUrl.takeIf { it.isNotBlank() }
                ?: parsed.sdVideoUrl.takeIf { it.isNotBlank() }
                ?: parsed.hdVideoUrl.takeIf { it.isNotBlank() }
            return Pair(null, audioSource)
        }

        val wantSd = targetHeight in 1..540
        val chosenVideo = when {
            wantSd && parsed.sdVideoUrl.isNotBlank() -> parsed.sdVideoUrl
            parsed.hdVideoUrl.isNotBlank() -> parsed.hdVideoUrl
            parsed.sdVideoUrl.isNotBlank() -> parsed.sdVideoUrl
            else -> parsed.carouselItems.firstOrNull { it.mediaKind == "video" }?.url
        }
        val needsAudio = parsed.audioOnlyUrl.takeIf {
            it.isNotBlank() && chosenVideo == parsed.hdVideoUrl && parsed.sdVideoUrl.isBlank()
        }
        return Pair(chosenVideo, needsAudio)
    }

    private fun buildSocialClient(cookieJar: EphemeralCookieJar): OkHttpClient {
        val ssrfGuard = Interceptor { chain ->
            val req = chain.request()
            val urlStr = req.url.toString()
            if (!req.url.isHttps || isPrivateOrLocalHost(req.url.host)) {
                throw IOException("Blocked unsafe redirect target: $urlStr")
            }
            chain.proceed(req)
        }
        return YoutubeDownloaderImpl.instance.apiClient.newBuilder()
            .cookieJar(cookieJar)
            .addInterceptor(ssrfGuard)
            .followRedirects(true)
            .followSslRedirects(true)
            .build()
    }

    private fun fetchText(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String> = emptyMap(),
    ): Pair<String, String>? {
        if (!isSafePublicHttpsUrl(url)) return null
        val builder = Request.Builder()
            .url(url)
            .header("User-Agent", DESKTOP_CHROME_UA)
            .header("Accept-Language", "en-US,en;q=0.9")
        for ((k, v) in headers) {
            builder.header(k, v)
        }
        return try {
            client.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val finalUrl = resp.request.url.toString()
                if (!isSafePublicHttpsUrl(finalUrl)) return null
                val body = resp.body?.string() ?: return null
                Pair(finalUrl, body)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun extractInstagramPost(rawUrl: String): ParsedPostMedia {
        if (isInstagramStoryUrl(rawUrl)) {
            throw IllegalArgumentException(
                "Instagram Stories require login and aren't supported. Public Reels & Posts work without login.",
            )
        }

        val jar = EphemeralCookieJar()
        val client = buildSocialClient(jar)

        var workingUrl = rawUrl
        var shortcode = extractInstagramShortcode(workingUrl)
        var prefetchedPageHtml: String? = null

        // Resolve /share/... or instagr.am links first to reveal canonical shortcode
        if (shortcode.isNullOrBlank() || IG_SHARE_REGEX.containsMatchIn(workingUrl)) {
            val resolved = fetchText(
                client,
                workingUrl,
                mapOf(
                    "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                    "Sec-Fetch-Dest" to "document",
                    "Sec-Fetch-Mode" to "navigate",
                ),
            )
            if (resolved != null) {
                workingUrl = resolved.first
                prefetchedPageHtml = resolved.second
                if (isInstagramStoryUrl(workingUrl)) {
                    throw IllegalArgumentException(
                        "Instagram Stories require login and aren't supported.",
                    )
                }
                shortcode = extractInstagramShortcode(workingUrl)
                    ?: Regex("\"shortcode\"\\s*:\\s*\"([A-Za-z0-9_-]{5,32})\"")
                        .find(resolved.second)?.groupValues?.getOrNull(1)
            }
        }

        if (shortcode.isNullOrBlank()) {
            throw IllegalArgumentException(
                "Could not recognize an Instagram Reel or Post shortcode from this link.",
            )
        }

        val canonicalUrl = if (workingUrl.contains("/reel", ignoreCase = true)) {
            "https://www.instagram.com/reel/$shortcode/"
        } else {
            "https://www.instagram.com/p/$shortcode/"
        }

        // Strategy 1: Fetch main page HTML & parse embedded JSON / meta tags (+ populate CSRF cookies)
        val mainPageResult = prefetchedPageHtml?.let { Pair(workingUrl, it) } ?: fetchText(
            client,
            canonicalUrl,
            mapOf(
                "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                "Sec-Fetch-Dest" to "document",
                "Sec-Fetch-Mode" to "navigate",
                "Sec-Fetch-Site" to "none",
            ),
        )
        if (mainPageResult != null && !looksLikeInstagramLoginGate(mainPageResult.first, mainPageResult.second)) {
            parseInstagramHtml(mainPageResult.second, shortcode, canonicalUrl)?.let { return it }
        }

        // Extract dynamic LSD token from page if present
        val lsdToken = mainPageResult?.second?.let { html ->
            Regex("\\[\"LSD\",\\[\\],\\{\"token\":\"([^\"]+)\"").find(html)?.groupValues?.getOrNull(1)
        } ?: DEFAULT_LSD
        val csrfToken = jar.cookieValue("instagram.com", "csrftoken") ?: ""

        // Strategy 2: Public Instagram GraphQL POST (/graphql/query & /api/graphql)
        val variables = JSONObject().apply {
            put("shortcode", shortcode)
            put("fetch_tagged_user_count", JSONObject.NULL)
            put("hoisted_comment_id", JSONObject.NULL)
            put("hoisted_reply_id", JSONObject.NULL)
        }.toString()

        val docIds = listOf("8845758582119845", "10015901848480474")
        val gqlEndpoints = listOf(
            "https://www.instagram.com/graphql/query",
            "https://www.instagram.com/api/graphql",
        )
        for (endpoint in gqlEndpoints) {
            for (docId in docIds) {
                val formBody = FormBody.Builder()
                    .add("variables", variables)
                    .add("doc_id", docId)
                    .add("lsd", lsdToken)
                    .build()
                val reqBuilder = Request.Builder()
                    .url(endpoint)
                    .post(formBody)
                    .header("User-Agent", DESKTOP_CHROME_UA)
                    .header("Accept", "*/*")
                    .header("Accept-Language", "en-US,en;q=0.9")
                    .header("Content-Type", "application/x-www-form-urlencoded")
                    .header("X-IG-App-ID", IG_APP_ID)
                    .header("X-ASBD-ID", IG_ASBD_ID)
                    .header("X-FB-LSD", lsdToken)
                    .header("Referer", canonicalUrl)
                    .header("Origin", "https://www.instagram.com")
                if (csrfToken.isNotBlank()) {
                    reqBuilder.header("X-CSRFToken", csrfToken)
                }
                val gqlText = try {
                    client.newCall(reqBuilder.build()).execute().use { resp ->
                        if (resp.isSuccessful) resp.body?.string() else null
                    }
                } catch (_: Exception) {
                    null
                }
                if (!gqlText.isNullOrBlank()) {
                    parseInstagramGraphQlJson(gqlText, shortcode, canonicalUrl)?.let { return it }
                }
            }
        }

        // Strategy 3: Public Instagram Embed Captioned HTML (bypasses main page login prompts on many public posts)
        val embedUrls = listOf(
            "https://www.instagram.com/p/$shortcode/embed/captioned/",
            "https://www.instagram.com/reel/$shortcode/embed/captioned/",
        )
        for (embedUrl in embedUrls) {
            val embedResp = fetchText(
                client,
                embedUrl,
                mapOf(
                    "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
                    "Referer" to "https://www.instagram.com/",
                    "Sec-Fetch-Dest" to "iframe",
                    "Sec-Fetch-Mode" to "navigate",
                ),
            ) ?: continue
            parseInstagramEmbedHtml(embedResp.second, shortcode, canonicalUrl)?.let { return it }
        }

        // Strategy 4: Mobile web UA fallback on canonical page
        val mobileResp = fetchText(
            client,
            canonicalUrl,
            mapOf(
                "User-Agent" to MOBILE_CHROME_UA,
                "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            ),
        )
        if (mobileResp != null && !looksLikeInstagramLoginGate(mobileResp.first, mobileResp.second)) {
            parseInstagramHtml(mobileResp.second, shortcode, canonicalUrl)?.let { return it }
        }

        throw IllegalStateException(
            "This Instagram post is private, removed, or requires Instagram login. Only public Reels & Posts can be downloaded.",
        )
    }

    private fun looksLikeInstagramLoginGate(finalUrl: String, html: String): Boolean {
        if (finalUrl.contains("/accounts/login", ignoreCase = true)) return true
        val hasLoginForm = html.contains("loginForm", ignoreCase = true) ||
            html.contains("\"is_logged_in\":false", ignoreCase = true)
        val hasAnyMedia = html.contains("video_url", ignoreCase = true) ||
            html.contains("video_versions", ignoreCase = true) ||
            html.contains("xdt_shortcode_media", ignoreCase = true) ||
            html.contains("property=\"og:video\"", ignoreCase = true) ||
            html.contains("property=\"og:image\"", ignoreCase = true)
        return hasLoginForm && !hasAnyMedia
    }

    internal fun parseInstagramGraphQlJson(
        rawJson: String,
        shortcode: String,
        canonicalUrl: String,
    ): ParsedPostMedia? {
        return try {
            val root = JSONObject(rawJson)
            val data = root.optJSONObject("data") ?: root
            val media = data.optJSONObject("xdt_shortcode_media")
                ?: data.optJSONObject("shortcode_media")
                ?: findMediaObjectRecursive(data, depth = 0)
                ?: return null
            parseIgMediaNode(media, shortcode, canonicalUrl)
        } catch (_: Exception) {
            null
        }
    }

    internal fun parseInstagramHtml(
        html: String,
        shortcode: String,
        canonicalUrl: String,
    ): ParsedPostMedia? {
        // 1. Inspect embedded ScheduledServerJS / <script type="application/json"> payloads
        val jsonScripts = Regex("<script[^>]*type=[\"']application/json[\"'][^>]*>([\\s\\S]*?)</script>", RegexOption.IGNORE_CASE)
            .findAll(html)
        for (match in jsonScripts) {
            val jsonText = match.groupValues[1].trim()
            if (!jsonText.contains("video_versions") &&
                !jsonText.contains("xdt_shortcode_media") &&
                !jsonText.contains("carousel_media") &&
                !jsonText.contains("image_versions2")
            ) {
                continue
            }
            val parsed = parseInstagramGraphQlJson(jsonText, shortcode, canonicalUrl)
            if (parsed != null) return parsed
        }

        // 2. Fallback: direct regex extraction for escaped GraphQL/V1 video & image URLs + OpenGraph tags
        val videoUrl = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("\"video_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("<meta[^>]+property=[\"']og:video:secure_url[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                Regex("<meta[^>]+property=[\"']og:video[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
            ),
        )
        val rawOgImage = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("\"display_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("<meta[^>]+property=[\"']og:image[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
            ),
        )
        val ogImage = rawOgImage.takeIf { isValidPostImageUrl(it) } ?: ""

        val title = cleanMetaTitle(
            extractMetaContent(html, "og:title") ?: extractMetaContent(html, "twitter:title"),
            fallback = "Instagram ${if (canonicalUrl.contains("/reel")) "Reel" else "Post"} ($shortcode)",
        )
        val uploader = extractInstagramHandle(html, title)

        if (videoUrl.isNotBlank()) {
            return ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = if (canonicalUrl.contains("/reel")) "reel" else "video",
                title = title,
                uploader = uploader,
                pageUrl = canonicalUrl,
                thumbnailUrl = ogImage,
                durationSeconds = 0L,
                hdVideoUrl = videoUrl,
                hdHeight = 1080,
                hdWidth = 608,
            )
        }
        if (ogImage.isNotBlank()) {
            val slide = ParsedSlideItem(
                index = 0,
                mediaKind = "image",
                url = ogImage,
                thumbnailUrl = ogImage,
                width = 1080,
                height = 1080,
                format = inferImageFormatFromUrl(ogImage),
                qualityLabel = "HD Photo",
            )
            return ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = "photo",
                title = title,
                uploader = uploader,
                pageUrl = canonicalUrl,
                thumbnailUrl = ogImage,
                durationSeconds = 0L,
                imageItems = listOf(slide),
                carouselItems = listOf(slide),
            )
        }
        return null
    }

    internal fun parseInstagramEmbedHtml(
        html: String,
        shortcode: String,
        canonicalUrl: String,
    ): ParsedPostMedia? {
        // 1. Check embedded contextJSON / gql_data JSON object inside embed scripts
        val contextMatch = Regex("\"gql_data\"\\s*:\\s*(\\{[\\s\\S]*?\"shortcode_media\"[\\s\\S]*?\\})\\s*,\\s*\"context\"")
            .find(html)
        if (contextMatch != null) {
            parseInstagramGraphQlJson(contextMatch.groupValues[1], shortcode, canonicalUrl)?.let {
                return it
            }
        }

        // Look for TimeSlice context JSON or direct shortcode_media block
        val escapedJsonCandidate = extractBalancedJsonNear(html, "shortcode_media")
        if (escapedJsonCandidate != null) {
            parseInstagramGraphQlJson(escapedJsonCandidate, shortcode, canonicalUrl)?.let {
                return it
            }
        }

        // 2. HTML tag fallback inside Embed DOM
        val videoUrl = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("\"video_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("<video[^>]+src=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
            ),
        )
        val embedImg = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("<img[^>]*class=[\"'][^\"']*EmbeddedMediaImage[^\"']*[\"'][^>]*src=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                Regex("<img[^>]*src=[\"'](https://[^\"']+)[\"'][^>]*class=[\"'][^\"']*EmbeddedMediaImage[^\"']*[\"']", RegexOption.IGNORE_CASE),
                Regex("\"display_url\"\\s*:\\s*\"(https:[^\"]+)\""),
            ),
        ).takeIf { isValidPostImageUrl(it) } ?: ""

        val userHandle = Regex("class=[\"'][^\"']*UsernameText[^\"']*[\"'][^>]*>([^<]+)<", RegexOption.IGNORE_CASE)
            .find(html)?.groupValues?.getOrNull(1)?.trim()
            ?.let { if (it.startsWith("@")) it else "@$it" }
            ?: "Instagram Creator"
        val captionRaw = Regex("<div[^>]*class=[\"'][^\"']*Caption[\"'][^>]*>([\\s\\S]*?)</div>", RegexOption.IGNORE_CASE)
            .find(html)?.groupValues?.getOrNull(1)
            ?.replace(Regex("<[^>]+>"), " ")
            ?.let { htmlUnescape(it).trim() }
            ?.takeIf { it.isNotBlank() }
        val title = captionRaw?.take(90)
            ?: "Instagram ${if (canonicalUrl.contains("/reel")) "Reel" else "Post"} by $userHandle"

        if (videoUrl.isNotBlank()) {
            return ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = if (canonicalUrl.contains("/reel")) "reel" else "video",
                title = title,
                uploader = userHandle,
                pageUrl = canonicalUrl,
                thumbnailUrl = embedImg,
                durationSeconds = 0L,
                hdVideoUrl = videoUrl,
                hdHeight = 1080,
                hdWidth = 608,
            )
        }

        if (embedImg.isNotBlank()) {
            val slide = ParsedSlideItem(
                index = 0,
                mediaKind = "image",
                url = embedImg,
                thumbnailUrl = embedImg,
                width = 1080,
                height = 1080,
                format = inferImageFormatFromUrl(embedImg),
                qualityLabel = "HD Photo",
            )
            return ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = "photo",
                title = title,
                uploader = userHandle,
                pageUrl = canonicalUrl,
                thumbnailUrl = embedImg,
                durationSeconds = 0L,
                imageItems = listOf(slide),
                carouselItems = listOf(slide),
            )
        }
        return null
    }

    private fun JSONObject.safeStr(key: String): String {
        if (isNull(key)) return ""
        val raw = optString(key, "")
        return if (raw == "null") "" else raw
    }

    private fun parseIgMediaNode(
        node: JSONObject,
        shortcode: String,
        canonicalUrl: String,
    ): ParsedPostMedia? {
        val ownerObj = node.optJSONObject("owner") ?: node.optJSONObject("user")
        val username = ownerObj?.safeStr("username")?.takeIf { it.isNotBlank() }
            ?.let { "@$it" }
            ?: ownerObj?.safeStr("full_name")?.takeIf { it.isNotBlank() }
            ?: "Instagram Creator"

        val captionText = node.optJSONObject("edge_media_to_caption")
            ?.optJSONArray("edges")
            ?.optJSONObject(0)
            ?.optJSONObject("node")
            ?.safeStr("text")
            ?.takeIf { it.isNotBlank() }
            ?: node.optJSONObject("caption")?.safeStr("text")?.takeIf { it.isNotBlank() }
            ?: ""

        val defaultLabel = if (canonicalUrl.contains("/reel")) "Instagram Reel ($shortcode)" else "Instagram Post ($shortcode)"
        val cleanTitle = captionText
            .replace(Regex("\\s+"), " ")
            .trim()
            .take(96)
            .ifBlank { "$defaultLabel by $username" }

        val duration = node.optDouble("video_duration", 0.0).toLong().coerceAtLeast(0L)

        // Case 1: Multi-item Carousel (edge_sidecar_to_children or carousel_media)
        val sidecarEdges = node.optJSONObject("edge_sidecar_to_children")?.optJSONArray("edges")
        val carouselMedia = node.optJSONArray("carousel_media")
        val slides = mutableListOf<ParsedSlideItem>()

        if (sidecarEdges != null && sidecarEdges.length() > 0) {
            for (i in 0 until sidecarEdges.length()) {
                val child = sidecarEdges.optJSONObject(i)?.optJSONObject("node") ?: continue
                parseIgSingleSlide(child, i)?.let { slides.add(it) }
            }
        } else if (carouselMedia != null && carouselMedia.length() > 0) {
            for (i in 0 until carouselMedia.length()) {
                val child = carouselMedia.optJSONObject(i) ?: continue
                parseIgSingleSlide(child, i)?.let { slides.add(it) }
            }
        }

        if (slides.size > 1) {
            val imageSlides = slides.filter { it.mediaKind == "image" }
            val firstVideo = slides.firstOrNull { it.mediaKind == "video" }
            val thumb = slides.firstOrNull { it.thumbnailUrl.isNotBlank() }?.thumbnailUrl ?: ""
            return ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = "carousel",
                title = cleanTitle,
                uploader = username,
                pageUrl = canonicalUrl,
                thumbnailUrl = thumb,
                durationSeconds = duration,
                hdVideoUrl = firstVideo?.url ?: "",
                hdHeight = firstVideo?.height ?: 0,
                hdWidth = firstVideo?.width ?: 0,
                imageItems = imageSlides,
                carouselItems = slides,
            )
        }

        // Case 2: Single Video / Reel (or single slide parsed above)
        val singleSlide = slides.firstOrNull() ?: parseIgSingleSlide(node, 0) ?: return null
        return if (singleSlide.mediaKind == "video") {
            ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = if (canonicalUrl.contains("/reel") || node.optString("product_type") == "clips") {
                    "reel"
                } else {
                    "video"
                },
                title = cleanTitle,
                uploader = username,
                pageUrl = canonicalUrl,
                thumbnailUrl = singleSlide.thumbnailUrl,
                durationSeconds = duration,
                hdVideoUrl = singleSlide.url,
                hdWidth = singleSlide.width,
                hdHeight = singleSlide.height,
            )
        } else {
            ParsedPostMedia(
                id = "ig_$shortcode",
                platform = "instagram",
                subType = "photo",
                title = cleanTitle,
                uploader = username,
                pageUrl = canonicalUrl,
                thumbnailUrl = singleSlide.thumbnailUrl,
                durationSeconds = 0L,
                imageItems = listOf(singleSlide),
                carouselItems = listOf(singleSlide),
            )
        }
    }

    private fun parseIgSingleSlide(node: JSONObject, index: Int): ParsedSlideItem? {
        val dims = node.optJSONObject("dimensions")
        var width = dims?.optInt("width", 0) ?: node.optInt("original_width", 0)
        var height = dims?.optInt("height", 0) ?: node.optInt("original_height", 0)

        val thumb = pickBestIgImageCandidate(node) ?: ""

        // Check video_url or video_versions[]
        val directVideo = unescapeSocialUrl(node.safeStr("video_url"))
        val videoVersions = node.optJSONArray("video_versions")
        var bestVideoUrl = directVideo.takeIf { isSafePublicHttpsUrl(it) } ?: ""

        if (videoVersions != null && videoVersions.length() > 0) {
            var bestArea = -1L
            for (i in 0 until videoVersions.length()) {
                val v = videoVersions.optJSONObject(i) ?: continue
                val url = unescapeSocialUrl(v.safeStr("url"))
                if (!isSafePublicHttpsUrl(url)) continue
                val w = v.optInt("width", 0)
                val h = v.optInt("height", 0)
                val area = max(1L, w.toLong() * max(1, h).toLong())
                if (bestVideoUrl.isBlank() || area > bestArea) {
                    bestArea = area
                    bestVideoUrl = url
                    if (w > 0) width = w
                    if (h > 0) height = h
                }
            }
        }

        val isVideo = node.optBoolean("is_video", false) || bestVideoUrl.isNotBlank()
        if (isVideo && bestVideoUrl.isNotBlank()) {
            val hLabel = if (height > 0) min(1080, height) else 720
            return ParsedSlideItem(
                index = index,
                mediaKind = "video",
                url = bestVideoUrl,
                thumbnailUrl = thumb,
                width = width,
                height = height.takeIf { it > 0 } ?: 1080,
                format = "MP4",
                qualityLabel = "${hLabel}p HD",
            )
        }

        if (thumb.isNotBlank()) {
            val fmt = inferImageFormatFromUrl(thumb)
            val qLabel = if (width > 0 && height > 0) "${width}×${height} Photo" else "HD Photo"
            return ParsedSlideItem(
                index = index,
                mediaKind = "image",
                url = thumb,
                thumbnailUrl = thumb,
                width = width,
                height = height,
                format = fmt,
                qualityLabel = qLabel,
            )
        }
        return null
    }

    private fun pickBestIgImageCandidate(node: JSONObject): String? {
        val candidates = mutableListOf<Triple<String, Int, Int>>()
        node.optJSONArray("display_resources")?.let { arr ->
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val u = unescapeSocialUrl(obj.safeStr("src"))
                if (isValidPostImageUrl(u)) {
                    candidates.add(Triple(u, obj.optInt("config_width", 0), obj.optInt("config_height", 0)))
                }
            }
        }
        node.optJSONObject("image_versions2")?.optJSONArray("candidates")?.let { arr ->
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val u = unescapeSocialUrl(obj.safeStr("url"))
                if (isValidPostImageUrl(u)) {
                    candidates.add(Triple(u, obj.optInt("width", 0), obj.optInt("height", 0)))
                }
            }
        }
        val displayUrl = unescapeSocialUrl(node.safeStr("display_url"))
        if (isValidPostImageUrl(displayUrl)) {
            candidates.add(Triple(displayUrl, 1080, 1080))
        }
        val thumbSrc = unescapeSocialUrl(node.safeStr("thumbnail_src"))
        if (isValidPostImageUrl(thumbSrc)) {
            candidates.add(Triple(thumbSrc, 640, 640))
        }
        return candidates.maxByOrNull { it.second.toLong() * max(1, it.third).toLong() }?.first
    }

    private fun findMediaObjectRecursive(obj: JSONObject?, depth: Int): JSONObject? {
        if (obj == null || depth > 7) return null
        if (obj.has("video_versions") ||
            obj.has("video_url") ||
            obj.has("edge_sidecar_to_children") ||
            obj.has("carousel_media") ||
            obj.has("display_resources")
        ) {
            return obj
        }
        val keys = obj.keys()
        while (keys.hasNext()) {
            val k = keys.next()
            val childObj = obj.optJSONObject(k)
            if (childObj != null) {
                findMediaObjectRecursive(childObj, depth + 1)?.let { return it }
            }
            val childArr = obj.optJSONArray(k)
            if (childArr != null) {
                for (i in 0 until min(childArr.length(), 15)) {
                    findMediaObjectRecursive(childArr.optJSONObject(i), depth + 1)?.let { return it }
                }
            }
        }
        return null
    }

    // -------------------- Facebook Public Extractor --------------------

    private fun extractFacebookPost(rawUrl: String): ParsedPostMedia {
        val jar = EphemeralCookieJar()
        val client = buildSocialClient(jar)

        val desktopHeaders = mapOf(
            "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "Sec-Fetch-Dest" to "document",
            "Sec-Fetch-Mode" to "navigate",
            "Sec-Fetch-Site" to "none",
            "Sec-Fetch-User" to "?1",
            "Upgrade-Insecure-Requests" to "1",
        )

        var canonicalUrl = rawUrl
        val desktopResp = fetchText(client, rawUrl, desktopHeaders)
        if (desktopResp != null) {
            canonicalUrl = normalizeFacebookCanonicalUrl(desktopResp.first)
            parseFacebookHtml(desktopResp.second, canonicalUrl)?.let { return it }
        }

        // Fallback 1: Facebook Video Embed Plugin (cleanly exposes public HD/SD MP4 streams)
        val encodedCanonical = URLEncoder.encode(canonicalUrl, StandardCharsets.UTF_8.name())
        val pluginUrl = "https://www.facebook.com/plugins/video.php?href=$encodedCanonical&show_text=0"
        val pluginResp = fetchText(
            client,
            pluginUrl,
            desktopHeaders + ("Referer" to "https://www.facebook.com/"),
        )
        if (pluginResp != null) {
            parseFacebookHtml(pluginResp.second, canonicalUrl)?.let { return it }
        }

        // Fallback 2: Mobile / Basic HTML (video_redirect & full-res photo posts)
        val mobileUrl = toFacebookHostVariant(canonicalUrl, "mbasic.facebook.com")
        val mobileResp = fetchText(
            client,
            mobileUrl,
            mapOf(
                "User-Agent" to MOBILE_CHROME_UA,
                "Accept" to "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            ),
        )
        if (mobileResp != null) {
            parseFacebookHtml(mobileResp.second, canonicalUrl)?.let { return it }
        }

        throw IllegalStateException(
            "This Facebook post or reel is private, deleted, or behind a login wall. Only public Facebook Reels, Videos & Posts are supported.",
        )
    }

    internal fun normalizeFacebookCanonicalUrl(url: String): String {
        return try {
            val uri = URI(url)
            val host = uri.host?.lowercase() ?: return url
            if (host == "m.facebook.com" || host == "mbasic.facebook.com" || host == "web.facebook.com") {
                url.replaceFirst(host, "www.facebook.com", ignoreCase = true)
            } else {
                url
            }
        } catch (_: Exception) {
            url
        }
    }

    private fun toFacebookHostVariant(url: String, targetHost: String): String {
        return try {
            val host = URI(url).host ?: return url
            url.replaceFirst(host, targetHost, ignoreCase = true)
        } catch (_: Exception) {
            url
        }
    }

    internal fun parseFacebookHtml(html: String, canonicalUrl: String): ParsedPostMedia? {
        val hdUrl = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("\"browser_native_hd_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"playable_url_quality_hd\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"hd_src_no_ratelimit\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"hd_src\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("hd_src\\s*:\\s*\"(https:[^\"]+)\""),
            ),
        )
        var sdUrl = extractFirstEscapedUrl(
            html,
            listOf(
                Regex("\"browser_native_sd_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"playable_url\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"sd_src_no_ratelimit\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("\"sd_src\"\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("sd_src\\s*:\\s*\"(https:[^\"]+)\""),
                Regex("<meta[^>]+property=[\"']og:video:secure_url[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                Regex("<meta[^>]+property=[\"']og:video[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
            ),
        )

        if (sdUrl.isBlank()) {
            // Check mbasic /video_redirect/?src=... href
            val redirectMatch = Regex("href=[\"'][^\"']*video_redirect/\\?src=([^\"'&]+)", RegexOption.IGNORE_CASE)
                .find(html)?.groupValues?.getOrNull(1)
            if (!redirectMatch.isNullOrBlank()) {
                val decoded = runCatching {
                    URLDecoder.decode(redirectMatch, StandardCharsets.UTF_8.name())
                }.getOrNull() ?: ""
                if (isSafePublicHttpsUrl(decoded)) {
                    sdUrl = decoded
                }
            }
        }

        // Parse adaptive DASH XML (dash_manifest) if present for HD or audio-only stream
        var dashVideoUrl = ""
        var dashVideoWidth = 0
        var dashVideoHeight = 0
        var dashAudioUrl = ""
        var dashAudioBitrate = 0

        val dashRaw = Regex("\"dash_manifest\"\\s*:\\s*\"([^\"]+)\"").find(html)?.groupValues?.getOrNull(1)
        if (!dashRaw.isNullOrBlank()) {
            val dashXml = unescapeSocialUrl(dashRaw)
            val parsedDash = parseFacebookDashManifest(dashXml)
            if (parsedDash != null) {
                dashVideoUrl = parsedDash.videoUrl
                dashVideoWidth = parsedDash.videoWidth
                dashVideoHeight = parsedDash.videoHeight
                dashAudioUrl = parsedDash.audioUrl
                dashAudioBitrate = parsedDash.audioBitrateBps
            }
        }

        val durationMs = Regex("\"playable_duration_in_ms\"\\s*:\\s*(\\d+)")
            .find(html)?.groupValues?.getOrNull(1)?.toLongOrNull() ?: 0L
        val durationSec = if (durationMs > 0L) durationMs / 1000L else 0L

        val fbId = extractFacebookPostId(canonicalUrl)
        val rawOgTitle = extractMetaContent(html, "og:title")
            ?: extractMetaContent(html, "twitter:title")
            ?: Regex("<title[^>]*>([^<]+)</title>", RegexOption.IGNORE_CASE).find(html)?.groupValues?.getOrNull(1)
        val uploader = extractFacebookUploader(html, rawOgTitle)
        val isReel = canonicalUrl.contains("/reel", ignoreCase = true) ||
            canonicalUrl.contains("/share/r/", ignoreCase = true)
        val defaultTitle = if (isReel) "Facebook Reel ($fbId)" else "Facebook Post ($fbId)"
        val cleanTitle = cleanMetaTitle(rawOgTitle, fallback = defaultTitle)

        // Extract images for thumbnail / Photo Post / Multi-photo post
        val photos = extractFacebookPhotoItems(html)
        val thumbnail = photos.firstOrNull()?.url
            ?: extractFirstEscapedUrl(
                html,
                listOf(
                    Regex("\"preferred_thumbnail\"\\s*:\\s*\\{[^}]*\"uri\"\\s*:\\s*\"(https:[^\"]+)\""),
                    Regex("<meta[^>]+property=[\"']og:image[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                ),
            ).takeIf { isValidPostImageUrl(it) }
            ?: ""

        // If progressive video OR DASH video exists, return video result
        val effectiveHd = hdUrl.ifBlank {
            if (dashVideoUrl.isNotBlank() && dashAudioUrl.isNotBlank()) dashVideoUrl else ""
        }
        if (effectiveHd.isNotBlank() || sdUrl.isNotBlank()) {
            val hdNeedsMux = hdUrl.isBlank() && effectiveHd == dashVideoUrl && dashAudioUrl.isNotBlank()
            return ParsedPostMedia(
                id = "fb_$fbId",
                platform = "facebook",
                subType = if (isReel) "reel" else "video",
                title = cleanTitle,
                uploader = uploader,
                pageUrl = canonicalUrl,
                thumbnailUrl = thumbnail,
                durationSeconds = durationSec,
                hdVideoUrl = effectiveHd,
                hdWidth = if (hdUrl.isNotBlank()) 1280 else dashVideoWidth,
                hdHeight = if (hdUrl.isNotBlank()) 720 else dashVideoHeight.takeIf { it > 0 } ?: 720,
                sdVideoUrl = sdUrl,
                sdWidth = 640,
                sdHeight = 480,
                audioOnlyUrl = if (hdNeedsMux || dashAudioUrl.isNotBlank()) dashAudioUrl else "",
                audioBitrateBps = dashAudioBitrate,
            )
        }

        // Photo post or Multi-photo album
        if (photos.isNotEmpty()) {
            val subType = if (photos.size > 1) "carousel" else "photo"
            return ParsedPostMedia(
                id = "fb_$fbId",
                platform = "facebook",
                subType = subType,
                title = cleanTitle,
                uploader = uploader,
                pageUrl = canonicalUrl,
                thumbnailUrl = photos.first().thumbnailUrl,
                durationSeconds = 0L,
                imageItems = photos,
                carouselItems = photos,
            )
        }

        return null
    }

    internal data class DashSelection(
        val videoUrl: String,
        val videoWidth: Int,
        val videoHeight: Int,
        val audioUrl: String,
        val audioBitrateBps: Int,
    )

    internal fun parseFacebookDashManifest(xml: String): DashSelection? {
        if (!xml.contains("<Representation", ignoreCase = true)) return null
        val reps = Regex("<Representation([^>]*)>([\\s\\S]*?)</Representation>", RegexOption.IGNORE_CASE)
            .findAll(xml)

        var bestVidUrl = ""
        var bestVidH = 0
        var bestVidW = 0
        var bestVidBw = -1
        var bestAudUrl = ""
        var bestAudBw = -1

        for (m in reps) {
            val attrs = m.groupValues[1]
            val inner = m.groupValues[2]
            val baseUrlRaw = Regex("<BaseURL>([\\s\\S]*?)</BaseURL>", RegexOption.IGNORE_CASE)
                .find(inner)?.groupValues?.getOrNull(1)
                ?.trim()
                ?: continue
            val baseUrl = unescapeSocialUrl(baseUrlRaw)
            if (!isSafePublicHttpsUrl(baseUrl)) continue

            val mime = Regex("mimeType=[\"']([^\"']+)[\"']", RegexOption.IGNORE_CASE)
                .find(attrs)?.groupValues?.getOrNull(1)?.lowercase() ?: ""
            val bw = Regex("bandwidth=[\"'](\\d+)[\"']", RegexOption.IGNORE_CASE)
                .find(attrs)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
            val w = Regex("width=[\"'](\\d+)[\"']", RegexOption.IGNORE_CASE)
                .find(attrs)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
            val h = Regex("height=[\"'](\\d+)[\"']", RegexOption.IGNORE_CASE)
                .find(attrs)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0

            val looksAudio = mime.startsWith("audio/") ||
                attrs.contains("FBQualityLabel=\"audio\"", ignoreCase = true) ||
                (w == 0 && h == 0 && bw > 0)
            if (looksAudio) {
                if (bestAudUrl.isBlank() || bw > bestAudBw) {
                    bestAudUrl = baseUrl
                    bestAudBw = bw
                }
            } else if (mime.startsWith("video/") || h > 0) {
                if (bestVidUrl.isBlank() || h > bestVidH || (h == bestVidH && bw > bestVidBw)) {
                    bestVidUrl = baseUrl
                    bestVidH = h
                    bestVidW = w
                    bestVidBw = bw
                }
            }
        }

        if (bestVidUrl.isBlank() && bestAudUrl.isBlank()) return null
        return DashSelection(
            videoUrl = bestVidUrl,
            videoWidth = bestVidW,
            videoHeight = bestVidH,
            audioUrl = bestAudUrl,
            audioBitrateBps = bestAudBw.coerceAtLeast(128_000),
        )
    }

    private fun extractFacebookPhotoItems(html: String): List<ParsedSlideItem> {
        val seenKeys = linkedSetOf<String>()
        val items = mutableListOf<ParsedSlideItem>()

        fun addPhotoCandidate(rawUrl: String, w: Int = 0, h: Int = 0) {
            val clean = unescapeSocialUrl(rawUrl)
            if (!isValidFacebookPhotoUrl(clean)) return
            // Deduplicate scaled derivatives sharing the same image filename token
            val fileKey = URI(clean).path?.substringAfterLast('/') ?: clean
            if (!seenKeys.add(fileKey)) return
            val idx = items.size
            val qLabel = if (w > 0 && h > 0) "${w}×${h} Photo" else "HD Photo"
            items.add(
                ParsedSlideItem(
                    index = idx,
                    mediaKind = "image",
                    url = clean,
                    thumbnailUrl = clean,
                    width = w,
                    height = h,
                    format = inferImageFormatFromUrl(clean),
                    qualityLabel = qLabel,
                ),
            )
        }

        val jsonPhotoPatterns = listOf(
            Regex("\"photo_image\"\\s*:\\s*\\{[^}]*\"uri\"\\s*:\\s*\"(https:[^\"]+)\"[^}]*\"height\"\\s*:\\s*(\\d+)[^}]*\"width\"\\s*:\\s*(\\d+)"),
            Regex("\"full_width_image\"\\s*:\\s*\\{[^}]*\"uri\"\\s*:\\s*\"(https:[^\"]+)\""),
            Regex("\"image\"\\s*:\\s*\\{\"uri\"\\s*:\\s*\"(https:[^\"]+)\"[^}]*\"height\"\\s*:\\s*(\\d+)[^}]*\"width\"\\s*:\\s*(\\d+)"),
        )
        for (pat in jsonPhotoPatterns) {
            for (m in pat.findAll(html)) {
                val u = m.groupValues[1]
                val h = m.groupValues.getOrNull(2)?.toIntOrNull() ?: 0
                val w = m.groupValues.getOrNull(3)?.toIntOrNull() ?: 0
                if ((w in 1..220) || (h in 1..220)) continue
                addPhotoCandidate(u, w, h)
                if (items.size >= 15) break
            }
        }

        if (items.isEmpty()) {
            val ogImg = extractFirstEscapedUrl(
                html,
                listOf(
                    Regex("<meta[^>]+property=[\"']og:image[\"'][^>]+content=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                    Regex("<link[^>]+rel=[\"']image_src[\"'][^>]+href=[\"'](https://[^\"']+)[\"']", RegexOption.IGNORE_CASE),
                ),
            )
            if (ogImg.isNotBlank()) addPhotoCandidate(ogImg)
        }

        return items
    }

    private fun toAnalyzerResultMap(post: ParsedPostMedia): Map<String, Any?> {
        val videoOptions = mutableListOf<Map<String, Any?>>()
        val audioOptions = mutableListOf<Map<String, Any?>>()

        val hasMuxedHd = post.hdVideoUrl.isNotBlank()
        val hasSd = post.sdVideoUrl.isNotBlank()
        val hdNeedsMux = hasMuxedHd && !hasSd && post.audioOnlyUrl.isNotBlank()

        if (hasMuxedHd) {
            val shortSide = when {
                post.hdWidth > 0 && post.hdHeight > 0 -> min(post.hdWidth, post.hdHeight)
                post.hdHeight > 0 -> post.hdHeight
                else -> 720
            }
            val hdRes = when {
                shortSide >= 1080 -> 1080
                shortSide >= 720 -> 720
                shortSide >= 480 -> 480
                shortSide >= 360 -> 360
                else -> 720
            }
            val hdLabel = if (hdRes >= 1080) "1080p HD" else "${hdRes}p HD"
            videoOptions.add(
                mapOf(
                    "resolution" to hdRes,
                    "qualityLabel" to hdLabel,
                    "format" to "MP4",
                    "codec" to "h264",
                    "fps" to 30,
                    "bitrateBps" to 2_500_000,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to hdNeedsMux,
                    "videoUrl" to post.hdVideoUrl,
                    "audioUrl" to if (hdNeedsMux) post.audioOnlyUrl else "",
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                ),
            )
        }

        if (hasSd && post.sdVideoUrl != post.hdVideoUrl) {
            val sdRes = if (post.sdHeight in 240..540) post.sdHeight else 480
            videoOptions.add(
                mapOf(
                    "resolution" to sdRes,
                    "qualityLabel" to "${sdRes}p SD",
                    "format" to "MP4",
                    "codec" to "h264",
                    "fps" to 30,
                    "bitrateBps" to 900_000,
                    "estimatedBytes" to 0L,
                    "isEstimatedSize" to true,
                    "needsMuxing" to false,
                    "videoUrl" to post.sdVideoUrl,
                    "audioUrl" to "",
                    "videoItag" to -1,
                    "audioItag" to -1,
                    "videoSizeBytes" to 0L,
                ),
            )
        }

        // Offer MP3 audio extraction for any Reel / Video (picks smaller stream when available)
        val audioExtractSource = post.audioOnlyUrl.takeIf { it.isNotBlank() }
            ?: post.sdVideoUrl.takeIf { it.isNotBlank() }
            ?: post.hdVideoUrl
        if (audioExtractSource.isNotBlank()) {
            for (kbps in listOf(320, 192, 128)) {
                val estBytes = if (post.durationSeconds > 0L) {
                    (kbps * 1000L / 8L) * post.durationSeconds
                } else {
                    0L
                }
                audioOptions.add(
                    mapOf(
                        "format" to "MP3",
                        "bitrateKbps" to kbps,
                        "qualityLabel" to "$kbps kbps",
                        "codec" to "mp3",
                        "estimatedBytes" to estBytes,
                        "isEstimatedSize" to true,
                        "needsTranscode" to true,
                        "audioUrl" to audioExtractSource,
                        "audioItag" to -1,
                        "sourceMime" to if (post.audioOnlyUrl.isNotBlank()) "audio/mp4" else "video/mp4",
                    ),
                )
            }
            if (post.audioOnlyUrl.isNotBlank()) {
                val kbps = (post.audioBitrateBps / 1000).coerceIn(64, 256)
                audioOptions.add(
                    mapOf(
                        "format" to "M4A",
                        "bitrateKbps" to kbps,
                        "qualityLabel" to "$kbps kbps",
                        "codec" to "aac",
                        "estimatedBytes" to if (post.durationSeconds > 0L) (kbps * 1000L / 8L) * post.durationSeconds else 0L,
                        "isEstimatedSize" to true,
                        "needsTranscode" to false,
                        "audioUrl" to post.audioOnlyUrl,
                        "audioItag" to -1,
                        "sourceMime" to "audio/mp4",
                    ),
                )
            }
        }

        val postItemMaps = post.carouselItems.map { item ->
            mapOf(
                "index" to item.index,
                "mediaKind" to item.mediaKind,
                "title" to "${post.title} (${item.index + 1})",
                "url" to item.url,
                "audioUrl" to item.audioUrl,
                "needsMuxing" to item.needsMuxing,
                "thumbnailUrl" to item.thumbnailUrl,
                "width" to item.width,
                "height" to item.height,
                "resolution" to item.height,
                "format" to item.format,
                "qualityLabel" to item.qualityLabel,
                "estimatedBytes" to 0L,
            )
        }

        return mapOf(
            "kind" to "video",
            "id" to post.id,
            "platform" to post.platform,
            "mediaSubType" to post.subType,
            "title" to post.title,
            "url" to post.pageUrl,
            "uploader" to post.uploader,
            "durationSeconds" to post.durationSeconds,
            "thumbnailUrl" to post.thumbnailUrl,
            "viewCount" to 0L,
            "videoOptions" to videoOptions,
            "audioOptions" to audioOptions,
            "audioTracks" to emptyList<Map<String, Any?>>(),
            "postItems" to postItemMaps,
        )
    }

    // -------------------- Parsing & Sanitization Utilities --------------------

    private fun extractFirstEscapedUrl(text: String, regexes: List<Regex>): String {
        for (regex in regexes) {
            val raw = regex.find(text)?.groupValues?.getOrNull(1) ?: continue
            val clean = unescapeSocialUrl(raw)
            if (isSafePublicHttpsUrl(clean)) return clean
        }
        return ""
    }

    internal fun unescapeSocialUrl(raw: String): String {
        if (raw.isBlank()) return ""
        var s = raw.trim()
            .replace("\\/", "/")
            .replace("\\u0026", "&")
            .replace("\\u0025", "%")
            .replace("\\u003C", "<")
            .replace("\\u003E", ">")
            .replace("\\u003D", "=")
            .replace("&amp;", "&")
        // Decode remaining \uXXXX sequences safely if present
        s = Regex("\\\\u([0-9a-fA-F]{4})").replace(s) { m ->
            val cp = m.groupValues[1].toIntOrNull(16)
            if (cp != null) cp.toChar().toString() else m.value
        }
        return s.trim()
    }

    private fun htmlUnescape(raw: String): String {
        return raw
            .replace("&amp;", "&")
            .replace("&quot;", "\"")
            .replace("&#039;", "'")
            .replace("&#39;", "'")
            .replace("&lt;", "<")
            .replace("&gt;", ">")
            .replace("&#x2026;", "...")
    }

    private fun extractMetaContent(html: String, propertyName: String): String? {
        val esc = Pattern.quote(propertyName)
        val p1 = Regex(
            "<meta[^>]+(?:property|name)=[\"']$esc[\"'][^>]+content=[\"']([^\"']+)[\"']",
            RegexOption.IGNORE_CASE,
        )
        val p2 = Regex(
            "<meta[^>]+content=[\"']([^\"']+)[\"'][^>]+(?:property|name)=[\"']$esc[\"']",
            RegexOption.IGNORE_CASE,
        )
        val found = (p1.find(html) ?: p2.find(html))?.groupValues?.getOrNull(1) ?: return null
        return htmlUnescape(found).trim().takeIf { it.isNotBlank() }
    }

    private fun cleanMetaTitle(raw: String?, fallback: String): String {
        val cleaned = raw
            ?.replace(Regex("\\s+"), " ")
            ?.trim()
            ?.removeSuffix(" | Facebook")
            ?.removeSuffix(" • Instagram")
            ?.removeSuffix(" - Instagram")
            ?.trim()
        if (cleaned.isNullOrBlank() ||
            cleaned.equals("Instagram", ignoreCase = true) ||
            cleaned.equals("Facebook", ignoreCase = true) ||
            cleaned.startsWith("Log into", ignoreCase = true) ||
            cleaned.startsWith("Log in to", ignoreCase = true)
        ) {
            return fallback
        }
        return cleaned.take(120)
    }

    private fun extractInstagramHandle(html: String, ogTitle: String): String {
        val jsonUser = Regex("\"username\"\\s*:\\s*\"([A-Za-z0-9._]{2,35})\"")
            .find(html)?.groupValues?.getOrNull(1)
        if (!jsonUser.isNullOrBlank()) return "@$jsonUser"
        val titleMatch = Regex("@([A-Za-z0-9._]{2,35})").find(ogTitle)?.groupValues?.getOrNull(1)
        if (!titleMatch.isNullOrBlank()) return "@$titleMatch"
        return "Instagram"
    }

    private fun extractFacebookUploader(html: String, rawTitle: String?): String {
        val owner = Regex("\"owning_profile\"\\s*:\\s*\\{[^}]*\"name\"\\s*:\\s*\"([^\"]+)\"")
            .find(html)?.groupValues?.getOrNull(1)
            ?: Regex("\"actors\"\\s*:\\s*\\[\\s*\\{[^}]*\"name\"\\s*:\\s*\"([^\"]+)\"")
                .find(html)?.groupValues?.getOrNull(1)
        if (!owner.isNullOrBlank()) {
            return unescapeSocialUrl(owner).take(48)
        }
        val byMatch = Regex("^([^|:•]+?)\\s*(?:on Reels|on Facebook|\\| Facebook)", RegexOption.IGNORE_CASE)
            .find(rawTitle ?: "")?.groupValues?.getOrNull(1)?.trim()
        if (!byMatch.isNullOrBlank() && byMatch.length in 2..48) return byMatch
        return "Facebook"
    }

    private fun extractFacebookPostId(url: String): String {
        for (regex in FB_VIDEO_ID_REGEXES) {
            val found = regex.find(url)?.groupValues?.getOrNull(1)
            if (!found.isNullOrBlank()) return found
        }
        return (url.hashCode().toLong() and 0x7FFFFFFFL).toString()
    }

    private fun isValidPostImageUrl(url: String): Boolean {
        if (!isSafePublicHttpsUrl(url)) return false
        val lower = url.lowercase()
        if (lower.contains("static.cdninstagram.com/rsrc")) return false
        if (lower.contains("rsrc.php")) return false
        if (lower.contains("profile_pic") || lower.contains("s150x150") || lower.contains("p150x150")) return false
        return true
    }

    private fun isValidFacebookPhotoUrl(url: String): Boolean {
        if (!isValidPostImageUrl(url)) return false
        val lower = url.lowercase()
        if (lower.contains("static.xx.fbcdn.net")) return false
        if (lower.contains("emoji.php") || lower.contains("safe_image.php") && lower.contains("w=1")) return false
        if (lower.contains("p50x50") || lower.contains("p100x100") || lower.contains("s100x100")) return false
        return lower.contains("fbcdn.net") || lower.contains("fbsbx.com")
    }

    private fun inferImageFormatFromUrl(url: String): String {
        val lower = url.lowercase().substringBefore('?')
        return when {
            lower.endsWith(".png") -> "PNG"
            lower.endsWith(".webp") -> "WEBP"
            else -> "JPG"
        }
    }

    private fun extractBalancedJsonNear(source: String, marker: String): String? {
        val idx = source.indexOf(marker)
        if (idx < 0) return null
        var start = idx
        while (start >= 0 && source[start] != '{') start--
        if (start < 0) return null
        var depth = 0
        var inString = false
        var escaped = false
        val limit = min(source.length, start + 250_000)
        for (i in start until limit) {
            val ch = source[i]
            if (escaped) {
                escaped = false
                continue
            }
            if (ch == '\\') {
                escaped = true
                continue
            }
            if (ch == '"') {
                inString = !inString
                continue
            }
            if (!inString) {
                if (ch == '{') depth++
                else if (ch == '}') {
                    depth--
                    if (depth == 0) {
                        return source.substring(start, i + 1)
                    }
                }
            }
        }
        return null
    }

    private fun extractQueryParam(url: String, key: String): String? {
        return try {
            val query = URI(url).rawQuery ?: return null
            query.split('&').firstNotNullOfOrNull { part ->
                val idx = part.indexOf('=')
                if (idx > 0 && part.substring(0, idx) == key) {
                    part.substring(idx + 1)
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }
}
