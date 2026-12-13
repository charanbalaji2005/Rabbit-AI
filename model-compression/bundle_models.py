#!/usr/bin/env python3
"""Puts compressed (quantized GGUF) models inside the Rabbit AI APK.

Downloads each model once into a local cache, checks it is a valid GGUF, records its SHA-256,
copies it to app/android/app/src/main/assets/models/ and writes manifest.json there. The app
reads that manifest, so whatever you bundle here is what users get on install, with no
download afterwards.

Examples (run from the repo root):
    python3 model-compression/bundle_models.py                    # "standard" edition (Qwen2.5 1.5B)
    python3 model-compression/bundle_models.py --edition all      # every model in models.json
    python3 model-compression/bundle_models.py --models qwen2.5-0.5b-instruct-q4km,llama-3.2-1b-instruct-q4km
    python3 model-compression/bundle_models.py --from-file qwen2.5-1.5b-instruct-q4km=out/my-q4_k_m.gguf
    python3 model-compression/bundle_models.py --clear            # remove bundled models

Gated repos (meta-llama) need a Hugging Face token: export HF_TOKEN=hf_...
Only the Python standard library is used.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
import shutil
import sys
import time
import urllib.error
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
REPO = HERE.parent
DEFAULT_ASSETS = REPO / "app" / "android" / "app" / "src" / "main" / "assets" / "models"
DEFAULT_CACHE = HERE / ".cache"

# A single APK can't exceed 4 GB (zip32 limits in older installers start failing near 2 GB).
APK_WARN_BYTES = 1_900 * 1024 * 1024
# Google Play: base module <= 200 MB; bigger assets need an install-time asset pack.
PLAY_BASE_LIMIT = 200 * 1024 * 1024

# models.json fields copied into the app's manifest.json.
ENTRY_KEYS = ("id", "name", "description", "parameters", "quantization", "file", "sourceModel",
              "contextLength", "minRamGb", "license", "licenseUrl", "generation")


def human(n: float) -> str:
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return f"{n:.1f} {unit}" if unit != "B" else f"{int(n)} B"
        n /= 1024
    return f"{n:.1f} GB"


def sha256_of(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(8 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def check_gguf(path: Path) -> None:
    with path.open("rb") as f:
        head = f.read(8)
    if len(head) < 8 or head[:4] != b"GGUF":
        raise SystemExit(f"error: {path} is not a GGUF file (bad magic). Delete it and retry.")
    version = int.from_bytes(head[4:8], "little")
    if version < 2:
        raise SystemExit(f"error: {path} is GGUF v{version}; re-convert it with a current llama.cpp.")


def download(url: str, dest: Path) -> None:
    """Resumable download with a progress line."""
    dest.parent.mkdir(parents=True, exist_ok=True)
    part = dest.with_suffix(dest.suffix + ".part")
    have = part.stat().st_size if part.exists() else 0
    headers = {"User-Agent": "rabbit-ai-bundler/1.0"}
    token = os.environ.get("HF_TOKEN") or os.environ.get("HUGGING_FACE_HUB_TOKEN")
    if token and "huggingface.co" in url:
        headers["Authorization"] = f"Bearer {token}"
    if have:
        headers["Range"] = f"bytes={have}-"
    req = urllib.request.Request(url, headers=headers)
    try:
        resp = urllib.request.urlopen(req, timeout=60)
    except urllib.error.HTTPError as e:
        if e.code == 416 and have:  # already complete
            part.rename(dest)
            return
        hint = " (gated model: accept its license on huggingface.co and set HF_TOKEN)" if e.code in (401, 403) else ""
        raise SystemExit(f"error: download failed with HTTP {e.code} for {url}{hint}")
    except urllib.error.URLError as e:
        raise SystemExit(f"error: can't reach {url}: {e.reason}")

    with resp:
        if have and resp.status != 206:
            have = 0  # server ignored the range; start over
        total = resp.headers.get("Content-Length")
        total = int(total) + have if total else None
        mode = "ab" if have else "wb"
        got = have
        t0 = time.time()
        last = 0.0
        with part.open(mode) as out:
            while True:
                chunk = resp.read(1 << 20)
                if not chunk:
                    break
                out.write(chunk)
                got += len(chunk)
                now = time.time()
                if now - last > 0.5:
                    last = now
                    rate = (got - have) / max(now - t0, 1e-6)
                    pct = f"{got * 100 / total:5.1f}%" if total else ""
                    print(f"\r  {pct} {human(got)}{' / ' + human(total) if total else ''}  {human(rate)}/s   ", end="", flush=True)
        print()
    if total and got != total:
        raise SystemExit(f"error: download incomplete ({got} of {total} bytes). Run again to resume.")
    part.rename(dest)


def link_or_copy(src: Path, dst: Path) -> None:
    if dst.exists():
        dst.unlink()
    try:
        os.link(src, dst)  # no extra disk space when cache and assets share a filesystem
    except OSError:
        shutil.copy2(src, dst)


def main() -> None:
    catalog = json.loads((HERE / "models.json").read_text())
    by_id = {m["id"]: m for m in catalog["models"]}

    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--edition", default="standard", choices=sorted(catalog["editions"]))
    ap.add_argument("--models", help="comma-separated model ids (overrides --edition)")
    ap.add_argument("--from-file", action="append", default=[], metavar="ID=PATH",
                    help="use a local GGUF (e.g. from compress_model.sh) instead of downloading")
    ap.add_argument("--default", help="model the app opens with (default: first selected)")
    ap.add_argument("--assets-dir", type=Path, default=DEFAULT_ASSETS)
    ap.add_argument("--cache-dir", type=Path, default=DEFAULT_CACHE)
    ap.add_argument("--clear", action="store_true", help="remove all bundled models and exit")
    args = ap.parse_args()

    assets: Path = args.assets_dir
    assets.mkdir(parents=True, exist_ok=True)

    if args.clear:
        for f in assets.glob("*.gguf"):
            f.unlink()
        (assets / "manifest.json").write_text(json.dumps({"version": 1, "default": None, "models": []}, indent=2) + "\n")
        print(f"Removed bundled models from {assets}")
        return

    local = {}
    for item in args.from_file:
        mid, _, p = item.partition("=")
        if mid not in by_id or not p:
            raise SystemExit(f"error: --from-file expects ID=PATH with an id from models.json, got {item!r}")
        local[mid] = Path(p).expanduser().resolve()

    ids = [s.strip() for s in args.models.split(",")] if args.models else list(catalog["editions"][args.edition])
    for mid in local:
        if mid not in ids:
            ids.append(mid)
    unknown = [i for i in ids if i not in by_id]
    if unknown:
        raise SystemExit(f"error: unknown model id(s): {', '.join(unknown)}. Known: {', '.join(by_id)}")
    default = args.default or (catalog.get("default") if catalog.get("default") in ids else ids[0])
    if default not in ids:
        raise SystemExit(f"error: --default {default} isn't one of the selected models")
    ids.sort(key=lambda i: i != default)  # default first

    entries = []
    for mid in ids:
        m = by_id[mid]
        print(f"• {m['name']} ({m['quantization']}, ~{m['approxSizeMb']} MB)")
        if mid in local:
            src = local[mid]
            if not src.exists():
                raise SystemExit(f"error: {src} doesn't exist")
        else:
            src = args.cache_dir / m["file"]
            if not src.exists():
                print(f"  downloading {m['url']}")
                download(m["url"], src)
            else:
                print(f"  cached: {src}")
        check_gguf(src)
        print("  hashing…", end="", flush=True)
        sha = sha256_of(src)
        print(f" {sha[:16]}…")
        if m.get("sha256") and m["sha256"].lower() != sha and mid not in local:
            raise SystemExit(f"error: SHA-256 mismatch for {m['file']} (expected {m['sha256']}). Delete {src} and retry.")
        dst = assets / m["file"]
        link_or_copy(src, dst)
        size = dst.stat().st_size
        entry = {k: m[k] for k in ENTRY_KEYS if k in m}
        entry.update({"sizeBytes": size, "sha256": sha, "default": mid == default})
        if m.get("originalSizeMb"):
            entry["originalSizeBytes"] = m["originalSizeMb"] * 1024 * 1024
        entries.append(entry)

    # Drop models that were bundled before but aren't selected now.
    keep = {e["file"] for e in entries}
    for f in assets.glob("*.gguf"):
        if f.name not in keep:
            f.unlink()
            print(f"  removed old {f.name}")

    # Optional models: not in the APK, offered in the app's model picker and downloaded on demand.
    # The app verifies each download against the pinned SHA-256, so it must be filled in.
    for mid in catalog.get("downloadable", []):
        if mid in ids:
            continue  # bundled in this build
        m = by_id[mid]
        if not (m.get("url") and m.get("sha256") and m.get("sizeBytes")):
            raise SystemExit(f"error: downloadable model {mid} needs url, sha256 and sizeBytes in models.json")
        entry = {k: m[k] for k in ENTRY_KEYS if k in m}
        entry.update({"url": m["url"], "sizeBytes": m["sizeBytes"], "sha256": m["sha256"].lower(), "default": False})
        if m.get("originalSizeMb"):
            entry["originalSizeBytes"] = m["originalSizeMb"] * 1024 * 1024
        entries.append(entry)
        print(f"• {m['name']}: download in app ({human(m['sizeBytes'])})")

    manifest = {"version": 1, "default": default, "models": entries}
    (assets / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")

    licenses = ["Bundled model licenses", "======================", ""]
    for e in entries:
        licenses.append(f"{e['name']} ({e['file']}): {e['license']}\n  {e.get('licenseUrl', '')}\n  Source: {e.get('sourceModel', '')}\n")
    (assets / "LICENSES.txt").write_text("\n".join(licenses))

    bundled = [e for e in entries if "url" not in e]
    total = sum(e["sizeBytes"] for e in bundled)
    print(f"\nBundled {len(bundled)} model(s), {human(total)}, into {assets}")
    print(f"Default model: {default}")
    if total > APK_WARN_BYTES:
        print("WARNING: models exceed ~1.9 GB. Some devices refuse to install APKs this large;"
              " consider the 'standard' or 'lite' edition for a single APK.", file=sys.stderr)
    if total > PLAY_BASE_LIMIT:
        print("Note: for Google Play, ship an .aab with these files in an install-time asset pack"
              " (see docs/OFFLINE_AI.md). Sideloaded APKs work as is.")
    print("Next: cd app && flutter build apk --release --target-platform android-arm64")


if __name__ == "__main__":
    main()
