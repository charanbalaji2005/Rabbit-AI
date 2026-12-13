package com.nexora.ai.nexora_ai

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterFragmentActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // On-device LLM (llama.cpp) with the compressed model bundled in the APK.
        flutterEngine.plugins.add(LocalLlmPlugin())
        // On-device image generation (stable-diffusion.cpp) with Stable Diffusion 1.5 in the APK.
        flutterEngine.plugins.add(ImageGenPlugin())
    }
}
