package com.ashish.ytflow.download

import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.Response
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import java.util.regex.Pattern

/**
 * High-speed segmented HTTP downloader using multiple parallel Range connections
 * with persistent chunk-level resume metadata so Pause/Resume never loses progress
 * or inflates byte counts from file pre-allocation.
 */
object SegmentedDownloader {
    private const val USER_AGENT =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0"
    private const val WORKER_COUNT = 6
    private const val BASE_CHUNK_SIZE = 1_572_864L // 1.5 MiB
    private const val MAX_CHUNKS = 128
    private const val MULTIPART_THRESHOLD_BYTES = 2L * 1024L * 1024L // 2 MiB
    private const val IO_BUFFER_SIZE = 128 * 1024 // 128 KiB
    private const val REPORT_INTERVAL_MS = 250L
    private const val METADATA_MAGIC = 0x59544631 // "YTF1"
    private const val METADATA_HEADER_SIZE = 24L

    private val CONTENT_RANGE_PATTERN =
        Pattern.compile("bytes\\s+(\\d+)-(\\d+)/(\\d+|\\*)", Pattern.CASE_INSENSITIVE)

    fun chunkMetaFile(destFile: File): File = File("${destFile.absolutePath}.chunks")

    /**
     * Returns actual downloaded bytes for [destFile], reading `.chunks` metadata when present
     * because segmented downloads pre-allocate [destFile] to full length.
     */
    fun getSavedBytes(destFile: File): Long {
        val metaFile = chunkMetaFile(destFile)
        val meta = readMetadata(metaFile)
        if (meta != null && destFile.exists() && destFile.length() == meta.totalBytes) {
            var sum = 0L
            for (i in meta.completedFlags.indices) {
                if (meta.completedFlags[i]) {
                    sum += chunkLength(i, meta.chunkSize, meta.totalBytes)
                }
            }
            return sum
        }
        return if (destFile.exists()) destFile.length() else 0L
    }

    fun cleanupMetaFiles(destFile: File) {
        chunkMetaFile(destFile).delete()
        File("${destFile.absolutePath}.chunks.tmp").delete()
    }

    fun download(
        client: OkHttpClient,
        destFile: File,
        getUrl: () -> String,
        refreshUrl: () -> Unit,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        activeCalls: MutableSet<Call>? = null,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        val refreshLock = Any()
        val urlVersion = AtomicInteger(0)

        fun refreshUrlSafe(observedVersion: Int) {
            synchronized(refreshLock) {
                if (urlVersion.get() == observedVersion) {
                    refreshUrl()
                    urlVersion.incrementAndGet()
                }
            }
        }

        if (isPaused() || isCancelled()) {
            throw InterruptedException()
        }

        val probe = probeRemoteFile(
            client = client,
            getUrl = getUrl,
            refreshUrlSafe = { v -> refreshUrlSafe(v) },
            urlVersion = urlVersion,
            isPaused = isPaused,
            isCancelled = isCancelled,
            activeCalls = activeCalls,
        )

        val inlineResp = probe.inlineFullResponse
        if (inlineResp != null) {
            return inlineResp.use { resp ->
                writeResponseSequential(
                    resp = resp,
                    destFile = destFile,
                    append = false,
                    existingBytes = 0L,
                    knownTotalBytes = probe.totalBytes,
                    isPaused = isPaused,
                    isCancelled = isCancelled,
                    onProgress = onProgress,
                )
            }
        }

        val totalBytes = probe.totalBytes
        val metaFile = chunkMetaFile(destFile)
        val hasExistingUnchunkedPartial =
            destFile.exists() && destFile.length() > 0L && !metaFile.exists()

        if (probe.acceptsRanges &&
            totalBytes >= MULTIPART_THRESHOLD_BYTES &&
            !hasExistingUnchunkedPartial
        ) {
            return downloadSegmented(
                client = client,
                destFile = destFile,
                metaFile = metaFile,
                totalBytes = totalBytes,
                getUrl = getUrl,
                urlVersion = urlVersion,
                refreshUrlSafe = { v -> refreshUrlSafe(v) },
                isPaused = isPaused,
                isCancelled = isCancelled,
                externalCalls = activeCalls,
                onProgress = onProgress,
            )
        }

        return downloadSingleStream(
            client = client,
            destFile = destFile,
            knownTotalBytes = totalBytes,
            getUrl = getUrl,
            urlVersion = urlVersion,
            refreshUrlSafe = { v -> refreshUrlSafe(v) },
            isPaused = isPaused,
            isCancelled = isCancelled,
            activeCalls = activeCalls,
            onProgress = onProgress,
        )
    }

