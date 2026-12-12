#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
toolchain_bin="$repo_root/bin/do-toolchain"
export DO_TOOLCHAIN_LOCK="$repo_root/toolchain/toolchain.lock.json"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/do-stream-writer-producer-parameterized-eight-hop.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT

core_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wat"
wit_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wit"
core_wasm="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wasm"
embedded_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.embedded.wasm"
component_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.component.wasm"

DO_LIB_ROOT="$repo_root/lib" "$repo_root/bin/do" build --p3-async-component \
  --p3-wit-output "$wit_path" \
  "$repo_root/examples/p3-runtime/stream-probe-guest-producer-eighth-forwarding.do" \
  -o "$core_path"

cmp "$wit_path" "$repo_root/examples/p3-runtime/wit/stream-probe-guest-producer-parameterized-six-hop.wit"
for marker in \
  '[writer-endpoint-mode] guest-producer' \
  '[writer-lease-transfer] async-helper' \
  '[writer-producer-index-offset] 52' \
  '[writer-producer-value-offset] 60' \
  '(type $async-run-i64-i32 (func (param i64 i32) (result i32)))' \
  '(func (export "[async-lift]produce") (type $async-run-i64-i32)'; do
  rg -Fq "$marker" "$core_path"
done
for helper in giga_outer_stream mega_outer_stream ultra_outer_stream outer_stream extra_stream entry_stream forward_stream middle_stream inner_stream finish_stream; do
  if rg -Fq "(func (export \"[async-lift]$helper\")" "$core_path"; then
    printf 'parameterized eight-hop helper must not add a helper Component export\n' >&2
    exit 1
  fi
done

if rg -Fq '(ref' "$core_path"; then
  printf 'parameterized eight-hop canonical path must not cross a GC reference\n' >&2
  exit 1
fi

"$toolchain_bin" parse-core "$core_path" -o "$core_wasm"
"$toolchain_bin" embed-component "$wit_path" "$core_wasm" stream-writer-probe -o "$embedded_path"
"$toolchain_bin" new-component "$embedded_path" -o "$component_path"
"$toolchain_bin" validate-component "$component_path"

printf 'parameterized eight-hop forwarding helper producer Component lowering passed\n'
