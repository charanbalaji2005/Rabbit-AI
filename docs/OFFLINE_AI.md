# On-device AI: compressed model inside the APK

Rabbit AI can now answer **with no internet connection**. A compressed (quantized) language
model is packed into the APK, so users get it when they install the app. Nothing is downloaded
afterwards. It runs on the phone's CPU and RAM through [llama.cpp](https://github.com/ggml-org/llama.cpp),
inside the app process, with no server and no API key.

```
Flutter chat UI ──► ChatController
                      │  target.provider == "local"         (or a cloud call fails: no network)
                      ▼
                LocalLlm (Dart)  ── MethodChannel rabbit/local_llm / EventChannel …/events (tokens)
                      ▼
                LocalLlmPlugin.kt ── copies the GGUF out of the APK once, SHA-256 checked
                      ▼                picks threads/context from RAM, cores, battery and heat
                NativeLlm.kt ── JNI ──► librabbit_llm.so (rabbit_engine.cpp)
                                              ▼
                                     llama.cpp / ggml (best CPU variant: dotprod, i8mm, SVE…)
                                              ▼
                                 assets/models/*.gguf  (Q4_K_M, memory-mapped)
```

## What users see

* **Chat uses the on-device model by default.** The model picker has an **On this phone** section
  (marked *Offline*) above the cloud models. Choosing a cloud model is remembered.
* **Airplane mode / no account:** Get Started has *Chat offline on this phone (no account needed)*,
  and the startup screen shows **Chat offline** when the server can't be reached. Both open `/offline`.
* **Signed-in users stay signed in offline.** The profile is cached, so the app opens normally
  without a network. The server still checks the session on every request.
* **Automatic fallback:** if a cloud model can't be reached before it answers, the on-device
  model answers instead. The reply is labelled `<model> · offline`.
* **First use:** the model is copied out of the APK once ("Unpacking the on-device model… 42%"),
  then loaded ("Loading the on-device model"). The copy starts in the background at app launch.
  Later launches skip it.
* On-device chats are **not saved to History** (badge: *On this phone · works offline · not saved*).
  File attachments and web search need a cloud model. On-device chat works with text only.
* Speed (tokens/s) of the last reply and a performance mode (Adaptive / Eco / Balanced /
  Performance) are in the picker. Adaptive switches to Eco on battery saver, below 15% battery
  or when the phone reports severe heat.

## Build an APK with the model inside

Needs Flutter, Android SDK + NDK (Android Studio installs them), Python 3, ~5 GB free disk.

```bash
# 1. llama.cpp source, pinned (once; afterwards builds work offline)
bash app/native/fetch_llama_cpp.sh

# 2. Put the compressed model(s) into the APK's assets
python3 model-compression/bundle_models.py                 # standard: Qwen2.5 1.5B Q4_K_M (~1.1 GB)
#   --edition lite      Qwen2.5 0.5B (~0.4 GB)            for 3–4 GB RAM phones
#   --edition plus      1.5B + 0.5B (~1.5 GB)
#   --edition pro       Llama 3.2 3B + 0.5B (~2.4 GB)      8 GB+ phones
#   --edition all       every model in models.json (~4.3 GB: too big for one APK, see below)
#   Llama models are gated: accept the license on huggingface.co, then export HF_TOKEN=hf_...

# 3. Build
cd app
flutter build apk --release --target-platform android-arm64
# → app/build/app/outputs/flutter-apk/app-release.apk
```

Or on GitHub: **Actions → Flutter CI → Run workflow**, pick an edition. The workflow bundles the
models and uploads the APK as an artifact. Add an `HF_TOKEN` secret for the Llama editions.

### Which edition, and how big is the APK

| Edition | Models (Q4_K_M) | Model size | Phone RAM |
|---|---|---|---|
| lite | Qwen2.5 0.5B | ~0.4 GB | 3–4 GB+ |
| **standard** (default) | Qwen2.5 1.5B | ~1.1 GB | 6 GB+ (works on 4 GB, slower) |
| plus | Qwen2.5 1.5B + 0.5B | ~1.5 GB | 6 GB+ |
| pro | Llama 3.2 3B + Qwen2.5 0.5B | ~2.4 GB | 8 GB+ |
| all | all four | ~4.3 GB | — |

The APK is about the app (~70 MB) plus the models. Sizes are approximate. The script prints the
real ones. Notes:

* **"Download all models" in one APK:** above ~2 GB some phones and installers refuse the APK,
  and a zip can't exceed 4 GB. `all` is fine for testing on your own phone if it installs. For
  users, ship `standard` (or `plus`).
* **Storage on the phone:** llama.cpp needs a real file to memory-map, so the model is copied
  once from the APK into private app storage (`noBackupFilesDir`). That means the model takes
  space twice: once in the APK and once as the copy. The app checks free space first and tells the
  user how much to free.
* **Google Play** limits the base module to 200 MB. Put the models in an *install-time asset
  pack* (still installed with the app, still no separate download):
  1. Create `app/android/model_pack/build.gradle.kts`:
     ```kotlin
     plugins { id("com.android.asset-pack") }
     assetPack { packName.set("model_pack"); dynamicDelivery { deliveryType.set("install-time") } }
     ```
  2. `include(":model_pack")` in `settings.gradle.kts`, and `assetPacks += listOf(":model_pack")`
     in `app/build.gradle.kts` (inside `android { }`).
  3. Run `bundle_models.py --assets-dir app/android/model_pack/src/main/assets/models`, then
     `flutter build appbundle`. `AssetManager` reads install-time packs like normal assets, so
     no code changes are needed.

## Compressing a model yourself