    private data class ProbeResult(
        val acceptsRanges: Boolean,
        val totalBytes: Long,
        val inlineFullResponse: Response? = null,
    )

    private fun probeRemoteFile(
        client: OkHttpClient,
        getUrl: () -> String,
        refreshUrlSafe: (Int) -> Unit,
        urlVersion: AtomicInteger,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        activeCalls: MutableSet<Call>?,
    ): ProbeResult {
        var attempt = 0
        while (attempt < 2) {
            attempt++
            if (isPaused() || isCancelled()) throw InterruptedException()
            val seenVersion = urlVersion.get()
            var currentUrl = getUrl()
            if (currentUrl.isBlank()) {
                refreshUrlSafe(seenVersion)
                currentUrl = getUrl()
            }
            if (currentUrl.isBlank()) {
                throw IOException("Stream URL unavailable")
            }

            val req = Request.Builder()
                .url(currentUrl)
                .header("User-Agent", USER_AGENT)
                .header("Range", "bytes=0-0")
                .build()

            val call = client.newCall(req)
            activeCalls?.add(call)
            val resp = try {
                call.execute()
            } catch (e: IOException) {
                activeCalls?.remove(call)
                if (isPaused() || isCancelled()) throw InterruptedException()
                throw e
            }
            activeCalls?.remove(call)
            if ((resp.code == 403 || resp.code == 410) && attempt == 1) {
                resp.close()
                refreshUrlSafe(seenVersion)
                continue
            }
            if (resp.code == 206) {
                val totalFromRange = parseTotalFromContentRange(resp.header("Content-Range"))
                resp.close()
                return ProbeResult(
                    acceptsRanges = totalFromRange > 0L,
                    totalBytes = totalFromRange,
                )
            }
            if (resp.code == 200) {
                val len = resp.body?.contentLength() ?: -1L
                return ProbeResult(
                    acceptsRanges = false,
                    totalBytes = len.coerceAtLeast(0L),
                    inlineFullResponse = resp,
                )
            }
            if (!resp.isSuccessful) {
                val code = resp.code
                resp.close()
                throw IOException("HTTP $code while probing media stream")
            }
            resp.close()
        }
        throw IOException("Failed to probe media stream")
    }

