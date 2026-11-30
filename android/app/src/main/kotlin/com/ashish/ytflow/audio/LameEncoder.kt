package com.ashish.ytflow.audio

class LameEncoder {
    companion object {
        init {
            System.loadLibrary("ytflow_lame")
        }
    }

    external fun nativeInit(
        sampleRate: Int,
        channels: Int,
        bitrateKbps: Int,
        title: String?,
        artist: String?,
        album: String?,
        artworkBytes: ByteArray?,
    ): Long

    external fun nativeGetId3v2Tag(handle: Long): ByteArray?

    external fun nativeEncodeBuffer(
        handle: Long,
        pcmSamples: ShortArray,
        numSamplesPerChannel: Int,
        channels: Int,
        mp3Out: ByteArray,
    ): Int

    external fun nativeFlush(handle: Long, mp3Out: ByteArray): Int

    external fun nativeClose(handle: Long)
}
