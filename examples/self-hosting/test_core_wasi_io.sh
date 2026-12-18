#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
SOURCE="$ROOT_DIR/examples/self-hosting/native-core-wasi-io.do"
EXPECTED="$ROOT_DIR/examples/self-hosting/native-core-wasi-io.expected.txt"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-self-hosting-wasi-io.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

workspace="$tmp_dir/compiler workspace"
mkdir -p "$workspace"
printf 'input with spaces\000and embedded nul\n' >"$workspace/input source.do"
printf 'outside workspace secret\n' >"$tmp_dir/private.txt"

wat="$tmp_dir/native-core-wasi-io.wat"
wasm="$tmp_dir/native-core-wasi-io.wasm"
aot="$tmp_dir/native-core-wasi-io.cwasm"
"$DO_BIN" build "$SOURCE" -o "$wat"
"$TOOLCHAIN" parse-core "$wat" -o "$wasm"
"$TOOLCHAIN" validate-core "$wasm"
"$TOOLCHAIN" compile-core-gc "$wasm" -o "$aot"

progress_wat="$tmp_dir/native-core-wasi-write-progress.wat"
progress_wasm="$tmp_dir/native-core-wasi-write-progress.wasm"
progress_aot="$tmp_dir/native-core-wasi-write-progress.cwasm"
"$DO_BIN" build "$ROOT_DIR/examples/self-hosting/native-core-wasi-write-progress.do" -o "$progress_wat"
"$TOOLCHAIN" parse-core "$progress_wat" -o "$progress_wasm"
"$TOOLCHAIN" validate-core "$progress_wasm"
"$TOOLCHAIN" compile-core-gc "$progress_wasm" -o "$progress_aot"
"$TOOLCHAIN" run-core-gc "$progress_aot" --allow-precompiled

unreachable_wat="$tmp_dir/core-wasi-unreachable-import.wat"
"$DO_BIN" build "$ROOT_DIR/src/build/test/compile_ok/831_core_wasi_unreachable_import.do" -o "$unreachable_wat"
if rg -Fq '(import "wasi_snapshot_preview1" "fd_write"' "$unreachable_wat"; then
    printf '[FAIL] unreachable local module forced a Core WASI import\n' >&2
    exit 1
fi

run_from_workspace() {
    local cwd="$1"
    shift
    (cd "$cwd" && "$TOOLCHAIN" run-core-gc "$aot" --allow-precompiled \
        --dir "$workspace::/workspace" -- "$@")
}

run_from_workspace "$ROOT_DIR" "input source.do" "output result.wat" >"$tmp_dir/repo.stdout"
cmp "$workspace/input source.do" "$tmp_dir/repo.stdout"
cmp "$workspace/input source.do" "$workspace/output result.wat"

if run_from_workspace "$ROOT_DIR" "input source.do" >"$tmp_dir/few-args.stdout" 2>"$tmp_dir/few-args.stderr"; then
    printf '[FAIL] command accepted too few guest arguments\n' >&2
    exit 1
fi
if run_from_workspace "$ROOT_DIR" "input source.do" "extra output.wat" "unexpected.do" \
    >"$tmp_dir/extra-args.stdout" 2>"$tmp_dir/extra-args.stderr"; then
    printf '[FAIL] command accepted too many guest arguments\n' >&2
    exit 1
fi

empty="$workspace/empty source.do"
: >"$empty"
run_from_workspace "$ROOT_DIR" "empty source.do" "empty result.wat" >"$tmp_dir/empty.stdout"
test ! -s "$tmp_dir/empty.stdout"
test ! -s "$workspace/empty result.wat"

large="$workspace/large source.do"
dd if=/dev/zero of="$large" bs=4096 count=3 status=none
printf 'tail' >>"$large"
run_from_workspace "$ROOT_DIR" "large source.do" "large result.wat" >"$tmp_dir/large.stdout"
cmp "$large" "$tmp_dir/large.stdout"
cmp "$large" "$workspace/large result.wat"

if run_from_workspace "$ROOT_DIR" "missing source.do" "missing output.wat" \
    >"$tmp_dir/missing.stdout" 2>"$tmp_dir/missing.stderr"; then
    printf '[FAIL] missing input path completed successfully\n' >&2
    exit 1
fi

ln -s "$tmp_dir/private.txt" "$workspace/outside-link.do"
if run_from_workspace "$ROOT_DIR" "outside-link.do" "outside output.wat" \
    >"$tmp_dir/outside.stdout" 2>"$tmp_dir/outside.stderr"; then
    printf '[FAIL] preopened workspace allowed reading an outside symlink\n' >&2
    exit 1
fi

unrelated_cwd="$tmp_dir/unrelated cwd"
mkdir -p "$unrelated_cwd"
run_from_workspace "$unrelated_cwd" "input source.do" "external cwd output.wat" >"$tmp_dir/external.stdout"
cmp "$workspace/input source.do" "$tmp_dir/external.stdout"
cmp "$workspace/input source.do" "$workspace/external cwd output.wat"

printf '%s\n' '[PASS] Core WASI Preview 1 AOT workspace read/write, arguments, and boundary gate' >"$tmp_dir/result.txt"
cmp "$EXPECTED" "$tmp_dir/result.txt"
cat "$tmp_dir/result.txt"
