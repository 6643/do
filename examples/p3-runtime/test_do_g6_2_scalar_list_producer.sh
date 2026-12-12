#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
toolchain_bin="$repo_root/bin/do-toolchain"
export DO_TOOLCHAIN_LOCK="$repo_root/toolchain/toolchain.lock.json"
do_bin=${DO_BIN:-"$repo_root/bin/do"}
source="$repo_root/examples/p3-runtime/g6-2-scalar-list-producer.do"
probe_wit="$repo_root/examples/p3-runtime/wit/g6-2-scalar-list-producer.wit"
tmp_root=${TMPDIR:-"$repo_root/.tmp/do-tmp"}
mkdir -p "$tmp_root"
tmp_dir=$(mktemp -d "$tmp_root/do-g6-2-scalar-list-producer.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT

core_wat="$tmp_dir/scalar-list-producer.wat"
wit="$tmp_dir/scalar-list-producer.wit"
core_wasm="$tmp_dir/scalar-list-producer.core.wasm"
embedded="$tmp_dir/scalar-list-producer.embedded.wasm"
component="$tmp_dir/scalar-list-producer.component.wasm"

test -x "$do_bin"
test -f "$source"
test -f "$probe_wit"
DO_LIB_ROOT="$repo_root/lib" "$do_bin" build "$source" \
  --p3-async-component --p3-wit-output "$wit" -o "$core_wat"

test -s "$core_wat"
test -s "$wit"

rg -Fq 'package do:g6-2-scalar-list-producer@0.1.0;' "$wit"
rg -Fq 'consume-via-stream: async func(data: stream<list<u32>>) -> result<_, error-code>;' "$wit"
rg -Fq 'world scalar-list-producer' "$wit"
rg -Fq 'export produce: async func(count: u32) -> result<_, error-code>;' "$wit"
if rg -q 'do:g6-2-(c-min|batched|dynamic)-|own<|borrow<|ref<|resource|pointer|reference' "$wit"; then
  printf 'scalar-list producer emitted an out-of-scope package or ownership marker\n' >&2
  exit 1
fi

for marker in \
  '[producer-list-pointer]' \
  '[producer-list-length]' \
  '[producer-list-element-stride]' \
  '[producer-list-capacity]' \
  '[producer-stream-item-slot]' \
  '[producer-record-transfer]' \
  '[producer-list-release-exactly-once]' \
  '[producer-complete-write-transfer] groups=1 assets=1' \
  '[producer-pre-transfer-reverse-cleanup] releases=1' \
  '[producer-cancel-before-transfer]'; do
  rg -Fq "$marker" "$core_wat"
done

rg -Fq ';; [producer-payload-node-0] kind=list offset=0 size=8 alignment=4' "$core_wat"
rg -Fq ';; [producer-measured-payload-nodes] 2' "$core_wat"
rg -Fq ';; [producer-stream-capacity] 1' "$core_wat"

if rg -Fq '[resource-drop]' "$core_wat"; then
  printf 'scalar-list producer unexpectedly imports resource-drop\n' >&2
  exit 1
fi

cmp "$wit" "$probe_wit"
"$toolchain_bin" parse-core "$core_wat" -o "$core_wasm"
"$toolchain_bin" embed-component "$wit" "$core_wasm" scalar-list-producer \
  -o "$embedded"
"$toolchain_bin" new-component "$embedded" -o "$component"
"$toolchain_bin" validate-component "$component"

printf 'G6.2 scalar list producer Do Component gate passed\n'
