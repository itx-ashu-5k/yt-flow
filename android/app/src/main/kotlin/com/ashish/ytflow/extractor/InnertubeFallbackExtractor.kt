package com.ashish.ytflow.extractor

import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import org.schabi.newpipe.extractor.services.youtube.YoutubeJavaScriptPlayerManager
import java.net.URLDecoder
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.Locale

internal data class NormalizedVideoStream(
    val url: String,
    val itag: Int,
    val formatName: String,
    val height: Int,
    val fps: Int,
    val codec: String,
    val bitrate: Int,
    val contentLength: Long,
    val isVideoOnly: Boolean,
)

internal data class NormalizedAudioStream(
    val url: String,
    val itag: Int,
    val formatKind: String,
    val sourceMime: String,
    val codec: String,
    val bitrate: Int,
    val contentLength: Long,
    val trackId: String = "",
    val trackKey: String = "default",
    val trackLabel: String = "Original",
    val languageCode: String = "",
    val isOriginal: Boolean = true,
    val isDescriptive: Boolean = false,
    val isAutoDubbed: Boolean = false,
)

internal data class NormalizedMediaBundle(
    val id: String,
    val title: String,
    val url: String,
    val uploader: String,
    val durationSeconds: Long,
    val thumbnailUrl: String,
    val viewCount: Long,
    val videos: List<NormalizedVideoStream>,
    val audios: List<NormalizedAudioStream>,
    val description: String = "",
    val relatedVideos: List<Map<String, Any?>> = emptyList(),
)

/**
 * Fallback YouTube InnerTube player extractor used when NewPipeExtractor's primary
 * VISIONOS client fails with transient UNPLAYABLE / CGNAT rate-limit responses.
 */
internal object InnertubeFallbackExtractor {
    private const val PLAYER_ENDPOINT = "https://www.youtube.com/youtubei/v1/player?prettyPrint=false"
    private val JSON_MEDIA = "application/json; charset=utf-8".toMediaType()
    private val HEIGHT_REGEX = Regex("(\\d+)")
    private val VIDEO_ID_REGEXES = listOf(
        Regex("[?&]v=([A-Za-z0-9_-]{11})"),
        Regex("youtu\\.be/([A-Za-z0-9_-]{11})"),
        Regex("youtube\\.com/(?:shorts|live|embed|v)/([A-Za-z0-9_-]{11})"),
    )

    private data class ClientProfile(
        val name: String,
        val clientId: String,
        val clientVersion: String,
        val userAgent: String,
        val hl: String,
        val gl: String,
        val isAndroidVr: Boolean = false,
        val isAndroid: Boolean = false,
        val isIos: Boolean = false,
        val needsEmbed: Boolean = false,
        val needsSts: Boolean = false,
    )

    fun extractVideoIdFromUrl(url: String): String? {
        for (regex in VIDEO_ID_REGEXES) {
            val found = regex.find(url)?.groupValues?.getOrNull(1)
            if (!found.isNullOrBlank()) return found
        }
        return null
    }

    fun buildTrackKeyAndLabel(
        rawTrackId: String,
        rawTrackName: String?,
        langCodeRaw: String?,
        isOriginal: Boolean,
        isDescriptive: Boolean,
        isAutoDubbed: Boolean,
    ): Triple<String, String, String> {
        val lang = (langCodeRaw?.takeIf { it.isNotBlank() }
            ?: rawTrackId.substringBefore('.').substringBefore('-').takeIf { it.isNotBlank() }
            ?: "").lowercase()

        val displayLang = when {
            !rawTrackName.isNullOrBlank() -> rawTrackName.trim()
            lang.isNotBlank() -> Locale.forLanguageTag(lang)
                .getDisplayLanguage(Locale.ENGLISH)
                .replaceFirstChar { if (it.isLowerCase()) it.titlecase(Locale.ENGLISH) else it.toString() }
                .ifBlank { lang.uppercase() }
            else -> "Original"
        }

        val label = when {
            isOriginal && !displayLang.contains("original", ignoreCase = true) ->
                "$displayLang (Original)"
            isDescriptive && !displayLang.contains("descriptive", ignoreCase = true) ->
                "$displayLang (Audio Desc)"
            isAutoDubbed && !displayLang.contains("dub", ignoreCase = true) ->
                "$displayLang (Auto-Dub)"
            else -> displayLang
        }

        val key = if (lang.isNotBlank()) {
            "$lang|$isOriginal|$isDescriptive|$isAutoDubbed"
        } else if (rawTrackId.isNotBlank()) {
            rawTrackId.lowercase()
        } else {
            "default"
        }
        return Triple(key, label, lang)
    }

