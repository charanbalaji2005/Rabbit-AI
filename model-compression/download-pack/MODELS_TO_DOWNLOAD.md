# Rabbit AI — Offline Model Download List

Total disk required if downloading **everything** (including `FLUX.1 Schnell Q4_K_S`): **~20.4 GiB (~21.9 GB)** (or **~14.1 GiB** without FLUX.1).
Currently downloaded locally in `model-compression/.cache/`:
- `qwen2.5-1.5b-instruct-q4_k_m.gguf` (1,117,320,736 bytes)
- `qwen2.5-0.5b-instruct-q4_k_m.gguf` (491,400,032 bytes)

## 1. Text & Multimodal LLMs (`llama.cpp`)

| Model | Purpose | File | Exact Size | Status in App | Download URL |
|---|---|---|---|---|---|
| **Qwen 2.5 1.5B** | Everyday conversation | `qwen2.5-1.5b-instruct-q4_k_m.gguf` | 1,117,320,736 B (1,065.6 MiB) | **Downloaded & supported** | https://huggingface.co/Qwen/Qwen2.5-1.5B-Instruct-GGUF/resolve/main/qwen2.5-1.5b-instruct-q4_k_m.gguf |
| **Qwen 2.5 0.5B** | Fast lightweight chat | `qwen2.5-0.5b-instruct-q4_k_m.gguf` | 491,400,032 B (468.6 MiB) | **Downloaded & supported** | https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf |
| **Llama 3.2 1B** | Lightweight conversation | `Llama-3.2-1B-Instruct-Q4_K_M.gguf` | 807,694,464 B (770.3 MiB) | Supported (`models.json`) | https://huggingface.co/bartowski/Llama-3.2-1B-Instruct-GGUF/resolve/main/Llama-3.2-1B-Instruct-Q4_K_M.gguf |
| **DeepSeek R1 Distill 1.5B** | Reasoning & math | `DeepSeek-R1-Distill-Qwen-1.5B-Q4_K_M.gguf` | 1,117,320,800 B (1,065.6 MiB) | Compatible with `llama.cpp` | https://huggingface.co/bartowski/DeepSeek-R1-Distill-Qwen-1.5B-GGUF/resolve/main/DeepSeek-R1-Distill-Qwen-1.5B-Q4_K_M.gguf |
| **Gemma 3 4B (LLM)** | Advanced text | `gemma-3-4b-it-Q4_K_M.gguf` | 2,489,894,016 B (2,374.5 MiB) | Text compatible; large for mobile | https://huggingface.co/unsloth/gemma-3-4b-it-GGUF/resolve/main/gemma-3-4b-it-Q4_K_M.gguf |
| **Gemma 3 4B (Vision mmproj)** | Vision projector | `mmproj-F16.gguf` | 851,251,328 B (811.8 MiB) | Needs `mtmd`/vision engine in app | https://huggingface.co/unsloth/gemma-3-4b-it-GGUF/resolve/main/mmproj-F16.gguf |

## 2. Speech, Audio & Embeddings (need native engine integration)

| Model | Purpose | File | Exact Size | Status in App | Download URL |
|---|---|---|---|---|---|
| **Whisper Tiny** | Offline speech recognition | `ggml-tiny.bin` | 77,691,713 B (74.1 MiB) | Needs `whisper.cpp` engine | https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny.bin |
| **Piper TTS (voice)** | Offline voice responses | `en_US-lessac-medium.onnx` | 63,201,294 B (60.3 MiB) | Needs `piper`/`sherpa-onnx` engine | https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx |
| **Piper TTS (config)** | Voice config JSON | `en_US-lessac-medium.onnx.json` | 4,885 B | Required with `.onnx` voice | https://huggingface.co/rhasspy/piper-voices/resolve/main/en/en_US/lessac/medium/en_US-lessac-medium.onnx.json |
| **MiniLM (GGUF)** | Semantic search & memory | `all-MiniLM-L6-v2-Q4_K_M.gguf` | 20,999,104 B (20.0 MiB) | Needs local embedding pipeline | https://huggingface.co/second-state/All-MiniLM-L6-v2-Embedding-GGUF/resolve/main/all-MiniLM-L6-v2-Q4_K_M.gguf |
| **MiniLM (ONNX alt)** | Semantic search & memory | `model.onnx` | 90,405,214 B (86.2 MiB) | Needs ONNX Runtime pipeline | https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2/resolve/main/onnx/model.onnx |

## 3. Image Generation (need diffusion engine integration)

| Model | Purpose | File | Exact Size | Status in App | Download URL |
|---|---|---|---|---|---|
| **Stable Diffusion 1.5** | Offline image generation | `v1-5-pruned-emaonly.safetensors` | 4,265,146,304 B (4,067.6 MiB) | Needs `stable-diffusion.cpp`/ONNX | https://huggingface.co/stable-diffusion-v1-5/stable-diffusion-v1-5/resolve/main/v1-5-pruned-emaonly.safetensors |
| **LCM DreamShaper v7** | Fast few-step generation | `LCM_Dreamshaper_v7_4k.safetensors` | 3,438,495,296 B (3,279.2 MiB) | Needs diffusion engine (`SimianLuo/LCM_Dreamshaper_v7`) | https://huggingface.co/SimianLuo/LCM_Dreamshaper_v7/resolve/main/LCM_Dreamshaper_v7_4k.safetensors |
| **FLUX.1 Schnell (Q4_K_S GGUF)** | High-quality generation (heavy) | `flux1-schnell-Q4_K_S.gguf` | 6,783,943,712 B (6,469.7 MiB) | Needs desktop/high-RAM GPU + diffusion engine | https://huggingface.co/city96/FLUX.1-schnell-gguf/resolve/main/flux1-schnell-Q4_K_S.gguf |

*(Official `black-forest-labs/FLUX.1-schnell` checkpoint `flux1-schnell.safetensors` is ~23.8 GB and gated on Hugging Face.)*

## How to download & zip using the bundled script

```bash
# Download only text LLMs (~3.3 GiB) and create downloaded-models.zip
python download_and_zip.py --preset llm --zip

# Download all models except FLUX (~14.1 GiB) and zip them
python download_and_zip.py --preset mobile-all --zip

# Download every model including FLUX (~20.4 GiB) and zip them
python download_and_zip.py --preset all --zip
```

Note: `.gguf` and `.safetensors` files are already binary/quantized, so the script uses `ZIP_STORED` (fast packing without wasting CPU trying to recompress weights).
