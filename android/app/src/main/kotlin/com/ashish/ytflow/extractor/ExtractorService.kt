package com.ashish.ytflow.extractor

import org.schabi.newpipe.extractor.Image
import org.schabi.newpipe.extractor.MediaFormat
import org.schabi.newpipe.extractor.NewPipe
import org.schabi.newpipe.extractor.ServiceList
import org.schabi.newpipe.extractor.StreamingService
import org.schabi.newpipe.extractor.localization.ContentCountry
import org.schabi.newpipe.extractor.localization.Localization
import org.schabi.newpipe.extractor.playlist.PlaylistInfo
import org.schabi.newpipe.extractor.playlist.PlaylistInfoItem
import org.schabi.newpipe.extractor.search.SearchInfo
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import java.net.InetAddress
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
        if (trimmed.startsWith("www.", ignoreCase = true) ||
            trimmed.startsWith("youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("m.youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("music.youtube.com/", ignoreCase = true) ||
            trimmed.startsWith("youtu.be/", ignoreCase = true)
        ) {
            trimmed = "https://$trimmed"
        } else if (trimmed.startsWith("http://", ignoreCase = true)) {
            trimmed = "https://${trimmed.substring(7)}"
        }

        if (!trimmed.startsWith("https://", ignoreCase = true)) return null

        return try {
            val uri = URI(trimmed)
            val host = uri.host?.lowercase() ?: return null
            if (isPrivateOrLocalHost(host)) return null
            trimmed
        } catch (_: Exception) {
            null
        }
    }

    private fun isPrivateOrLocalHost(host: String): Boolean {
        if (host == "localhost" || host == "127.0.0.1" || host == "::1") return true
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

    fun analyzeInput(rawInput: String): Map<String, Any?> {
        ensureInitialized()
        val trimmed = rawInput.trim()
        if (trimmed.isEmpty()) {
            throw IllegalArgumentException("Please enter a link or search query")
        }

        val maybeUrl = normalizeAndValidateUrl(trimmed)
        if (maybeUrl != null) {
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
                StreamingService.LinkType.CHANNEL -> {
                    throw IllegalArgumentException(
                        "Channel URLs cannot be downloaded directly. Paste a video or playlist link, or search below.",
                    )
                }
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

    private fun humanizeExtractionError(primary: Exception, fallback: Exception?): String {
        val raw = (primary.message ?: fallback?.message ?: "").trim()
        val lower = raw.lowercase()
        return when {
            lower.contains("private") ->
                "This video is private and cannot be downloaded."
            lower.contains("paid video") || lower.contains("members") ->
                "Members-only or paid videos cannot be downloaded."
            lower.contains("country") || lower.contains("geo") ->
                "This video is blocked in your country/region by the uploader."
            lower.contains("inappropriate") || lower.contains("age-restricted") ->
                "Age-restricted videos require signing in on YouTube and cannot be fetched anonymously."
            lower.contains("live") ->
                "Live streams are not supported for offline download."
            lower.contains("unplayable") || lower.contains("not available") || lower.contains("a bot") ->
                "YouTube temporarily restricted this video or link is unavailable. Tap Retry or try another video."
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
                    items.add(
                        mapOf(
                            "itemType" to "video",
                            "title" to item.name,
                            "url" to item.url,
                            "uploader" to (item.uploaderName ?: "Unknown"),
                            "durationSeconds" to item.duration.coerceAtLeast(0L),
                            "thumbnailUrl" to pickThumbnailUrl(item.thumbnails),
                            "viewCount" to item.viewCount,
                        ),
                    )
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
            }
            if (items.size >= 25) break
        }

        return mapOf(
            "kind" to "search",
            "query" to query,
            "results" to items,
        )
    }

    fun extractPlaylistMap(url: String): Map<String, Any?> {
        ensureInitialized()
        val info = PlaylistInfo.getInfo(url)
        val videos = info.relatedItems
            .filterIsInstance<StreamInfoItem>()
            .filter {
                it.streamType != StreamType.LIVE_STREAM &&
                    it.streamType != StreamType.AUDIO_LIVE_STREAM
            }
            .map { item ->
                mapOf(
                    "title" to item.name,
                    "url" to item.url,
                    "uploader" to (item.uploaderName ?: info.uploaderName ?: "Unknown"),
                    "durationSeconds" to item.duration.coerceAtLeast(0L),
                    "thumbnailUrl" to pickThumbnailUrl(item.thumbnails),
                )
            }

        return mapOf(
            "kind" to "playlist",
            "title" to info.name,
            "url" to info.url,
            "uploader" to (info.uploaderName ?: "Playlist"),
            "thumbnailUrl" to pickThumbnailUrl(info.thumbnails),
            "streamCount" to max(info.streamCount, videos.size.toLong()),
            "items" to videos,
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
        return buildStreamMapFromBundle(toNormalizedBundle(info))
    }

    fun resolveFreshStreams(
        pageUrl: String,
        targetHeight: Int,
        targetFormat: String,
        isAudioOnly: Boolean,
        preferredVideoItag: Int,
        preferredAudioItag: Int,
    ): Pair<String?, String?> {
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
        )
    }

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
                NormalizedAudioStream(
                    url = stream.content,
                    itag = stream.itag,
                    formatKind = fmtKind,
                    sourceMime = stream.format?.mimeType ?: if (fmtKind == "OPUS") "audio/webm" else "audio/mp4",
                    codec = stream.codec ?: if (fmtKind == "OPUS") "opus" else "aac",
                    bitrate = br,
                    contentLength = stream.itagItem?.contentLength ?: -1L,
                )
            }

        return NormalizedMediaBundle(
            id = info.id,
            title = info.name,
            url = info.url,
            uploader = info.uploaderName ?: "Unknown",
            durationSeconds = durationSec,
            thumbnailUrl = thumbnailUrl,
            viewCount = info.viewCount,
            videos = videos,
            audios = audios,
        )
    }

    private fun buildStreamMapFromBundle(bundle: NormalizedMediaBundle): Map<String, Any?> {
        val bestM4aAudio = pickBestNormalizedAudio(bundle.audios, setOf("M4A"))
        val bestOpusAudio = pickBestNormalizedAudio(bundle.audios, setOf("OPUS"))
        val fallbackAnyAudio = bestM4aAudio ?: bestOpusAudio ?: bundle.audios.maxByOrNull { it.bitrate }

        val videoOptions = buildVideoOptionsFromBundle(
            videos = bundle.videos,
            durationSec = bundle.durationSeconds,
            bestM4aAudio = bestM4aAudio,
            bestOpusAudio = bestOpusAudio,
        )

        val audioOptions = buildAudioOptionsFromBundle(
            audioStreams = bundle.audios,
            durationSec = bundle.durationSeconds,
            bestM4aAudio = bestM4aAudio,
            fallbackAnyAudio = fallbackAnyAudio,
        )

        return mapOf(
            "kind" to "video",
            "id" to bundle.id,
            "title" to bundle.title,
            "url" to bundle.url,
            "uploader" to bundle.uploader,
            "durationSeconds" to bundle.durationSeconds,
            "thumbnailUrl" to bundle.thumbnailUrl,
            "viewCount" to bundle.viewCount,
            "videoOptions" to videoOptions,
            "audioOptions" to audioOptions,
        )
    }

    private fun selectFreshStreamsFromBundle(
        bundle: NormalizedMediaBundle,
        targetHeight: Int,
        targetFormat: String,
        isAudioOnly: Boolean,
        preferredVideoItag: Int,
        preferredAudioItag: Int,
    ): Pair<String?, String?> {
        val allAudio = bundle.audios
        if (isAudioOnly) {
            val byItag = allAudio.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
            if (byItag != null) return Pair(null, byItag.url)

            val wantedKinds = when (targetFormat.uppercase()) {
                "M4A" -> setOf("M4A")
                "OPUS" -> setOf("OPUS")
                else -> setOf("M4A", "OPUS")
            }
            val matched = pickBestNormalizedAudio(allAudio, wantedKinds)
                ?: allAudio.maxByOrNull { it.bitrate }
            return Pair(null, matched?.url)
        }

        val videoByItag = bundle.videos.firstOrNull { preferredVideoItag > 0 && it.itag == preferredVideoItag }
        val chosenVideo = videoByItag ?: run {
            val isWebM = targetFormat.equals("WEBM", ignoreCase = true)
            val wantedFormat = if (isWebM) "WebM" else "MP4"
            bundle.videos
                .filter { it.height == targetHeight && it.formatName.equals(wantedFormat, ignoreCase = true) }
                .sortedByDescending { normalizedVideoScore(it, isWebM) }
                .firstOrNull()
        }

        if (chosenVideo == null) return Pair(null, null)
        if (!chosenVideo.isVideoOnly) {
            return Pair(chosenVideo.url, null)
        }

        val audioByItag = allAudio.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
        val chosenAudio = audioByItag ?: if (chosenVideo.formatName.equals("WebM", ignoreCase = true)) {
            pickBestNormalizedAudio(allAudio, setOf("OPUS"))
        } else {
            pickBestNormalizedAudio(allAudio, setOf("M4A"))
        }
        return Pair(chosenVideo.url, chosenAudio?.url)
    }

    private fun buildVideoOptionsFromBundle(
        videos: List<NormalizedVideoStream>,
        durationSec: Long,
        bestM4aAudio: NormalizedAudioStream?,
        bestOpusAudio: NormalizedAudioStream?,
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
                .maxByOrNull { normalizedVideoScore(it, isWebM) }
                ?: list.maxByOrNull { normalizedVideoScore(it, isWebM) }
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

    private fun normalizedVideoScore(stream: NormalizedVideoStream, isWebM: Boolean): Long {
        val codec = stream.codec.lowercase()
        val codecPriority = when {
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
