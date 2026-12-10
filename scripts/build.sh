#!/bin/bash
# Build llama.cpp v1.0.0 with the ggml-tesla backend from this repository's patch series.
#
#   scripts/build.sh [WORK_DIR]          (default: ./work)
#
# Needs git, cmake, ninja (or make), a C/C++ compiler, python3 and the nvcc65 wrapper from scripts/setup-cuda65.sh
# (CUDA 6.5 is only used to compile the kernels to PTX; the binaries load them through the NVIDIA 340 driver).
# Result: WORK_DIR/build/bin (llama-cli, llama-server, llama-bench, test-backend-ops ...) and WORK_DIR/ptx.
# CPU flags: the defaults below target the generic x86-64 baseline; set CPU_FLAGS (for example "-march=native") to
# change them.
set -euo pipefail
export LC_ALL=C
HERE=$(cd "$(dirname "$0")/.." && pwd -P)
WORK=${1:-$PWD/work}
CPU_FLAGS=${CPU_FLAGS:-}
command -v nvcc65 > /dev/null || { echo "nvcc65 not found: run scripts/setup-cuda65.sh first"; exit 1; }
[ -e "$WORK" ] && { echo "refusing: $WORK exists (use a new directory)"; exit 1; }

python3 "$HERE/scripts/check_series.py" --verify-only
read -r BASE TREE < <(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["base_commit"], m["tree"])' \
    "$HERE/patches/MANIFEST.json")

mkdir -p "$WORK/ptx"
git clone --quiet --no-checkout https://github.com/ggml-org/llama.cpp.git "$WORK/src"
git -C "$WORK/src" -c core.autocrlf=false checkout --quiet --detach "$BASE"
git -C "$WORK/src" -c user.name=build -c user.email=build@localhost -c core.autocrlf=false \
    am --quiet --no-3way "$HERE"/patches/*.patch
[ "$(git -C "$WORK/src" rev-parse 'HEAD^{tree}')" = "$TREE" ] || { echo "tree mismatch after applying the series"; exit 1; }

(cd "$WORK/src" && bash ggml/src/ggml-tesla/build-device.sh "$WORK/ptx")
cmake -S "$WORK/src" -B "$WORK/build" -G Ninja -DCMAKE_BUILD_TYPE=Release -DGGML_NATIVE=OFF \
    -DGGML_SSE42=OFF -DGGML_AVX=OFF -DGGML_AVX2=OFF -DGGML_FMA=OFF -DGGML_F16C=OFF -DGGML_BMI2=OFF \
    ${CPU_FLAGS:+-DCMAKE_C_FLAGS="$CPU_FLAGS" -DCMAKE_CXX_FLAGS="$CPU_FLAGS"} \
    -DLLAMA_CURL=OFF -DLLAMA_BUILD_TESTS=ON -DGGML_TESLA=ON -DGGML_TESLA_PTX_DIR="$WORK/ptx"
cmake --build "$WORK/build" -j "$(nproc)"
echo "built: $WORK/build/bin (tree $TREE)"
