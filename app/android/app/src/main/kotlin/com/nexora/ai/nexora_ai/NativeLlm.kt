package com.nexora.ai.nexora_ai

import android.util.Log

/**
 * JNI surface of librabbit_llm.so (android/app/src/main/cpp). All calls except [nativeCancel]
 * must come from one thread: [LocalLlmPlugin] runs them on its inference executor.
 */
internal object NativeLlm {
    /** Receives generated text as UTF-8 bytes. Return false to stop generating. */
    interface TextCallback {
        fun onText(utf8: ByteArray): Boolean
    }

    @Volatile private var initialized = false
    @Volatile var loadError: String? = null
        private set

    /** Loads the native library once. [nativeLibDir] holds the ggml CPU-variant libraries. */
    @Synchronized
    fun ensureInitialized(nativeLibDir: String): Boolean {
        if (initialized) return true
        if (loadError != null) return false
        return try {
            System.loadLibrary("rabbit_llm")
            nativeInit(nativeLibDir)
            initialized = nativeIsSupported()
            if (!initialized) loadError = "On-device AI needs a 64-bit ARM (arm64-v8a) phone."
            initialized
        } catch (t: Throwable) {
            Log.e("RabbitLLM", "Native library failed to load", t)
            loadError = "The on-device AI engine isn't included in this build (${t.message})."
            false
        }
    }

    external fun nativeIsSupported(): Boolean
    external fun nativeInit(backendDir: String)
    external fun nativeSystemInfo(): String
    external fun nativeLoad(path: String, nCtx: Int, nThreads: Int, nThreadsBatch: Int, nBatch: Int, quantizeKv: Boolean): Long
    external fun nativeDescribe(handle: Long): String
    external fun nativeCancel(handle: Long)
    external fun nativeFree(handle: Long)
    external fun nativeChat(
        handle: Long,
        roles: Array<String>,
        contents: Array<String>,
        temperature: Float,
        topP: Float,
        topK: Int,
        minP: Float,
        repeatPenalty: Float,
        maxTokens: Int,
        seed: Int,
        callback: TextCallback,
    ): String

    // Sentence embeddings (MiniLM) for semantic memory.
    external fun nativeEmbedLoad(path: String, nThreads: Int): Long
    external fun nativeEmbedDim(handle: Long): Int
    external fun nativeEmbed(handle: Long, texts: Array<String>): FloatArray
    external fun nativeEmbedFree(handle: Long)
}
