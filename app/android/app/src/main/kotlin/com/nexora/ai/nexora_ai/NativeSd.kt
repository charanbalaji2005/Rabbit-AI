package com.nexora.ai.nexora_ai

import java.io.File

/** JNI surface of librabbit_sd.so (stable-diffusion.cpp, see src/main/cpp/rabbit_sd_jni.cpp). */
internal object NativeSd {
    @Volatile var loadError: String? = null
        private set

    private var tried = false
    private var ok = false

    /**
     * The library is built for ARMv8.2 with dot-product and FP16 instructions (2018+ phones);
     * older CPUs would crash on the first image, so it's only loaded when the CPU has them.
     */
    @Synchronized
    fun ensureLoaded(): Boolean {
        if (tried) return ok
        tried = true
        val features = runCatching {
            File("/proc/cpuinfo").readLines().firstOrNull { it.startsWith("Features") }?.substringAfter(':')?.trim()?.split(' ')?.toSet()
        }.getOrNull() ?: emptySet()
        if ("asimddp" !in features || ("asimdhp" !in features && "fphp" !in features)) {
            loadError = "Image generation needs a newer phone CPU (ARMv8.2 with dot product, most phones from 2018 on)."
            return false
        }
        ok = try {
            System.loadLibrary("rabbit_sd")
            true
        } catch (e: UnsatisfiedLinkError) {
            loadError = "This build has no image engine (${e.message})."
            false
        }
        return ok
    }

    external fun nativeLoad(path: String, threads: Int): Long
    external fun nativeGenerate(handle: Long, prompt: String, negative: String, width: Int, height: Int, steps: Int, cfg: Float, seed: Long): ByteArray
    external fun nativeProgress(handle: Long): LongArray
    external fun nativeCancel(handle: Long)
    external fun nativeFree(handle: Long)
}