    fun fetchFallbackBundle(videoId: String): NormalizedMediaBundle {
        val locale = Locale.getDefault()
        val lang = locale.language.takeIf { it.isNotBlank() } ?: "en"
        val country = locale.country.takeIf { it.isNotBlank() } ?: "IN"

        val profiles = listOf(
            ClientProfile(
                name = "ANDROID_VR",
                clientId = "28",
                clientVersion = "1.60.19",
                userAgent = "com.google.android.apps.youtube.vr.oculus/1.60.19 " +
                    "(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                hl = lang,
                gl = country,
                isAndroidVr = true,
            ),
            ClientProfile(
                name = "IOS",
                clientId = "5",
                clientVersion = "20.10.4",
                userAgent = "com.google.ios.youtube/20.10.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
                hl = lang,
                gl = country,
                isIos = true,
            ),
            ClientProfile(
                name = "ANDROID",
                clientId = "3",
                clientVersion = "20.10.38",
                userAgent = "com.google.android.youtube/20.10.38 (Linux; U; Android 14) gzip",
                hl = lang,
                gl = country,
                isAndroid = true,
            ),
            ClientProfile(
                name = "TVHTML5",
                clientId = "7",
                clientVersion = "7.20250601.00.00",
                userAgent = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
                hl = lang,
                gl = country,
                needsSts = true,
            ),
            ClientProfile(
                name = "WEB_EMBEDDED_PLAYER",
                clientId = "56",
                clientVersion = "1.20250601.00.00",
                userAgent = YoutubeDownloaderImpl.DESKTOP_USER_AGENT,
                hl = lang,
                gl = country,
                needsEmbed = true,
                needsSts = true,
            ),
            ClientProfile(
                name = "TVHTML5_SIMPLY_EMBEDDED_PLAYER",
                clientId = "85",
                clientVersion = "2.0",
                userAgent = "Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version",
                hl = lang,
                gl = country,
                needsEmbed = true,
                needsSts = true,
            ),
            ClientProfile(
                name = "ANDROID_VR",
                clientId = "28",
                clientVersion = "1.60.19",
                userAgent = "com.google.android.apps.youtube.vr.oculus/1.60.19 " +
                    "(Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip",
                hl = "en",
                gl = "US",
                isAndroidVr = true,
            ),
        )

        var lastFailureReason: String? = null
        var cachedSts: Int? = null

        for (profile in profiles) {
            try {
                if (profile.needsSts && cachedSts == null) {
                    cachedSts = try {
                        YoutubeJavaScriptPlayerManager.getSignatureTimestamp(videoId)
                    } catch (_: Exception) {
                        null
                    }
                }
                val responseJson = requestPlayerJson(videoId, profile, cachedSts) ?: continue
                val playability = responseJson.optJSONObject("playabilityStatus")
                val status = playability?.optString("status") ?: ""
                if (!status.equals("OK", ignoreCase = true)) {
                    lastFailureReason = playability?.optString("reason")?.takeIf { it.isNotBlank() }
                    continue
                }

                val videoDetails = responseJson.optJSONObject("videoDetails") ?: continue
                val respId = videoDetails.optString("videoId")
                if (respId.isNotBlank() && respId != videoId) {
                    lastFailureReason = "Mismatched player response"
                    continue
                }
                if (videoDetails.optBoolean("isLive", false)) {
                    throw IllegalArgumentException(
                        "Live streams are not supported for offline download.",
                    )
                }

                val streamingData = responseJson.optJSONObject("streamingData") ?: continue
                val bundle = parseMediaBundle(videoId, videoDetails, streamingData)
                if (bundle != null && (bundle.videos.isNotEmpty() || bundle.audios.isNotEmpty())) {
                    return bundle
                }
            } catch (e: IllegalArgumentException) {
                throw e
            } catch (e: Exception) {
                if (lastFailureReason == null) {
                    lastFailureReason = e.message?.trim()?.takeIf {
                        it.isNotEmpty() && !it.equals("null", ignoreCase = true)
                    }
                }
            }
        }

        throw IllegalStateException(
            lastFailureReason ?: "Video unavailable on YouTube right now",
        )
    }

