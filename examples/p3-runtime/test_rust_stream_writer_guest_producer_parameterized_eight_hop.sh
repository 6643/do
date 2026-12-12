#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
toolchain_bin="${DO_TOOLCHAIN_BIN:-$repo_root/bin/do-toolchain}"
export DO_TOOLCHAIN_LOCK="${DO_TOOLCHAIN_LOCK:-$repo_root/toolchain/toolchain.lock.json}"
runner_dir="$repo_root/examples/p3-runtime/rust-host-runner"
test -x "$toolchain_bin"
tmp_dir=$(mktemp -d "${TMPDIR:-/tmp}/do-stream-writer-producer-parameterized-eight-hop.XXXXXX")
trap 'rm -rf -- "$tmp_dir"' EXIT

core_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wat"
wit_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wit"
core_wasm="$tmp_dir/stream-writer-producer-parameterized-eight-hop.wasm"
component_path="$tmp_dir/stream-writer-producer-parameterized-eight-hop.component.wasm"

DO_LIB_ROOT="$repo_root/lib" "$repo_root/bin/do" build --p3-async-component \
  --p3-wit-output "$wit_path" \
  "$repo_root/examples/p3-runtime/stream-probe-guest-producer-eighth-forwarding.do" \
  -o "$core_path"

cmp "$wit_path" "$repo_root/examples/p3-runtime/wit/stream-probe-guest-producer-parameterized-six-hop.wit"
rg -Fq '[writer-lease-transfer] async-helper' "$core_path"
rg -Fq '[writer-producer-index-offset] 52' "$core_path"
rg -Fq '[writer-producer-value-offset] 60' "$core_path"
for helper in giga_outer_stream mega_outer_stream ultra_outer_stream outer_stream extra_stream entry_stream forward_stream middle_stream inner_stream finish_stream; do
  if rg -Fq "(func (export \"[async-lift]$helper\")" "$core_path"; then
    printf 'parameterized eight-hop helper must not be exported\n' >&2
    exit 1
  fi
done

"$toolchain_bin" parse-core "$core_path" -o "$core_wasm"
bash "$repo_root/examples/p3-runtime/assemble_async_component.sh" \
  "$wit_path" "$core_wasm" stream-writer-probe "$component_path"
"$toolchain_bin" validate-component "$component_path" --features component-async

if ! command -v cc >/dev/null 2>&1; then
  export CC="$runner_dir/zig-cc.sh"
  export CXX="$runner_dir/zig-cc.sh"
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$runner_dir/zig-cc.sh"
fi

for mode in pending ready error cancel-after-transfer; do
  cargo run --quiet --manifest-path "$runner_dir/Cargo.toml" \
    --bin do-p3-stream-probe-guest-producer-dynamic-host-runner \
    -- "$component_path" "$mode" parameterized-eight-hop
done

printf '%s\n' 'parameterized eight-hop forwarding helper producer count=0/1/3 value=90 pending/ready/error plus cancel-after-transfer runtime passed'
