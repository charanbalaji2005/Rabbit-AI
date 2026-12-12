package com.nexora.ai.nexora_ai

import android.content.ComponentCallbacks2
import android.content.Context
import android.content.res.AssetManager
import android.content.res.Configuration
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * On-device LLM for Flutter (channel `rabbit/local_llm`, events on `rabbit/local_llm/events`).
 *
 * The compressed GGUF models ship inside the APK under assets/models/ (see
 * model-compression/bundle_models.py). On first use a model is copied once to private,
 * non-backed-up storage (llama.cpp memory-maps a regular file; it can't map a file inside
 * the APK), verified against its SHA-256, then loaded with llama.cpp. No network is used.
 */
class LocalLlmPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler, ComponentCallbacks2 {
    private lateinit var context: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private var sink: EventChannel.EventSink? = null
    private val main = Handler(Looper.getMainLooper())

    /** Copies bundled models out of the APK. */
    private val io: ExecutorService = Executors.newSingleThreadExecutor { r -> Thread(r, "rabbit-llm-io") }

    /**
     * Every native call runs here, so llama.cpp is never used from two threads. Raised priority:
     * ggml's worker threads are created from this thread and inherit it, so the scheduler keeps
     * them on fast cores instead of treating them as background work.
     */
    private val infer: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread({
            android.os.Process.setThreadPriority(android.os.Process.THREAD_PRIORITY_FOREGROUND)
            r.run()
        }, "rabbit-llm")
    }

    private val extractLocks = ConcurrentHashMap<String, Any>()
    @Volatile private var handle = 0L
    @Volatile private var loadedId: String? = null
    @Volatile private var loadedInfo: Map<String, Any?>? = null
    @Volatile private var generating = false
    private val stopRequested = AtomicBoolean(false)

    private val modelsDir: File by lazy { File(context.noBackupFilesDir, "models").apply { mkdirs() } }

    // ---- Flutter plumbing --------------------------------------------------------------

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "rabbit/local_llm").also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, "rabbit/local_llm/events").also { it.setStreamHandler(this) }
        context.registerComponentCallbacks(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        context.unregisterComponentCallbacks(this)
        if (handle != 0L) NativeLlm.nativeCancel(handle)
        infer.execute { freeModel() }
        infer.shutdown()
        io.shutdown()
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    private fun emit(event: Map<String, Any?>) = main.post { sink?.success(event) }

    private fun ok(result: MethodChannel.Result, value: Any?) = main.post { result.success(value) }

    private fun fail(result: MethodChannel.Result, code: String, message: String?) = main.post { result.error(code, message, null) }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> io.execute { runCatching { status() }.onSuccess { ok(result, it) }.onFailure { fail(result, "status_failed", it.message) } }
            "device" -> ok(result, DeviceProfile.info(context, modelsDir))
            "prepare" -> {
                val id = call.argument<String>("id") ?: return result.error("bad_args", "id is required", null)
                io.execute {
                    try {
                        ok(result, extract(model(id)).absolutePath)
                    } catch (e: LlmError) {
                        fail(result, e.code, e.message)
                    } catch (t: Throwable) {
                        fail(result, "prepare_failed", t.message)
                    }
                }
            }
            "load" -> {
                val id = call.argument<String>("id") ?: return result.error("bad_args", "id is required", null)
                val profile = call.argument<String>("profile")
                val ctx = call.argument<Int>("contextLength")
                infer.execute {
                    try {
                        ok(result, load(id, profile, ctx))
                    } catch (e: LlmError) {
                        fail(result, e.code, e.message)
                    } catch (t: Throwable) {
                        fail(result, "load_failed", t.message)
                    }
                }
            }
            "unload" -> infer.execute {
                freeModel()
                ok(result, null)
            }
            "generate" -> {
                val requestId = call.argument<String>("requestId") ?: return result.error("bad_args", "requestId is required", null)
                val messages = call.argument<List<Map<String, Any?>>>("messages") ?: emptyList()
                stopRequested.set(false)
                infer.execute {
                    try {
                        ok(result, generate(requestId, messages, call))
                    } catch (e: LlmError) {
                        fail(result, e.code, e.message)
                    } catch (t: Throwable) {
                        fail(result, "generate_failed", t.message)
                    } finally {
                        generating = false
                    }
                }
            }
            "cancel" -> {
                stopRequested.set(true)
                val h = handle
                if (h != 0L) NativeLlm.nativeCancel(h)
                result.success(null)
            }
            "deleteExtracted" -> {
                val id = call.argument<String>("id") ?: return result.error("bad_args", "id is required", null)
                infer.execute {
                    try {
                        val m = model(id)
                        if (loadedId == id) freeModel()
                        synchronized(lockFor(m.file)) {
                            File(modelsDir, m.file).delete()
                            File(modelsDir, "${m.file}.ok").delete()
                        }
                        ok(result, null)
                    } catch (t: Throwable) {
                        fail(result, "delete_failed", t.message)
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    // ---- Bundled model catalogue -------------------------------------------------------

    private class LlmError(val code: String, message: String) : Exception(message)

    private data class BundledModel(
        val id: String,
        val file: String,
        val sha256: String,
        val sizeBytes: Long,
        val contextLength: Int,
        val json: JSONObject,
    )

    private fun manifest(): List<BundledModel> {
        val text = try {
            context.assets.open("models/manifest.json").bufferedReader().use { it.readText() }
        } catch (_: Exception) {
            return emptyList()
        }
        val arr = JSONObject(text).optJSONArray("models") ?: JSONArray()
        return (0 until arr.length()).map { i ->
            val o = arr.getJSONObject(i)
            BundledModel(
                id = o.getString("id"),
                file = o.getString("file"),
                sha256 = o.optString("sha256", "").lowercase(),
                sizeBytes = o.optLong("sizeBytes", -1),
                contextLength = o.optInt("contextLength", 4096),
                json = o,
            )
        }
    }

    private fun model(id: String): BundledModel =
        manifest().firstOrNull { it.id == id } ?: throw LlmError("missing", "The model \"$id\" isn't bundled in this app build.")

    private fun isBundled(m: BundledModel): Boolean = try {
        context.assets.open("models/${m.file}", AssetManager.ACCESS_STREAMING).use { true }
    } catch (_: Exception) {
        false
    }

    private fun isExtracted(m: BundledModel): Boolean {
        val f = File(modelsDir, m.file)
        val marker = File(modelsDir, "${m.file}.ok")
        if (!f.exists() || !marker.exists()) return false
        if (m.sizeBytes > 0 && f.length() != m.sizeBytes) return false
        return m.sha256.isEmpty() || marker.readText().trim().equals(m.sha256, ignoreCase = true)
    }

    private fun status(): Map<String, Any?> {
        val supported = NativeLlm.ensureInitialized(context.applicationInfo.nativeLibraryDir)
        val models = manifest().map { m ->
            val map = jsonToMap(m.json).toMutableMap()
            map["bundled"] = isBundled(m)
            map["extracted"] = isExtracted(m)
            map["loaded"] = loadedId == m.id
            map
        }
        // Remove copies of models that are no longer bundled (after an app update).
        val keep = manifest().flatMap { listOf(it.file, "${it.file}.ok", "${it.file}.part") }.toSet()
        modelsDir.listFiles()?.filter { it.name !in keep && it.name != loadedFile() }?.forEach { it.delete() }
        return mapOf(
            "supported" to supported,
            "unsupportedReason" to NativeLlm.loadError,
            "models" to models,
            "loadedId" to loadedId,
            "loadedInfo" to loadedInfo,
            "device" to DeviceProfile.info(context, modelsDir),
        )
    }

    private fun loadedFile(): String? = loadedId?.let { id -> manifest().firstOrNull { it.id == id }?.file }

    private fun lockFor(file: String): Any = extractLocks.getOrPut(file) { Any() }

    /** Copies the model out of the APK once, hashing as it goes. Safe to call repeatedly. */
    private fun extract(m: BundledModel): File {
        synchronized(lockFor(m.file)) {
            val out = File(modelsDir, m.file)
            if (isExtracted(m)) return out
            if (!isBundled(m)) throw LlmError("missing", "${m.file} isn't inside this APK. Rebuild with model-compression/bundle_models.py.")

            val free = DeviceProfile.freeStorage(modelsDir)
            val need = (if (m.sizeBytes > 0) m.sizeBytes else 0L) + 64L * 1024 * 1024
            if (free in 0 until need) {
                throw LlmError("no_space", "Free up ${mb(need - free)} MB of storage to set up the on-device model (needs ${mb(need)} MB).")
            }

            val part = File(modelsDir, "${m.file}.part")
            val digest = MessageDigest.getInstance("SHA-256")
            val total = m.sizeBytes
            var copied = 0L
            var lastPct = -1
            val started = SystemClock.elapsedRealtime()
            emit(mapOf("type" to "prepare", "id" to m.id, "copied" to 0L, "total" to total, "progress" to 0.0))
            context.assets.open("models/${m.file}", AssetManager.ACCESS_STREAMING).use { input ->
                FileOutputStream(part).use { output ->
                    val buf = ByteArray(1 shl 20)
                    while (true) {
                        val n = input.read(buf)
                        if (n < 0) break
                        output.write(buf, 0, n)
                        digest.update(buf, 0, n)
                        copied += n
                        val pct = if (total > 0) (copied * 100 / total).toInt() else -1
                        if (pct != lastPct) {
                            lastPct = pct
                            emit(mapOf("type" to "prepare", "id" to m.id, "copied" to copied, "total" to total, "progress" to if (total > 0) copied.toDouble() / total else null))
                        }
                    }
                    output.fd.sync()
                }
            }
            val sha = digest.digest().joinToString("") { "%02x".format(it) }
            if (m.sha256.isNotEmpty() && sha != m.sha256) {
                part.delete()
                throw LlmError("checksum", "The bundled model failed its integrity check. Reinstall the app.")
            }
            if (!part.renameTo(out)) throw LlmError("prepare_failed", "Couldn't save the model to app storage.")
            File(modelsDir, "${m.file}.ok").writeText(sha)
            Log.i(TAG, "Prepared ${m.file}: ${mb(copied)} MB in ${SystemClock.elapsedRealtime() - started} ms")
            emit(mapOf("type" to "prepare", "id" to m.id, "copied" to copied, "total" to copied, "progress" to 1.0, "done" to true))
            return out
        }
    }

    // ---- Inference (infer thread only) -------------------------------------------------

    private fun load(id: String, profile: String?, requestedCtx: Int?): Map<String, Any?> {
        if (!NativeLlm.ensureInitialized(context.applicationInfo.nativeLibraryDir)) {
            throw LlmError("unsupported", NativeLlm.loadError ?: "On-device AI isn't supported on this phone.")
        }
        if (loadedId == id && handle != 0L && requestedCtx == null && profile == null) return loadedInfo ?: emptyMap()
        val m = model(id)
        val file = extract(m)
        freeModel()

        val settings = DeviceProfile.choose(context, profile, m.contextLength, requestedCtx)
        // Weights are memory-mapped, so they count against RAM only as they're touched; still,
        // refuse when the phone clearly can't hold the model next to everything else.
        val mem = DeviceProfile.memory(context)
        val kvEstimate = settings.nCtx.toLong() * 64 * 1024 // generous for <=4B models with a Q8 KV cache
        val needed = file.length() + kvEstimate + 150L * 1024 * 1024
        if (mem.totalMem in 1 until needed + 1024L * 1024 * 1024) {
            throw LlmError("low_memory", "This phone has ${mb(mem.totalMem)} MB of RAM; ${m.json.optString("name", id)} needs about ${mb(needed)} MB free. Try a smaller model.")
        }

        val t0 = SystemClock.elapsedRealtime()
        handle = try {
            NativeLlm.nativeLoad(file.absolutePath, settings.nCtx, settings.threads, settings.threadsBatch, settings.nBatch, settings.quantizeKv)
        } catch (e: IllegalStateException) {
            throw LlmError("load_failed", e.message ?: "The model couldn't be loaded.")
        }
        val loadMs = SystemClock.elapsedRealtime() - t0
        loadedId = id
        val info = jsonToMap(JSONObject(NativeLlm.nativeDescribe(handle))).toMutableMap()
        info["id"] = id
        info["loadMs"] = loadMs
        info["profile"] = settings.profile
        info["systemInfo"] = NativeLlm.nativeSystemInfo()
        loadedInfo = info
        Log.i(TAG, "Loaded $id in $loadMs ms: $info")
        emit(mapOf("type" to "loaded", "id" to id, "info" to info))
        return info
    }

    private fun generate(requestId: String, messages: List<Map<String, Any?>>, call: MethodCall): Map<String, Any?> {
        if (handle == 0L) throw LlmError("not_loaded", "The on-device model isn't loaded.")
        val roles = messages.map { (it["role"] as? String) ?: "user" }.toTypedArray()
        val contents = messages.map { (it["content"] as? String) ?: "" }.toTypedArray()
        generating = true
        if (stopRequested.get()) return mapOf("stopReason" to "cancelled", "genTokens" to 0)
        val statsJson = try {
            NativeLlm.nativeChat(
                handle,
                roles,
                contents,
                (call.argument<Double>("temperature") ?: 0.7).toFloat(),
                (call.argument<Double>("topP") ?: 0.9).toFloat(),
                call.argument<Int>("topK") ?: 40,
                (call.argument<Double>("minP") ?: 0.05).toFloat(),
                (call.argument<Double>("repeatPenalty") ?: 1.1).toFloat(),
                call.argument<Int>("maxTokens") ?: 768,
                call.argument<Int>("seed") ?: -1,
                object : NativeLlm.TextCallback {
                    override fun onText(utf8: ByteArray): Boolean {
                        emit(mapOf("type" to "token", "requestId" to requestId, "text" to String(utf8, Charsets.UTF_8)))
                        return !stopRequested.get()
                    }
                },
            )
        } catch (e: IllegalStateException) {
            throw LlmError("generate_failed", e.message ?: "Generation failed.")
        }
        val stats = jsonToMap(JSONObject(statsJson)).toMutableMap()
        stats["modelId"] = loadedId
        stats["nativeHeapBytes"] = android.os.Debug.getNativeHeapAllocatedSize()
        stats["availableRamBytes"] = DeviceProfile.memory(context).availMem
        return stats
    }

    private fun freeModel() {
        val h = handle
        handle = 0L
        if (h != 0L) NativeLlm.nativeFree(h)
        loadedId = null
        loadedInfo = null
    }

    // ---- Memory pressure ---------------------------------------------------------------

    override fun onTrimMemory(level: Int) {
        @Suppress("DEPRECATION")
        val critical = level == ComponentCallbacks2.TRIM_MEMORY_RUNNING_CRITICAL || level >= ComponentCallbacks2.TRIM_MEMORY_COMPLETE
        if (critical && !generating && handle != 0L) {
            infer.execute {
                if (!generating && handle != 0L) {
                    Log.w(TAG, "Unloading the model: system memory is critically low (level $level)")
                    freeModel()
                    emit(mapOf("type" to "unloaded", "reason" to "memory"))
                }
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) = Unit

    @Deprecated("Deprecated in Java")
    override fun onLowMemory() = onTrimMemory(ComponentCallbacks2.TRIM_MEMORY_COMPLETE)

    // ---- Helpers -----------------------------------------------------------------------

    private fun mb(bytes: Long) = bytes / (1024 * 1024)

    private fun jsonToMap(o: JSONObject): Map<String, Any?> = o.keys().asSequence().associateWith { k -> unwrap(o.get(k)) }

    private fun unwrap(v: Any?): Any? = when (v) {
        JSONObject.NULL -> null
        is JSONObject -> jsonToMap(v)
        is JSONArray -> (0 until v.length()).map { unwrap(v.get(it)) }
        else -> v
    }

    companion object {
        private const val TAG = "RabbitLLM"
    }
}
