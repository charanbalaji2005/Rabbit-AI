#!/usr/bin/env bash
# Downloads the pinned stable-diffusion.cpp source (with its ggml submodule) into
# app/native/stable-diffusion.cpp. Without it the APK builds without the on-device image engine.
# Run once from anywhere:  bash app/native/fetch_stable_diffusion_cpp.sh
set -euo pipefail

COMMIT="${SD_CPP_COMMIT:-da52b0f2ccd6310d0466acc3add1402bdde4d3ed}"
DIR="$(cd "$(dirname "$0")" && pwd)/stable-diffusion.cpp"

if [ -d "$DIR/.git" ] && [ "$(git -C "$DIR" rev-parse HEAD)" = "$COMMIT" ]; then
  echo "stable-diffusion.cpp $COMMIT already present at $DIR"
  exit 0
fi
rm -rf "$DIR"
git clone https://github.com/leejet/stable-diffusion.cpp.git "$DIR"
git -C "$DIR" checkout "$COMMIT"
git -C "$DIR" submodule update --init --depth 1 ggml
echo "stable-diffusion.cpp $COMMIT ready at $DIR"
