package com.ashish.ytflow.extractor

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import okhttp3.ConnectionPool
import okhttp3.Dispatcher
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.OkHttpClient
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import org.schabi.newpipe.extractor.downloader.Downloader
import org.schabi.newpipe.extractor.downloader.Request
import org.schabi.newpipe.extractor.downloader.Response
import org.schabi.newpipe.extractor.exceptions.ReCaptchaException
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.URI
import java.util.concurrent.TimeUnit
import kotlin.math.max
import kotlin.math.roundToInt

class YoutubeDownloaderImpl private constructor() : Downloader() {

    companion object {
        const val DESKTOP_USER_AGENT =
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:153.0) Gecko/20100101 Firefox/153.0"
        private const val USER_AGENT = DESKTOP_USER_AGENT
        private const val YOUTUBE_CONSENT_COOKIES = "PREF=f2=8000000; SOCS=CAI"

        // Matches libmp3lame's LAME_MAXALBUMART (128 KB) with safe ID3 header margin.
        private const val MAX_LAME_ALBUM_ART_BYTES = 120 * 1024

        val instance: YoutubeDownloaderImpl by lazy { YoutubeDownloaderImpl() }
    }

    val apiClient: OkHttpClient = OkHttpClient.Builder()
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(30, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    private val mediaDispatcher = Dispatcher().apply {
        maxRequests = 96
        maxRequestsPerHost = 24
    }

    val mediaClient: OkHttpClient = OkHttpClient.Builder()
        .dispatcher(mediaDispatcher)
        .connectionPool(ConnectionPool(16, 5, TimeUnit.MINUTES))
        .retryOnConnectionFailure(true)
        .connectTimeout(20, TimeUnit.SECONDS)
        .readTimeout(45, TimeUnit.SECONDS)
        .followRedirects(true)
        .followSslRedirects(true)
        .build()

    @Throws(IOException::class, ReCaptchaException::class)
    override fun execute(request: Request): Response {
        val httpMethod = request.httpMethod()
        val url = request.url()
        val headers = request.headers()
        val dataToSend = request.dataToSend()

        val requestBody: RequestBody? = when {
            dataToSend != null -> {
                val contentType = headers["Content-Type"]?.firstOrNull()?.toMediaTypeOrNull()
                dataToSend.toRequestBody(contentType)
            }
            httpMethod.equals("POST", ignoreCase = true) -> {
                ByteArray(0).toRequestBody(null)
            }
            else -> null
        }

        val builder = okhttp3.Request.Builder()
            .url(url)
            .method(httpMethod, requestBody)
            .header("User-Agent", USER_AGENT)

        for ((name, values) in headers) {
            builder.removeHeader(name)
            for (value in values) {
                builder.addHeader(name, value)
            }
        }
        val reqHost = runCatching { URI(url).host?.lowercase() }.getOrNull() ?: ""
        val customCookie = if (reqHost.isNotEmpty()) {
            CookieStore.getCookieHeaderForHost(reqHost)
        } else {
            null
        }
        if (!headers.keys.any { it.equals("Cookie", ignoreCase = true) }) {
            if (!customCookie.isNullOrBlank()) {
                val mergedCookie = if (url.contains("youtube.com", ignoreCase = true)) {
                    "$YOUTUBE_CONSENT_COOKIES; $customCookie"
                } else {
                    customCookie
                }
                builder.header("Cookie", mergedCookie)
            } else if (url.contains("youtube.com", ignoreCase = true)) {
                builder.header("Cookie", YOUTUBE_CONSENT_COOKIES)
            }
        }

        apiClient.newCall(builder.build()).execute().use { response ->
            if (response.code == 429) {
                throw ReCaptchaException("reCaptcha Challenge requested", url)
            }
            val bodyString = response.body?.string() ?: ""
            val latestUrl = response.request.url.toString()
            return Response(
                response.code,
                response.message,
                response.headers.toMultimap(),
                bodyString,
                latestUrl,
            )
        }
    }

    fun fetchThumbnailBytes(url: String?, maxBytes: Int = 512 * 1024): ByteArray? {
        if (url.isNullOrBlank() || !url.startsWith("https://", ignoreCase = true)) return null
        return try {
            val req = okhttp3.Request.Builder()
                .url(url)
                .header("User-Agent", USER_AGENT)
                .build()
            apiClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) return null
                val bytes = resp.body?.bytes() ?: return null
                if (bytes.size <= maxBytes) bytes else null
            }
        } catch (_: Exception) {
            null
        }
    }

    /**
     * Fetches thumbnail imagery (WebP, PNG, JPEG, GIF) and normalizes it to a compact
     * baseline JPEG <= [MAX_LAME_ALBUM_ART_BYTES] so libmp3lame's APIC writer and Android's
     * MediaStore/music players consistently accept and render cover art.
     */
    fun fetchAlbumArtJpegBytes(url: String?, pageUrl: String? = null): ByteArray? {
        val candidates = LinkedHashSet<String>()
        if (!url.isNullOrBlank() && url.startsWith("https://", ignoreCase = true)) {
            candidates.add(url)
        }
        extractYoutubeVideoId(pageUrl)?.let { videoId ->
            candidates.add("https://i.ytimg.com/vi/$videoId/sddefault.jpg")
            candidates.add("https://i.ytimg.com/vi/$videoId/hqdefault.jpg")
        }

        for (candidateUrl in candidates) {
            val raw = fetchThumbnailBytes(candidateUrl, maxBytes = 3 * 1024 * 1024) ?: continue
            val encoded = transcodeToBaselineJpeg(raw)
            if (encoded != null) {
                return encoded
            }
        }
        return null
    }

    private fun transcodeToBaselineJpeg(rawBytes: ByteArray): ByteArray? {
        var decoded: Bitmap? = null
        var scaled: Bitmap? = null
        return try {
            val srcBitmap = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size) ?: return null
            decoded = srcBitmap
            val srcW = srcBitmap.width
            val srcH = srcBitmap.height
            if (srcW <= 0 || srcH <= 0) return null

            val maxDim = 512
            val largest = max(srcW, srcH)
            val targetBitmap = if (largest > maxDim) {
                val ratio = maxDim.toDouble() / largest.toDouble()
                val dstW = max(1, (srcW * ratio).roundToInt())
                val dstH = max(1, (srcH * ratio).roundToInt())
                val created = Bitmap.createScaledBitmap(srcBitmap, dstW, dstH, true)
                scaled = created
                created
            } else {
                srcBitmap
            }

            val baos = ByteArrayOutputStream()
            for (quality in intArrayOf(90, 80, 68, 55, 42)) {
                baos.reset()
                if (!targetBitmap.compress(Bitmap.CompressFormat.JPEG, quality, baos)) {
                    continue
                }
                val bytes = baos.toByteArray()
                val isJpegHeader = bytes.size >= 4 &&
                    bytes[0] == 0xFF.toByte() &&
                    bytes[1] == 0xD8.toByte()
                if (isJpegHeader && bytes.size <= MAX_LAME_ALBUM_ART_BYTES) {
                    return bytes
                }
            }
            null
        } catch (_: Exception) {
            null
        } finally {
            if (scaled != null && scaled !== decoded) {
                scaled.recycle()
            }
            decoded?.recycle()
        }
    }

    private fun extractYoutubeVideoId(pageUrl: String?): String? {
        if (pageUrl.isNullOrBlank()) return null
        return try {
            val uri = Uri.parse(pageUrl)
            val host = (uri.host ?: "").lowercase()
            when {
                host == "youtu.be" || host.endsWith(".youtu.be") ->
                    uri.pathSegments.firstOrNull()?.takeIf { it.isNotBlank() }
                else -> {
                    uri.getQueryParameter("v")?.takeIf { it.isNotBlank() }
                        ?: uri.pathSegments.let { segs ->
                            val idx = segs.indexOfFirst {
                                it == "shorts" || it == "live" || it == "embed"
                            }
                            if (idx >= 0 && idx + 1 < segs.size) segs[idx + 1] else null
                        }
                }
            }
        } catch (_: Exception) {
            null
        }
    }
}
