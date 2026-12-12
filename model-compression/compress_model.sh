#!/usr/bin/env bash
# Compresses a Hugging Face model into a mobile-ready quantized GGUF with llama.cpp.
#
#   bash model-compression/compress_model.sh <hf-model-dir> <output-name> [QUANT] [calibration.txt]
#
#   <hf-model-dir>   local folder with config.json + *.safetensors (e.g. from
#                    `huggingface-cli download Qwen/Qwen2.5-1.5B-Instruct --local-dir hf/qwen1.5b`)
#   QUANT            Q4_K_M (default, best size/quality for phones), Q5_K_M, Q8_0, Q3_K_M, Q2_K, IQ4_NL...
#   calibration.txt  optional text for an importance matrix; strongly recommended below 4 bits
#
# Output in model-compression/out/: <name>-f16.gguf, <name>-<quant>.gguf and a size report.
# Then bundle it:  python3 model-compression/bundle_models.py --from-file <id>=model-compression/out/<name>-<quant>.gguf
set -euo pipefail

HF_DIR="${1:?usage: compress_model.sh <hf-model-dir> <output-name> [QUANT] [calibration.txt]}"
NAME="${2:?output name required}"
QUANT="${3:-Q4_K_M}"
CALIB="${4:-}"

HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(dirname "$HERE")"
LLAMA="${LLAMA_CPP_DIR:-$REPO/app/native/llama.cpp}"
OUT="$HERE/out"
BUILD="$HERE/.build-llama"
mkdir -p "$OUT"

[ -f "$LLAMA/CMakeLists.txt" ] || bash "$REPO/app/native/fetch_llama_cpp.sh"

echo "==> Building llama.cpp tools (once)"
cmake -S "$LLAMA" -B "$BUILD" -DCMAKE_BUILD_TYPE=Release -DLLAMA_BUILD_TESTS=OFF -DLLAMA_BUILD_EXAMPLES=OFF \
      -DLLAMA_BUILD_SERVER=OFF -DLLAMA_OPENSSL=OFF > /dev/null
cmake --build "$BUILD" -j --target llama-quantize llama-imatrix llama-bench > /dev/null
BIN="$BUILD/bin"

F16="$OUT/$NAME-f16.gguf"
Q="$OUT/$NAME-${QUANT}.gguf"

if [ ! -f "$F16" ]; then
  echo "==> Converting $HF_DIR to GGUF (F16)"
  python3 -m pip install --quiet -r "$LLAMA/requirements/requirements-convert_hf_to_gguf.txt"
  python3 "$LLAMA/convert_hf_to_gguf.py" "$HF_DIR" --outtype f16 --outfile "$F16"
fi

IMATRIX_ARGS=()
if [ -n "$CALIB" ]; then
  IMAT="$OUT/$NAME.imatrix"
  if [ ! -f "$IMAT" ]; then
    echo "==> Computing importance matrix from $CALIB"
    "$BIN/llama-imatrix" -m "$F16" -f "$CALIB" -o "$IMAT" -c 512 --chunks 128
  fi
  IMATRIX_ARGS=(--imatrix "$IMAT")
fi

echo "==> Quantizing to $QUANT"
"$BIN/llama-quantize" "${IMATRIX_ARGS[@]}" "$F16" "$Q" "$QUANT"

size() { stat -c %s "$1" 2>/dev/null || stat -f %z "$1"; }
S16=$(size "$F16"); SQ=$(size "$Q")
REPORT="$OUT/$NAME-${QUANT}.report.txt"
{
  echo "model:        $NAME"
  echo "quantization: $QUANT"
  echo "f16 size:     $((S16 / 1048576)) MB"
  echo "$QUANT size:  $((SQ / 1048576)) MB"
  awk -v a="$S16" -v b="$SQ" 'BEGIN { printf "compression:  %.2fx smaller (%.1f%% of F16)\n", a / b, 100 * b / a }'
  echo "sha256:       $(sha256sum "$Q" 2>/dev/null | cut -d' ' -f1 || shasum -a 256 "$Q" | cut -d' ' -f1)"
  echo
  echo "Desktop speed (llama-bench, CPU; phones are slower, measure there with the app's stats):"
  "$BIN/llama-bench" -m "$F16" -m "$Q" -p 128 -n 32 -r 2 2>/dev/null || echo "(llama-bench failed)"
} | tee "$REPORT"
echo "==> Done: $Q"
