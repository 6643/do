#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
toolchain_bin="$repo_root/bin/do-toolchain"
export DO_TOOLCHAIN_LOCK="$repo_root/toolchain/toolchain.lock.json"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/do-record-resource-stream-nested-deep-lowering.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT

core_wat="$tmp_dir/record-resource-stream-nested-deep.wat"
core_wasm="$tmp_dir/record-resource-stream-nested-deep.wasm"
wit="$tmp_dir/record-resource-stream-nested-deep.wit"
embedded="$tmp_dir/record-resource-stream-nested-deep.embedded.wasm"
component="$tmp_dir/record-resource-stream-nested-deep.component.wasm"

DO_LIB_ROOT="$repo_root/lib" "$repo_root/bin/do" build \
  "$repo_root/examples/p3-runtime/record-resource-stream-nested-deep-probe-component.do" \
  --p3-async-component --p3-wit-output "$wit" -o "$core_wat"

cmp "$wit" "$repo_root/examples/p3-runtime/wit/record-resource-stream-nested-deep-probe.wit"
for marker in \
  '[record-stream-plan]' \
  '[record-resource-field-ticket]' \
  '[record-resource-release-ticket]' \
  '[resource-drop]ticket' \
  'call $release-record' \
  '"do:record-resource-stream-nested-deep/source@0.1.0" "read-via-stream"' \
  '"do:record-resource-stream-nested-deep/source@0.1.0" "[resource-drop]ticket"' \
  '"[async-lower][stream-read-0]read-via-stream"' \
  '"[async-lower][future-read-1]read-via-stream"'; do
  rg -Fq "$marker" "$core_wat"
done

drop_import_count=$(rg -F -c '(import "do:record-resource-stream-nested-deep/source@0.1.0" "[resource-drop]ticket"' "$core_wat")
decode_count=$(rg -F -c ';; nested owned resource field ticket' "$core_wat")
release_count=$(rg -F -c ';; [record-resource-release-ticket]' "$core_wat")
test "$drop_import_count" -eq 1
test "$decode_count" -eq 1
test "$release_count" -eq 1
rg -Fq 'i32.const 68' "$core_wat"
rg -Fq 'i32.const 72' "$core_wat"

"$toolchain_bin" parse-core "$core_wat" -o "$core_wasm"
"$toolchain_bin" embed-component "$wit" "$core_wasm" \
  record-resource-stream-nested-deep -o "$embedded"
"$toolchain_bin" new-component "$embedded" -o "$component"
"$toolchain_bin" validate-component "$component"

printf 'generic 64-wrapper nested-resource record-stream lowering passed\n'
