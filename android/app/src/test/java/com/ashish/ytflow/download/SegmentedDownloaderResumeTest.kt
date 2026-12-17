package com.ashish.ytflow.download

import okhttp3.OkHttpClient
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.BufferedOutputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.net.ServerSocket
import java.net.SocketException
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class SegmentedDownloaderResumeTest {

    @Test
    fun `segmented download resumes from sub-chunk checkpoint without restarting at zero`() {
        val totalSize = 3_500_000 // > 2 MiB threshold -> segmented path
        val payload = ByteArray(totalSize) { i -> ((i * 31 + 7) and 0xFF).toByte() }
        val pauseAfterRequestCount = AtomicInteger(0)
        val allowFull = AtomicBoolean(false)
        val resumeRangeStarts = Collections.synchronizedList(mutableListOf<Long>())

        val server = ServerSocket(0)
        val serverThread = Thread {
            while (!server.isClosed) {
                val sock = try {
                    server.accept()
                } catch (_: SocketException) {
                    break
                }
                Thread {
                    sock.use { clientSock ->
                        val input = clientSock.getInputStream().bufferedReader()
                        val requestLine = input.readLine() ?: return@use
                        var rangeHeader: String? = null
                        while (true) {
                            val line = input.readLine() ?: break
                            if (line.isEmpty()) break
                            if (line.startsWith("Range:", ignoreCase = true)) {
                                rangeHeader = line.substringAfter(':').trim()
                            }
                        }

                        var start = 0L
                        var end = (totalSize - 1).toLong()
                        if (rangeHeader != null && rangeHeader.startsWith("bytes=")) {
                            val spec = rangeHeader.removePrefix("bytes=").split('-')
                            start = spec[0].toLong()
                            val parsedEnd = spec.getOrNull(1)?.toLongOrNull()
                            if (parsedEnd != null) {
                                end = minOf(parsedEnd, (totalSize - 1).toLong())
                            }
                        }
                        if (allowFull.get() && rangeHeader != "bytes=0-0") {
                            resumeRangeStarts.add(start)
                        }

                        val sliceLen = (end - start + 1).toInt().coerceAtLeast(0)
                        val out = BufferedOutputStream(clientSock.getOutputStream())
                        val headers = buildString {
                            append("HTTP/1.1 206 Partial Content\r\n")
                            append("Content-Range: bytes $start-$end/$totalSize\r\n")
                            append("Content-Length: $sliceLen\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(headers.toByteArray(Charsets.US_ASCII))
                        if (rangeHeader == "bytes=0-0") {
                            out.write(payload, 0, 1)
                            out.flush()
                            return@use
                        }

                        val reqIdx = pauseAfterRequestCount.incrementAndGet()
                        // Write half a chunk (400 KiB) during initial phase then throttle until paused
                        val burst = if (!allowFull.get()) minOf(sliceLen, 400_000) else sliceLen
                        out.write(payload, start.toInt(), burst)
                        out.flush()
                        if (!allowFull.get() && reqIdx <= 6) {
                            Thread.sleep(600)
                        }
                    }
                }.start()
            }
        }.apply { isDaemon = true; start() }

        val tempDir = Files.createTempDirectory("ytflow_seg_resume").toFile()
        val destFile = File(tempDir, "video.part")
        try {
            val client = OkHttpClient.Builder()
                .connectTimeout(5, TimeUnit.SECONDS)
                .readTimeout(5, TimeUnit.SECONDS)
                .build()
            val url = "http://127.0.0.1:${server.localPort}/media.mp4"

            val paused = AtomicBoolean(false)
            val cancelled = AtomicBoolean(false)
            var interrupted = false
            try {
                SegmentedDownloader.download(
                    client = client,
                    destFile = destFile,
                    getUrl = { url },
                    refreshUrl = {},
                    isPaused = { paused.get() },
                    isCancelled = { cancelled.get() },
                ) { dl, _, _ ->
                    if (dl >= 600_000L) {
                        paused.set(true)
                    }
                }
            } catch (_: InterruptedException) {
                interrupted = true
            }
            assertTrue("Expected first download pass to pause cleanly", interrupted)

            val savedOnPause = SegmentedDownloader.getSavedBytes(destFile)
            assertTrue(
                "Expected sub-chunk checkpoint bytes > 256 KiB after pause, got $savedOnPause",
                savedOnPause >= 262_144L,
            )

            // Resume! Verify it emits initial saved bytes >= savedOnPause (never 0)
            paused.set(false)
            allowFull.set(true)
            val progressReports = Collections.synchronizedList(mutableListOf<Long>())
            val ok = SegmentedDownloader.download(
                client = client,
                destFile = destFile,
                getUrl = { url },
                refreshUrl = {},
                isPaused = { paused.get() },
                isCancelled = { cancelled.get() },
            ) { dl, _, _ ->
                progressReports.add(dl)
            }
            assertTrue(ok)
            assertTrue("Expected initial progress report on resume", progressReports.isNotEmpty())
            assertTrue(
                "First resume progress (${progressReports.first()}) must keep saved progress ($savedOnPause)",
                progressReports.first() >= savedOnPause,
            )
            assertTrue(
                "Expected resume Range requests past already checkpointed byte offsets, got $resumeRangeStarts",
                resumeRangeStarts.any { it > 0L },
            )

            assertEquals(totalSize.toLong(), destFile.length())
            assertArrayEquals(payload, destFile.readBytes())
        } finally {
            server.close()
            serverThread.interrupt()
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun `single stream download resumes from existing file length`() {
        val totalSize = 600_000 // < 2 MiB threshold -> single-stream path
        val payload = ByteArray(totalSize) { i -> ((i * 17 + 3) and 0xFF).toByte() }
        val allowFull = AtomicBoolean(false)
        val paused = AtomicBoolean(false)
        val requestedOffsets = Collections.synchronizedList(mutableListOf<Long>())

        val server = ServerSocket(0)
        val serverThread = Thread {
            while (!server.isClosed) {
                val sock = try {
                    server.accept()
                } catch (_: SocketException) {
                    break
                }
                Thread {
                    sock.use { clientSock ->
                        val input = clientSock.getInputStream().bufferedReader()
                        input.readLine() ?: return@use
                        var rangeHeader: String? = null
                        while (true) {
                            val line = input.readLine() ?: break
                            if (line.isEmpty()) break
                            if (line.startsWith("Range:", ignoreCase = true)) {
                                rangeHeader = line.substringAfter(':').trim()
                            }
                        }

                        var start = 0L
                        var end = (totalSize - 1).toLong()
                        if (rangeHeader != null && rangeHeader.startsWith("bytes=")) {
                            val spec = rangeHeader.removePrefix("bytes=").split('-')
                            start = spec[0].toLong()
                            val parsedEnd = spec.getOrNull(1)?.toLongOrNull()
                            if (parsedEnd != null) {
                                end = minOf(parsedEnd, (totalSize - 1).toLong())
                            }
                        }
                        if (allowFull.get() && rangeHeader != "bytes=0-0") {
                            requestedOffsets.add(start)
                        }

                        val sliceLen = (end - start + 1).toInt().coerceAtLeast(0)
                        val out = BufferedOutputStream(clientSock.getOutputStream())
                        val headers = buildString {
                            if (rangeHeader == null) {
                                append("HTTP/1.1 200 OK\r\n")
                            } else {
                                append("HTTP/1.1 206 Partial Content\r\n")
                                append("Content-Range: bytes $start-$end/$totalSize\r\n")
                            }
                            append("Content-Length: $sliceLen\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(headers.toByteArray(Charsets.US_ASCII))
                        if (rangeHeader == "bytes=0-0") {
                            out.write(payload, 0, 1)
                            out.flush()
                            return@use
                        }
                        if (!allowFull.get()) {
                            var sent = 0
                            while (sent < 260_000 && !paused.get()) {
                                val step = minOf(32_768, 260_000 - sent)
                                out.write(payload, sent, step)
                                out.flush()
                                sent += step
                                Thread.sleep(45)
                            }
                            var waitMs = 0
                            while (!paused.get() && waitMs < 3000) {
                                Thread.sleep(25)
                                waitMs += 25
                            }
                        } else {
                            out.write(payload, start.toInt(), sliceLen)
                            out.flush()
                        }
                    }
                }.start()
            }
        }.apply { isDaemon = true; start() }

        val tempDir = Files.createTempDirectory("ytflow_single_resume").toFile()
        val destFile = File(tempDir, "audio.part")
        try {
            val client = OkHttpClient.Builder()
                .connectTimeout(5, TimeUnit.SECONDS)
                .readTimeout(5, TimeUnit.SECONDS)
                .build()
            val url = "http://127.0.0.1:${server.localPort}/audio.m4a"

            var interrupted = false
            try {
                SegmentedDownloader.download(
                    client = client,
                    destFile = destFile,
                    getUrl = { url },
                    refreshUrl = {},
                    isPaused = { paused.get() },
                    isCancelled = { false },
                ) { dl, _, _ ->
                    if (dl >= 200_000L) {
                        paused.set(true)
                    }
                }
            } catch (_: InterruptedException) {
                interrupted = true
            }
            assertTrue(interrupted)

            val savedLen = destFile.length()
            assertTrue("Expected partial bytes on disk, got $savedLen", savedLen >= 200_000L)

            paused.set(false)
            allowFull.set(true)
            val progressReports = Collections.synchronizedList(mutableListOf<Long>())
            val ok = SegmentedDownloader.download(
                client = client,
                destFile = destFile,
                getUrl = { url },
                refreshUrl = {},
                isPaused = { false },
                isCancelled = { false },
            ) { dl, _, _ ->
                progressReports.add(dl)
            }
            assertTrue(ok)
            assertEquals(listOf(savedLen), requestedOffsets)
            assertTrue(progressReports.first() == savedLen)
            assertArrayEquals(payload, destFile.readBytes())
        } finally {
            server.close()
            serverThread.interrupt()
            tempDir.deleteRecursively()
        }
    }

    @Test
    fun `falls back cleanly to sequential stream when range chunk returns HTTP 403`() {
        val totalSize = 2_400_000 // > 2 MiB threshold -> starts segmented
        val payload = ByteArray(totalSize) { i -> ((i * 13 + 5) and 0xFF).toByte() }
        val refreshed = AtomicBoolean(false)

        val server = ServerSocket(0)
        val serverThread = Thread {
            while (!server.isClosed) {
                val sock = try {
                    server.accept()
                } catch (_: SocketException) {
                    break
                }
                Thread {
                    sock.use { clientSock ->
                        val input = clientSock.getInputStream().bufferedReader()
                        input.readLine() ?: return@use
                        var rangeHeader: String? = null
                        while (true) {
                            val line = input.readLine() ?: break
                            if (line.isEmpty()) break
                            if (line.startsWith("Range:", ignoreCase = true)) {
                                rangeHeader = line.substringAfter(':').trim()
                            }
                        }

                        var start = 0L
                        var end = (totalSize - 1).toLong()
                        var isChunkedBoundedRange = false
                        if (rangeHeader != null && rangeHeader.startsWith("bytes=")) {
                            val spec = rangeHeader.removePrefix("bytes=").split('-')
                            start = spec[0].toLong()
                            val parsedEnd = spec.getOrNull(1)?.toLongOrNull()
                            if (parsedEnd != null) {
                                end = minOf(parsedEnd, (totalSize - 1).toLong())
                                isChunkedBoundedRange = rangeHeader != "bytes=0-0"
                            }
                        }

                        val out = BufferedOutputStream(clientSock.getOutputStream())
                        // Bounded non-probe Range chunks (like chunk 2) return HTTP 403 until fallback
                        if (isChunkedBoundedRange && start > 0L) {
                            out.write(
                                "HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                                    .toByteArray(Charsets.US_ASCII),
                            )
                            out.flush()
                            return@use
                        }

                        val sliceLen = (end - start + 1).toInt().coerceAtLeast(0)
                        val headers = buildString {
                            append("HTTP/1.1 206 Partial Content\r\n")
                            append("Content-Range: bytes $start-$end/$totalSize\r\n")
                            append("Content-Length: $sliceLen\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(headers.toByteArray(Charsets.US_ASCII))
                        if (rangeHeader == "bytes=0-0") {
                            out.write(payload, 0, 1)
                        } else {
                            out.write(payload, start.toInt(), sliceLen)
                        }
                        out.flush()
                    }
                }.start()
            }
        }.apply { isDaemon = true; start() }

        val tempDir = Files.createTempDirectory("ytflow_seg_403_fallback").toFile()
        val destFile = File(tempDir, "video.part")
        try {
            val client = OkHttpClient.Builder()
                .connectTimeout(5, TimeUnit.SECONDS)
                .readTimeout(5, TimeUnit.SECONDS)
                .build()
            val url = "http://127.0.0.1:${server.localPort}/video.mp4"

            val ok = SegmentedDownloader.download(
                client = client,
                destFile = destFile,
                getUrl = { url },
                refreshUrl = { refreshed.set(true) },
                isPaused = { false },
                isCancelled = { false },
            ) { _, _, _ -> }

            assertTrue(ok)
            assertTrue("Expected URL refresh during 403 fallback", refreshed.get())
            assertArrayEquals(payload, destFile.readBytes())
        } finally {
            server.close()
            serverThread.interrupt()
            tempDir.deleteRecursively()
        }
    }
}
