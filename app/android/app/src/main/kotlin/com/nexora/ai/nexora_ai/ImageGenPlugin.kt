package com.nexora.ai.nexora_ai

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.Configuration
import android.graphics.Bitmap
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * On-device image generation (channel `rabbit/image_gen`, progress on `rabbit/image_gen/events`)
 * with the Stable Diffusion 1.5 model bundled in the APK (assets/models/image). The model folder
 * is unpacked by LocalLlmPlugin's extractAssetDir; its path is passed in. No network is used.
 */
class ImageGenPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler, ComponentCallbacks2 {
    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    /** All native calls run here (one image at a time). */
    private val worker: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_FOREGROUND)
            r.run()
        }, "rabbit-sd")
    }

    @Volatile private var handle = 0L
    @Volatile private var loadedPath: String? = null
    @Volatile private var busy = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "rabbit/image_gen").also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, "rabbit/image_gen/events").also { it.setStreamHandler(this) }
        context.registerComponentCallbacks(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        context.unregisterComponentCallbacks(this)
        if (handle != 0L) NativeSd.nativeCancel(handle)
        worker.execute { free() }
        worker.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(e: Map<String, Any?>) = main.post { sink?.success(e) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(mapOf(
                "supported" to NativeSd.ensureLoaded(),
                "unsupportedReason" to NativeSd.loadError,
                "loaded" to (handle != 0L),
                "busy" to busy,
            ))
            "generate" -> {
                val modelDir = call.argument<String>("modelDir") ?: return result.error("bad_args", "modelDir is required", null)
                val prompt = call.argument<String>("prompt")?.trim().orEmpty()
                if (prompt.isEmpty()) return result.error("bad_args", "Describe the image you want.", null)
                if (busy) return result.error("busy", "Already making an image. Wait for it or stop it first.", null)
                busy = true
                worker.execute {
                    try {
                        val path = generate(modelDir, prompt, call)
                        main.post { result.success(path) }
                    } catch (e: SdError) {
                        main.post { result.error(e.code, e.message, null) }
                    } catch (t: Throwable) {
                        Log.e(TAG, "generate failed", t)
                        main.post { result.error("generate_failed", t.message ?: "Image generation failed.", null) }
                    } finally {
                        busy = false
                    }
                }
            }
            "cancel" -> {
                val h = handle
                if (h != 0L) NativeSd.nativeCancel(h)
                result.success(null)
            }
            "unload" -> worker.execute {
                free()
                main.post { result.success(null) }
            }
            else -> result.notImplemented()
        }
    }

    private class SdError(val code: String, message: String) : Exception(message)

    private fun modelFile(dir: String): File =
        File(dir).listFiles { f -> f.name.endsWith(".gguf") }?.firstOrNull()
            ?: throw SdError("missing", "The image model isn't in this build.")

    private fun generate(modelDir: String, prompt: String, call: MethodCall): String {
        if (!NativeSd.ensureLoaded()) throw SdError("unsupported", NativeSd.loadError ?: "Image generation isn't supported on this phone.")
        val model = modelFile(modelDir)
        val mem = DeviceProfile.memory(context)
        if (mem.totalMem in 1 until 4L * 1024 * 1024 * 1024) {
            throw SdError("low_memory", "Image generation needs a phone with at least 4 GB of RAM.")
        }
        if (handle == 0L || loadedPath != model.absolutePath) {
            free()
            emit(mapOf("type" to "progress", "stage" to "loading", "progress" to null))
            handle = try {
                NativeSd.nativeLoad(model.absolutePath, DeviceProfile.bigCores())
            } catch (e: IllegalStateException) {
                throw SdError("load_failed", e.message ?: "Couldn't load the image model.")
            }
            loadedPath = model.absolutePath
        }
        val h = handle
        val width = (call.argument<Int>("width") ?: 512).coerceIn(128, 768) / 64 * 64
        val height = (call.argument<Int>("height") ?: 512).coerceIn(128, 768) / 64 * 64
        val steps = (call.argument<Int>("steps") ?: 20).coerceIn(1, 50)
        val cfg = (call.argument<Double>("cfg") ?: 7.0).toFloat()
        val seed = (call.argument<Number>("seed")?.toLong() ?: -1L).let { if (it < 0) (System.nanoTime() and 0x7fffffff) else it }
        val negative = call.argument<String>("negative") ?: "blurry, low quality, deformed, watermark, text"

        // Poll progress while the native call runs.
        val started = SystemClock.elapsedRealtime()
        val poller = object : Runnable {
            override fun run() {
                if (!busy || handle != h) return
                val p = NativeSd.nativeProgress(h)
                val stage = when (p[0].toInt()) { 1 -> "loading"; 3 -> "sampling"; 4 -> "decoding"; else -> "preparing" }
                emit(mapOf("type" to "progress", "stage" to stage, "step" to p[1], "steps" to p[2],
                    "progress" to if (p[2] > 0) p[1].toDouble() / p[2] else null,
                    "elapsedMs" to SystemClock.elapsedRealtime() - started))
                main.postDelayed(this, 400)
            }
        }
        main.post(poller)
        val bytes = try {
            NativeSd.nativeGenerate(h, prompt, negative, width, height, steps, cfg, seed)
        } catch (e: IllegalStateException) {
            throw SdError("generate_failed", e.message ?: "Image generation failed.")
        } finally {
            main.removeCallbacks(poller)
        }
        if (bytes.isEmpty()) throw SdError("cancelled", "Stopped.")
        val out = savePng(bytes)
        Log.i(TAG, "Image ${width}x$height, $steps steps in ${SystemClock.elapsedRealtime() - started} ms")
        emit(mapOf("type" to "progress", "stage" to "done", "progress" to 1.0))
        return out.absolutePath
    }

    /** [c, w, h] int32 header + interleaved pixels -> PNG in app storage. */
    private fun savePng(bytes: ByteArray): File {
        val head = ByteBuffer.wrap(bytes, 0, 12).order(ByteOrder.LITTLE_ENDIAN)
        val c = head.int
        val w = head.int
        val h = head.int
        if (c < 3 || w <= 0 || h <= 0 || bytes.size < 12 + c * w * h) throw SdError("generate_failed", "The image engine returned an unexpected result.")
        val pixels = IntArray(w * h)
        var i = 12
        for (p in pixels.indices) {
            val r = bytes[i].toInt() and 0xff
            val g = bytes[i + 1].toInt() and 0xff
            val b = bytes[i + 2].toInt() and 0xff
            pixels[p] = (0xff shl 24) or (r shl 16) or (g shl 8) or b
            i += c
        }
        val bmp = Bitmap.createBitmap(pixels, w, h, Bitmap.Config.ARGB_8888)
        val dir = File(context.filesDir, "generated").apply { mkdirs() }
        val file = File(dir, "rabbit-${System.currentTimeMillis()}.png")
        FileOutputStream(file).use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
        bmp.recycle()
        return file
    }

    private fun free() {
        val h = handle
        handle = 0L
        loadedPath = null
        if (h != 0L) NativeSd.nativeFree(h)
    }

    // The model takes ~1-2 GB while loaded: give it back when Android runs low.
    override fun onTrimMemory(level: Int) {
        @Suppress("DEPRECATION")
        val critical = level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL || level >= ComponentCallbacks2.TRIM_MEMORY_COMPLETE
        if (critical && !busy && handle != 0L) worker.execute { if (!busy) free() }
    }

    override fun onConfigurationChanged(newConfig: Configuration) = Unit

    @Deprecated("Deprecated in Java")
    override fun onLowMemory() = onTrimMemory(ComponentCallbacks2.TRIM_MEMORY_COMPLETE)

    companion object {
        private const val TAG = "RabbitSD"
    }
}
