package com.ashish.ytflow.download

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.URI
import java.nio.ByteBuffer
import javax.crypto.Cipher
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

data class HlsVariant(
    val url: String,
    val width: Int,
    val height: Int,
    val bandwidthBps: Int,
    val qualityLabel: String,
)

data class HlsSegment(
    val url: String,
    val durationSec: Double,
    val sequenceNumber: Int,
)

data class HlsMediaPlaylist(
    val initSegmentUrl: String?,
    val keyMethod: String, // "NONE", "AES-128", or unsupported DRM method
    val keyUri: String?,
    val keyIvHex: String?,
    val mediaSequence: Int,
    val segments: List<HlsSegment>,
)

/**
 * Pure-Kotlin M3U8 / HLS playlist parser and downloader with AES-128 support
 * and Android MediaExtractor/MediaMuxer remuxing into standard MP4 when supported.
 */
object HlsDownloader {
    private const val DEFAULT_USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36"

    fun parseMasterPlaylist(rawText: String, baseUrl: String): List<HlsVariant> {
        val lines = rawText.lines().map { it.trim() }
        val variants = mutableListOf<HlsVariant>()
        var i = 0
        while (i < lines.size) {
            val line = lines[i]
            if (line.startsWith("#EXT-X-STREAM-INF:", ignoreCase = true)) {
                val attrs = line.substringAfter(':', "")
                val bw = Regex("BANDWIDTH=(\\d+)", RegexOption.IGNORE_CASE)
                    .find(attrs)?.groupValues?.get(1)?.toIntOrNull() ?: 0
                val resMatch = Regex("RESOLUTION=(\\d+)x(\\d+)", RegexOption.IGNORE_CASE)
                    .find(attrs)
                val w = resMatch?.groupValues?.get(1)?.toIntOrNull() ?: 0
                val h = resMatch?.groupValues?.get(2)?.toIntOrNull() ?: 0

                var urlLine = ""
                var j = i + 1
                while (j < lines.size) {
                    val candidate = lines[j]
                    if (candidate.isNotEmpty() && !candidate.startsWith("#")) {
                        urlLine = candidate
                        break
                    }
                    j++
                }
                if (urlLine.isNotEmpty()) {
                    val resolved = resolveUrl(baseUrl, urlLine)
                    if (resolved != null) {
                        val heightNorm = when {
                            h > 0 -> h
                            bw >= 4_500_000 -> 1080
                            bw >= 2_200_000 -> 720
                            bw >= 1_000_000 -> 480
                            else -> 360
                        }
                        val label = if (h > 0) "${h}p" else if (bw > 0) "${bw / 1000} kbps" else "Auto HD"
                        variants.add(
                            HlsVariant(
                                url = resolved,
                                width = w,
                                height = heightNorm,
                                bandwidthBps = bw,
                                qualityLabel = label,
                            ),
                        )
                    }
                }
                i = j + 1
                continue
            }
            i++
        }
        return variants
            .distinctBy { it.height }
            .sortedByDescending { it.height * 10_000L + it.bandwidthBps }
    }

    fun parseMediaPlaylist(rawText: String, baseUrl: String): HlsMediaPlaylist {
        val lines = rawText.lines().map { it.trim() }
        var initSegUrl: String? = null
        var keyMethod = "NONE"
        var keyUri: String? = null
        var keyIv: String? = null
        var mediaSeq = 0
        var pendingDur = 0.0
        val segments = mutableListOf<HlsSegment>()
        var seqCounter = 0

        for (line in lines) {
            if (line.isEmpty()) continue
            when {
                line.startsWith("#EXT-X-MEDIA-SEQUENCE:", ignoreCase = true) -> {
                    mediaSeq = line.substringAfter(':').trim().toIntOrNull() ?: 0
                    seqCounter = mediaSeq
                }
                line.startsWith("#EXT-X-MAP:", ignoreCase = true) -> {
                    val uriAttr = extractQuotedAttr(line, "URI")
                    if (!uriAttr.isNullOrBlank()) {
                        initSegUrl = resolveUrl(baseUrl, uriAttr)
                    }
                }
                line.startsWith("#EXT-X-KEY:", ignoreCase = true) -> {
                    val m = Regex("METHOD=([^,\\s]+)", RegexOption.IGNORE_CASE)
                        .find(line)?.groupValues?.get(1)?.uppercase() ?: "NONE"
                    keyMethod = m
                    val uriAttr = extractQuotedAttr(line, "URI")
                    keyUri = uriAttr?.let { resolveUrl(baseUrl, it) }
                    keyIv = Regex("IV=(0x[0-9a-fA-F]+)", RegexOption.IGNORE_CASE)
                        .find(line)?.groupValues?.get(1)
                }
                line.startsWith("#EXTINF:", ignoreCase = true) -> {
                    pendingDur = line.substringAfter(':').substringBefore(',').trim()
                        .toDoubleOrNull() ?: 0.0
                }
                !line.startsWith("#") -> {
                    val segUrl = resolveUrl(baseUrl, line)
                    if (segUrl != null) {
                        segments.add(
                            HlsSegment(
                                url = segUrl,
                                durationSec = pendingDur,
                                sequenceNumber = seqCounter++,
                            ),
                        )
                    }
                    pendingDur = 0.0
                }
            }
        }
        return HlsMediaPlaylist(
            initSegmentUrl = initSegUrl,
            keyMethod = keyMethod,
            keyUri = keyUri,
            keyIvHex = keyIv,
            mediaSequence = mediaSeq,
            segments = segments,
        )
    }

