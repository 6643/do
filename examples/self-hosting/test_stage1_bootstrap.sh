#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-stage1-bootstrap.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

workspace="$tmp_dir/workspace"
mkdir -p "$workspace/src/selfhost" "$workspace/lib"
cp "$ROOT_DIR"/src/selfhost/*.do "$workspace/src/selfhost/"
cp "$ROOT_DIR"/src/selfhost/*.do "$workspace/"
cp "$ROOT_DIR/lib/wasi_p1_core.do" "$workspace/lib/"
cp "$ROOT_DIR/examples/self-hosting/helper.do" "$workspace/"
cp "$ROOT_DIR/examples/self-hosting/bootstrap-smoke.do" "$workspace/bootstrap-smoke.do"

"$DO_BIN" build "$ROOT_DIR/src/selfhost/main.do" -o "$tmp_dir/stage0.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/stage0.wat" -o "$tmp_dir/stage0.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/stage0.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/stage0.wasm" -o "$tmp_dir/stage0.cwasm"

"$TOOLCHAIN" run-core-gc "$tmp_dir/stage0.cwasm" --allow-precompiled \
    --dir "$workspace::/workspace" -- main.do stage1.wasm
"$TOOLCHAIN" validate-core "$workspace/stage1.wasm"
"$TOOLCHAIN" compile-core-gc "$workspace/stage1.wasm" -o "$tmp_dir/stage1.cwasm"

"$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled \
    --dir "$workspace::/workspace" -- main.do stage2.wasm
"$TOOLCHAIN" validate-core "$workspace/stage2.wasm"

wasm-tools print "$tmp_dir/stage0.wasm" -o "$tmp_dir/stage0.normalized.wat"
wasm-tools print "$workspace/stage1.wasm" -o "$tmp_dir/stage1.normalized.wat"
wasm-tools print "$workspace/stage2.wasm" -o "$tmp_dir/stage2.normalized.wat"
cmp "$tmp_dir/stage1.normalized.wat" "$tmp_dir/stage2.normalized.wat"
cmp "$tmp_dir/stage0.normalized.wat" "$tmp_dir/stage1.normalized.wat"

printf '%s\n' '[PASS] Stage 1 bootstrap fixed point and Stage 0/Stage 1 canonical equality'
