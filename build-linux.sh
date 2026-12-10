#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")"
export JOBS="${JOBS:-$(nproc)}"
build_dir="${1:-build-linux}"

bash download-deps.sh
cmake -S . -B "$build_dir" -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build "$build_dir" --target FastPlay --parallel "$JOBS"
