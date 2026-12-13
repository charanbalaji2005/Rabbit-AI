// JNI bridge for on-device image generation with stable-diffusion.cpp (Kotlin: NativeSd).
//
// stable-diffusion.cpp ships its own patched ggml, so it is linked statically into this
// library with every static-library symbol kept local (-Wl,--exclude-libs,ALL). That way its
// ggml never clashes with llama.cpp's libggml*.so loaded by librabbit_llm.
//
// Progress is written to atomics by the library's callback and polled from Kotlin, so no JNI
// call ever happens on the library's worker threads.
#include <jni.h>
#include <android/log.h>

#include <atomic>
#include <cstring>
#include <string>

#include "stable-diffusion.h"

#define TAG "RabbitSD"

namespace {

struct SdHandle {
    sd_ctx_t * ctx = nullptr;
    std::atomic<int> stage{0};      // 0 idle, 1 loading, 2 conditioning, 3 sampling, 4 decoding
    std::atomic<int64_t> done{0};
    std::atomic<int64_t> total{0};
};

void throw_state(JNIEnv * env, const std::string & msg) {
    jclass cls = env->FindClass("java/lang/IllegalStateException");
    if (cls) env->ThrowNew(cls, msg.c_str());
}

std::string last_error(const char * fallback) {
    const char * e = sd_get_last_error();
    return (e && *e) ? std::string(e) : std::string(fallback);
}

std::string jstr(JNIEnv * env, jstring s) {
    if (!s) return {};
    const char * c = env->GetStringUTFChars(s, nullptr);
    std::string out(c ? c : "");
    if (c) env->ReleaseStringUTFChars(s, c);
    return out;
}

void on_log(enum sd_log_level_t level, const char * text, void *) {
    if (!text) return;
    const int prio = level >= SD_LOG_ERROR ? ANDROID_LOG_ERROR : (level >= SD_LOG_WARN ? ANDROID_LOG_WARN : ANDROID_LOG_DEBUG);
    __android_log_write(prio, TAG, text);
}

void on_progress(const sd_generation_progress_t * p, void * data) {
    auto * h = static_cast<SdHandle *>(data);
    if (!p || !h) return;
    const char * s = p->stage ? p->stage : "";
    int stage = 2;
    if (std::strcmp(s, "loading") == 0) stage = 1;
    else if (std::strcmp(s, "sampling") == 0) stage = 3;
    else if (std::strstr(s, "decod") != nullptr || std::strstr(s, "vae") != nullptr) stage = 4;
    h->stage.store(stage);
    h->done.store(p->completed);
    h->total.store(p->total);
}

}  // namespace