    fun inspectHlsVariants(
        client: OkHttpClient,
        m3u8Url: String,
        headers: Map<String, String> = emptyMap(),
    ): List<HlsVariant> {
        val text = fetchText(client, m3u8Url, headers) ?: return emptyList()
        if (!text.contains("#EXTM3U", ignoreCase = true)) return emptyList()
        val variants = parseMasterPlaylist(text, m3u8Url)
        if (variants.isNotEmpty()) return variants
        // Single media playlist -> expose one stream option
        return listOf(
            HlsVariant(
                url = m3u8Url,
                width = 1280,
                height = 720,
                bandwidthBps = 2_000_000,
                qualityLabel = "HD (HLS)",
            ),
        )
    }

    fun downloadHls(
        client: OkHttpClient,
        m3u8Url: String,
        headers: Map<String, String>,
        destFile: File,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        if (isPaused() || isCancelled()) throw InterruptedException()
        var targetPlaylistUrl = m3u8Url
        var rawText = fetchText(client, targetPlaylistUrl, headers)
            ?: throw IOException("Failed to load HLS playlist")

        if (rawText.contains("#EXT-X-STREAM-INF:", ignoreCase = true)) {
            val variants = parseMasterPlaylist(rawText, targetPlaylistUrl)
            val best = variants.firstOrNull()
                ?: throw IOException("No playable variants in HLS master playlist")
            targetPlaylistUrl = best.url
            rawText = fetchText(client, targetPlaylistUrl, headers)
                ?: throw IOException("Failed to load selected HLS stream")
        }

        val media = parseMediaPlaylist(rawText, targetPlaylistUrl)
        if (media.segments.isEmpty()) {
            throw IOException("HLS playlist contains no media segments")
        }
        if (media.keyMethod != "NONE" && media.keyMethod != "AES-128") {
            throw IOException("Protected DRM stream (${media.keyMethod}) cannot be downloaded.")
        }

        val aesKeyBytes: ByteArray? = if (media.keyMethod == "AES-128") {
            val keyUrl = media.keyUri
                ?: throw IOException("HLS encryption key URI is missing")
            fetchBytes(client, keyUrl, headers)
                ?: throw IOException("Failed to fetch HLS decryption key")
        } else {
            null
        }

        val rawConcat = File(destFile.parentFile, "${destFile.name}.raw")
        rawConcat.parentFile?.mkdirs()
        var totalWritten = 0L
        val segCount = media.segments.size
        val startMs = System.currentTimeMillis()
        var lastReportMs = 0L

        try {
            FileOutputStream(rawConcat).use { out ->
                media.initSegmentUrl?.let { initUrl ->
                    val initBytes = fetchBytes(client, initUrl, headers)
                        ?: throw IOException("Failed to download HLS init segment")
                    out.write(initBytes)
                    totalWritten += initBytes.size
                }

                for ((index, seg) in media.segments.withIndex()) {
                    if (isPaused() || isCancelled()) {
                        throw InterruptedException()
                    }
                    var segBytes = fetchBytesWithRetry(client, seg.url, headers)
                        ?: throw IOException("Failed to download HLS segment ${index + 1}/$segCount")

                    if (aesKeyBytes != null) {
                        segBytes = decryptAes128(segBytes, aesKeyBytes, media.keyIvHex, seg.sequenceNumber)
                    }
                    out.write(segBytes)
                    totalWritten += segBytes.size

                    val now = System.currentTimeMillis()
                    if (now - lastReportMs >= 250L || index == segCount - 1) {
                        lastReportMs = now
                        val avgPerSeg = totalWritten.toDouble() / (index + 1).toDouble()
                        val estTotal = (avgPerSeg * segCount).toLong().coerceAtLeast(totalWritten)
                        val elapsedSec = ((now - startMs).coerceAtLeast(250L)) / 1000.0
                        val speed = (totalWritten / elapsedSec).toLong().coerceAtLeast(0L)
                        onProgress(totalWritten, estTotal, speed)
                    }
                }
            }

            if (isPaused() || isCancelled()) {
                throw InterruptedException()
            }

            // Convert MPEG-TS or fMP4 into a clean standard MP4 when supported by MediaExtractor.
            val remuxedOk = tryRemuxToMp4(rawConcat, destFile, isCancelled)
            if (!remuxedOk) {
                rawConcat.copyTo(destFile, overwrite = true)
            }
            return true
        } finally {
            runCatching { rawConcat.delete() }
        }
    }