    private fun downloadSegmented(
        client: OkHttpClient,
        destFile: File,
        metaFile: File,
        totalBytes: Long,
        getUrl: () -> String,
        urlVersion: AtomicInteger,
        refreshUrlSafe: (Int) -> Unit,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        externalCalls: MutableSet<Call>?,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        val loadedMeta = readMetadata(metaFile)?.takeIf {
            it.totalBytes == totalBytes && destFile.exists() && destFile.length() == totalBytes
        }

        val chunkSize: Long
        val chunkCount: Int
        val completedFlags: BooleanArray

        if (loadedMeta != null) {
            chunkSize = loadedMeta.chunkSize
            chunkCount = loadedMeta.completedFlags.size
            completedFlags = loadedMeta.completedFlags.copyOf()
        } else {
            destFile.parentFile?.mkdirs()
            RandomAccessFile(destFile, "rw").use { raf ->
                raf.setLength(totalBytes)
            }
            chunkSize = maxOf(
                BASE_CHUNK_SIZE,
                (totalBytes + MAX_CHUNKS - 1L) / MAX_CHUNKS,
            )
            chunkCount = ((totalBytes + chunkSize - 1L) / chunkSize).toInt()
            completedFlags = BooleanArray(chunkCount)
            writeFullMetadata(metaFile, totalBytes, chunkSize, completedFlags)
        }

        var initialDownloaded = 0L
        var pendingChunks = 0
        for (i in 0 until chunkCount) {
            if (completedFlags[i]) {
                initialDownloaded += chunkLength(i, chunkSize, totalBytes)
            } else {
                pendingChunks++
            }
        }

        if (pendingChunks == 0) {
            metaFile.delete()
            onProgress(totalBytes, totalBytes, 0L)
            return true
        }

        val totalDownloaded = AtomicLong(initialDownloaded)
        val reportLock = Any()
        val lastReportTime = AtomicLong(System.currentTimeMillis())
        val lastReportBytes = AtomicLong(initialDownloaded)
        val smoothedSpeed = AtomicLong(0L)

        fun reportProgress(force: Boolean = false) {
            val now = System.currentTimeMillis()
            synchronized(reportLock) {
                val elapsed = now - lastReportTime.get()
                if (!force && elapsed < REPORT_INTERVAL_MS) return
                val currentBytes = totalDownloaded.get().coerceIn(0L, totalBytes)
                val delta = (currentBytes - lastReportBytes.get()).coerceAtLeast(0L)
                if (elapsed > 0L) {
                    val instant = (delta * 1000L) / elapsed
                    val prev = smoothedSpeed.get()
                    val nextSpeed = if (prev == 0L) instant else (prev * 6L + instant * 4L) / 10L
                    smoothedSpeed.set(nextSpeed)
                }
                lastReportTime.set(now)
                lastReportBytes.set(currentBytes)
                onProgress(currentBytes, totalBytes, smoothedSpeed.get())
            }
        }

        reportProgress(force = true)

        val workerTotal = minOf(WORKER_COUNT, pendingChunks)
        val abortSignal = AtomicBoolean(false)
        val activeChunkCalls = ConcurrentHashMap.newKeySet<Call>()
        val nextChunk = AtomicInteger(0)
        val metaLock = Any()
        val firstError = AtomicReference<Throwable?>(null)
        val latch = CountDownLatch(workerTotal)
        val executor = Executors.newFixedThreadPool(workerTotal)

        fun cancelAllActive() {
            abortSignal.set(true)
            for (call in activeChunkCalls) {
                try {
                    call.cancel()
                } catch (_: Exception) {
                }
            }
            externalCalls?.forEach {
                try {
                    it.cancel()
                } catch (_: Exception) {
                }
            }
        }

        try {
            repeat(workerTotal) {
                executor.execute {
                    try {
                        RandomAccessFile(destFile, "rw").use { raf ->
                            val buffer = ByteArray(IO_BUFFER_SIZE)
                            while (!abortSignal.get() && !isPaused() && !isCancelled()) {
                                val idx = nextChunk.getAndIncrement()
                                if (idx >= chunkCount) break
                                if (completedFlags[idx]) continue

                                downloadSingleChunk(
                                    idx = idx,
                                    chunkSize = chunkSize,
                                    totalBytes = totalBytes,
                                    raf = raf,
                                    buffer = buffer,
                                    client = client,
                                    activeCalls = activeChunkCalls,
                                    externalCalls = externalCalls,
                                    getUrl = getUrl,
                                    urlVersion = urlVersion,
                                    refreshUrlSafe = refreshUrlSafe,
                                    abortSignal = abortSignal,
                                    isPaused = isPaused,
                                    isCancelled = isCancelled,
                                    totalDownloaded = totalDownloaded,
                                    onChunkProgress = { reportProgress(force = false) },
                                )

                                synchronized(metaLock) {
                                    completedFlags[idx] = true
                                    markChunkCompleted(metaFile, idx)
                                }
                            }
                        }
                    } catch (t: Throwable) {
                        if (firstError.compareAndSet(null, t)) {
                            cancelAllActive()
                        }
                    } finally {
                        latch.countDown()
                    }
                }
            }

            while (!latch.await(150L, TimeUnit.MILLISECONDS)) {
                if (isPaused() || isCancelled()) {
                    cancelAllActive()
                }
            }
        } finally {
            cancelAllActive()
            executor.shutdownNow()
        }

        if (isPaused() || isCancelled()) {
            throw InterruptedException()
        }

        val err = firstError.get()
        if (err != null) {
            throw err
        }

        if (completedFlags.all { it }) {
            metaFile.delete()
            onProgress(totalBytes, totalBytes, smoothedSpeed.get())
            return true
        }
        throw IOException("Incomplete segmented download")
    }

