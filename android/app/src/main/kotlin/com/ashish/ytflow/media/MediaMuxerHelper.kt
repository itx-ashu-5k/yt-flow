package com.ashish.ytflow.media

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

object MediaMuxerHelper {
    fun muxVideoAndAudio(
        videoFile: File,
        audioFile: File,
        outputFile: File,
        isWebM: Boolean,
        isCancelled: () -> Boolean,
        onProgress: (Double) -> Unit,
    ) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null

        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)

            var videoTrackSrc = -1
            var videoFormat: MediaFormat? = null
            for (i in 0 until videoExtractor.trackCount) {
                val fmt = videoExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("video/")) {
                    videoTrackSrc = i
                    videoFormat = fmt
                    break
                }
            }

            var audioTrackSrc = -1
            var audioFormat: MediaFormat? = null
            for (i in 0 until audioExtractor.trackCount) {
                val fmt = audioExtractor.getTrackFormat(i)
                val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
                if (mime.startsWith("audio/")) {
                    audioTrackSrc = i
                    audioFormat = fmt
                    break
                }
            }

            if (videoTrackSrc < 0 || videoFormat == null) {
                throw IllegalStateException("No video track found for merging")
            }
            if (audioTrackSrc < 0 || audioFormat == null) {
                throw IllegalStateException("No audio track found for merging")
            }

            videoExtractor.selectTrack(videoTrackSrc)
            audioExtractor.selectTrack(audioTrackSrc)

            val outputFormat = if (isWebM) {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_WEBM
            } else {
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4
            }

            muxer = MediaMuxer(outputFile.absolutePath, outputFormat)
            val muxVideoTrack = muxer.addTrack(videoFormat)
            val muxAudioTrack = muxer.addTrack(audioFormat)
            muxer.start()

            val videoDur = if (videoFormat.containsKey(MediaFormat.KEY_DURATION)) {
                videoFormat.getLong(MediaFormat.KEY_DURATION).coerceAtLeast(1L)
            } else {
                1L
            }
            val audioDur = if (audioFormat.containsKey(MediaFormat.KEY_DURATION)) {
                audioFormat.getLong(MediaFormat.KEY_DURATION).coerceAtLeast(1L)
            } else {
                1L
            }
            val totalDur = maxOf(videoDur, audioDur)

            val buffer = ByteBuffer.allocate(1024 * 1024)
            val bufferInfo = MediaCodec.BufferInfo()
            var lastReportedPct = -1

            // Copy video track (0%..65% of muxing)
            while (true) {
                if (isCancelled()) throw InterruptedException("Cancelled")
                val sampleSize = videoExtractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break

                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = videoExtractor.sampleTime.coerceAtLeast(0L)
                bufferInfo.flags = toCodecFlags(videoExtractor.sampleFlags)
                muxer.writeSampleData(muxVideoTrack, buffer, bufferInfo)
                videoExtractor.advance()

                if (totalDur > 1L) {
                    val pct = ((bufferInfo.presentationTimeUs.toDouble() / totalDur) * 65.0)
                        .toInt()
                        .coerceIn(0, 65)
                    if (pct > lastReportedPct) {
                        lastReportedPct = pct
                        onProgress(pct / 100.0)
                    }
                }
            }

            // Copy audio track (65%..100% of muxing)
            while (true) {
                if (isCancelled()) throw InterruptedException("Cancelled")
                val sampleSize = audioExtractor.readSampleData(buffer, 0)
                if (sampleSize < 0) break

                bufferInfo.offset = 0
                bufferInfo.size = sampleSize
                bufferInfo.presentationTimeUs = audioExtractor.sampleTime.coerceAtLeast(0L)
                bufferInfo.flags = toCodecFlags(audioExtractor.sampleFlags)
                muxer.writeSampleData(muxAudioTrack, buffer, bufferInfo)
                audioExtractor.advance()

                if (totalDur > 1L) {
                    val pct = 65 + ((bufferInfo.presentationTimeUs.toDouble() / totalDur) * 34.0)
                        .toInt()
                        .coerceIn(0, 34)
                    if (pct > lastReportedPct) {
                        lastReportedPct = pct
                        onProgress(pct / 100.0)
                    }
                }
            }

            muxer.stop()
            onProgress(1.0)
        } finally {
            try {
                muxer?.release()
            } catch (_: Exception) {
            }
            try {
                videoExtractor.release()
            } catch (_: Exception) {
            }
            try {
                audioExtractor.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun toCodecFlags(sampleFlags: Int): Int {
        var flags = 0
        if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC) != 0) {
            flags = flags or MediaCodec.BUFFER_FLAG_KEY_FRAME
        }
        if ((sampleFlags and MediaExtractor.SAMPLE_FLAG_PARTIAL_FRAME) != 0) {
            flags = flags or MediaCodec.BUFFER_FLAG_PARTIAL_FRAME
        }
        return flags
    }
}
