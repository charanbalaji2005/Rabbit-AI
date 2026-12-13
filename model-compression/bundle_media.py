#!/usr/bin/env python3
"""Puts the offline image, voice and memory models inside the Rabbit AI APK.

Copies into app/android/app/src/main/assets/models/:
    image/   SDXS-512 DreamShaper (one-step distilled SD 1.5), GGUF for stable-diffusion.cpp,
             plus config.json with the steps/guidance/size the model needs
    voice/asr/  Whisper Tiny (int8 ONNX, sherpa-onnx): speech to text
    voice/tts/  Piper en_US lessac medium (VITS ONNX + espeak-ng data): text to speech
    embed/   all-MiniLM-L6-v2 GGUF: sentence embeddings for long-chat memory

The app unpacks each folder to its private storage on first use. Chat models are handled by
bundle_models.py; run both before `flutter build apk`.

Example (run from the repo root):
    python model-compression/bundle_media.py \\
        --sd model-compression/.cache/media/sdxs-512-q4_0.gguf \\
        --minilm model-compression/download-pack/downloads/all-MiniLM-L6-v2-Q4_K_M.gguf

Making the image GGUF (stable-diffusion.cpp's CLI; https://huggingface.co/akleine/sdxs-512):
    sd-cli -M convert -m sdxs.safetensors -o sdxs-512-q4_0.gguf --type q4_0
Full SD 1.5 doesn't fit: stable-diffusion.cpp can't quantize its 3x3 conv weights, so even
"q4_0" is ~1.5 GB at f16 and the APK would pass GitHub's 2 GiB release-asset limit.
For SD 1.5 itself pass --sd-steps 16 --sd-cfg 7

Voice models (sherpa-onnx releases), unpacked into model-compression/.cache/voice/:
    asr: https://github.com/k2-fsa/sherpa-onnx/releases/download/asr-models/sherpa-onnx-whisper-tiny.tar.bz2
    tts: https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/vits-piper-en_US-lessac-medium.tar.bz2
"""
from __future__ import annotations

import argparse
import json
import os
import shutil
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
ASSETS = REPO / "app" / "android" / "app" / "src" / "main" / "assets" / "models"
VOICE = HERE / ".cache" / "voice"

ASR_DIR = VOICE / "asr" / "sherpa-onnx-whisper-tiny"
ASR_FILES = ("tiny-encoder.int8.onnx", "tiny-decoder.int8.onnx", "tiny-tokens.txt")
TTS_DIR = VOICE / "tts" / "vits-piper-en_US-lessac-medium"
TTS_FILES = ("en_US-lessac-medium.onnx", "tokens.txt", "espeak-ng-data", "MODEL_CARD")

LICENSES = """Bundled image, voice and memory models
======================================

SDXS-512 DreamShaper (image/): CreativeML OpenRAIL++-M (IDKiro/sdxs-512-dreamshaper,
  single-file checkpoint akleine/sdxs-512), distilled from Stable Diffusion 1.5
  https://huggingface.co/IDKiro/sdxs-512-dreamshaper
  Converted to GGUF with stable-diffusion.cpp (MIT). The license's use restrictions apply.

Whisper Tiny (voice/asr/): MIT, OpenAI
  https://github.com/openai/whisper/blob/main/LICENSE
  ONNX export from sherpa-onnx (Apache-2.0).

Piper voice en_US lessac medium (voice/tts/): Piper (MIT); voice trained on the Lessac
  Blizzard 2013 dataset, see voice/tts/MODEL_CARD and
  https://www.cstr.ed.ac.uk/projects/blizzard/2013/lessac_blizzard2013/license.html
  espeak-ng-data: GPL-3.0, https://github.com/espeak-ng/espeak-ng

all-MiniLM-L6-v2 (embed/): Apache-2.0
  https://huggingface.co/sentence-transformers/all-MiniLM-L6-v2
"""


def human(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{int(n)} B"
        n /= 1024
    return f"{n:.1f} GB"


def size_of(p: Path) -> int:
    return p.stat().st_size if p.is_file() else sum(f.stat().st_size for f in p.rglob("*") if f.is_file())


def put(src: Path, dst: Path) -> None:
    if not src.exists():
        raise SystemExit(f"error: {src} doesn't exist")
    dst.parent.mkdir(parents=True, exist_ok=True)
    if src.is_dir():
        shutil.copytree(src, dst)
    else:
        try:
            os.link(src, dst)  # no extra disk space when source and assets share a filesystem
        except OSError:
            shutil.copyfile(src, dst)


def check_gguf(p: Path) -> None:
    with p.open("rb") as f:
        if f.read(4) != b"GGUF":
            raise SystemExit(f"error: {p} is not a GGUF file")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--sd", type=Path, help="Stable Diffusion GGUF for stable-diffusion.cpp")
    ap.add_argument("--sd-steps", type=int, default=1, help="sampling steps (SDXS: 1)")
    ap.add_argument("--sd-cfg", type=float, default=1.0, help="guidance scale (SDXS: 1)")
    ap.add_argument("--sd-size", type=int, default=512, help="image size in pixels")
    ap.add_argument("--sd-name", default="SDXS-512 DreamShaper")
    ap.add_argument("--minilm", type=Path, help="all-MiniLM-L6-v2 GGUF")
    ap.add_argument("--no-voice", action="store_true", help="leave the voice models out")
    ap.add_argument("--clear", action="store_true", help="remove the image, voice and memory models and exit")
    args = ap.parse_args()

    for sub in ("image", "voice", "embed"):
        shutil.rmtree(ASSETS / sub, ignore_errors=True)
    (ASSETS / "MEDIA_LICENSES.txt").unlink(missing_ok=True)
    if args.clear:
        print(f"Removed image, voice and memory models from {ASSETS}")
        return

    if args.sd:
        check_gguf(args.sd)
        put(args.sd, ASSETS / "image" / args.sd.name)
        config = {"name": args.sd_name, "steps": args.sd_steps, "cfg": args.sd_cfg, "size": args.sd_size}
        (ASSETS / "image" / "config.json").write_text(json.dumps(config, indent=2) + "\n")
        print(f"• Image: {args.sd.name} ({human(size_of(args.sd))})")
    if args.minilm:
        check_gguf(args.minilm)
        put(args.minilm, ASSETS / "embed" / args.minilm.name)
        print(f"• Memory: {args.minilm.name} ({human(size_of(args.minilm))})")
    if not args.no_voice:
        for name in ASR_FILES:
            put(ASR_DIR / name, ASSETS / "voice" / "asr" / name)
        for name in TTS_FILES:
            put(TTS_DIR / name, ASSETS / "voice" / "tts" / name)
        print(f"• Speech to text: Whisper Tiny ({human(size_of(ASSETS / 'voice' / 'asr'))})")
        print(f"• Text to speech: Piper lessac ({human(size_of(ASSETS / 'voice' / 'tts'))})")

    (ASSETS / "MEDIA_LICENSES.txt").write_text(LICENSES)
    total = sum(size_of(ASSETS / s) for s in ("image", "voice", "embed") if (ASSETS / s).exists())
    print(f"\nBundled {human(total)} of image/voice/memory models into {ASSETS}")


if __name__ == "__main__":
    main()