    private fun downloadSingleChunk(
        idx: Int,
        chunkSize: Long,
        totalBytes: Long,
        raf: RandomAccessFile,
        buffer: ByteArray,
        client: OkHttpClient,
        activeCalls: MutableSet<Call>,
        externalCalls: MutableSet<Call>?,
        getUrl: () -> String,
        urlVersion: AtomicInteger,
        refreshUrlSafe: (Int) -> Unit,
        abortSignal: AtomicBoolean,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        totalDownloaded: AtomicLong,
        onChunkProgress: () -> Unit,
    ) {
        val chunkStart = idx.toLong() * chunkSize
        val expectedLen = chunkLength(idx, chunkSize, totalBytes)
        val chunkEnd = chunkStart + expectedLen - 1L
        var writtenInChunk = 0L
        var attempts = 0
        var urlRefreshed = false

        while (writtenInChunk < expectedLen) {
            if (abortSignal.get() || isPaused() || isCancelled()) {
                throw InterruptedException()
            }
            attempts++
            val cursor = chunkStart + writtenInChunk
            val seenVersion = urlVersion.get()
            val url = getUrl()
            if (url.isBlank()) {
                throw IOException("Stream URL unavailable")
            }

            val req = Request.Builder()
                .url(url)
                .header("User-Agent", USER_AGENT)
                .header("Range", "bytes=$cursor-$chunkEnd")
                .build()

            val call = client.newCall(req)
            activeCalls.add(call)
            externalCalls?.add(call)
            try {
                call.execute().use { resp ->
                    if ((resp.code == 403 || resp.code == 410) && !urlRefreshed) {
                        urlRefreshed = true
                        refreshUrlSafe(seenVersion)
                        return@use
                    }
                    if (resp.code != 206) {
                        throw IOException("Unexpected HTTP ${resp.code} for range chunk $idx")
                    }
                    val input = resp.body?.byteStream()
                        ?: throw IOException("Empty chunk response body")

                    raf.seek(cursor)
                    while (writtenInChunk < expectedLen) {
                        if (abortSignal.get() || isPaused() || isCancelled()) {
                            call.cancel()
                            throw InterruptedException()
                        }
                        val read = input.read(buffer)
                        if (read == -1) break
                        val remaining = expectedLen - writtenInChunk
                        val toWrite = minOf(read.toLong(), remaining).toInt()
                        raf.write(buffer, 0, toWrite)
                        writtenInChunk += toWrite.toLong()
                        totalDownloaded.addAndGet(toWrite.toLong())
                        onChunkProgress()
                    }
                }
            } catch (e: InterruptedException) {
                throw e
            } catch (e: IOException) {
                if (abortSignal.get() || isPaused() || isCancelled()) {
                    throw InterruptedException()
                }
                if (attempts >= 4) {
                    throw e
                }
                try {
                    Thread.sleep(250L * attempts)
                } catch (_: InterruptedException) {
                    throw InterruptedException()
                }
            } finally {
                activeCalls.remove(call)
                externalCalls?.remove(call)
            }
        }
    }

