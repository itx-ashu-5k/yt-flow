package com.ashish.ytflow.extractor

import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.StreamingService
import org.schabi.newpipe.extractor.channel.ChannelInfo
import org.schabi.newpipe.extractor.channel.ChannelInfoItem
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabInfo
import org.schabi.newpipe.extractor.channel.tabs.ChannelTabs
import org.schabi.newpipe.extractor.linkhandler.ListLinkHandler
import org.schabi.newpipe.extractor.localization.ContentCountry
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.playlist.PlaylistInfo
import org.schabi.newpipe.extractor.playlist.PlaylistInfoItem
import org.schabi.newpipe.extractor.search.SearchInfo
import org.schabi.newpipe.extractor.stream.AudioTrackType
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import java.net.URI
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max

object ExtractorService {
    private val initialized = AtomicBoolean(false)

    fun ensureInitialized() {
        if (initialized.compareAndSet(false, true)) {
            val locale = Locale.getDefault()
            val localization = Localization.fromLocale(locale)
            val country = locale.country.takeIf { it.isNotBlank() } ?: "IN"
            NewPipe.init(
                YoutubeDownloaderImpl.instance,
                localization,
                ContentCountry(country),
            )
        }
    }

    fun normalizeAndValidateUrl(raw: String): String? {
        var trimmed = raw.trim().trimEnd('.', ',', ')', ']', '"', '\'')
        if (trimmed.isEmpty()) return null
        if (!trimmed.startsWith("https://", ignoreCase = true) &&
            !trimmed.startsWith("http://", ignoreCase = true)
        ) {
            val embeddedUrl = Regex("https?://[^\\s\"'<>]+", RegexOption.IGNORE_CASE)
                .find(trimmed)?.value?.trimEnd('.', ',', ')', ']', '"', '\'')
            if (!embeddedUrl.isNullOrBlank()) {
                trimmed = embeddedUrl
            }
        }
        if (trimmed.startsWith("www.", ignoreCase = true) ||
            trimmed.startsWith("youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("m.youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("music.youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("youtu.be/", ignoreCase = true) ||
            SocialMediaExtractor.looksLikeSocialHostPrefix(trimmed)
        ) {
            trimmed = "https://$trimmed"
        } else if (trimmed.startsWith("http://", ignoreCase = true)) {
            trimmed = "https://${trimmed.substring(7)}"
        }

        if (!trimmed.startsWith("https://", ignoreCase = true)) return null

        return try {
            val uri = URI(trimmed)
            val host = uri.host?.lowercase() ?: return null
            if (SocialMediaExtractor.isPrivateOrLocalHost(host)) return null
            val unwrapped = SocialMediaExtractor.unwrapSocialRedirectUrl(trimmed)
            if (SocialMediaExtractor.isSafePublicHttpsUrl(unwrapped)) unwrapped else null
        } catch (_: Exception) {
            null
        }
    }

    fun analyzeInput(rawInput: String): Map<String, Any?> {
        ensureInitialized()
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) {
            throw IllegalArgumentException("Please enter a link or search query")
        }

        val maybeUrl = normalizeAndValidateUrl(trimmed)
        if (maybeUrl != null) {
            if (SocialMediaExtractor.detectPlatform(maybeUrl) != null) {
                return SocialMediaExtractor.extractSocialMap(maybeUrl)
            }
            if (!YouTubeCommunityExtractor.isYouTubeHost(maybeUrl)) {
                throw IllegalArgumentException(
                    "Only YouTube, Instagram, and Facebook links are supported.",
                )
            }
            if (YouTubeCommunityExtractor.extractPostId(maybeUrl) != null) {
                return YouTubeCommunityExtractor.extractCommunityPostMap(maybeUrl) { vidUrl ->
                    extractStreamWithCanonicalFallback(vidUrl)
                }
            }
            val linkType = ServiceList.YouTube.getLinkTypeByUrl(maybeUrl)
            return when (linkType) {
                StreamingService.LinkType.STREAM -> extractStreamWithCanonicalFallback(maybeUrl)
                StreamingService.LinkType.PLAYLIST -> {
                    try {
                        extractPlaylistMap(maybeUrl)
                    } catch (e: Exception) {
                        val videoId = extractQueryParam(maybeUrl, "v")
                        if (!videoId.isNullOrBlank()) {
                            extractStreamWithCanonicalFallback(
                                "https://www.youtube.com/watch?v=$videoId",
                            )
                        } else {
                            throw e
                        }
                    }
                }
                StreamingService.LinkType.CHANNEL -> extractChannelMap(maybeUrl)
                else -> extractStreamWithCanonicalFallback(maybeUrl)
            }
        }

        return searchYouTube(trimmed)
    }

    private fun extractStreamWithCanonicalFallback(url: String): Map<String, Any?> {
        try {
            return extractStreamMap(url)
        } catch (firstErr: Exception) {
            if (firstErr is IllegalArgumentException &&
                firstErr.message?.contains("Live streams", ignoreCase = true) == true
            ) {
                throw firstErr
            }

            val videoId = resolveVideoId(url)
            if (!videoId.isNullOrBlank()) {
                val canonical = "https://www.youtube.com/watch?v=$videoId"
                if (canonical != url) {
                    try {
                        return extractStreamMap(canonical)
                    } catch (canonErr: Exception) {
                        if (canonErr is IllegalArgumentException &&
                            canonErr.message?.contains("Live streams", ignoreCase = true) == true
                        ) {
                            throw canonErr
                        }
                    }
                }

                try {
                    val fallbackBundle = InnertubeFallbackExtractor.fetchFallbackBundle(videoId)
                    return buildStreamMapFromBundle(fallbackBundle)
                } catch (fallbackErr: Exception) {
                    if (fallbackErr is IllegalArgumentException &&
                        fallbackErr.message?.contains("Live streams", ignoreCase = true) == true
                    ) {
                        throw fallbackErr
                    }
                    throw IllegalStateException(
                        humanizeExtractionError(firstErr, fallbackErr),
                    )
                }
            }

            throw IllegalStateException(humanizeExtractionError(firstErr, null))
        }
    }

    private fun resolveVideoId(url: String): String? {
        val fromFactory = try {
            ServiceList.YouTube.streamLHFactory.getId(url)
        } catch (_: Exception) {
            null
        }
        if (!fromFactory.isNullOrBlank()) return fromFactory
        return InnertubeFallbackExtractor.extractVideoIdFromUrl(url)
    }

    internal fun humanizeExtractionError(primary: Exception, fallback: Exception?): String {
        val rawPrimary = primary.message?.trim()?.takeIf {
            it.isNotEmpty() && !it.equals("null", ignoreCase = true)
        }
        val rawFallback = fallback?.message?.trim()?.takeIf {
            it.isNotEmpty() && !it.equals("null", ignoreCase = true)
        }
        val raw = rawPrimary ?: rawFallback ?: ""
        val combinedLower = listOfNotNull(rawPrimary, rawFallback).joinToString(" ").lowercase()
        return when {
            combinedLower.contains("private") ->
                "This video is private and cannot be downloaded."
            combinedLower.contains("paid video") || combinedLower.contains("members") ->
                "Members-only or paid videos cannot be downloaded."
            combinedLower.contains("country") || combinedLower.contains("geo") ->
                "This video is blocked in your country/region by the uploader."
            combinedLower.contains("inappropriate") || combinedLower.contains("age-restricted") ->
                "Age-restricted videos require signing in on YouTube and cannot be fetched anonymously."
            combinedLower.contains("live") ->
                "Live streams are not supported for offline download."
            combinedLower.contains("unplayable") ||
                combinedLower.contains("not available") ||
                combinedLower.contains("a bot") ->
                "YouTube temporarily restricted this video or link is unavailable. Tap Retry or try another video."
            rawFallback != null && (rawPrimary == null || rawPrimary.contains("nullpointer", ignoreCase = true)) ->
                rawFallback
            raw.isNotEmpty() -> raw
            else -> "Could not load video streams. Check network connection and retry."
        }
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

    private fun formatSubscriberLabel(subscriberCount: Long): String {
        if (subscriberCount <= 0L) return "YouTube Channel"
        return when {
            subscriberCount >= 1_000_000L -> String.format(
                Locale.US,
                "%.2fM subscribers",
                subscriberCount / 1_000_000.0,
            )
            subscriberCount >= 1_000L -> String.format(
                Locale.US,
                "%.1fK subscribers",
                subscriberCount / 1_000.0,
            )
            else -> "$subscriberCount subscribers"
        }
    }

    private fun mapStreamInfoItem(
        item: StreamInfoItem,
        fallbackUploader: String = "Unknown",
    ): Map<String, Any?> {
        return mapOf(
            "itemType" to "video",
            "title" to item.name,
            "url" to item.url,
            "uploader" to (item.uploaderName ?: fallbackUploader),
            "durationSeconds" to item.duration.coerceAtLeast(0L),
            "thumbnailUrl" to pickThumbnailUrl(item.thumbnails),
            "viewCount" to item.viewCount,
        )
    }

    private fun fetchChannelTabStreams(
        tab: ListLinkHandler?,
        fallbackUploader: String,
    ): List<Map<String, Any?>> {
        if (tab == null) return emptyList()
        val tabInfo = ChannelTabInfo.getInfo(ServiceList.YouTube, tab)
        return tabInfo.relatedItems
            .filterIsInstance<StreamInfoItem>()
            .filter {
                it.streamType != StreamType.LIVE_STREAM &&
                    it.streamType != StreamType.AUDIO_LIVE_STREAM
            }
            .map { mapStreamInfoItem(it, fallbackUploader) }
    }

    fun searchYouTube(query: String): Map<String, Any?> {
        ensureInitialized()
        val qh = ServiceList.YouTube.searchQHFactory.fromQuery(query)
        val searchInfo = SearchInfo.getInfo(ServiceList.YouTube, qh)
        val items = mutableListOf<Map<String, Any?>>()

        for (item in searchInfo.relatedItems) {
            when (item) {
                is StreamInfoItem -> {
                    if (item.streamType == StreamType.LIVE_STREAM ||
                        item.streamType == StreamType.AUDIO_LIVE_STREAM
                    ) {
                        continue
                    }
                    items.add(mapStreamInfoItem(item))
                }
                is PlaylistInfoItem -> {
                    items.add(
                        mapOf(
                            "itemType" to "playlist",
                            "title" to item.name,
                            "url" to item.url,
                            "uploader" to (item.uploaderName ?: "Playlist"),
                            "durationSeconds" to 0L,
                            "thumbnailUrl" to pickThumbnailUrl(item.thumbnails),
                            "streamCount" to item.streamCount,
                        ),
                    )
                }
                is ChannelInfoItem -> {
                    items.add(
                        mapOf(
                            "itemType" to "channel",
                            "title" to item.name,
                            "url" to item.url,
                            "uploader" to formatSubscriberLabel(item.subscriberCount),
                            "durationSeconds" to 0L,
                            "thumbnailUrl" to pickThumbnailUrl(item.thumbnails),
                            "streamCount" to item.streamCount.coerceAtLeast(0L),
                        ),
                    )
                }
            }
            if (items.size >= 25) break
        }

        return mapOf(
            "kind" to "search",
            "query" to query,
            "results" to items,
        )
    }

    fun getTrendingVideos(): Map<String, Any?> {
        ensureInitialized()
        val kioskItems = runCatching {
            val ext = ServiceList.YouTube.kioskList.defaultKioskExtractor
            ext.fetchPage()
            ext.initialPage.items
                .filterIsInstance<StreamInfoItem>()
                .filter {
                    it.streamType != StreamType.LIVE_STREAM &&
                        it.streamType != StreamType.AUDIO_LIVE_STREAM
                }
                .take(20)
                .map { mapStreamInfoItem(it) }
        }.getOrDefault(emptyList())

        if (kioskItems.isNotEmpty()) {
            return mapOf(
                "kind" to "search",
                "query" to "Trending Now",
                "results" to kioskItems,
            )
        }
        return searchYouTube("Trending")
    }

    fun setContentRegion(regionCode: String?) {
        val code = regionCode?.trim()?.uppercase()?.takeIf { it.length == 2 } ?: return
        ensureInitialized()
        runCatching {
            NewPipe.setPreferredContentCountry(ContentCountry(code))
        }
    }

    fun getKioskFeed(kioskIdRaw: String, regionCode: String? = null): Map<String, Any?> {
        ensureInitialized()
        setContentRegion(regionCode)
        val id = kioskIdRaw.trim().lowercase().ifBlank { "trending" }
        val (displayTitle, fallbackQuery) = when (id) {
            "gaming" -> "Gaming trends" to "Gaming trending 2026"
            "music" -> "Trending music" to "Trending music hits"
            "movies" -> "Trending movies & shows" to "Official movie trailer 2026"
            "podcasts" -> "Trending podcasts" to "Popular podcasts episode"
            "live" -> "Live" to "Live stream today"
            else -> "Trending" to "Trending videos"
        }

        if (id == "trending") {
            val items = runCatching {
                val ext = ServiceList.YouTube.kioskList.defaultKioskExtractor
                ext.fetchPage()
                ext.initialPage.items
                    .filterIsInstance<StreamInfoItem>()
                    .filter {
                        it.streamType != StreamType.LIVE_STREAM &&
                            it.streamType != StreamType.AUDIO_LIVE_STREAM
                    }
                    .take(24)
                    .map { mapStreamInfoItem(it) }
            }.getOrDefault(emptyList())

            if (items.isNotEmpty()) {
                return mapOf(
                    "kind" to "search",
                    "kioskId" to id,
                    "query" to displayTitle,
                    "results" to items,
                )
            }
        }

        val searched = searchYouTube(fallbackQuery).toMutableMap()
        searched["kioskId"] = id
        searched["query"] = displayTitle
        return searched
    }

    fun extractPlaylistMap(url: String): Map<String, Any?> {
        ensureInitialized()
        val info = PlaylistInfo.getInfo(url)
        val fallbackUploader = info.uploaderName ?: "Playlist"
        val videos = info.relatedItems
            .filterIsInstance<StreamInfoItem>()
            .filter {
                it.streamType != StreamType.LIVE_STREAM &&
                    it.streamType != StreamType.AUDIO_LIVE_STREAM
            }
            .map { mapStreamInfoItem(it, fallbackUploader) }

        return mapOf(
            "kind" to "playlist",
            "collectionType" to "playlist",
            "title" to info.name,
            "url" to info.url,
            "uploader" to fallbackUploader,
            "thumbnailUrl" to pickThumbnailUrl(info.thumbnails),
            "streamCount" to max(info.streamCount, videos.size.toLong()),
            "items" to videos,
            "shortsItems" to emptyList<Map<String, Any?>>(),
        )
    }

    fun extractChannelMap(url: String): Map<String, Any?> {
        ensureInitialized()
        val info = ChannelInfo.getInfo(url)
        val channelName = info.name.ifBlank { "YouTube Channel" }
        val videosTab = info.tabs.firstOrNull { tab ->
            tab.contentFilters.any { it.equals(ChannelTabs.VIDEOS, ignoreCase = true) }
        } ?: info.tabs.firstOrNull { tab ->
            tab.contentFilters.none {
                it.equals(ChannelTabs.PLAYLISTS, ignoreCase = true) ||
                    it.equals(ChannelTabs.CHANNELS, ignoreCase = true)
            }
        }
        val shortsTab = info.tabs.firstOrNull { tab ->
            tab.contentFilters.any { it.equals(ChannelTabs.SHORTS, ignoreCase = true) }
        }

        val videos = runCatching { fetchChannelTabStreams(videosTab, channelName) }
            .getOrDefault(emptyList())
        val shorts = if (shortsTab != null && shortsTab != videosTab) {
            runCatching { fetchChannelTabStreams(shortsTab, channelName) }
                .getOrDefault(emptyList())
        } else {
            emptyList()
        }

        if (videos.isEmpty() && shorts.isEmpty()) {
            throw IllegalStateException("No downloadable videos found on this channel.")
        }

        return mapOf(
            "kind" to "playlist",
            "collectionType" to "channel",
            "title" to channelName,
            "url" to info.url,
            "uploader" to formatSubscriberLabel(info.subscriberCount),
            "thumbnailUrl" to pickThumbnailUrl(info.avatars),
            "streamCount" to (videos.size + shorts.size).toLong(),
            "items" to videos,
            "shortsItems" to shorts,
        )
    }

    fun extractStreamMap(url: String): Map<String, Any?> {
        ensureInitialized()
        val info = StreamInfo.getInfo(url)
        if (info.streamType == StreamType.LIVE_STREAM ||
            info.streamType == StreamType.AUDIO_LIVE_STREAM
        ) {
            throw IllegalArgumentException("Live streams are not supported for offline download.")
        }
        val bundle = toNormalizedBundle(info)
        if (bundle.videos.isEmpty() && bundle.audios.isEmpty()) {
            throw IllegalStateException("No playable progressive or adaptive streams returned.")
        }
        return buildStreamMapFromBundle(bundle)
    }

    fun resolveFreshStreams(
        pageUrl: String,
        targetHeight: Int,
        targetFormat: String,
        isAudioOnly: Boolean,
        preferredVideoItag: Int,
        preferredAudioItag: Int,
        preferredAudioTrackKey: String = "",
    ): Pair<String?, String?> {
        if (SocialMediaExtractor.detectPlatform(pageUrl) != null) {
            val slideIndex = if (preferredAudioTrackKey.startsWith("social_slide:")) {
                preferredAudioTrackKey.removePrefix("social_slide:").toIntOrNull() ?: -1
            } else {
                -1
            }
            return SocialMediaExtractor.resolveFreshSocialStreams(
                pageUrl = pageUrl,
                targetHeight = targetHeight,
                isAudioOnly = isAudioOnly,
                itemIndex = slideIndex,
            )
        }
        ensureInitialized()
        val bundle = try {
            toNormalizedBundle(StreamInfo.getInfo(pageUrl))
        } catch (err: Exception) {
            val videoId = resolveVideoId(pageUrl) ?: throw err
            InnertubeFallbackExtractor.fetchFallbackBundle(videoId)
        }
        return selectFreshStreamsFromBundle(
            bundle = bundle,
            targetHeight = targetHeight,
            targetFormat = targetFormat,
            isAudioOnly = isAudioOnly,
            preferredVideoItag = preferredVideoItag,
            preferredAudioItag = preferredAudioItag,
            preferredAudioTrackKey = preferredAudioTrackKey,
        )
    }

    @Suppress("DEPRECATION")
    private fun toNormalizedBundle(info: StreamInfo): NormalizedMediaBundle {
        val durationSec = info.duration.coerceAtLeast(0L)
        val thumbnailUrl = pickThumbnailUrl(info.thumbnails)

        val videos = (info.videoOnlyStreams + info.videoStreams)
            .filter {
                it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
            }
            .mapNotNull { stream ->
                val fmtName = when (stream.format) {
                    MediaFormat.MPEG_4 -> "MP4"
                    MediaFormat.WEBM -> "WebM"
                    else -> return@mapNotNull null
                }
                val h = if (stream.height > 0) {
                    stream.height
                } else {
                    Regex("(\\d+)").find(stream.resolution ?: "")?.groupValues?.get(1)?.toIntOrNull() ?: 0
                }
                NormalizedVideoStream(
                    url = stream.content,
                    itag = stream.itag,
                    formatName = fmtName,
                    height = h,
                    fps = stream.fps.coerceAtLeast(30),
                    codec = stream.codec ?: if (fmtName == "WebM") "vp9" else "h264",
                    bitrate = stream.bitrate,
                    contentLength = stream.itagItem?.contentLength ?: -1L,
                    isVideoOnly = stream.isVideoOnly,
                )
            }

        val audios = info.audioStreams
            .filter {
                it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
            }
            .map { stream ->
                val fmtKind = when (stream.format) {
                    MediaFormat.M4A -> "M4A"
                    MediaFormat.WEBMA_OPUS, MediaFormat.WEBMA, MediaFormat.OPUS -> "OPUS"
                    else -> "OTHER"
                }
                val br = when {
                    stream.averageBitrate > 0 -> stream.averageBitrate
                    stream.bitrate > 0 -> stream.bitrate
                    else -> 128_000
                }
                val rawTrackId = stream.audioTrackId ?: ""
                val trackType = stream.audioTrackType
                val isDescriptive = trackType == AudioTrackType.DESCRIPTIVE
                val isAutoDub = stream.audioTrackName?.contains("auto", ignoreCase = true) == true
                val isOriginal = when {
                    trackType == AudioTrackType.ORIGINAL -> true
                    trackType != null -> false
                    rawTrackId.isBlank() -> true
                    stream.audioTrackName?.contains("original", ignoreCase = true) == true -> true
                    else -> false
                }
                val (trackKey, trackLabel, langCode) = InnertubeFallbackExtractor.buildTrackKeyAndLabel(
                    rawTrackId = rawTrackId,
                    rawTrackName = stream.audioTrackName,
                    langCodeRaw = stream.audioLocale?.language,
                    isOriginal = isOriginal,
                    isDescriptive = isDescriptive,
                    isAutoDubbed = isAutoDub,
                )
                NormalizedAudioStream(
                    url = stream.content,
                    itag = stream.itag,
                    formatKind = fmtKind,
                    sourceMime = stream.format?.mimeType ?: if (fmtKind == "OPUS") "audio/webm" else "audio/mp4",
                    codec = stream.codec ?: if (fmtKind == "OPUS") "opus" else "aac",
                    bitrate = br,
                    contentLength = stream.itagItem?.contentLength ?: -1L,
                    trackId = rawTrackId,
                    trackKey = trackKey,
                    trackLabel = trackLabel,
                    languageCode = langCode,
                    isOriginal = isOriginal,
                    isDescriptive = isDescriptive,
                    isAutoDubbed = isAutoDub,
                )
            }

        val cleanDescription = runCatching {
            val raw = info.description?.content?.trim().orEmpty()
            val plain = if (raw.contains("<")) {
                raw
                    .replace(Regex("<br\\s*/?>", RegexOption.IGNORE_CASE), "\n")
                    .replace(Regex("<[^>]+>"), "")
                    .replace("&amp;", "&")
                    .replace("&quot;", "\"")
                    .replace("&#39;", "'")
                    .replace("&lt;", "<")
                    .replace("&gt;", ">")
                    .trim()
            } else {
                raw
            }
            if (plain.length > 4000) plain.substring(0, 4000) else plain
        }.getOrDefault("")

        val related = runCatching {
            info.relatedItems
                .filterIsInstance<StreamInfoItem>()
                .filter {
                    it.streamType != StreamType.LIVE_STREAM &&
                        it.streamType != StreamType.AUDIO_LIVE_STREAM
                }
                .take(12)
                .map { mapStreamInfoItem(it) }
        }.getOrDefault(emptyList())

        return NormalizedMediaBundle(
            id = info.id.orEmpty(),
            title = info.name?.takeIf { it.isNotBlank() } ?: "YouTube Video",
            url = info.url.orEmpty(),
            uploader = info.uploaderName?.takeIf { it.isNotBlank() } ?: "Unknown",
            durationSeconds = durationSec,
            thumbnailUrl = thumbnailUrl,
            viewCount = info.viewCount.coerceAtLeast(0L),
            videos = videos,
            audios = audios,
            description = cleanDescription,
            relatedVideos = related,
        )
    }

    private fun buildStreamMapFromBundle(bundle: NormalizedMediaBundle): Map<String, Any?> {
        val audioTracks = buildAudioTracksFromBundle(bundle.audios, bundle.durationSeconds)
        val defaultTrackKey = (audioTracks.firstOrNull()?.get("trackKey") as? String) ?: ""
        val defaultTrackAudios = if (defaultTrackKey.isNotBlank()) {
            bundle.audios.filter { it.trackKey == defaultTrackKey }.ifEmpty { bundle.audios }
        } else {
            bundle.audios
        }

        val bestM4aAudio = pickBestNormalizedAudio(defaultTrackAudios, setOf("M4A"))
        val bestOpusAudio = pickBestNormalizedAudio(defaultTrackAudios, setOf("OPUS"))
        val fallbackAnyAudio =
            bestM4aAudio ?: bestOpusAudio ?: defaultTrackAudios.maxByOrNull { it.bitrate }

        val videoOptions = buildVideoOptionsFromBundle(
            videos = bundle.videos,
            durationSec = bundle.durationSeconds,
            bestM4aAudio = bestM4aAudio,
            bestOpusAudio = bestOpusAudio,
            preferAdaptive = audioTracks.size > 1,
        )

        val audioOptions = buildAudioOptionsFromBundle(
            audioStreams = defaultTrackAudios,
            durationSec = bundle.durationSeconds,
            bestM4aAudio = bestM4aAudio,
            fallbackAnyAudio = fallbackAnyAudio,
        )

        val progressiveStreamUrl = (bundle.videos
            .filter { !it.isVideoOnly && it.formatName == "MP4" && it.url.startsWith("https://", ignoreCase = true) }
            .maxByOrNull { it.height }
            ?: bundle.videos
                .filter { !it.isVideoOnly && it.url.startsWith("https://", ignoreCase = true) }
                .maxByOrNull { it.height })
            ?.url
            ?: ""

        return mapOf(
            "kind" to "video",
            "id" to bundle.id,
            "platform" to "youtube",
            "mediaSubType" to "video",
            "title" to bundle.title,
            "url" to bundle.url,
            "uploader" to bundle.uploader,
            "durationSeconds" to bundle.durationSeconds,
            "thumbnailUrl" to bundle.thumbnailUrl,
            "viewCount" to bundle.viewCount,
            "streamUrl" to progressiveStreamUrl,
            "description" to bundle.description,
            "relatedVideos" to bundle.relatedVideos,
            "videoOptions" to videoOptions,
            "audioOptions" to audioOptions,
            "audioTracks" to audioTracks,
            "postItems" to emptyList<Map<String, Any?>>(),
        )
    }

    private fun buildAudioTracksFromBundle(
        audios: List<NormalizedAudioStream>,
        durationSec: Long,
    ): List<Map<String, Any?>> {
        if (audios.isEmpty()) return emptyList()
        val grouped = audios.groupBy { it.trackKey }
        val sortedGroups = grouped.values.sortedWith(
            compareByDescending<List<NormalizedAudioStream>> { grp -> grp.any { it.isOriginal } }
                .thenBy { grp -> grp.all { it.isDescriptive } }
                .thenBy { grp -> grp.all { it.isAutoDubbed } }
                .thenBy { grp -> grp.first().trackLabel.lowercase() },
        )

        return sortedGroups.map { group ->
            val rep = group.first()
            val bestM4a = pickBestNormalizedAudio(group, setOf("M4A"))
            val bestOpus = pickBestNormalizedAudio(group, setOf("OPUS"))
            val bestAny = bestM4a ?: bestOpus ?: group.maxByOrNull { it.bitrate } ?: rep
            val (bestBytes, bestEst) = estimateStreamSize(
                contentLength = bestAny.contentLength,
                bitrateBps = bestAny.bitrate.toLong(),
                durationSec = durationSec,
            )
            val (m4aBytes, _) = if (bestM4a != null) {
                estimateStreamSize(bestM4a.contentLength, bestM4a.bitrate.toLong(), durationSec)
            } else {
                Pair(0L, true)
            }
            val (opusBytes, _) = if (bestOpus != null) {
                estimateStreamSize(bestOpus.contentLength, bestOpus.bitrate.toLong(), durationSec)
            } else {
                Pair(0L, true)
            }

            mapOf(
                "trackKey" to rep.trackKey,
                "trackId" to rep.trackId,
                "label" to rep.trackLabel,
                "languageCode" to rep.languageCode,
                "isOriginal" to group.any { it.isOriginal },
                "isAutoDubbed" to group.all { it.isAutoDubbed },
                "m4aAudioUrl" to (bestM4a?.url ?: ""),
                "m4aAudioItag" to (bestM4a?.itag ?: -1),
                "m4aBytes" to m4aBytes,
                "m4aCodec" to (bestM4a?.codec ?: ""),
                "m4aBitrate" to (bestM4a?.bitrate ?: 0),
                "opusAudioUrl" to (bestOpus?.url ?: ""),
                "opusAudioItag" to (bestOpus?.itag ?: -1),
                "opusBytes" to opusBytes,
                "opusCodec" to (bestOpus?.codec ?: ""),
                "opusBitrate" to (bestOpus?.bitrate ?: 0),
                "bestAudioUrl" to bestAny.url,
                "bestAudioItag" to bestAny.itag,
                "bestSourceMime" to bestAny.sourceMime,
                "bestCodec" to bestAny.codec,
                "bestBitrate" to bestAny.bitrate,
                "bestBytes" to bestBytes,
                "bestIsEstimated" to bestEst,
            )
        }
    }

    private fun selectFreshStreamsFromBundle(
        bundle: NormalizedMediaBundle,
        targetHeight: Int,
        targetFormat: String,
        isAudioOnly: Boolean,
        preferredVideoItag: Int,
        preferredAudioItag: Int,
        preferredAudioTrackKey: String = "",
    ): Pair<String?, String?> {
        val trackFiltered = if (preferredAudioTrackKey.isNotBlank()) {
            bundle.audios.filter {
                it.trackKey == preferredAudioTrackKey ||
                    it.trackId.equals(preferredAudioTrackKey, ignoreCase = true) ||
                    it.languageCode.equals(preferredAudioTrackKey, ignoreCase = true)
            }.ifEmpty { bundle.audios }
        } else {
            bundle.audios
        }

        if (isAudioOnly) {
            val byItag = trackFiltered.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
            if (byItag != null) return Pair(null, byItag.url)

            val wantedKinds = when (targetFormat.uppercase()) {
                "M4A" -> setOf("M4A")
                "OPUS" -> setOf("OPUS")
                else -> setOf("M4A", "OPUS")
            }
            val matched = pickBestNormalizedAudio(trackFiltered, wantedKinds)
                ?: trackFiltered.maxByOrNull { it.bitrate }
            return Pair(null, matched?.url)
        }

        val videoByItag = bundle.videos.firstOrNull { preferredVideoItag > 0 && it.itag == preferredVideoItag }
        val chosenVideo = videoByItag ?: run {
            val isWebM = targetFormat.equals("WEBM", ignoreCase = true)
            val wantedFormat = if (isWebM) "WebM" else "MP4"
            bundle.videos
                .filter { it.height == targetHeight && it.formatName.equals(wantedFormat, ignoreCase = true) }
                .sortedByDescending { normalizedVideoScore(it, isWebM, preferAdaptive = preferredAudioTrackKey.isNotBlank()) }
                .firstOrNull()
        }

        if (chosenVideo == null) return Pair(null, null)
        if (!chosenVideo.isVideoOnly && preferredAudioTrackKey.isBlank()) {
            return Pair(chosenVideo.url, null)
        }

        val audioByItag = trackFiltered.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
        val chosenAudio = audioByItag ?: if (chosenVideo.formatName.equals("WebM", ignoreCase = true)) {
            pickBestNormalizedAudio(trackFiltered, setOf("OPUS"))
        } else {
            pickBestNormalizedAudio(trackFiltered, setOf("M4A"))
        }
        return Pair(chosenVideo.url, chosenAudio?.url)
    }

    private fun buildVideoOptionsFromBundle(
        videos: List<NormalizedVideoStream>,
        durationSec: Long,
        bestM4aAudio: NormalizedAudioStream?,
        bestOpusAudio: NormalizedAudioStream?,
        preferAdaptive: Boolean = false,
    ): List<Map<String, Any?>> {
        val byKey = linkedMapOf<String, MutableList<NormalizedVideoStream>>()
        for (stream in videos) {
            if (stream.height <= 0) continue
            val fmt = stream.formatName
            if (fmt == "MP4" && stream.isVideoOnly && bestM4aAudio == null) continue
            if (fmt == "WebM" && stream.isVideoOnly && bestOpusAudio == null) continue

            val key = "${stream.height}_$fmt"
            byKey.getOrPut(key) { mutableListOf() }.add(stream)
        }

        val options = mutableListOf<Map<String, Any?>>()
        for ((_, list) in byKey) {
            val isWebM = list.first().formatName == "WebM"
            val best = list
                .filter {
                    if (!isWebM && it.isVideoOnly) {
                        !it.codec.lowercase().startsWith("av01")
                    } else {
                        true
                    }
                }
                .maxByOrNull { normalizedVideoScore(it, isWebM, preferAdaptive) }
                ?: list.maxByOrNull { normalizedVideoScore(it, isWebM, preferAdaptive) }
                ?: continue

            val h = best.height
            val label = if (h >= 2160) "4K (2160p)" else "${h}p"
            val fmtName = if (isWebM) "WebM" else "MP4"
            val pairedAudio = if (!best.isVideoOnly) {
                null
            } else if (isWebM) {
                bestOpusAudio
            } else {
                bestM4aAudio
            }

            if (best.isVideoOnly && pairedAudio == null) continue

            val (vSize, vEstimated) = estimateStreamSize(
                contentLength = best.contentLength,
                bitrateBps = best.bitrate.toLong(),
                durationSec = durationSec,
            )
            val (aSize, aEstimated) = if (pairedAudio != null) {
                estimateStreamSize(
                    contentLength = pairedAudio.contentLength,
                    bitrateBps = pairedAudio.bitrate.toLong(),
                    durationSec = durationSec,
                )
            } else {
                Pair(0L, false)
            }

            val totalBytes = vSize + aSize
            options.add(
                mapOf(
                    "resolution" to h,
                    "qualityLabel" to label,
                    "format" to fmtName,
                    "codec" to best.codec,
                    "fps" to best.fps.coerceAtLeast(30),
                    "bitrateBps" to best.bitrate,
                    "estimatedBytes" to totalBytes,
                    "isEstimatedSize" to (vEstimated || aEstimated),
                    "needsMuxing" to best.isVideoOnly,
                    "videoUrl" to best.url,
                    "audioUrl" to (pairedAudio?.url ?: ""),
                    "videoItag" to best.itag,
                    "audioItag" to (pairedAudio?.itag ?: -1),
                    "videoSizeBytes" to vSize,
                    "videoSizeEstimated" to vEstimated,
                ),
            )
        }

        return options.sortedWith(
            compareByDescending<Map<String, Any?>> { it["resolution"] as Int }
                .thenBy { if (it["format"] == "MP4") 0 else 1 },
        )
    }

    private fun buildAudioOptionsFromBundle(
        audioStreams: List<NormalizedAudioStream>,
        durationSec: Long,
        bestM4aAudio: NormalizedAudioStream?,
        fallbackAnyAudio: NormalizedAudioStream?,
    ): List<Map<String, Any?>> {
        val options = mutableListOf<Map<String, Any?>>()

        val mp3Source = bestM4aAudio ?: fallbackAnyAudio
        if (mp3Source != null) {
            val srcKbps = (mp3Source.bitrate / 1000).coerceAtLeast(48)
            val bitrates = listOf(64, 128, 192, 256, 320)
            for (kbps in bitrates) {
                val estBytes = if (durationSec > 0) {
                    (kbps * 1000L / 8L) * durationSec
                } else {
                    mp3Source.contentLength.takeIf { it > 0 } ?: 0L
                }
                options.add(
                    mapOf(
                        "format" to "MP3",
                        "bitrateKbps" to kbps,
                        "qualityLabel" to "$kbps kbps",
                        "codec" to "mp3 (from ${srcKbps}k ${mp3Source.formatKind})",
                        "estimatedBytes" to estBytes,
                        "isEstimatedSize" to true,
                        "needsTranscode" to true,
                        "audioUrl" to mp3Source.url,
                        "audioItag" to mp3Source.itag,
                        "sourceMime" to mp3Source.sourceMime,
                    ),
                )
            }
        }

        val m4aStreams = audioStreams
            .filter { it.formatKind == "M4A" }
            .sortedByDescending { it.bitrate }
        val seenM4aKbps = mutableSetOf<Int>()
        for (stream in m4aStreams) {
            val kbps = (stream.bitrate / 1000).coerceAtLeast(32)
            if (!seenM4aKbps.add(kbps)) continue
            val (bytes, estimated) = estimateStreamSize(
                contentLength = stream.contentLength,
                bitrateBps = stream.bitrate.toLong(),
                durationSec = durationSec,
            )
            options.add(
                mapOf(
                    "format" to "M4A",
                    "bitrateKbps" to kbps,
                    "qualityLabel" to "$kbps kbps",
                    "codec" to stream.codec,
                    "estimatedBytes" to bytes,
                    "isEstimatedSize" to estimated,
                    "needsTranscode" to false,
                    "audioUrl" to stream.url,
                    "audioItag" to stream.itag,
                    "sourceMime" to stream.sourceMime,
                ),
            )
        }

        val opusStreams = audioStreams
            .filter { it.formatKind == "OPUS" }
            .sortedByDescending { it.bitrate }
        val seenOpusKbps = mutableSetOf<Int>()
        for (stream in opusStreams) {
            val kbps = (stream.bitrate / 1000).coerceAtLeast(32)
            if (!seenOpusKbps.add(kbps)) continue
            val (bytes, estimated) = estimateStreamSize(
                contentLength = stream.contentLength,
                bitrateBps = stream.bitrate.toLong(),
                durationSec = durationSec,
            )
            options.add(
                mapOf(
                    "format" to "OPUS",
                    "bitrateKbps" to kbps,
                    "qualityLabel" to "$kbps kbps",
                    "codec" to stream.codec,
                    "estimatedBytes" to bytes,
                    "isEstimatedSize" to estimated,
                    "needsTranscode" to false,
                    "audioUrl" to stream.url,
                    "audioItag" to stream.itag,
                    "sourceMime" to stream.sourceMime,
                ),
            )
        }

        return options
    }

    private fun pickBestNormalizedAudio(
        streams: List<NormalizedAudioStream>,
        formats: Set<String>,
    ): NormalizedAudioStream? {
        return streams
            .filter { formats.contains(it.formatKind) }
            .maxByOrNull { it.bitrate }
    }

    private fun normalizedVideoScore(
        stream: NormalizedVideoStream,
        isWebM: Boolean,
        preferAdaptive: Boolean = false,
    ): Long {
        val codec = stream.codec.lowercase()
        val codecPriority = when {
            preferAdaptive && stream.isVideoOnly && !isWebM && codec.startsWith("avc") -> 40_000_000L
            preferAdaptive && stream.isVideoOnly && isWebM && codec.startsWith("vp9") -> 35_000_000L
            preferAdaptive && stream.isVideoOnly -> 32_000_000L
            !isWebM && codec.startsWith("avc") -> 30_000_000L
            !isWebM && !stream.isVideoOnly -> 25_000_000L
            !isWebM && (codec.startsWith("hev") || codec.startsWith("hvc")) -> 20_000_000L
            isWebM && codec.startsWith("vp9") -> 25_000_000L
            else -> 10_000_000L
        }
        val fpsBonus = (stream.fps.coerceAtLeast(0) * 1000L)
        val brBonus = stream.bitrate.coerceAtLeast(0).toLong() / 1000L
        return codecPriority + fpsBonus + brBonus
    }

    private fun pickThumbnailUrl(thumbnails: List<Image>): String {
        val valid = thumbnails.filter { it.url.isNotBlank() }
        if (valid.isEmpty()) return ""
        val nonWebp = valid.filter { !it.url.contains(".webp", ignoreCase = true) }
        val highNonWebp = nonWebp.filter { it.height >= 360 }.maxByOrNull { it.height }
        return (highNonWebp ?: nonWebp.maxByOrNull { it.height } ?: valid.maxByOrNull { it.height })
            ?.url
            ?: ""
    }

    private fun estimateStreamSize(
        contentLength: Long,
        bitrateBps: Long,
        durationSec: Long,
    ): Pair<Long, Boolean> {
        if (contentLength > 0L) return Pair(contentLength, false)
        if (bitrateBps > 0L && durationSec > 0L) {
            return Pair((bitrateBps / 8L) * durationSec, true)
        }
        return Pair(0L, true)
    }
}
