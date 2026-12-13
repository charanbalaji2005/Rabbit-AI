// JNI bridge between com.nexora.ai.nexora_ai.NativeLlm (Kotlin) and the C++ engine.
// Every call except nativeCancel runs on the plugin's single inference thread.
#include <jni.h>

#include <string>
#include <vector>

#ifdef __ANDROID__
#include <android/log.h>
#define LOG_TAG "RabbitLLM"
#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, LOG_TAG, __VA_ARGS__)
#define LOGW(...) __android_log_print(ANDROID_LOG_WARN, LOG_TAG, __VA_ARGS__)
#else
#include <cstdio>
#define LOGI(...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
#define LOGW(...) (fprintf(stderr, __VA_ARGS__), fputc('\n', stderr))
#endif

#if RABBIT_HAS_LLAMA
#include "llama.h"
#include "rabbit_embed.h"
#include "rabbit_engine.h"
#endif

namespace {

std::string to_std(JNIEnv * env, jstring s) {
    if (!s) return {};
    const char * c = env->GetStringUTFChars(s, nullptr);
    std::string out(c ? c : "");
    if (c) env->ReleaseStringUTFChars(s, c);
    return out;
}

// Java strings may hold characters outside modified UTF-8; go through getBytes("UTF-8").
std::string to_utf8(JNIEnv * env, jstring s) {
    if (!s) return {};
    jclass str_cls = env->GetObjectClass(s);
    jmethodID get_bytes = env->GetMethodID(str_cls, "getBytes", "(Ljava/lang/String;)[B");
    jstring charset = env->NewStringUTF("UTF-8");
    auto bytes = static_cast<jbyteArray>(env->CallObjectMethod(s, get_bytes, charset));
    env->DeleteLocalRef(charset);
    env->DeleteLocalRef(str_cls);
    if (!bytes) return {};
    const jsize n = env->GetArrayLength(bytes);
    std::string out(static_cast<size_t>(n), '\0');
    env->GetByteArrayRegion(bytes, 0, n, reinterpret_cast<jbyte *>(&out[0]));
    env->DeleteLocalRef(bytes);
    return out;
}

void throw_java(JNIEnv * env, const std::string & msg) {
    jclass cls = env->FindClass("java/lang/IllegalStateException");
    if (cls) env->ThrowNew(cls, msg.c_str());
}

#if RABBIT_HAS_LLAMA
void log_to_logcat(ggml_log_level level, const char * text, void *) {
    if (level >= GGML_LOG_LEVEL_WARN) LOGW("%s", text);
}

rabbit::Engine * engine(jlong h) { return reinterpret_cast<rabbit::Engine *>(h); }
#endif

}  // namespace

#define JNI_FN(name) Java_com_nexora_ai_nexora_1ai_NativeLlm_##name

