#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT_DIR"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
SOURCE="$ROOT_DIR/examples/self-hosting/native-build-primitives.do"
IMPORT_SOURCE="$ROOT_DIR/examples/self-hosting/native-build-imports.do"
PARSER_SOURCE="$ROOT_DIR/examples/self-hosting/native-build-parser.do"
INVALID_PARSER_SOURCE="$ROOT_DIR/examples/self-hosting/native-build-parser-invalid.do"
LOOP_NEGATIVE="$ROOT_DIR/examples/self-hosting/native-build-loop-unsupported.do"
RECORD_ARRAY_NEGATIVE="$ROOT_DIR/examples/self-hosting/native-build-record-array-unsupported.do"
RECORD_ARRAY_EXPECTED="$ROOT_DIR/examples/self-hosting/native-build-record-array-unsupported.expect"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-self-hosting-native.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

"$DO_BIN" build "$SOURCE" -o "$tmp_dir/native-primitives.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-primitives.wat" -o "$tmp_dir/native-primitives.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-primitives.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-primitives.wasm" -o "$tmp_dir/native-primitives.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/native-primitives.cwasm" --allow-precompiled

"$DO_BIN" build "$IMPORT_SOURCE" -o "$tmp_dir/native-imports.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-imports.wat" -o "$tmp_dir/native-imports.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-imports.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-imports.wasm" -o "$tmp_dir/native-imports.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/native-imports.cwasm" --allow-precompiled

"$DO_BIN" build "$PARSER_SOURCE" -o "$tmp_dir/native-parser.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-parser.wat" -o "$tmp_dir/native-parser.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-parser.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-parser.wasm" -o "$tmp_dir/native-parser.cwasm"
"$TOOLCHAIN" run-core-gc "$tmp_dir/native-parser.cwasm" --allow-precompiled

"$DO_BIN" build "$INVALID_PARSER_SOURCE" -o "$tmp_dir/native-parser-invalid.wat"
"$TOOLCHAIN" parse-core "$tmp_dir/native-parser-invalid.wat" -o "$tmp_dir/native-parser-invalid.wasm"
"$TOOLCHAIN" validate-core "$tmp_dir/native-parser-invalid.wasm"
"$TOOLCHAIN" compile-core-gc "$tmp_dir/native-parser-invalid.wasm" -o "$tmp_dir/native-parser-invalid.cwasm"
if "$TOOLCHAIN" run-core-gc "$tmp_dir/native-parser-invalid.cwasm" --allow-precompiled \
    >"$tmp_dir/native-parser-invalid.stdout" 2>"$tmp_dir/native-parser-invalid.stderr"; then
    printf '[FAIL] malformed nested delimiter stream completed successfully\n' >&2
    exit 1
fi

if "$DO_BIN" build "$LOOP_NEGATIVE" -o "$tmp_dir/loop-unsupported.wat" \
    >"$tmp_dir/loop.stdout" 2>"$tmp_dir/loop.stderr"; then
    printf '[FAIL] ordinary GC build admitted the nested delimiter parser fixture\n' >&2
    exit 1
fi
rg -Fq 'UnsupportedGcSyncExpression' "$tmp_dir/loop.stderr"

if "$DO_BIN" build "$RECORD_ARRAY_NEGATIVE" -o "$tmp_dir/record-array-unsupported.wat" \
    >"$tmp_dir/record-array.stdout" 2>"$tmp_dir/record-array.stderr"; then
    printf '[FAIL] ordinary GC build admitted a record array token representation\n' >&2
    exit 1
fi
rg -Fq "$(<"$RECORD_ARRAY_EXPECTED")" "$tmp_dir/record-array.stderr"

printf '[PASS] Native do build SoA/import/flat-parser AOT and nested-parser/record boundaries\n'