    private fun requestPlayerJson(
        videoId: String,
        profile: ClientProfile,
        signatureTimestamp: Int?,
    ): JSONObject? {
        val clientObj = JSONObject().apply {
            put("clientName", profile.name)
            put("clientVersion", profile.clientVersion)
            put("hl", profile.hl)
            put("gl", profile.gl)
            if (profile.isAndroidVr) {
                put("deviceMake", "Oculus")
                put("deviceModel", "Quest 3")
                put("androidSdkVersion", 32)
                put("osName", "Android")
                put("osVersion", "12L")
            } else if (profile.isAndroid) {
                put("deviceMake", "Google")
                put("deviceModel", "Pixel 8")
                put("androidSdkVersion", 34)
                put("osName", "Android")
                put("osVersion", "14")
            } else if (profile.isIos) {
                put("deviceMake", "Apple")
                put("deviceModel", "iPhone16,2")
                put("osName", "iPhone")
                put("osVersion", "18.3.2.22D82")
            }
        }

        val contextObj = JSONObject().apply {
            put("client", clientObj)
            if (profile.needsEmbed) {
                put(
                    "thirdParty",
                    JSONObject().put("embedUrl", "https://www.youtube.com/"),
                )
            }
        }

        val payload = JSONObject().apply {
            put("videoId", videoId)
            put("contentCheckOk", true)
            put("racyCheckOk", true)
            put("context", contextObj)
            if (signatureTimestamp != null && signatureTimestamp > 0) {
                put(
                    "playbackContext",
                    JSONObject().put(
                        "contentPlaybackContext",
                        JSONObject()
                            .put("html5Preference", "HTML5_PREF_WANTS")
                            .put("signatureTimestamp", signatureTimestamp),
                    ),
                )
            }
        }

        val reqBuilder = Request.Builder()
            .url(PLAYER_ENDPOINT)
            .post(payload.toString().toRequestBody(JSON_MEDIA))
            .header("User-Agent", profile.userAgent)
            .header("Content-Type", "application/json")
            .header("X-YouTube-Client-Name", profile.clientId)
            .header("X-YouTube-Client-Version", profile.clientVersion)
            .header("Origin", "https://www.youtube.com")

        if (profile.needsEmbed) {
            reqBuilder.header("Referer", "https://www.youtube.com/embed/$videoId")
        }

        YoutubeDownloaderImpl.instance.apiClient.newCall(reqBuilder.build()).execute().use { resp ->
            if (!resp.isSuccessful) return null
            val body = resp.body?.string() ?: return null
            return JSONObject(body)
        }
    }

    private fun parseMediaBundle(
        videoId: String,
        videoDetails: JSONObject,
        streamingData: JSONObject,
    ): NormalizedMediaBundle? {
        val title = videoDetails.optString("title").takeIf { it.isNotBlank() } ?: "YouTube Video"
        val uploader = videoDetails.optString("author").takeIf { it.isNotBlank() } ?: "Unknown"
        val durationSec = videoDetails.optString("lengthSeconds").toLongOrNull()?.coerceAtLeast(0L) ?: 0L
        val viewCount = videoDetails.optString("viewCount").toLongOrNull()?.coerceAtLeast(0L) ?: 0L
        val thumbUrl = pickBestThumbnailFromDetails(videoDetails, videoId)
        val rawDesc = videoDetails.optString("shortDescription").trim()
        val description = if (rawDesc.length > 4000) rawDesc.substring(0, 4000) else rawDesc

        val videos = mutableListOf<NormalizedVideoStream>()
        val audios = mutableListOf<NormalizedAudioStream>()

        parseFormatArray(
            videoId = videoId,
            array = streamingData.optJSONArray("formats"),
            isAdaptive = false,
            outVideos = videos,
            outAudios = audios,
        )
        parseFormatArray(
            videoId = videoId,
            array = streamingData.optJSONArray("adaptiveFormats"),
            isAdaptive = true,
            outVideos = videos,
            outAudios = audios,
        )

        return NormalizedMediaBundle(
            id = videoId,
            title = title,
            url = "https://www.youtube.com/watch?v=$videoId",
            uploader = uploader,
            durationSeconds = durationSec,
            thumbnailUrl = thumbUrl,
            viewCount = viewCount,
            videos = videos,
            audios = audios,
            description = description,
        )
    }

