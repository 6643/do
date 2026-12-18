#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
NODE_BIN="${NODE_BIN:-node}"
SOURCE="$ROOT_DIR/examples/self-hosting/compiler-primitives.do"
EXPECTED="$ROOT_DIR/examples/self-hosting/compiler-primitives.expected.txt"
NEGATIVE_SOURCE="$ROOT_DIR/examples/self-hosting/compiler-primitives-wasi-preview1-unsupported.do"
NEGATIVE_EXPECTED="$ROOT_DIR/examples/self-hosting/compiler-primitives-wasi-preview1-unsupported.expect"
GC_UNSUPPORTED_EXPECTED="$ROOT_DIR/examples/self-hosting/compiler-primitives-gc-unsupported.expect"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-compiler-primitives.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

expect_compile_failure() {
    local case_name="$1"
    local expected_file="$2"
    shift 2

    if "$@" >"$tmp_dir/$case_name.stdout" 2>"$tmp_dir/$case_name.stderr"; then
        printf '[FAIL] unsupported compiler case succeeded: %s\n' "$case_name" >&2
        return 1
    fi

    while IFS= read -r expected_line; do
        [[ -z "$expected_line" ]] && continue
        rg -Fq "$expected_line" "$tmp_dir/$case_name.stderr"
    done <"$expected_file"
}

compiled_wat="$tmp_dir/compiler-primitives.wat"
core_wasm="$tmp_dir/compiler-primitives.wasm"
aot_module="$tmp_dir/compiler-primitives.cwasm"
"$DO_BIN" test "$SOURCE" --compiled -o "$compiled_wat" >"$tmp_dir/compile.stdout" 2>"$tmp_dir/compile.stderr"
"$TOOLCHAIN" parse-core "$compiled_wat" -o "$core_wasm"
"$TOOLCHAIN" validate-core "$core_wasm"
"$NODE_BIN" "$ROOT_DIR/src/build/test/run_compiled_test_case.mjs" \
    "$core_wasm" "$compiled_wat" >"$tmp_dir/test-output.txt"
cmp "$EXPECTED" "$tmp_dir/test-output.txt"

"$TOOLCHAIN" compile-core-gc "$core_wasm" -o "$aot_module"
"$TOOLCHAIN" run-core-gc "$aot_module" --allow-precompiled

expect_compile_failure "wasi-preview1-import" "$NEGATIVE_EXPECTED" \
    "$DO_BIN" build "$NEGATIVE_SOURCE" -o "$tmp_dir/wasi-preview1-unsupported.wat"
expect_compile_failure "record-array" "$GC_UNSUPPORTED_EXPECTED" \
    "$DO_BIN" test "$ROOT_DIR/examples/self-hosting/compiler-primitives-record-array-unsupported.do" \
    --compiled -o "$tmp_dir/record-array-unsupported.wat"
expect_compile_failure "dynamic-array-parser" "$GC_UNSUPPORTED_EXPECTED" \
    "$DO_BIN" test "$ROOT_DIR/examples/self-hosting/compiler-primitives-dynamic-parser-unsupported.do" \
    --compiled -o "$tmp_dir/dynamic-array-parser-unsupported.wat"
expect_compile_failure "standard-list" "$GC_UNSUPPORTED_EXPECTED" \
    "$DO_BIN" test "$ROOT_DIR/src/build/test/ok/114_list_common_ops.do" \
    --compiled -o "$tmp_dir/standard-list-unsupported.wat"
expect_compile_failure "standard-byte-concat" "$GC_UNSUPPORTED_EXPECTED" \
    "$DO_BIN" test "$ROOT_DIR/src/build/test/ok/174_bytes_text_concat_helpers.do" \
    --compiled -o "$tmp_dir/standard-byte-concat-unsupported.wat"

printf '[PASS] Do compiler primitives and WASI Preview 1 admission probes\n'
