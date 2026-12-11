package com.ashish.ytflow.audio

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteOrder
import kotlin.math.max

object Mp3Transcoder {
    fun transcodeToMp3(
        inputFile: File,
        outputFile: File,
        bitrateKbps: Int,
        title: String?,
        artist: String?,
        artworkBytes: ByteArray?,
        isCancelled: () -> Boolean,
        onProgress: (Double) -> Unit,
    ) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        var lameHandle = 0L
        val lame = LameEncoder()
        var outStream: BufferedOutputStream? = null

        try {
            extractor.setDataSource(inputFile.absolutePath)
            var audioTrackIndex = -1
            var inputFormat: MediaFormat? = null
            for (i in 0 until extractor.trackCount) {
                val format = extractor.getTrackFormat(i)
                val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackIndex = i
                    inputFormat = format
                    break
                }
            }
            if (audioTrackIndex < 0 || inputFormat == null) {
                throw IllegalStateException("No audio track found in downloaded stream")
            }

            extractor.selectTrack(audioTrackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)!!
            val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
                inputFormat.getLong(MediaFormat.KEY_DURATION).coerceAtLeast(1L)
            } else {
                1L
            }

            var sampleRate = if (inputFormat.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            } else {
                44100
            }
            var channelCount = if (inputFormat.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            } else {
                2
            }

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            outStream = BufferedOutputStream(FileOutputStream(outputFile), 32 * 1024)

            fun ensureLameInitialized() {
                if (lameHandle != 0L) return
                lameHandle = lame.nativeInit(
                    sampleRate = sampleRate,
                    channels = channelCount.coerceIn(1, 2),
                    bitrateKbps = bitrateKbps,
                    title = title,
                    artist = artist,
                    album = title?.takeIf { it.isNotBlank() } ?: "YT Flow",
                    artworkBytes = artworkBytes,
                )
                if (lameHandle == 0L) {
                    throw IllegalStateException("Failed to initialize MP3 encoder")
                }
                val id3Tag = lame.nativeGetId3v2Tag(lameHandle)
                if (id3Tag != null && id3Tag.isNotEmpty()) {
                    outStream.write(id3Tag)
                }
            }

            val bufferInfo = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var pcmScratch = ShortArray(8192)
            var mp3Scratch = ByteArray(32768)
            var lastReportedPct = -1

            while (!outputDone) {
                if (isCancelled()) {
                    throw InterruptedException("Cancelled")
                }

                if (!inputDone) {
                    val inIdx = codec.dequeueInputBuffer(2_000)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx)
                        if (inBuf != null) {
                            val readSize = extractor.readSampleData(inBuf, 0)
                            if (readSize < 0) {
                                codec.queueInputBuffer(
                                    inIdx,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                inputDone = true
                            } else {
                                val pts = extractor.sampleTime
                                codec.queueInputBuffer(inIdx, 0, readSize, pts, 0)
                                extractor.advance()
                            }
                        }
                    }
                }

                while (!outputDone) {
                    if (isCancelled()) {
                        throw InterruptedException("Cancelled")
                    }
                    val outIdx = codec.dequeueOutputBuffer(bufferInfo, 2_000)
                    if (outIdx == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val newFmt = codec.outputFormat
                        if (newFmt.containsKey(MediaFormat.KEY_SAMPLE_RATE)) {
                            sampleRate = newFmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        }
                        if (newFmt.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) {
                            channelCount = newFmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        }
                        continue
                    }
                    if (outIdx < 0) {
                        break
                    }

                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && bufferInfo.size > 0) {
                        ensureLameInitialized()
                        outBuf.position(bufferInfo.offset)
                        outBuf.limit(bufferInfo.offset + bufferInfo.size)
                        val shortBuf = outBuf.order(ByteOrder.LITTLE_ENDIAN).asShortBuffer()
                        val totalShorts = shortBuf.remaining()
                        if (pcmScratch.size < totalShorts) {
                            pcmScratch = ShortArray(totalShorts)
                        }
                        shortBuf.get(pcmScratch, 0, totalShorts)

                        val ch = channelCount.coerceIn(1, 2)
                        val samplesPerCh = totalShorts / ch
                        if (samplesPerCh > 0) {
                            val neededOut = max(16384, (samplesPerCh * 1.25 + 7200).toInt())
                            if (mp3Scratch.size < neededOut) {
                                mp3Scratch = ByteArray(neededOut)
                            }
                            val encoded = lame.nativeEncodeBuffer(
                                lameHandle,
                                pcmScratch,
                                samplesPerCh,
                                ch,
                                mp3Scratch,
                            )
                            if (encoded > 0) {
                                outStream.write(mp3Scratch, 0, encoded)
                            }
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)

                    if (durationUs > 1L && bufferInfo.presentationTimeUs >= 0) {
                        val pct = ((bufferInfo.presentationTimeUs.toDouble() / durationUs) * 100.0)
                            .toInt()
                            .coerceIn(0, 99)
                        if (pct > lastReportedPct) {
                            lastReportedPct = pct
                            onProgress(pct / 100.0)
                        }
                    }

                    if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        outputDone = true
                    }
                }
            }

            if (lameHandle != 0L) {
                val flushed = lame.nativeFlush(lameHandle, mp3Scratch)
                if (flushed > 0) {
                    outStream.write(mp3Scratch, 0, flushed)
                }
            }
            outStream.flush()
            onProgress(1.0)
        } finally {
            try {
                outStream?.close()
            } catch (_: Exception) {
            }
            if (lameHandle != 0L) {
                lame.nativeClose(lameHandle)
            }
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            try {
                codec?.release()
            } catch (_: Exception) {
            }
            try {
                extractor.release()
            } catch (_: Exception) {
            }
        }
    }
}