    private fun parseFormatArray(
        videoId: String,
        array: JSONArray?,
        isAdaptive: Boolean,
        outVideos: MutableList<NormalizedVideoStream>,
        outAudios: MutableList<NormalizedAudioStream>,
    ) {
        if (array == null) return
        for (i in 0 until array.length()) {
            val item = array.optJSONObject(i) ?: continue
            val itag = item.optInt("itag", -1)
            val mimeRaw = item.optString("mimeType")
            if (mimeRaw.isBlank()) continue
            val resolvedUrl = resolveFormatUrl(videoId, item) ?: continue
            if (!resolvedUrl.startsWith("https://", ignoreCase = true)) continue

            val mimeLower = mimeRaw.lowercase()
            val codec = extractCodecs(mimeRaw)
            val contentLength = item.optString("contentLength").toLongOrNull() ?: -1L
            val bitrate = item.optInt("bitrate", 0)
            val avgBitrate = item.optInt("averageBitrate", 0)

            if (mimeLower.startsWith("video/")) {
                val formatName = when {
                    mimeLower.startsWith("video/mp4") -> "MP4"
                    mimeLower.startsWith("video/webm") -> "WebM"
                    else -> continue
                }
                val height = item.optInt("height", 0).let { h ->
                    if (h > 0) h else parseHeightFromLabel(item.optString("qualityLabel"))
                }
                if (height <= 0) continue

                outVideos.add(
                    NormalizedVideoStream(
                        url = resolvedUrl,
                        itag = itag,
                        formatName = formatName,
                        height = height,
                        fps = item.optInt("fps", 30).coerceAtLeast(1),
                        codec = codec.ifBlank { if (formatName == "WebM") "vp9" else "avc1" },
                        bitrate = bitrate.coerceAtLeast(avgBitrate),
                        contentLength = contentLength,
                        isVideoOnly = isAdaptive,
                    ),
                )
            } else if (mimeLower.startsWith("audio/")) {
                val formatKind = when {
                    mimeLower.startsWith("audio/mp4") -> "M4A"
                    mimeLower.startsWith("audio/webm") || codec.lowercase().contains("opus") -> "OPUS"
                    else -> "OTHER"
                }
                val effectiveBr = if (avgBitrate > 0) avgBitrate else if (bitrate > 0) bitrate else 128_000
                val trackObj = item.optJSONObject("audioTrack")
                val rawTrackId = trackObj?.optString("id") ?: ""
                val displayName = trackObj?.optString("displayName") ?: ""
                val xtags = item.optString("xtags")
                val isAutoDub = (trackObj?.optBoolean("isAutoDubbed", false) == true) ||
                    xtags.contains("dubbed-auto", ignoreCase = true)
                val isDescriptive = xtags.contains("acont=descriptive", ignoreCase = true) ||
                    displayName.contains("descriptive", ignoreCase = true)
                val isOrig = rawTrackId.isBlank() ||
                    xtags.contains("acont=original", ignoreCase = true) ||
                    displayName.contains("original", ignoreCase = true) ||
                    (trackObj?.optBoolean("audioIsDefault", false) == true && !isAutoDub && !xtags.contains("acont=dubbed", ignoreCase = true))

                val (trackKey, trackLabel, langCode) = buildTrackKeyAndLabel(
                    rawTrackId = rawTrackId,
                    rawTrackName = displayName,
                    langCodeRaw = null,
                    isOriginal = isOrig,
                    isDescriptive = isDescriptive,
                    isAutoDubbed = isAutoDub,
                )

                outAudios.add(
                    NormalizedAudioStream(
                        url = resolvedUrl,
                        itag = itag,
                        formatKind = formatKind,
                        sourceMime = mimeRaw.substringBefore(';').trim(),
                        codec = codec.ifBlank { if (formatKind == "OPUS") "opus" else "aac" },
                        bitrate = effectiveBr,
                        contentLength = contentLength,
                        trackId = rawTrackId,
                        trackKey = trackKey,
                        trackLabel = trackLabel,
                        languageCode = langCode,
                        isOriginal = isOrig,
                        isDescriptive = isDescriptive,
                        isAutoDubbed = isAutoDub,
                    ),
                )
            }
        }
    }