    private fun downloadSingleStream(
        client: OkHttpClient,
        destFile: File,
        knownTotalBytes: Long,
        getUrl: () -> String,
        urlVersion: AtomicInteger,
        refreshUrlSafe: (Int) -> Unit,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        activeCalls: MutableSet<Call>?,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        var attempt = 0
        while (attempt < 2) {
            attempt++
            if (isPaused() || isCancelled()) throw InterruptedException()

            val seenVersion = urlVersion.get()
            var currentUrl = getUrl()
            if (currentUrl.isBlank()) {
                refreshUrlSafe(seenVersion)
                currentUrl = getUrl()
            }
            if (currentUrl.isBlank()) {
                throw IOException("Stream URL unavailable")
            }

            var existingBytes = if (destFile.exists()) destFile.length() else 0L
            if (knownTotalBytes > 0L && existingBytes == knownTotalBytes) {
                onProgress(existingBytes, knownTotalBytes, 0L)
                return true
            }
            if (knownTotalBytes > 0L && existingBytes > knownTotalBytes) {
                destFile.delete()
                existingBytes = 0L
            }

            val reqBuilder = Request.Builder()
                .url(currentUrl)
                .header("User-Agent", USER_AGENT)
            if (existingBytes > 0L) {
                reqBuilder.header("Range", "bytes=$existingBytes-")
            }

            val call = client.newCall(reqBuilder.build())
            activeCalls?.add(call)
            try {
                call.execute().use { resp ->
                    if ((resp.code == 403 || resp.code == 410) && attempt == 1) {
                        refreshUrlSafe(seenVersion)
                        return@use
                    }
                    if (resp.code == 416) {
                        if (knownTotalBytes > 0L && existingBytes >= knownTotalBytes) {
                            onProgress(knownTotalBytes, knownTotalBytes, 0L)
                            return true
                        }
                        destFile.delete()
                        return@use
                    }
                    if (!resp.isSuccessful) {
                        throw IOException("HTTP ${resp.code} while downloading stream")
                    }

                    val isPartial = resp.code == 206
                    val append = isPartial && existingBytes > 0L
                    val startOffset = if (append) existingBytes else 0L
                    val contentLen = resp.body?.contentLength() ?: -1L
                    val totalBytes = when {
                        contentLen > 0L && append -> startOffset + contentLen
                        contentLen > 0L -> contentLen
                        knownTotalBytes > 0L -> knownTotalBytes
                        else -> 0L
                    }

                    return writeResponseSequential(
                        resp = resp,
                        destFile = destFile,
                        append = append,
                        existingBytes = startOffset,
                        knownTotalBytes = totalBytes,
                        isPaused = isPaused,
                        isCancelled = isCancelled,
                        onProgress = onProgress,
                    )
                }
            } catch (e: IOException) {
                if (isPaused() || isCancelled()) throw InterruptedException()
                throw e
            } finally {
                activeCalls?.remove(call)
            }
        }
        throw IOException("Download failed after URL refresh retry")
    }

