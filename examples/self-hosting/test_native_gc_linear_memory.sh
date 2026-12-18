#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
SOURCE="$ROOT_DIR/examples/self-hosting/native-core-linear-memory.do"
INVALID_SOURCE="$ROOT_DIR/examples/self-hosting/native-core-linear-memory-invalid.do"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-self-hosting-linear-memory.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

"$DO_BIN" build "$SOURCE" -o "$tmp_dir/native-core-linear-memory.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-core-linear-memory.wat" -o "$tmp_dir/native-core-linear-memory.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-core-linear-memory.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-core-linear-memory.wasm" -o "$tmp_dir/native-core-linear-memory.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/native-core-linear-memory.cwasm" --allow-precompiled

"$DO_BIN" build "$INVALID_SOURCE" -o "$tmp_dir/native-core-linear-memory-invalid.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-core-linear-memory-invalid.wat" -o "$tmp_dir/native-core-linear-memory-invalid.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-core-linear-memory-invalid.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-core-linear-memory-invalid.wasm" -o "$tmp_dir/native-core-linear-memory-invalid.cwasm"
if "$TOOLCHAIN" run-core-gc "$tmp_dir/native-core-linear-memory-invalid.cwasm" --allow-precompiled \
    >"$tmp_dir/invalid.stdout" 2>"$tmp_dir/invalid.stderr"; then
    printf '[FAIL] out-of-bounds Core memory load completed successfully\n' >&2
    exit 1
fi

rg -qi 'out of bounds|memory access|trap' "$tmp_dir/invalid.stderr"
printf '[PASS] Core linear-memory grow/load/store, AOT execution, and bounds trap\n'