extern "C" {

JNIEXPORT jboolean JNICALL JNI_FN(nativeIsSupported)(JNIEnv *, jobject) {
#if RABBIT_HAS_LLAMA
    return JNI_TRUE;
#else
    return JNI_FALSE;
#endif
}

JNIEXPORT void JNICALL JNI_FN(nativeInit)(JNIEnv * env, jobject, jstring backend_dir) {
#if RABBIT_HAS_LLAMA
    llama_log_set(log_to_logcat, nullptr);
    rabbit::Engine::global_init(to_std(env, backend_dir));
    LOGI("llama.cpp ready: %s", rabbit::Engine::system_info().c_str());
#else
    (void) env;
    (void) backend_dir;
#endif
}

JNIEXPORT jstring JNICALL JNI_FN(nativeSystemInfo)(JNIEnv * env, jobject) {
#if RABBIT_HAS_LLAMA
    return env->NewStringUTF(rabbit::Engine::system_info().c_str());
#else
    return env->NewStringUTF("unsupported ABI");
#endif
}

JNIEXPORT jlong JNICALL JNI_FN(nativeLoad)(JNIEnv * env, jobject, jstring path, jint n_ctx, jint n_threads,
                                           jint n_threads_batch, jint n_batch, jboolean quantize_kv) {
#if RABBIT_HAS_LLAMA
    rabbit::LoadParams p;
    p.path            = to_std(env, path);
    p.n_ctx           = n_ctx;
    p.n_threads       = n_threads;
    p.n_threads_batch = n_threads_batch;
    p.n_batch         = n_batch;
    p.quantize_kv     = quantize_kv == JNI_TRUE;
    auto * e = new rabbit::Engine();
    std::string err;
    if (!e->load(p, err)) {
        delete e;
        throw_java(env, err);
        return 0;
    }
    return reinterpret_cast<jlong>(e);
#else
    (void) path; (void) n_ctx; (void) n_threads; (void) n_threads_batch; (void) n_batch; (void) quantize_kv;
    throw_java(env, "On-device AI needs a 64-bit ARM (arm64-v8a) or x86_64 phone.");
    return 0;
#endif
}

JNIEXPORT jstring JNICALL JNI_FN(nativeDescribe)(JNIEnv * env, jobject, jlong h) {
#if RABBIT_HAS_LLAMA
    return env->NewStringUTF(h ? engine(h)->describe().c_str() : "{}");
#else
    (void) h;
    return env->NewStringUTF("{}");
#endif
}

JNIEXPORT void JNICALL JNI_FN(nativeCancel)(JNIEnv *, jobject, jlong h) {
#if RABBIT_HAS_LLAMA
    if (h) engine(h)->cancel();
#else
    (void) h;
#endif
}

JNIEXPORT void JNICALL JNI_FN(nativeFree)(JNIEnv *, jobject, jlong h) {
#if RABBIT_HAS_LLAMA
    delete engine(h);
#else
    (void) h;
#endif
}

// callback: object with `boolean onText(byte[] utf8)`; returning false stops generation.
// Returns generation stats as JSON.
JNIEXPORT jstring JNICALL JNI_FN(nativeChat)(JNIEnv * env, jobject, jlong h, jobjectArray roles, jobjectArray contents,
                                             jfloat temperature, jfloat top_p, jint top_k, jfloat min_p,
                                             jfloat repeat_penalty, jint max_tokens, jint seed, jobject callback) {
#if RABBIT_HAS_LLAMA
    if (!h) {
        throw_java(env, "The model isn't loaded.");
        return nullptr;
    }
    const jsize n = env->GetArrayLength(roles);
    if (n != env->GetArrayLength(contents)) {
        throw_java(env, "roles and contents differ in length");
        return nullptr;
    }
    std::vector<rabbit::ChatMessage> msgs;
    msgs.reserve(static_cast<size_t>(n));
    for (jsize i = 0; i < n; ++i) {
        auto r = static_cast<jstring>(env->GetObjectArrayElement(roles, i));
        auto c = static_cast<jstring>(env->GetObjectArrayElement(contents, i));
        msgs.push_back({to_std(env, r), to_utf8(env, c)});
        env->DeleteLocalRef(r);
        env->DeleteLocalRef(c);
    }

    rabbit::GenParams g;
    g.temperature    = temperature;
    g.top_p          = top_p;
    g.top_k          = top_k;
    g.min_p          = min_p;
    g.repeat_penalty = repeat_penalty;
    g.max_tokens     = max_tokens;
    g.seed           = seed < 0 ? 0xFFFFFFFFu : static_cast<uint32_t>(seed);

    jclass cb_cls = env->GetObjectClass(callback);
    jmethodID on_text = env->GetMethodID(cb_cls, "onText", "([B)Z");
    env->DeleteLocalRef(cb_cls);
    if (!on_text) return nullptr;  // NoSuchMethodError pending

    auto emit = [&](const std::string & text) -> bool {
        jbyteArray arr = env->NewByteArray(static_cast<jsize>(text.size()));
        env->SetByteArrayRegion(arr, 0, static_cast<jsize>(text.size()), reinterpret_cast<const jbyte *>(text.data()));
        const jboolean keep = env->CallBooleanMethod(callback, on_text, arr);
        env->DeleteLocalRef(arr);
        if (env->ExceptionCheck()) return false;
        return keep == JNI_TRUE;
    };

    rabbit::Stats st;
    std::string err;
    const bool ok = engine(h)->chat(msgs, g, emit, st, err);
    if (env->ExceptionCheck()) return nullptr;
    if (!ok) {
        throw_java(env, err);
        return nullptr;
    }
    return env->NewStringUTF(st.to_json().c_str());
#else
    (void) h; (void) roles; (void) contents; (void) temperature; (void) top_p; (void) top_k; (void) min_p;
    (void) repeat_penalty; (void) max_tokens; (void) seed; (void) callback;
    throw_java(env, "On-device AI isn't supported on this CPU.");
    return nullptr;
#endif
}

// ---- Sentence embeddings (MiniLM) for semantic memory --------------------------------

JNIEXPORT jlong JNICALL JNI_FN(nativeEmbedLoad)(JNIEnv * env, jobject, jstring path, jint n_threads) {
#if RABBIT_HAS_LLAMA
    auto * e = new rabbit::Embedder();
    std::string err;
    if (!e->load(to_std(env, path), n_threads, err)) {
        delete e;
        throw_java(env, err);
        return 0;
    }
    return reinterpret_cast<jlong>(e);
#else
    (void) path;
    (void) n_threads;
    throw_java(env, "Embeddings need a 64-bit phone.");
    return 0;
#endif
}

JNIEXPORT jint JNICALL JNI_FN(nativeEmbedDim)(JNIEnv *, jobject, jlong h) {
#if RABBIT_HAS_LLAMA
    return h ? reinterpret_cast<rabbit::Embedder *>(h)->dim() : 0;
#else
    (void) h;
    return 0;
#endif
}

// Returns texts.length * dim floats, one L2-normalised vector per text.
JNIEXPORT jfloatArray JNICALL JNI_FN(nativeEmbed)(JNIEnv * env, jobject, jlong h, jobjectArray texts) {
#if RABBIT_HAS_LLAMA
    auto * e = reinterpret_cast<rabbit::Embedder *>(h);
    if (!e) {
        throw_java(env, "The embedding model isn't loaded.");
        return nullptr;
    }
    std::vector<std::string> in;
    const jsize n = env->GetArrayLength(texts);
    in.reserve(static_cast<size_t>(n));
    for (jsize i = 0; i < n; ++i) {
        auto s = static_cast<jstring>(env->GetObjectArrayElement(texts, i));
        in.push_back(to_utf8(env, s));
        env->DeleteLocalRef(s);
    }
    std::vector<float> out;
    std::string err;
    if (!e->embed(in, out, err)) {
        throw_java(env, err);
        return nullptr;
    }
    jfloatArray arr = env->NewFloatArray(static_cast<jsize>(out.size()));
    if (arr) env->SetFloatArrayRegion(arr, 0, static_cast<jsize>(out.size()), out.data());
    return arr;
#else
    (void) h;
    (void) texts;
    throw_java(env, "Embeddings need a 64-bit phone.");
    return nullptr;
#endif
}

JNIEXPORT void JNICALL JNI_FN(nativeEmbedFree)(JNIEnv *, jobject, jlong h) {
#if RABBIT_HAS_LLAMA
    delete reinterpret_cast<rabbit::Embedder *>(h);
#else
    (void) h;
#endif
}

}  // extern "C"
