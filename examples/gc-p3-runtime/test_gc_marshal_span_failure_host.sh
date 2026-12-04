#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$repo_root"

do_bin=${DO_BIN:-$repo_root/bin/do}
toolchain_bin=${DO_TOOLCHAIN_BIN:-$repo_root/bin/do-toolchain}
export DO_TOOLCHAIN_LOCK="$repo_root/toolchain/toolchain.lock.json"
runner_manifest=$repo_root/examples/p3-runtime/rust-host-runner/Cargo.toml
runner_bin=do-p3-gc-marshal-record-mixed-text-two-u32-lists-lower-host-runner
runner_cc=${RUST_RUNNER_CC:-$repo_root/examples/p3-runtime/rust-host-runner/zig-cc.sh}
cc_bin=${CC:-$runner_cc}
cxx_bin=${CXX:-$runner_cc}
linker_bin=${CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER:-$runner_cc}
cargo_bin=${CARGO_BIN:-cargo}
wit=$repo_root/examples/gc-p3-runtime/marshal-record-mixed-text-two-u32-lists-span-assembly.wit
instrumenter=$repo_root/examples/gc-p3-runtime/inject_gc_span_test_allocator.py
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/do-gc-marshal-span-failure.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT

if [[ ! -x "$do_bin" || ! -x "$toolchain_bin" || ! -x "$runner_cc" ]]; then
  printf 'missing compiler, do-toolchain, or Rust runner linker\n' >&2
  exit 1
fi

build_probe_component() {
  local name=$1
  local source=$2
  local mode=$3
  local raw_wat=$tmp_dir/$name.raw.wat
  local test_wat=$tmp_dir/$name.test.wat
  local core_wasm=$tmp_dir/$name.core.wasm
  local embedded_wasm=$tmp_dir/$name.embedded.wasm
  local component_wasm=$tmp_dir/$name.component.wasm
  local build_log=$tmp_dir/$name.build.log

  if ! DO_LIB_ROOT="$repo_root/lib" "$do_bin" build "$source" -o "$raw_wat" >"$build_log" 2>&1; then
    cat "$build_log" >&2
    return 1
  fi
  if [[ "$mode" == "third-allocation-out-of-bounds" ]]; then
    rg -U -Fq $'    local.get $__gc_cleanup_trap\n    if unreachable end' "$raw_wat"
  fi
  python3 "$instrumenter" "$mode" "$raw_wat" "$test_wat"
  "$toolchain_bin" parse-core "$test_wat" -o "$core_wasm"
  "$toolchain_bin" embed-component "$wit" "$core_wasm" probe --features none -o "$embedded_wasm"
  "$toolchain_bin" new-component "$embedded_wasm" -o "$component_wasm"
  "$toolchain_bin" validate-component "$component_wasm" --features none
  printf '%s\n' "$component_wasm"
}

empty_source=$repo_root/examples/gc-p3-runtime/ordinary-host-record-mixed-text-two-u32-lists-empty-lower-call.do
empty_component=$(build_probe_component empty "$empty_source" empty-span)
empty_output=$(
  CC="$cc_bin" CXX="$cxx_bin" \
  CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$linker_bin" \
  "$cargo_bin" run --quiet --locked --manifest-path "$runner_manifest" \
    --bin "$runner_bin" -- "$empty_component" empty-span
)
rg -Fq 'GC empty span null pointer/zero length host execution passed write-calls=1 allocations=0 frees=0 memory-pages=0' <<<"$empty_output"
printf '%s\n' "$empty_output"

nonempty_source=$repo_root/examples/gc-p3-runtime/ordinary-host-record-mixed-text-two-u32-lists-lower-call.do
failure_component=$(build_probe_component out-of-bounds "$nonempty_source" third-allocation-out-of-bounds)
failure_output=$(
  CC="$cc_bin" CXX="$cxx_bin" \
  CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$linker_bin" \
  "$cargo_bin" run --quiet --locked --manifest-path "$runner_manifest" \
    --bin "$runner_bin" -- "$failure_component" out-of-bounds-span
)
rg -Fq 'GC out-of-bounds span cleanup passed alloc-requests=3 frees=3 free-order=[3, 2, 1] host-calls=0 guard=tripped post-cleanup-trap=suppressed' <<<"$failure_output"
printf '%s\n' "$failure_output"

printf 'GC runtime span failure and partial cleanup host gate passed\n'
