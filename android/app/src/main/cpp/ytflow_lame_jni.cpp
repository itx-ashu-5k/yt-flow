#include <jni.h>
#include <cstdint>
#include <cstring>
#include <vector>
#include "lame.h"

namespace {

void setUtf16Tag(JNIEnv* env, lame_t gfp, const char* frameId, jstring value) {
    if (value == nullptr) return;
    const jsize len = env->GetStringLength(value);
    if (len <= 0) return;

    const jchar* chars = env->GetStringChars(value, nullptr);
    if (chars == nullptr) return;

    // LAME id3tag_set_textinfo_utf16 requires a leading UTF-16 BOM (0xFEFF) and null terminator.
    std::vector<unsigned short> utf16(static_cast<size_t>(len) + 2);
    utf16[0] = 0xFEFF;
    for (jsize i = 0; i < len; ++i) {
        utf16[static_cast<size_t>(i) + 1] = static_cast<unsigned short>(chars[i]);
    }
    utf16[static_cast<size_t>(len) + 1] = 0;

    id3tag_set_textinfo_utf16(gfp, frameId, utf16.data());
    env->ReleaseStringChars(value, chars);
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_ashish_ytflow_audio_LameEncoder_nativeInit(
        JNIEnv* env,
        jobject /* thiz */,
        jint sampleRate,
        jint channels,
        jint bitrateKbps,
        jstring title,
        jstring artist,
        jstring album,
        jbyteArray artworkBytes) {
    lame_global_flags* gfp = lame_init();
    if (gfp == nullptr) {
        return 0L;
    }

    const int safeChannels = (channels == 1) ? 1 : 2;
    lame_set_in_samplerate(gfp, sampleRate);
    lame_set_out_samplerate(gfp, sampleRate);
    lame_set_num_channels(gfp, safeChannels);
    lame_set_mode(gfp, safeChannels == 1 ? MONO : JOINT_STEREO);
    lame_set_VBR(gfp, vbr_off);
    lame_set_brate(gfp, bitrateKbps);
    // q=5 gives ~2-3x faster mobile ARM encoding than q=2 with indistinguishable CBR quality.
    lame_set_quality(gfp, 5);
    lame_set_bWriteVbrTag(gfp, 0);
    lame_set_write_id3tag_automatic(gfp, 0);

    id3tag_init(gfp);
    id3tag_v2_only(gfp);
    setUtf16Tag(env, gfp, "TIT2", title);
    setUtf16Tag(env, gfp, "TPE1", artist);
    setUtf16Tag(env, gfp, "TALB", album);

    if (artworkBytes != nullptr) {
        const jsize artLen = env->GetArrayLength(artworkBytes);
        if (artLen > 0) {
            jbyte* artPtr = env->GetByteArrayElements(artworkBytes, nullptr);
            if (artPtr != nullptr) {
                id3tag_set_albumart(
                        gfp,
                        reinterpret_cast<const char*>(artPtr),
                        static_cast<size_t>(artLen));
                env->ReleaseByteArrayElements(artworkBytes, artPtr, JNI_ABORT);
            }
        }
    }

    if (lame_init_params(gfp) < 0) {
        lame_close(gfp);
        return 0L;
    }

    return reinterpret_cast<jlong>(gfp);
}

JNIEXPORT jbyteArray JNICALL
Java_com_ashish_ytflow_audio_LameEncoder_nativeGetId3v2Tag(
        JNIEnv* env,
        jobject /* thiz */,
        jlong handle) {
    auto* gfp = reinterpret_cast<lame_global_flags*>(handle);
    if (gfp == nullptr) return nullptr;

    const size_t needed = lame_get_id3v2_tag(gfp, nullptr, 0);
    if (needed == 0) return nullptr;

    std::vector<unsigned char> buf(needed);
    const size_t written = lame_get_id3v2_tag(gfp, buf.data(), needed);
    if (written == 0 || written > needed) return nullptr;

    jbyteArray out = env->NewByteArray(static_cast<jsize>(written));
    if (out != nullptr) {
        env->SetByteArrayRegion(
                out, 0, static_cast<jsize>(written),
                reinterpret_cast<const jbyte*>(buf.data()));
    }
    return out;
}

JNIEXPORT jint JNICALL
Java_com_ashish_ytflow_audio_LameEncoder_nativeEncodeBuffer(
        JNIEnv* env,
        jobject /* thiz */,
        jlong handle,
        jshortArray pcmSamples,
        jint numSamplesPerChannel,
        jint channels,
        jbyteArray mp3Out) {
    auto* gfp = reinterpret_cast<lame_global_flags*>(handle);
    if (gfp == nullptr || numSamplesPerChannel <= 0) return -1;

    jshort* pcm = env->GetShortArrayElements(pcmSamples, nullptr);
    jbyte* out = env->GetByteArrayElements(mp3Out, nullptr);
    const jsize outCap = env->GetArrayLength(mp3Out);
    if (pcm == nullptr || out == nullptr) {
        if (pcm != nullptr) env->ReleaseShortArrayElements(pcmSamples, pcm, JNI_ABORT);
        if (out != nullptr) env->ReleaseByteArrayElements(mp3Out, out, JNI_ABORT);
        return -1;
    }

    int encoded;
    if (channels == 1) {
        encoded = lame_encode_buffer(
                gfp,
                reinterpret_cast<const short*>(pcm),
                reinterpret_cast<const short*>(pcm),
                numSamplesPerChannel,
                reinterpret_cast<unsigned char*>(out),
                static_cast<int>(outCap));
    } else {
        encoded = lame_encode_buffer_interleaved(
                gfp,
                reinterpret_cast<short*>(pcm),
                numSamplesPerChannel,
                reinterpret_cast<unsigned char*>(out),
                static_cast<int>(outCap));
    }

    env->ReleaseShortArrayElements(pcmSamples, pcm, JNI_ABORT);
    env->ReleaseByteArrayElements(mp3Out, out, 0);
    return encoded;
}

JNIEXPORT jint JNICALL
Java_com_ashish_ytflow_audio_LameEncoder_nativeFlush(
        JNIEnv* env,
        jobject /* thiz */,
        jlong handle,
        jbyteArray mp3Out) {
    auto* gfp = reinterpret_cast<lame_global_flags*>(handle);
    if (gfp == nullptr) return -1;

    jbyte* out = env->GetByteArrayElements(mp3Out, nullptr);
    const jsize outCap = env->GetArrayLength(mp3Out);
    if (out == nullptr) return -1;

    const int flushed = lame_encode_flush(
            gfp,
            reinterpret_cast<unsigned char*>(out),
            static_cast<int>(outCap));

    env->ReleaseByteArrayElements(mp3Out, out, 0);
    return flushed;
}

JNIEXPORT void JNICALL
Java_com_ashish_ytflow_audio_LameEncoder_nativeClose(
        JNIEnv* /* env */,
        jobject /* thiz */,
        jlong handle) {
    auto* gfp = reinterpret_cast<lame_global_flags*>(handle);
    if (gfp != nullptr) {
        lame_close(gfp);
    }
}

}  // extern "C"
