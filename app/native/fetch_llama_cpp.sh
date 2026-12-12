#!/usr/bin/env bash
# Downloads the pinned llama.cpp source into app/native/llama.cpp so Android builds don't
# need network access. Run once from anywhere:  bash app/native/fetch_llama_cpp.sh
set -euo pipefail

TAG="${LLAMA_CPP_TAG:-b13085}"   # keep in sync with android/app/src/main/cpp/CMakeLists.txt
DIR="$(cd "$(dirname "$0")" && pwd)/llama.cpp"

if [ -d "$DIR/.git" ]; then
  current="$(git -C "$DIR" describe --tags --exact-match 2>/dev/null || true)"
  if [ "$current" = "$TAG" ]; then
    echo "llama.cpp $TAG already present at $DIR"
    exit 0
  fi
  echo "Replacing llama.cpp ${current:-unknown} with $TAG"
  rm -rf "$DIR"
fi

git clone --depth 1 --branch "$TAG" https://github.com/ggml-org/llama.cpp.git "$DIR"
echo "llama.cpp $TAG ready at $DIR"
