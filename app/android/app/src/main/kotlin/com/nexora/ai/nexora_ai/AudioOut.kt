package com.nexora.ai.nexora_ai

import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import java.util.concurrent.LinkedBlockingQueue

/**
 * Plays mono float PCM as it's generated: sentences are written while later ones are still
 * being synthesized, so speech starts quickly. All AudioTrack calls happen on one writer thread.
 */
internal class AudioOut {
    private sealed class Cmd {
        class Start(val rate: Int) : Cmd()
        class Write(val samples: FloatArray) : Cmd()
        class Finish(val done: () -> Unit) : Cmd()
    }

    private val queue = LinkedBlockingQueue<Cmd>()
    @Volatile private var generation = 0
    @Volatile private var track: AudioTrack? = null

    private val writer = Thread({
        var current: AudioTrack? = null
        var gen = -1
        while (true) {
            val cmd = queue.take()
            if (gen != generation) {
                // stop() happened: drop the old track; ignore stale writes.
                current?.let { runCatching { it.pause(); it.flush(); it.release() } }
                current = null
                gen = generation
            }
            when (cmd) {
                is Cmd.Start -> {
                    current?.let { runCatching { it.release() } }
                    current = create(cmd.rate)
                    track = current
                    current?.play()
                }
                is Cmd.Write -> current?.write(cmd.samples, 0, cmd.samples.size, AudioTrack.WRITE_BLOCKING)
                is Cmd.Finish -> {
                    current?.let { t ->
                        // Let the buffer play out before releasing.
                        runCatching {
                            val frames = t.bufferSizeInFrames
                            val rate = t.sampleRate.coerceAtLeast(1)
                            t.stop()
                            Thread.sleep((frames * 1000L / rate).coerceIn(0, 2000))
                            t.release()
                        }
                    }
                    current = null
                    track = null
                    cmd.done()
                }
            }
        }
    }, "rabbit-audio").apply {
        isDaemon = true
        start()
    }

    private fun create(rate: Int): AudioTrack? = runCatching {
        val min = AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_FLOAT)
        AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_ASSISTANT).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build())
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setEncoding(AudioFormat.ENCODING_PCM_FLOAT).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
            .setBufferSizeInBytes(maxOf(min, rate * 4 / 2)) // ~0.5 s
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
    }.getOrNull()

    fun start(rate: Int) {
        queue.put(Cmd.Start(rate))
    }

    fun write(samples: FloatArray) {
        queue.put(Cmd.Write(samples))
    }

    fun finish(done: () -> Unit) {
        queue.put(Cmd.Finish(done))
    }

    /** Stops immediately and discards anything queued. */
    fun stop() {
        generation++
        queue.clear()
        track?.let { runCatching { it.pause(); it.flush() } }
        queue.put(Cmd.Finish {})
    }
}
