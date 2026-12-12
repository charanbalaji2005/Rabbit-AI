package com.nexora.ai.nexora_ai

import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs
import java.io.File

/** Reads the phone's RAM, CPU, battery and thermal state and picks inference settings. */
internal object DeviceProfile {
    data class Settings(val nCtx: Int, val threads: Int, val threadsBatch: Int, val nBatch: Int, val quantizeKv: Boolean, val profile: String)

    private val maxFreqs: List<Long> by lazy {
        (0 until Runtime.getRuntime().availableProcessors()).mapNotNull { i ->
            runCatching { File("/sys/devices/system/cpu/cpu$i/cpufreq/cpuinfo_max_freq").readText().trim().toLong() }.getOrNull()
        }
    }

    /** Kernel's relative performance per core (1024 = fastest), which accounts for core type, not only clock. */
    private val capacities: List<Long> by lazy {
        (0 until Runtime.getRuntime().availableProcessors()).mapNotNull { i ->
            runCatching { File("/sys/devices/system/cpu/cpu$i/cpu_capacity").readText().trim().toLong() }.getOrNull()
        }
    }

    /**
     * Performance + prime cores. llama.cpp splits every step evenly across its threads and waits
     * for the slowest, so one efficiency core (A55/A510/A520, 2-3x slower) holds all the others
     * back: they're left out.
     *
     * Clock speed alone can't tell them apart on mid-range chips (e.g. 2x A78 @ 2.6 GHz +
     * 6x A55 @ 2.0 GHz), so the kernel's cpu_capacity is used when the phone reports it.
     */
    fun bigCores(): Int {
        val cores = Runtime.getRuntime().availableProcessors()
        val caps = capacities
        if (caps.size == cores && caps.max() > 0) {
            val top = caps.max()
            return caps.count { it >= top * 0.5 }.coerceIn(1, 8)
        }
        val freqs = maxFreqs
        if (freqs.isEmpty()) return (cores / 2).coerceIn(1, 8)
        val top = freqs.max()
        return freqs.count { it >= top * 0.8 }.coerceIn(1, 8)
    }

    fun memory(ctx: Context): ActivityManager.MemoryInfo {
        val am = ctx.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
        return ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
    }

    private fun thermalStatus(ctx: Context): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0
        val pm = ctx.getSystemService(Context.POWER_SERVICE) as PowerManager
        return pm.currentThermalStatus
    }

    private fun battery(ctx: Context): Pair<Int, Boolean> {
        val intent = ctx.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = intent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = intent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val status = intent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL
        return Pair(if (level >= 0 && scale > 0) level * 100 / scale else -1, charging)
    }

    private fun powerSave(ctx: Context): Boolean = (ctx.getSystemService(Context.POWER_SERVICE) as PowerManager).isPowerSaveMode

    fun freeStorage(dir: File): Long = runCatching { StatFs(dir.absolutePath).availableBytes }.getOrDefault(-1L)

    fun info(ctx: Context, modelsDir: File): Map<String, Any?> {
        val mem = memory(ctx)
        val (batteryPct, charging) = battery(ctx)
        return mapOf(
            "totalRamBytes" to mem.totalMem,
            "availableRamBytes" to mem.availMem,
            "lowMemory" to mem.lowMemory,
            "appHeapBytes" to (Runtime.getRuntime().totalMemory() - Runtime.getRuntime().freeMemory()),
            "nativeHeapBytes" to android.os.Debug.getNativeHeapAllocatedSize(),
            "cpuCores" to Runtime.getRuntime().availableProcessors(),
            "bigCores" to bigCores(),
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: "unknown"),
            "androidVersion" to Build.VERSION.SDK_INT,
            "thermalStatus" to thermalStatus(ctx),
            "batteryPercent" to batteryPct,
            "charging" to charging,
            "powerSave" to powerSave(ctx),
            "freeStorageBytes" to freeStorage(modelsDir),
        )
    }

    /**
     * profile: eco | balanced | performance | adaptive (default). Adaptive behaves like balanced,
     * and like eco on battery saver, low battery or when the phone is hot.
     */
    fun choose(ctx: Context, requestedProfile: String?, maxContext: Int, requestedContext: Int?): Settings {
        val big = bigCores()
        val totalGb = memory(ctx).totalMem / (1024.0 * 1024 * 1024)
        val (batteryPct, charging) = battery(ctx)
        val hot = thermalStatus(ctx) >= 3 // PowerManager.THERMAL_STATUS_SEVERE
        var profile = requestedProfile ?: "adaptive"
        if (profile == "adaptive") {
            profile = if (powerSave(ctx) || hot || (!charging && batteryPct in 0..14)) "eco" else "balanced"
        }
        val ramCtx = when {
            totalGb < 5 -> 1024
            totalGb < 7 -> 2048
            else -> 4096
        }
        var nCtx = requestedContext ?: when (profile) {
            "eco" -> 1024
            "performance" -> ramCtx
            else -> minOf(ramCtx, 2048 * (if (totalGb >= 7) 2 else 1))
        }
        if (maxContext > 0) nCtx = minOf(nCtx, maxContext)
        nCtx = nCtx.coerceAtLeast(512)
        return when (profile) {
            "eco" -> Settings(nCtx, maxOf(1, big / 2), maxOf(1, big / 2), 128, true, profile)
            "performance" -> Settings(nCtx, big, big, 512, true, profile)
            else -> Settings(nCtx, big, big, 256, true, "balanced")
        }
    }
}
