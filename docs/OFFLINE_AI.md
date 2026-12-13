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
# 1. Engine sources, pinned (once; afterwards builds work offline)
bash app/native/fetch_llama_cpp.sh
bash app/native/fetch_stable_diffusion_cpp.sh   # image engine; without it the APK has no image generation

# 2. Put the compressed model(s) into the APK's assets
python3 model-compression/bundle_models.py                 # standard: Qwen2.5 1.5B Q4_K_M (~1.1 GB)
#   --edition lite      Qwen2.5 0.5B (~0.4 GB)            for 3–4 GB RAM phones
#   --edition plus      1.5B + 0.5B (~1.5 GB)
#   --edition pro       Llama 3.2 3B + 0.5B (~2.4 GB)      8 GB+ phones
#   --edition all       every model in models.json (~4.3 GB: too big for one APK, see below)
#   Llama models are gated: accept the license on huggingface.co, then export HF_TOKEN=hf_...

# 2b. Image, voice and memory models (see "Image, voice and memory" below)
python3 model-compression/bundle_media.py --sd sdxs-512-q4_0.gguf --minilm all-MiniLM-L6-v2-Q4_K_M.gguf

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

## Optional models downloaded in the app

Bigger or more specialised models aren't put in the APK. `models.json` lists them under
`downloadable`; `bundle_models.py` writes them into `manifest.json` with their URL, size and
pinned SHA-256, and the app offers them in the model picker under **Download more models**:

| Model | Download | Good for |
|---|---|---|
| Qwen2.5 0.5B Instruct (Q4_K_M) | 470 MB | Fastest replies, 3–4 GB phones |
| Llama 3.2 1B Instruct (Q4_K_M) | 770 MB | Light, quick conversation |
| DeepSeek R1 Distill Qwen 1.5B (Q4_K_M) | 1.0 GB | Reasoning and maths (shows its thinking, collapsed) |
| Gemma 3 4B IT (Q4_K_M), text only | 2.3 GB | Best answers; needs a 6 GB+ phone, slowest |

How it works (`LocalLlmPlugin.download`):

* Downloads straight from Hugging Face into the same private folder bundled models are unpacked
  to, so a downloaded model loads exactly like a built-in one and needs no network afterwards.
* Resumes: pausing (or losing the connection, or the app being closed) keeps the `.part` file;
  tapping download continues from there. Redirects are followed by hand so the `Range` header
  survives the hop to the CDN; only HTTPS is accepted.
* Checks free storage first, and verifies the SHA-256 of the whole file before using it.
* Long-press a downloaded model in the picker to delete it.

Per-model generation settings live in the manifest's `generation` object (temperature, top-k,
max tokens, `reasoning`, `systemPrompt`). DeepSeek R1 runs without a system prompt at
temperature 0.6 with up to 2048 new tokens, as DeepSeek recommends; its `<think>` section is shown
collapsed above the answer and isn't sent back in the chat history.

To add another downloadable GGUF: add it to `models` in `models.json` with `url`, `sizeBytes`
and `sha256`, list its id under `downloadable`, and rerun `bundle_models.py`.

## Image, voice and memory (all offline, in the APK)

The release APK carries, next to the Qwen2.5 1.5B chat model:

| What | Model | In the APK | Engine |
|---|---|---|---|
| Text to image | SDXS-512 DreamShaper (one-step distilled SD 1.5), `q4_0` GGUF | `models/image/` | stable-diffusion.cpp → `librabbit_sd.so` |
| Speech to text | Whisper Tiny, int8 ONNX | `models/voice/asr/` | sherpa-onnx (`sherpa_onnx` package) |
| Text to speech | Piper `en_US-lessac-medium` + espeak-ng data | `models/voice/tts/` | sherpa-onnx |
| Long-chat memory | all-MiniLM-L6-v2, Q4_K_M GGUF | `models/embed/` | llama.cpp (`rabbit_embed.cpp`) |

`model-compression/bundle_media.py` copies them in. Each folder is unpacked to private storage
on first use (`LocalLlmPlugin.extractAssetDir`), and again only after an app update.