`bundle_models.py` downloads models that are already quantized to Q4_K_M (official Qwen GGUFs,
and bartowski's Llama 3.2 GGUFs). To produce your own, for example from a fine-tuned model:

```bash
huggingface-cli download Qwen/Qwen2.5-1.5B-Instruct --local-dir hf/qwen1.5b
bash model-compression/compress_model.sh hf/qwen1.5b qwen1.5b Q4_K_M            # or Q3_K_M, Q2_K, Q8_0…
bash model-compression/compress_model.sh hf/qwen1.5b qwen1.5b Q3_K_M calib.txt  # importance matrix: better quality at 3 bits and below
python3 model-compression/bundle_models.py --from-file qwen2.5-1.5b-instruct-q4km=model-compression/out/qwen1.5b-Q4_K_M.gguf
```

The script converts to F16 GGUF, can compute an importance matrix, quantizes with
`llama-quantize` and writes a report with F16 vs quantized size, SHA-256 and a desktop
`llama-bench` comparison. Real compression: weights go from 16 bits to about 4.8 bits each
(Q4_K_M). That is about **3.3× smaller on disk and in RAM**. It is not zipping: the model runs in its
compressed form.

Runtime savings on top of quantization, all in `rabbit_engine.cpp`:

* **Memory-mapped weights:** the model file is mapped, not copied into RAM. Android can reclaim
  those pages under pressure.
* **Q8_0 KV cache** (with flash attention where supported): about half the KV-cache RAM of F16.
  It falls back to F16 automatically if the backend can't use Q8_0.
* **Prompt caching:** each turn reuses the KV cache for the part of the conversation that didn't
  change, so only new tokens are processed.
* **Context fitting:** the oldest turns are dropped (never the system prompt or the latest
  message) to fit the context window, instead of failing.
* **Unload on memory pressure:** the model is freed when Android reports critically low memory,
  and when the user switches to a cloud model.

## Models and licenses

| Model | License | Notes |
|---|---|---|
| Qwen2.5 0.5B / 1.5B Instruct | Apache-2.0 | Free to redistribute |
| Llama 3.2 1B / 3B Instruct | Llama 3.2 Community License | Show "Built with Llama"; include the license; gated download |

`bundle_models.py` writes `assets/models/LICENSES.txt` and the license name and URL into the
manifest. Add the license texts and attribution to your app's legal screen before publishing.
(Qwen2.5 **3B** is *not* Apache-2.0, so it isn't in the catalog.)

## What was tested, and what still needs a phone

Tested in the build environment (Linux x86_64), against llama.cpp `b13085`:

* `rabbit_engine.cpp` + `rabbit_jni.cpp` compile and link against llama.cpp. All 8 JNI exports are present.
* `app/native/test/engine_test` passes on an F16 and a Q4_K_M test model. It covers loading, the
  ChatML template, streaming, prompt-cache reuse across turns, cancelling from another thread,
  stopping from the callback, trimming a long history, a too-long single message, and UTF-8
  re-assembly (Hindi/Telugu/emoji split across tokens; invalid bytes become U+FFFD).
* The JNI bridge was called from Java with the same JVM signatures as `NativeLlm.kt`: load errors
  arrive as `IllegalStateException`, non-ASCII input works, and both cancel paths work.
* `llama-quantize` F16 → Q4_K_M runs in the same pipeline that `compress_model.sh` uses.
* `bundle_models.py`: manifest, SHA-256, GGUF validation, errors for bad files and unknown ids.

**Not run here** (no Flutter SDK, Android SDK/NDK or Hugging Face access in that environment):
`flutter analyze`, the Kotlin compile, the Android NDK build, a real-model download and a phone test.
The new CI jobs (`native-engine`, `android-apk`) run the first three on every push. Before
release, check on a real phone that the first run unpacks the model, that chat works in airplane
mode, and how fast it is. The picker shows tokens/s measured on the phone.

Test model used above: `python3 app/native/test/make_tiny_model.py --llama-cpp app/native/llama.cpp --out tiny.gguf`.
It writes random weights with the real Qwen2 tokenizer, so its answers are gibberish by design.

## Files

| Path | What |
|---|---|
| `app/android/app/src/main/cpp/` | `rabbit_engine.*` (C++ engine), `rabbit_jni.cpp`, `CMakeLists.txt` |
| `app/android/app/src/main/kotlin/…/LocalLlmPlugin.kt` | Flutter plugin: unpack, load, generate, cancel, memory pressure |
| `…/NativeLlm.kt`, `…/DeviceProfile.kt` | JNI declarations, device-aware settings |
| `app/android/app/src/main/assets/models/` | bundled GGUFs + `manifest.json` (written by `bundle_models.py`) |
| `app/lib/features/local/` | `local_llm.dart` (Dart API), `offline_chat_screen.dart` (`/offline`) |
| `app/native/` | `fetch_llama_cpp.sh`, desktop engine tests, tiny test-model generator |
| `model-compression/` | `models.json` catalog + editions, `bundle_models.py`, `compress_model.sh` |

## Troubleshooting

* **"This build doesn't include an on-device model"**: run `bundle_models.py` before
  `flutter build`. `manifest.json` lists what's inside.
* **"On-device AI needs a 64-bit ARM phone"**: 32-bit devices aren't supported. For the emulator,
  set `rabbit.abis=arm64-v8a,x86_64` in `app/android/gradle.properties` and use an x86_64 image.
* **Slow replies**: use the `lite` model, or choose *Performance* mode in the picker. Close other apps.
* **Out of storage on first run**: the message says how many MB to free (model size + 64 MB).
