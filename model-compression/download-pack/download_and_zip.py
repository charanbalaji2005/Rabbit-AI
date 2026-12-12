#!/usr/bin/env python3
"""Download Rabbit AI model presets from models_download_list.json and optionally pack them into a .zip."""
from __future__ import annotations

import argparse
import json
import os
import shutil
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

HERE = Path(__file__).resolve().parent


def human(n: float) -> str:
    for u in ("B", "KiB", "MiB", "GiB"):
        if n < 1024 or u == "GiB":
            return f"{n:.1f} {u}" if u != "B" else f"{int(n)} B"
        n /= 1024
    return f"{n:.1f} GiB"


def download_file(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists():
        print(f"  already exists: {dest.name} ({human(dest.stat().st_size)})")
        return
    part = dest.with_suffix(dest.suffix + ".part")
    have = part.stat().st_size if part.exists() else 0
    headers = {"User-Agent": "rabbit-ai-downloader/1.0"}
    token = os.environ.get("HF_TOKEN") or os.environ.get("HUGGING_FACE_HUB_TOKEN")
    if token and "huggingface.co" in url:
        headers["Authorization"] = f"Bearer {token}"
    if have:
        headers["Range"] = f"bytes={have}-"
    req = urllib.request.Request(url, headers=headers)
    try:
        resp = urllib.request.urlopen(req, timeout=60)
    except urllib.error.HTTPError as e:
        if e.code == 416 and have:
            part.rename(dest)
            return
        raise SystemExit(f"HTTP {e.code} downloading {url}")
    with resp:
        if have and resp.status != 206:
            have = 0
        total = resp.headers.get("Content-Length")
        total = int(total) + have if total else None
        got = have
        t0 = time.time()
        last = 0.0
        with part.open("ab" if have else "wb") as out:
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
        raise SystemExit(f"Incomplete download ({got} / {total} bytes). Re-run to resume.")
    part.rename(dest)


def main() -> None:
    catalog = json.loads((HERE / "models_download_list.json").read_text(encoding="utf-8"))
    by_id = {m["id"]: m for m in catalog["models"]}

    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--preset", default="llm", choices=sorted(catalog["presets"]), help="Model preset to download")
    ap.add_argument("--out-dir", type=Path, default=HERE / "downloads", help="Folder to store downloaded files")
    ap.add_argument("--zip", action="store_true", help="Pack downloaded models into a single .zip archive")
    ap.add_argument("--zip-path", type=Path, default=HERE / "downloaded-models.zip", help="Output .zip file path")
    args = ap.parse_args()

    ids = catalog["presets"][args.preset]
    need = sum(by_id[i]["sizeBytes"] for i in ids)
    free = shutil.disk_usage(HERE).free
    print(f"Preset '{args.preset}': {len(ids)} file(s), {human(need)} required, {human(free)} free on disk.")
    if free < need + (512 << 20):
        raise SystemExit(f"Not enough free disk space (need ~{human(need)}, have {human(free)}).")

    downloaded: list[Path] = []
    for mid in ids:
        m = by_id[mid]
        print(f"• {m['name']} ({human(m['sizeBytes'])})")
        dst = args.out_dir / m["file"]
        download_file(m["url"], dst)
        downloaded.append(dst)

    if args.zip:
        if free < need * (2 if args.zip_path.exists() is False else 1):
            print("Warning: creating a zip copy needs roughly as much extra disk space as the models.")
        print(f"Creating {args.zip_path} (ZIP_STORED)...")
        with zipfile.ZipFile(args.zip_path, "w", compression=zipfile.ZIP_STORED, allowZip64=True) as zf:
            zf.write(HERE / "MODELS_TO_DOWNLOAD.md", arcname="MODELS_TO_DOWNLOAD.md")
            zf.write(HERE / "models_download_list.json", arcname="models_download_list.json")
            for p in downloaded:
                zf.write(p, arcname=f"models/{p.name}")
        print(f"Ready: {args.zip_path} ({human(args.zip_path.stat().st_size)})")


if __name__ == "__main__":
    main()