* **Image:** in an on-device chat, the composer's image button turns the next message into a
  picture prompt. `ImageGenPlugin.kt` runs it on a background thread and shows progress; Stop
  cancels. Needs an ARMv8.2 CPU with dot product (most phones from 2018 on) and 4 GB+ RAM.
  `models/image/config.json` holds the model's settings (SDXS: 1 step, guidance 1, 512 px).
  *Why not full SD 1.5:* stable-diffusion.cpp can't quantize SD's 3×3 convolution weights, so
  SD 1.5 stays ~1.5 GB even at "q4_0" and the APK would pass GitHub's 2 GiB release-asset
  limit. SDXS is SD 1.5 distilled to a smaller UNet with a tiny VAE, and draws in one step
  instead of ~20, which is what makes it usable on a phone CPU. To bundle SD 1.5 anyway (own
  builds), convert it with `sd-cli -M convert --type q4_0` and pass `--sd-steps 16 --sd-cfg 7`.
  stable-diffusion.cpp ships its own patched ggml, so it is built as a separate static project
  and linked into `librabbit_sd.so` with its symbols hidden; it never mixes with llama.cpp's ggml.
* **Voice in:** with an on-device model selected, the mic records 16 kHz audio (up to 30 s) and
  Whisper Tiny transcribes it in a background isolate. English works best.
* **Voice out:** the speaker button under an on-device reply reads it aloud with Piper (code
  blocks and Markdown are skipped). The first sentence is synthesized on its own so speech starts
  quickly; audio streams through `AudioOut.kt`.
* **Memory:** the chat models only see the last 24 messages. In longer chats MiniLM embeds the new
  question and the older messages, and the ~4 most related older messages (cosine ≥ 0.3) are put
  in front of the question. If the memory model can't run, replies continue without it.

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
| DeepSeek R1 Distill Qwen 1.5B | MIT (base: Qwen2.5-Math-1.5B, Apache-2.0) | Downloaded in app |
| Gemma 3 4B IT | Gemma Terms of Use | Downloaded in app; pass the use restrictions on to users |
| SDXS-512 DreamShaper | CreativeML OpenRAIL++-M | In the APK; pass the use restrictions on to users |
| Whisper Tiny | MIT | In the APK (sherpa-onnx export, Apache-2.0) |
| Piper en_US lessac medium | Piper: MIT; voice data: Lessac Blizzard 2013 license | In the APK; check the dataset license (linked in `voice/tts/MODEL_CARD`) before commercial use |
| espeak-ng data | GPL-3.0 | In the APK, used by Piper for pronunciation |
| all-MiniLM-L6-v2 | Apache-2.0 | In the APK |

`bundle_models.py` writes `assets/models/LICENSES.txt` (`bundle_media.py`: `MEDIA_LICENSES.txt`) and the license name and URL into the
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
| `app/android/app/src/main/cpp/` | `rabbit_engine.*` (C++ engine), `rabbit_embed.*` (MiniLM), `rabbit_jni.cpp`, `rabbit_sd_jni.cpp` (images), `CMakeLists.txt` |
| `…/ImageGenPlugin.kt`, `…/NativeSd.kt`, `…/AudioOut.kt` | image generation plugin and JNI, speaker output for Piper |
| `app/android/app/src/main/kotlin/…/LocalLlmPlugin.kt` | Flutter plugin: unpack, load, generate, cancel, memory pressure |
| `…/NativeLlm.kt`, `…/DeviceProfile.kt` | JNI declarations, device-aware settings |
| `app/android/app/src/main/assets/models/` | bundled GGUFs + `manifest.json` (written by `bundle_models.py`) |
| `app/lib/features/local/` | `local_llm.dart` (Dart API), `offline_chat_screen.dart` (`/offline`), `image_gen.dart`, `offline_voice.dart`, `semantic_memory.dart` |
| `app/native/` | `fetch_llama_cpp.sh`, `fetch_stable_diffusion_cpp.sh`, desktop engine tests, tiny test-model generator |
| `model-compression/` | `models.json` catalog + editions, `bundle_models.py`, `bundle_media.py`, `compress_model.sh` |

## Troubleshooting

* **"This build doesn't include an on-device model"**: run `bundle_models.py` before
  `flutter build`. `manifest.json` lists what's inside.
* **"On-device AI needs a 64-bit ARM phone"**: 32-bit devices aren't supported. For the emulator,
  set `rabbit.abis=arm64-v8a,x86_64` in `app/android/gradle.properties` and use an x86_64 image.
* **Slow replies**: use the `lite` model, or choose *Performance* mode in the picker. Close other apps.
* **Out of storage on first run**: the message says how many MB to free (model size + 64 MB).