    private fun tryRemuxToMp4(
        inputFile: File,
        outputFile: File,
        isCancelled: () -> Boolean,
    ): Boolean {
        val extractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        return try {
            extractor.setDataSource(inputFile.absolutePath)
            if (extractor.trackCount <= 0) return false
            muxer = MediaMuxer(outputFile.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            val trackMap = mutableMapOf<Int, Int>()
            for (i in 0 until extractor.trackCount) {
                val fmt = extractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/") || mime.startsWith("audio/")) {
                    val dstIdx = muxer.addTrack(fmt)
                    trackMap[i] = dstIdx
                    extractor.selectTrack(i)
                }
            }
            if (trackMap.isEmpty()) return false
            muxer.start()
            val buf = ByteBuffer.allocate(1024 * 1024)
            val info = MediaCodec.BufferInfo()
            val lastPts = mutableMapOf<Int, Long>()
            while (true) {
                if (isCancelled()) throw InterruptedException()
                val srcTrack = extractor.sampleTrackIndex
                if (srcTrack < 0) break
                val dstTrack = trackMap[srcTrack]
                val size = extractor.readSampleData(buf, 0)
                if (size < 0) break
                if (dstTrack != null) {
                    val rawPts = extractor.sampleTime.coerceAtLeast(0L)
                    val prev = lastPts[dstTrack] ?: -1L
                    val safePts = if (rawPts <= prev) prev + 1L else rawPts
                    lastPts[dstTrack] = safePts
                    info.offset = 0
                    info.size = size
                    info.presentationTimeUs = safePts
                    info.flags = toCodecFlags(extractor.sampleFlags)
                    muxer.writeSampleData(dstTrack, buf, info)
                }
                extractor.advance()
            }
            true
        } catch (e: InterruptedException) {
            runCatching { outputFile.delete() }
            throw e
        } catch (_: Exception) {
            runCatching { outputFile.delete() }
            false
        } finally {
            runCatching { muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { extractor.release() }
        }
    }

    @Suppress("DEPRECATION")
    private fun toCodecFlags(extractorFlags: Int): Int {
        var flags = 0
        if ((extractorFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
            flags = flags or MediaCodec.BUFFER_FLAG_KEY_FRAME
        }
        return flags
    }

    private fun decryptAes128(
        encrypted: ByteArray,
        key: ByteArray,
        ivHex: String?,
        sequenceNumber: Int,
    ): ByteArray {
        val iv = if (!ivHex.isNullOrBlank()) {
            val clean = ivHex.removePrefix("0x").removePrefix("0X").padStart(32, '0')
            ByteArray(16) { i ->
                clean.substring(i * 2, i * 2 + 2).toInt(16).toByte()
            }
        } else {
            ByteArray(16).apply {
                this[12] = ((sequenceNumber ushr 24) and 0xFF).toByte()
                this[13] = ((sequenceNumber ushr 16) and 0xFF).toByte()
                this[14] = ((sequenceNumber ushr 8) and 0xFF).toByte()
                this[15] = (sequenceNumber and 0xFF).toByte()
            }
        }
        val cipher = Cipher.getInstance("AES/CBC/PKCS5Padding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(iv))
        return cipher.doFinal(encrypted)
    }

    private fun fetchText(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String>,
    ): String? {
        val bytes = fetchBytesWithRetry(client, url, headers) ?: return null
        return String(bytes, Charsets.UTF_8)
    }

    private fun fetchBytesWithRetry(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String>,
    ): ByteArray? {
        for (attempt in 0 until 2) {
            val res = fetchBytes(client, url, headers)
            if (res != null) return res
            if (attempt == 0) Thread.sleep(250)
        }
        return null
    }

    private fun fetchBytes(
        client: OkHttpClient,
        url: String,
        headers: Map<String, String>,
    ): ByteArray? {
        if (!url.startsWith("https://", ignoreCase = true)) return null
        return try {
            val builder = Request.Builder()
                .url(url)
                .header("User-Agent", headers["User-Agent"] ?: DEFAULT_USER_AGENT)
            for ((k, v) in headers) {
                if (!k.equals("User-Agent", ignoreCase = true) && v.isNotBlank()) {
                    builder.header(k, v)
                }
            }
            client.newCall(builder.build()).execute().use { resp ->
                if (!resp.isSuccessful) return null
                resp.body?.bytes()
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun extractQuotedAttr(line: String, attrName: String): String? {
        val m = Regex("$attrName=\"([^\"]+)\"", RegexOption.IGNORE_CASE).find(line)
        return m?.groupValues?.get(1)
    }

    fun resolveUrl(baseUrl: String, relative: String): String? {
        val clean = relative.trim()
        if (clean.isEmpty()) return null
        return try {
            val resolved = URI(baseUrl).resolve(clean).toString()
            if (resolved.startsWith("http://", ignoreCase = true)) {
                "https://${resolved.substring(7)}"
            } else if (resolved.startsWith("https://", ignoreCase = true)) {
                resolved
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }
}
