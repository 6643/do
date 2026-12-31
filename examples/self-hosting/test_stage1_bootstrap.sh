#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DO_BIN="${DO_BIN:-$ROOT_DIR/bin/do}"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-stage1-bootstrap.XXXXXX")"
cleanup_tmp_dir() {
    if [[ "${KEEP_STAGE1_ARTIFACTS:-0}" == "1" ]]; then
        printf 'preserved Stage 1 artifacts at %s\n' "$tmp_dir" >&2
        return
    fi
    rm -rf -- "$tmp_dir"
}
trap cleanup_tmp_dir EXIT

workspace="$tmp_dir/workspace"
mkdir -p "$workspace/lib"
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

"$TOOLCHAIN" print-core "$tmp_dir/stage0.wasm" -o "$tmp_dir/stage0.normalized.wat"
"$TOOLCHAIN" print-core "$workspace/stage1.wasm" -o "$tmp_dir/stage1.normalized.wat"
"$TOOLCHAIN" print-core "$workspace/stage2.wasm" -o "$tmp_dir/stage2.normalized.wat"
cmp "$tmp_dir/stage1.normalized.wat" "$tmp_dir/stage2.normalized.wat"
cmp "$tmp_dir/stage0.normalized.wat" "$tmp_dir/stage1.normalized.wat"

"$TOOLCHAIN" compile-core-gc "$workspace/stage2.wasm" -o "$tmp_dir/stage2.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/stage2.cwasm" --allow-precompiled \
    --dir "$workspace::/workspace" -- bootstrap-smoke.do smoke.wasm
"$TOOLCHAIN" validate-core "$workspace/smoke.wasm"
"$TOOLCHAIN" print-core "$workspace/smoke.wasm" -o "$tmp_dir/smoke.normalized.wat"
cmp "$tmp_dir/smoke.normalized.wat" "$ROOT_DIR/examples/self-hosting/bootstrap-smoke.expected.normalized.wat"
"$TOOLCHAIN" compile-core-gc "$workspace/smoke.wasm" -o "$tmp_dir/smoke.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/smoke.cwasm" --allow-precompiled > "$tmp_dir/smoke.stdout"
test ! -s "$tmp_dir/smoke.stdout"

printf '%s\n' 'start( {' > "$workspace/invalid.do"
if "$TOOLCHAIN" run-core-gc "$tmp_dir/stage2.cwasm" --allow-precompiled \
    --dir "$workspace::/workspace" -- invalid.do invalid.wasm; then
    printf '%s\n' 'Stage 2 accepted invalid source' >&2
    exit 1
fi
test ! -e "$workspace/invalid.wasm"

printf '%s\n' '[PASS] Stage 1 bootstrap fixed point, canonical equality, and Stage 2 smoke'