    private fun resolveFormatUrl(videoId: String, item: JSONObject): String? {
        val directUrl = item.optString("url")
        if (directUrl.isNotBlank()) {
            return deobfuscateThrottling(videoId, directUrl)
        }

        val cipher = item.optString("signatureCipher").ifBlank { item.optString("cipher") }
        if (cipher.isBlank()) return null

        val params = mutableMapOf<String, String>()
        for (pair in cipher.split('&')) {
            val idx = pair.indexOf('=')
            if (idx <= 0) continue
            val k = URLDecoder.decode(pair.substring(0, idx), StandardCharsets.UTF_8.name())
            val v = URLDecoder.decode(pair.substring(idx + 1), StandardCharsets.UTF_8.name())
            params[k] = v
        }

        val baseUrl = params["url"] ?: return null
        val encSig = params["s"]
        val sigParamName = params["sp"]?.takeIf { it.isNotBlank() } ?: "sig"

        val signedUrl = if (!encSig.isNullOrBlank()) {
            val decSig = YoutubeJavaScriptPlayerManager.deobfuscateSignature(videoId, encSig)
            val sep = if (baseUrl.contains('?')) '&' else '?'
            "$baseUrl$sep$sigParamName=${URLEncoder.encode(decSig, StandardCharsets.UTF_8.name())}"
        } else {
            baseUrl
        }

        return deobfuscateThrottling(videoId, signedUrl)
    }

    private fun deobfuscateThrottling(videoId: String, url: String): String {
        return try {
            YoutubeJavaScriptPlayerManager.getUrlWithThrottlingParameterDeobfuscated(videoId, url)
        } catch (_: Exception) {
            url
        }
    }

    private fun extractCodecs(mimeRaw: String): String {
        val idx = mimeRaw.indexOf("codecs=")
        if (idx < 0) return ""
        return mimeRaw.substring(idx + 7).trim().trim('"', '\'')
    }

    private fun parseHeightFromLabel(label: String): Int {
        if (label.isBlank()) return 0
        return HEIGHT_REGEX.find(label)?.groupValues?.getOrNull(1)?.toIntOrNull() ?: 0
    }

    private fun pickBestThumbnailFromDetails(videoDetails: JSONObject, videoId: String): String {
        val thumbs = videoDetails.optJSONObject("thumbnail")?.optJSONArray("thumbnails")
        var bestNonWebpUrl = ""
        var bestNonWebpHeight = -1
        var bestAnyUrl = ""
        var bestAnyHeight = -1

        if (thumbs != null) {
            for (i in 0 until thumbs.length()) {
                val obj = thumbs.optJSONObject(i) ?: continue
                val u = obj.optString("url")
                if (u.isBlank()) continue
                val h = obj.optInt("height", 0)
                if (h > bestAnyHeight) {
                    bestAnyHeight = h
                    bestAnyUrl = u
                }
                if (!u.contains(".webp", ignoreCase = true) && h >= 360 && h > bestNonWebpHeight) {
                    bestNonWebpHeight = h
                    bestNonWebpUrl = u
                }
            }
        }
        return when {
            bestNonWebpUrl.isNotBlank() -> bestNonWebpUrl
            bestAnyUrl.isNotBlank() -> bestAnyUrl
            else -> "https://i.ytimg.com/vi/$videoId/hqdefault.jpg"
        }
    }
}
