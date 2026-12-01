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
import org.schabi.newpipe.extractor.stream.AudioStream
import org.schabi.newpipe.extractor.stream.DeliveryMethod
import org.schabi.newpipe.extractor.stream.StreamInfo
import org.schabi.newpipe.extractor.stream.StreamInfoItem
import org.schabi.newpipe.extractor.stream.StreamType
import org.schabi.newpipe.extractor.stream.VideoStream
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
                            extractStreamMap("https://www.youtube.com/watch?v=$videoId")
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
        return try {
            extractStreamMap(url)
        } catch (firstErr: Exception) {
            val videoId = try {
                ServiceList.YouTube.streamLHFactory.getId(url)
            } catch (_: Exception) {
                null
            }
            if (!videoId.isNullOrBlank()) {
                val canonical = "https://www.youtube.com/watch?v=$videoId"
                if (canonical != url) {
                    return extractStreamMap(canonical)
                }
            }
            throw firstErr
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

        val durationSec = info.duration.coerceAtLeast(0L)
        val thumbnailUrl = pickThumbnailUrl(info.thumbnails)

        val progressiveAudio = info.audioStreams.filter {
            it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
        }

        val bestM4aAudio = pickBestAudio(progressiveAudio, listOf(MediaFormat.M4A))
        val bestOpusAudio = pickBestAudio(
            progressiveAudio,
            listOf(MediaFormat.WEBMA_OPUS, MediaFormat.WEBMA, MediaFormat.OPUS),
        )
        val fallbackAnyAudio = bestM4aAudio ?: bestOpusAudio ?: progressiveAudio.maxByOrNull {
            effectiveAudioBitrate(it)
        }

        val videoOptions = buildVideoOptions(
            info = info,
            durationSec = durationSec,
            bestM4aAudio = bestM4aAudio,
            bestOpusAudio = bestOpusAudio,
        )

        val audioOptions = buildAudioOptions(
            audioStreams = progressiveAudio,
            durationSec = durationSec,
            bestM4aAudio = bestM4aAudio,
            fallbackAnyAudio = fallbackAnyAudio,
        )

        return mapOf(
            "kind" to "video",
            "id" to info.id,
            "title" to info.name,
            "url" to info.url,
            "uploader" to (info.uploaderName ?: "Unknown"),
            "durationSeconds" to durationSec,
            "thumbnailUrl" to thumbnailUrl,
            "viewCount" to info.viewCount,
            "videoOptions" to videoOptions,
            "audioOptions" to audioOptions,
        )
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
        val info = StreamInfo.getInfo(pageUrl)
        val allAudio = info.audioStreams.filter {
            it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
        }

        if (isAudioOnly) {
            val byItag = allAudio.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
            if (byItag != null) return Pair(null, byItag.content)

            val formatList = when (targetFormat.uppercase()) {
                "M4A" -> listOf(MediaFormat.M4A)
                "OPUS" -> listOf(MediaFormat.WEBMA_OPUS, MediaFormat.WEBMA, MediaFormat.OPUS)
                else -> listOf(MediaFormat.M4A, MediaFormat.WEBMA_OPUS, MediaFormat.WEBMA, MediaFormat.OPUS)
            }
            val matched = pickBestAudio(allAudio, formatList) ?: allAudio.maxByOrNull { effectiveAudioBitrate(it) }
            return Pair(null, matched?.content)
        }

        val allVideo = (info.videoOnlyStreams + info.videoStreams).filter {
            it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
        }
        val videoByItag = allVideo.firstOrNull { preferredVideoItag > 0 && it.itag == preferredVideoItag }
        val chosenVideo = videoByItag ?: run {
            val isWebM = targetFormat.equals("WEBM", ignoreCase = true)
            allVideo.filter {
                parseHeight(it) == targetHeight &&
                    (if (isWebM) it.format == MediaFormat.WEBM else it.format == MediaFormat.MPEG_4)
            }.sortedByDescending { videoStreamScore(it, isWebM) }.firstOrNull()
        }

        if (chosenVideo == null) return Pair(null, null)
        if (!chosenVideo.isVideoOnly) {
            return Pair(chosenVideo.content, null)
        }

        val audioByItag = allAudio.firstOrNull { preferredAudioItag > 0 && it.itag == preferredAudioItag }
        val chosenAudio = audioByItag ?: if (chosenVideo.format == MediaFormat.WEBM) {
            pickBestAudio(allAudio, listOf(MediaFormat.WEBMA_OPUS, MediaFormat.WEBMA, MediaFormat.OPUS))
        } else {
            pickBestAudio(allAudio, listOf(MediaFormat.M4A))
        }
        return Pair(chosenVideo.content, chosenAudio?.content)
    }

    private fun buildVideoOptions(
        info: StreamInfo,
        durationSec: Long,
        bestM4aAudio: AudioStream?,
        bestOpusAudio: AudioStream?,
    ): List<Map<String, Any?>> {
        val muxed = info.videoStreams.filter {
            it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
        }
        val adaptive = info.videoOnlyStreams.filter {
            it.deliveryMethod == DeliveryMethod.PROGRESSIVE_HTTP && it.isUrl && it.content.isNotBlank()
        }
        val candidates = adaptive + muxed

        val byKey = linkedMapOf<String, MutableList<VideoStream>>()
        for (stream in candidates) {
            val h = parseHeight(stream)
            if (h <= 0) continue
            val fmt = when (stream.format) {
                MediaFormat.MPEG_4 -> "MP4"
                MediaFormat.WEBM -> "WebM"
                else -> continue
            }
            // MediaMuxer MP4 output reliably handles H.264 (avc1) + AAC; skip AV1-only in MP4
            // unless there is no other option, and prefer H.264/muxed first.
            if (fmt == "MP4" && stream.isVideoOnly && bestM4aAudio == null) continue
            if (fmt == "WebM" && stream.isVideoOnly && bestOpusAudio == null) continue

            val key = "${h}_$fmt"
            byKey.getOrPut(key) { mutableListOf() }.add(stream)
        }

        val options = mutableListOf<Map<String, Any?>>()
        for ((_, list) in byKey) {
            val isWebM = list.first().format == MediaFormat.WEBM
            val best = list
                .filter {
                    if (!isWebM && it.isVideoOnly) {
                        val codec = (it.codec ?: "").lowercase()
                        !codec.startsWith("av01")
                    } else {
                        true
                    }
                }
                .maxByOrNull { videoStreamScore(it, isWebM) }
                ?: list.maxByOrNull { videoStreamScore(it, isWebM) }
                ?: continue

            val h = parseHeight(best)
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
                contentLength = best.itagItem?.contentLength ?: -1L,
                bitrateBps = best.bitrate.toLong(),
                durationSec = durationSec,
            )
            val (aSize, aEstimated) = if (pairedAudio != null) {
                estimateStreamSize(
                    contentLength = pairedAudio.itagItem?.contentLength ?: -1L,
                    bitrateBps = effectiveAudioBitrate(pairedAudio).toLong(),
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
                    "codec" to (best.codec ?: if (isWebM) "vp9" else "h264"),
                    "fps" to best.fps.coerceAtLeast(30),
                    "bitrateBps" to best.bitrate,
                    "estimatedBytes" to totalBytes,
                    "isEstimatedSize" to (vEstimated || aEstimated),
                    "needsMuxing" to best.isVideoOnly,
                    "videoUrl" to best.content,
                    "audioUrl" to (pairedAudio?.content ?: ""),
                    "videoItag" to best.itag,
                    "audioItag" to (pairedAudio?.itag ?: -1),
                ),
            )
        }

        // Sort descending by resolution, with MP4 prioritized over WebM for <= 1080p
        return options.sortedWith(
            compareByDescending<Map<String, Any?>> { it["resolution"] as Int }
                .thenBy { if (it["format"] == "MP4") 0 else 1 },
        )
    }

    private fun buildAudioOptions(
        audioStreams: List<AudioStream>,
        durationSec: Long,
        bestM4aAudio: AudioStream?,
        fallbackAnyAudio: AudioStream?,
    ): List<Map<String, Any?>> {
        val options = mutableListOf<Map<String, Any?>>()

        // 1. MP3 options (64 / 128 / 192 / 256 / 320 kbps) using native MediaCodec + libmp3lame
        val mp3Source = bestM4aAudio ?: fallbackAnyAudio
        if (mp3Source != null) {
            val srcKbps = (effectiveAudioBitrate(mp3Source) / 1000).coerceAtLeast(48)
            val bitrates = listOf(64, 128, 192, 256, 320)
            for (kbps in bitrates) {
                val estBytes = if (durationSec > 0) {
                    (kbps * 1000L / 8L) * durationSec
                } else {
                    mp3Source.itagItem?.contentLength?.takeIf { it > 0 } ?: 0L
                }
                options.add(
                    mapOf(
                        "format" to "MP3",
                        "bitrateKbps" to kbps,
                        "qualityLabel" to "$kbps kbps",
                        "codec" to "mp3 (from ${srcKbps}k ${mp3Source.format?.name ?: "AAC"})",
                        "estimatedBytes" to estBytes,
                        "isEstimatedSize" to true,
                        "needsTranscode" to true,
                        "audioUrl" to mp3Source.content,
                        "audioItag" to mp3Source.itag,
                        "sourceMime" to (mp3Source.format?.mimeType ?: "audio/mp4"),
                    ),
                )
            }
        }

        // 2. Native M4A options
        val m4aStreams = audioStreams
            .filter { it.format == MediaFormat.M4A }
            .sortedByDescending { effectiveAudioBitrate(it) }
        val seenM4aKbps = mutableSetOf<Int>()
        for (stream in m4aStreams) {
            val kbps = (effectiveAudioBitrate(stream) / 1000).coerceAtLeast(32)
            if (!seenM4aKbps.add(kbps)) continue
            val (bytes, estimated) = estimateStreamSize(
                contentLength = stream.itagItem?.contentLength ?: -1L,
                bitrateBps = effectiveAudioBitrate(stream).toLong(),
                durationSec = durationSec,
            )
            options.add(
                mapOf(
                    "format" to "M4A",
                    "bitrateKbps" to kbps,
                    "qualityLabel" to "$kbps kbps",
                    "codec" to (stream.codec ?: "aac"),
                    "estimatedBytes" to bytes,
                    "isEstimatedSize" to estimated,
                    "needsTranscode" to false,
                    "audioUrl" to stream.content,
                    "audioItag" to stream.itag,
                    "sourceMime" to (stream.format?.mimeType ?: "audio/mp4"),
                ),
            )
        }

        // 3. Native OPUS (WebM) options
        val opusStreams = audioStreams
            .filter {
                it.format == MediaFormat.WEBMA_OPUS ||
                    it.format == MediaFormat.OPUS ||
                    it.format == MediaFormat.WEBMA
            }
            .sortedByDescending { effectiveAudioBitrate(it) }
        val seenOpusKbps = mutableSetOf<Int>()
        for (stream in opusStreams) {
            val kbps = (effectiveAudioBitrate(stream) / 1000).coerceAtLeast(32)
            if (!seenOpusKbps.add(kbps)) continue
            val (bytes, estimated) = estimateStreamSize(
                contentLength = stream.itagItem?.contentLength ?: -1L,
                bitrateBps = effectiveAudioBitrate(stream).toLong(),
                durationSec = durationSec,
            )
            options.add(
                mapOf(
                    "format" to "OPUS",
                    "bitrateKbps" to kbps,
                    "qualityLabel" to "$kbps kbps",
                    "codec" to (stream.codec ?: "opus"),
                    "estimatedBytes" to bytes,
                    "isEstimatedSize" to estimated,
                    "needsTranscode" to false,
                    "audioUrl" to stream.content,
                    "audioItag" to stream.itag,
                    "sourceMime" to (stream.format?.mimeType ?: "audio/webm"),
                ),
            )
        }

        return options
    }

    private fun pickBestAudio(
        streams: List<AudioStream>,
        formats: List<MediaFormat>,
    ): AudioStream? {
        return streams
            .filter { it.format != null && formats.contains(it.format) }
            .maxByOrNull { effectiveAudioBitrate(it) }
    }

    private fun effectiveAudioBitrate(stream: AudioStream): Int {
        val avg = stream.averageBitrate
        if (avg > 0) return avg
        val br = stream.bitrate
        if (br > 0) return br
        return 128_000
    }

    private fun parseHeight(stream: VideoStream): Int {
        if (stream.height > 0) return stream.height
        val res = stream.resolution ?: return 0
        val digits = Regex("(\\d+)").find(res)?.groupValues?.get(1)?.toIntOrNull() ?: return 0
        return digits
    }

    private fun videoStreamScore(stream: VideoStream, isWebM: Boolean): Long {
        val codec = (stream.codec ?: "").lowercase()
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