    private fun writeResponseSequential(
        resp: Response,
        destFile: File,
        append: Boolean,
        existingBytes: Long,
        knownTotalBytes: Long,
        isPaused: () -> Boolean,
        isCancelled: () -> Boolean,
        onProgress: (downloaded: Long, total: Long, speedBps: Long) -> Unit,
    ): Boolean {
        val body = resp.body ?: throw IOException("Empty media response body")
        val contentLen = body.contentLength()
        val totalBytes = when {
            knownTotalBytes > 0L -> knownTotalBytes
            contentLen > 0L && append -> existingBytes + contentLen
            contentLen > 0L -> contentLen
            else -> 0L
        }

        destFile.parentFile?.mkdirs()
        var downloaded = if (append) existingBytes else 0L
        var lastEmitTime = System.currentTimeMillis()
        var lastEmitBytes = downloaded
        var smoothedSpeed = 0L

        try {
            body.byteStream().use { input ->
                FileOutputStream(destFile, append).use { output ->
                    val buffer = ByteArray(IO_BUFFER_SIZE)
                    while (true) {
                        if (isPaused() || isCancelled()) {
                            output.flush()
                            throw InterruptedException()
                        }
                        val read = input.read(buffer)
                        if (read == -1) break
                        output.write(buffer, 0, read)
                        downloaded += read.toLong()

                        val now = System.currentTimeMillis()
                        val elapsed = now - lastEmitTime
                        if (elapsed >= REPORT_INTERVAL_MS) {
                            val delta = (downloaded - lastEmitBytes).coerceAtLeast(0L)
                            val instant = if (elapsed > 0L) (delta * 1000L) / elapsed else 0L
                            smoothedSpeed = if (smoothedSpeed == 0L) {
                                instant
                            } else {
                                (smoothedSpeed * 6L + instant * 4L) / 10L
                            }
                            lastEmitTime = now
                            lastEmitBytes = downloaded
                            onProgress(downloaded, maxOf(totalBytes, downloaded), smoothedSpeed)
                        }
                    }
                    output.flush()
                }
            }
        } catch (e: IOException) {
            if (isPaused() || isCancelled()) {
                throw InterruptedException()
            }
            throw e
        }

        onProgress(downloaded, maxOf(totalBytes, downloaded), smoothedSpeed)
        return true
    }

    private fun parseTotalFromContentRange(header: String?): Long {
        if (header.isNullOrBlank()) return -1L
        val m = CONTENT_RANGE_PATTERN.matcher(header.trim())
        if (!m.matches()) return -1L
        val totalStr = m.group(3) ?: return -1L
        if (totalStr == "*") return -1L
        return totalStr.toLongOrNull() ?: -1L
    }

    private fun chunkLength(idx: Int, chunkSize: Long, totalBytes: Long): Long {
        val start = idx.toLong() * chunkSize
        return minOf(chunkSize, (totalBytes - start).coerceAtLeast(0L))
    }

    private data class ChunkMetadata(
        val totalBytes: Long,
        val chunkSize: Long,
        val completedFlags: BooleanArray,
    )

    private fun readMetadata(metaFile: File): ChunkMetadata? {
        if (!metaFile.exists() || !metaFile.isFile) return null
        return try {
            RandomAccessFile(metaFile, "r").use { raf ->
                if (raf.length() < METADATA_HEADER_SIZE) return null
                val magic = raf.readInt()
                if (magic != METADATA_MAGIC) return null
                val totalBytes = raf.readLong()
                val chunkSize = raf.readLong()
                val count = raf.readInt()
                if (totalBytes <= 0L || chunkSize <= 0L || count <= 0 || count > 4096) return null
                if (raf.length() != METADATA_HEADER_SIZE + count.toLong()) return null
                val rawFlags = ByteArray(count)
                raf.readFully(rawFlags)
                val flags = BooleanArray(count) { i -> rawFlags[i].toInt() != 0 }
                ChunkMetadata(totalBytes, chunkSize, flags)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun writeFullMetadata(
        metaFile: File,
        totalBytes: Long,
        chunkSize: Long,
        flags: BooleanArray,
    ) {
        val tmpFile = File("${metaFile.absolutePath}.tmp")
        RandomAccessFile(tmpFile, "rw").use { raf ->
            raf.setLength(0L)
            raf.writeInt(METADATA_MAGIC)
            raf.writeLong(totalBytes)
            raf.writeLong(chunkSize)
            raf.writeInt(flags.size)
            val raw = ByteArray(flags.size) { i -> if (flags[i]) 1 else 0 }
            raf.write(raw)
        }
        if (!tmpFile.renameTo(metaFile)) {
            tmpFile.copyTo(metaFile, overwrite = true)
            tmpFile.delete()
        }
    }

    private fun markChunkCompleted(metaFile: File, idx: Int) {
        try {
            RandomAccessFile(metaFile, "rw").use { raf ->
                raf.seek(METADATA_HEADER_SIZE + idx.toLong())
                raf.write(1)
            }
        } catch (_: Exception) {
        }
    }
}
