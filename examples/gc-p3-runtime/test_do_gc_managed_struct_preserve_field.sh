#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
toolchain_bin=${DO_TOOLCHAIN_BIN:-$repo_root/bin/do-toolchain}
zig_bin=${ZIG_BIN:-$(command -v zig || true)}
export DO_TOOLCHAIN_LOCK="$repo_root/toolchain/toolchain.lock.json"
if [ -z "$zig_bin" ] || [ ! -x "$zig_bin" ]; then
  printf 'missing zig executable: %s\n' "${zig_bin:-<unset>}" >&2
  exit 1
fi
if [ ! -x "$toolchain_bin" ]; then
  printf 'missing do-toolchain executable: %s\n' "$toolchain_bin" >&2
  exit 1
fi
fixture="$repo_root/examples/gc-p3-runtime/managed-struct-preserve-field.do"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/do-gc-managed-struct-preserve-field.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT


wat_path="$tmp_dir/managed-struct-preserve-field.wat"
DO_LIB_ROOT="$repo_root/lib" "$zig_bin" run "$repo_root/src/build/gc_sync_probe.zig" -- "$fixture" "$wat_path" update
"$toolchain_bin" parse-core "$wat_path" -o "$tmp_dir/managed-struct-preserve-field.wasm"
"$toolchain_bin" compile-core-gc "$wat_path" -o "$tmp_dir/managed-struct-preserve-field.compiled"

result=$("$toolchain_bin" invoke-core-gc "$wat_path" --export probe)
if [ "$result" != "27815" ]; then
  printf 'expected GC managed struct field-preserving update result 27815, got %s\n' "$result" >&2
  exit 1
fi
printf 'Do GC managed struct field-preserving update passed: %s\n' "$result"
