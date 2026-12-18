#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
FIXTURE="$ROOT_DIR/examples/self-hosting/aot-wasi-workspace.wat"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-self-hosting-wasi.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

workspace="$tmp_dir/compiler workspace"
mkdir -p "$workspace"
printf 'wasm gc self-hosting input\n' >"$workspace/input.txt"
printf 'outside workspace secret\n' >"$tmp_dir/private.txt"
printf 'wasm gc self-hosting input\n' >"$tmp_dir/expected.txt"

core_wasm="$tmp_dir/aot-wasi-workspace.wasm"
aot_module="$tmp_dir/aot-wasi-workspace.cwasm"
"$TOOLCHAIN" parse-core "$FIXTURE" -o "$core_wasm"
"$TOOLCHAIN" validate-core "$core_wasm"
"$TOOLCHAIN" compile-core-gc "$core_wasm" -o "$aot_module"
"$TOOLCHAIN" run-core-gc "$aot_module" --allow-precompiled \
    --dir "$workspace::/workspace" -- source.do result.wat \
    >"$tmp_dir/stdout.txt"

cmp "$tmp_dir/expected.txt" "$tmp_dir/stdout.txt"
cmp "$tmp_dir/expected.txt" "$workspace/output.txt"

rm -- "$workspace/input.txt" "$workspace/output.txt"
ln -s "$tmp_dir/private.txt" "$workspace/input.txt"
if "$TOOLCHAIN" run-core-gc "$aot_module" --allow-precompiled \
    --dir "$workspace::/workspace" -- source.do result.wat \
    >"$tmp_dir/outside.stdout" 2>"$tmp_dir/outside.stderr"; then
    printf '[FAIL] preopened workspace allowed a symlink to read outside its root\n' >&2
    exit 1
fi

printf '[PASS] Wasmtime AOT WASI workspace read/write and boundary gate\n'