extern "C" {

JNIEXPORT jlong JNICALL Java_com_nexora_ai_nexora_1ai_NativeSd_nativeLoad(JNIEnv * env, jclass, jstring jpath, jint threads) {
    static bool logging = false;
    if (!logging) {
        sd_set_log_callback(on_log, nullptr, false);
        logging = true;
    }
    const std::string path = jstr(env, jpath);
    sd_ctx_opt_t * opt = sd_ctx_opt_create();
    if (!opt) {
        throw_state(env, "Out of memory.");
        return 0;
    }
    sd_ctx_t * ctx = nullptr;
    sd_status_t st = sd_opt_set_string(opt, "model_path", path.c_str());
    if (st == SD_STATUS_OK) st = sd_opt_set_int(opt, "n_threads", threads > 0 ? threads : 4);
    if (st == SD_STATUS_OK) st = sd_ctx_create(opt, &ctx);
    sd_opt_free(opt);
    if (st != SD_STATUS_OK || !ctx) {
        throw_state(env, last_error("Couldn't load the image model."));
        return 0;
    }
    auto * h = new SdHandle();
    h->ctx = ctx;
    sd_progress_options_t popt{};
    popt.console_progress = false;
    sd_ctx_set_progress_callback(ctx, on_progress, h, &popt);
    return reinterpret_cast<jlong>(h);
}

// Returns [channels, width, height] as three little-endian int32s followed by the pixels
// (interleaved, row by row).
JNIEXPORT jbyteArray JNICALL Java_com_nexora_ai_nexora_1ai_NativeSd_nativeGenerate(JNIEnv * env, jclass, jlong handle, jstring jprompt,
                                                                                 jstring jnegative, jint width, jint height, jint steps,
                                                                                 jfloat cfg, jlong seed) {
    auto * h = reinterpret_cast<SdHandle *>(handle);
    if (!h || !h->ctx) {
        throw_state(env, "The image model isn't loaded.");
        return nullptr;
    }
    const std::string prompt = jstr(env, jprompt);
    const std::string negative = jstr(env, jnegative);
    h->stage.store(1);
    h->done.store(0);
    h->total.store(0);
    sd_cancel_generation(h->ctx, SD_CANCEL_RESET);

    sd_img_gen_opt_t * opt = sd_img_gen_opt_create();
    if (!opt) {
        throw_state(env, "Out of memory.");
        return nullptr;
    }
    sd_status_t st = sd_opt_set_string(opt, "prompt", prompt.c_str());
    if (st == SD_STATUS_OK && !negative.empty()) st = sd_opt_set_string(opt, "negative_prompt", negative.c_str());
    if (st == SD_STATUS_OK) st = sd_opt_set_int(opt, "width", width);
    if (st == SD_STATUS_OK) st = sd_opt_set_int(opt, "height", height);
    if (st == SD_STATUS_OK) st = sd_opt_set_int(opt, "seed", seed);
    if (st == SD_STATUS_OK) st = sd_opt_set_int(opt, "sample.steps", steps);
    if (st == SD_STATUS_OK) st = sd_opt_set_float(opt, "sample.guidance.txt_cfg", cfg);
    if (st != SD_STATUS_OK) {
        sd_opt_free(opt);
        throw_state(env, last_error("Invalid image settings."));
        return nullptr;
    }
    sd_result_t * result = nullptr;
    st = sd_generate_image(h->ctx, opt, &result);
    sd_opt_free(opt);
    h->stage.store(0);
    if (st == SD_STATUS_CANCELLED) {
        sd_result_free(result);
        return env->NewByteArray(0);  // empty = cancelled
    }
    if (st != SD_STATUS_OK || !result || sd_result_get_image_count(result) == 0) {
        const std::string err = last_error("Image generation failed.");
        sd_result_free(result);
        throw_state(env, err);
        return nullptr;
    }
    const sd_tensor_t * img = sd_result_get_image(result, 0);
    const int32_t c = static_cast<int32_t>(sd_tensor_dim(img, 0));
    const int32_t w = static_cast<int32_t>(sd_tensor_dim(img, 1));
    const int32_t hgt = static_cast<int32_t>(sd_tensor_dim(img, 2));
    const size_t bytes = sd_tensor_byte_size(img);
    jbyteArray out = env->NewByteArray(static_cast<jsize>(12 + bytes));
    if (out) {
        const int32_t header[3] = {c, w, hgt};
        env->SetByteArrayRegion(out, 0, 12, reinterpret_cast<const jbyte *>(header));
        env->SetByteArrayRegion(out, 12, static_cast<jsize>(bytes), static_cast<const jbyte *>(sd_tensor_data(img)));
    }
    sd_result_free(result);
    return out;
}

// [stage, completed, total]
JNIEXPORT jlongArray JNICALL Java_com_nexora_ai_nexora_1ai_NativeSd_nativeProgress(JNIEnv * env, jclass, jlong handle) {
    auto * h = reinterpret_cast<SdHandle *>(handle);
    jlong v[3] = {0, 0, 0};
    if (h) {
        v[0] = h->stage.load();
        v[1] = h->done.load();
        v[2] = h->total.load();
    }
    jlongArray out = env->NewLongArray(3);
    if (out) env->SetLongArrayRegion(out, 0, 3, v);
    return out;
}

JNIEXPORT void JNICALL Java_com_nexora_ai_nexora_1ai_NativeSd_nativeCancel(JNIEnv *, jclass, jlong handle) {
    auto * h = reinterpret_cast<SdHandle *>(handle);
    if (h && h->ctx) sd_cancel_generation(h->ctx, SD_CANCEL_ALL);
}

JNIEXPORT void JNICALL Java_com_nexora_ai_nexora_1ai_NativeSd_nativeFree(JNIEnv *, jclass, jlong handle) {
    auto * h = reinterpret_cast<SdHandle *>(handle);
    if (!h) return;
    if (h->ctx) {
        sd_ctx_set_progress_callback(h->ctx, nullptr, nullptr, nullptr);
        sd_ctx_free(h->ctx);
    }
    delete h;
}

}  // extern "C"
