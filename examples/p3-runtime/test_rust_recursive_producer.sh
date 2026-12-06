#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
do_bin=${DO_BIN:-"$repo_root/bin/do"}
toolchain_bin=${DO_TOOLCHAIN_BIN:-"$repo_root/bin/do-toolchain"}
export DO_TOOLCHAIN_LOCK=${DO_TOOLCHAIN_LOCK:-"$repo_root/toolchain/toolchain.lock.json"}
runner_dir="$repo_root/examples/p3-runtime/rust-host-runner"
source="$repo_root/examples/p3-runtime/recursive-producer.do"
probe_wit="$repo_root/examples/p3-runtime/wit/recursive-producer.wit"
scalar_source="$repo_root/src/build/test/check/798_recursive_producer_scalar.do"
scalar_wit_source="$repo_root/src/build/recursive_producer_scalar.wit"
tuple_list_source="$repo_root/src/build/test/check/799_recursive_producer_tuple_list.do"
tuple_list_wit_source="$repo_root/src/build/recursive_producer_tuple_list.wit"
variant_source="$repo_root/src/build/test/check/800_recursive_producer_variant.do"
variant_wit_source="$repo_root/examples/p3-runtime/wit/recursive-producer-variant.wit"
variant_list_source="$repo_root/src/build/test/check/801_recursive_producer_variant_list.do"
variant_list_wit_source="$repo_root/examples/p3-runtime/wit/recursive-producer-variant-list.wit"
tmp_root=${TMPDIR:-"$repo_root/.tmp/do-tmp"}
mkdir -p "$tmp_root"
export TMPDIR="$tmp_root"
tmp_dir=$(mktemp -d "$tmp_root/recursive-producer-rust.XXXXXX")
cleanup() {
  if [[ -d "${tmp_dir:-}" ]]; then
    fd -H -I --max-depth 1 --type f --type d . "$tmp_dir" -X rm -rf --
    rmdir "$tmp_dir" 2>/dev/null || true
  fi
}
trap cleanup EXIT

wat="$tmp_dir/generated.wat"
wit="$tmp_dir/generated.wit"
test_wat="$tmp_dir/host-test.wat"
test_wit="$tmp_dir/host-test.wit"
core_wasm="$tmp_dir/host-test.core.wasm"
embedded="$tmp_dir/host-test.embedded.wasm"
component="$tmp_dir/host-test.component.wasm"
failure_wat="$tmp_dir/allocator-failure.wat"
failure_wit="$tmp_dir/allocator-failure.wit"
failure_core_wasm="$tmp_dir/allocator-failure.core.wasm"
failure_embedded="$tmp_dir/allocator-failure.embedded.wasm"
failure_component="$tmp_dir/allocator-failure.component.wasm"
host_lower_wit="$tmp_dir/host-lowering-failure.wit"
host_lower_wat="$tmp_dir/host-lowering-failure.wat"
host_lower_core_wasm="$tmp_dir/host-lowering-failure.core.wasm"
host_lower_embedded="$tmp_dir/host-lowering-failure.embedded.wasm"
host_lower_component="$tmp_dir/host-lowering-failure.component.wasm"
host_alloc_failure_wat="$tmp_dir/host-result-allocation-failure.wat"
host_alloc_failure_core_wasm="$tmp_dir/host-result-allocation-failure.core.wasm"
host_alloc_failure_embedded="$tmp_dir/host-result-allocation-failure.embedded.wasm"
host_alloc_failure_component="$tmp_dir/host-result-allocation-failure.component.wasm"
scalar_generated_wat="$tmp_dir/scalar-generated.wat"
scalar_generated_wit="$tmp_dir/scalar-generated.wit"
scalar_core_wasm="$tmp_dir/scalar.core.wasm"
scalar_embedded="$tmp_dir/scalar.embedded.wasm"
scalar_component="$tmp_dir/scalar.component.wasm"
tuple_list_generated_wat="$tmp_dir/tuple-list-generated.wat"
tuple_list_generated_wit="$tmp_dir/tuple-list-generated.wit"
tuple_list_core_wasm="$tmp_dir/tuple-list.core.wasm"
tuple_list_embedded="$tmp_dir/tuple-list.embedded.wasm"
tuple_list_component="$tmp_dir/tuple-list.component.wasm"
variant_generated_wat="$tmp_dir/variant-generated.wat"
variant_generated_wit="$tmp_dir/variant-generated.wit"
variant_core_wasm="$tmp_dir/variant.core.wasm"
variant_embedded="$tmp_dir/variant.embedded.wasm"
variant_component="$tmp_dir/variant.component.wasm"
variant_unknown_wat="$tmp_dir/variant-unknown-tag.wat"
variant_unknown_core_wasm="$tmp_dir/variant-unknown-tag.core.wasm"
variant_unknown_embedded="$tmp_dir/variant-unknown-tag.embedded.wasm"
variant_unknown_component="$tmp_dir/variant-unknown-tag.component.wasm"
variant_list_generated_wat="$tmp_dir/variant-list-generated.wat"
variant_list_generated_wit="$tmp_dir/variant-list-generated.wit"
variant_list_test_wat="$tmp_dir/variant-list-test.wat"
variant_list_test_wit="$tmp_dir/variant-list-test.wit"
variant_list_core_wasm="$tmp_dir/variant-list.core.wasm"
variant_list_embedded="$tmp_dir/variant-list.embedded.wasm"
variant_list_component="$tmp_dir/variant-list.component.wasm"

test -x "$do_bin"
test -x "$toolchain_bin"
test -f "$source"
test -f "$probe_wit"
test -f "$runner_dir/Cargo.toml"
test -f "$runner_dir/src/bin/recursive_producer_abi.rs"

DO_LIB_ROOT="$repo_root/lib" "$do_bin" build "$source" \
  --p3-async-component --p3-wit-output "$wit" -o "$wat"
cmp "$wit" "$probe_wit"
rg -Fq 'pairs: map<u32, tuple<u32, list<u32>>>' "$wit"

# Expose the guest counters only in this test Component. Production WIT keeps
# its public world unchanged while the host can inspect actual guest cleanup.
python3 - "$wit" "$wat" "$test_wit" "$test_wat" <<'PY'
import pathlib
import re
import sys

wit_path, wat_path, test_wit_path, test_wat_path = map(pathlib.Path, sys.argv[1:])
wit = wit_path.read_text()
world = re.compile(r"(world recursive-producer\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\n"
    r"  export frame-allocator-safe: func() -> bool;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one recursive-producer world, found {replacements}")
test_wit_path.write_text(wit)

wat = wat_path.read_text()
for global_name in ("$list-allocation-count", "$list-release-count"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing guest counter global {global_name}")
wat = wat.rstrip()
if not wat.endswith(")"):
    raise SystemExit("generated core WAT does not end with a module delimiter")
counter_exports = '''
  (func (export "allocation-count") (result i32)
    global.get $list-allocation-count
  )
  (func (export "release-count") (result i32)
    global.get $list-release-count
  )
  (func (export "frame-allocator-safe") (result i32)
    (local $first i32) (local $second i32) (local $third i32) (local $fourth i32)
    (local $safe i32)
    call $frame-alloc
    local.set $first
    call $frame-alloc
    local.set $second
    local.get $first
    call $frame-free
    call $frame-alloc
    local.set $third
    call $frame-alloc
    local.set $fourth
    local.get $fourth
    local.get $second
    i32.ne
    local.tee $safe
    if
      local.get $second
      call $frame-free
    end
    local.get $fourth
    call $frame-free
    local.get $third
    call $frame-free
    local.get $safe
  )
'''
test_wat_path.write_text(wat[:-1] + counter_exports + ")\n")
PY

"$toolchain_bin" parse-core "$test_wat" -o "$core_wasm"
"$toolchain_bin" embed-component "$test_wit" "$core_wasm" recursive-producer \
  --features component-async-map -o "$embedded"
"$toolchain_bin" new-component "$embedded" -o "$component"
"$toolchain_bin" validate-component "$component" --features component-async-map

build_registered_component() {
  local component_name="$1"
  local source_path="$2"
  local wit_snapshot="$3"
  local world_name="$4"
  local generated_wat="$5"
  local generated_wit="$6"
  local core_wasm="$7"
  local embedded="$8"
  local component_path="$9"

  DO_LIB_ROOT="$repo_root/lib" "$do_bin" build "$source_path" \
    --p3-async-component --p3-wit-output "$generated_wit" -o "$generated_wat"
  cmp "$wit_snapshot" "$generated_wit"
  "$toolchain_bin" parse-core "$generated_wat" -o "$core_wasm"
  "$toolchain_bin" embed-component "$generated_wit" "$core_wasm" "$world_name" \
    --features component-async-map -o "$embedded"
  "$toolchain_bin" new-component "$embedded" -o "$component_path"
  "$toolchain_bin" validate-component "$component_path" --features component-async-map
  printf 'validated recursive producer component=%s world=%s\n' "$component_name" "$world_name"
}

test -f "$scalar_source"
test -f "$scalar_wit_source"
test -f "$tuple_list_source"
test -f "$tuple_list_wit_source"
test -f "$variant_source"
test -f "$variant_wit_source"
build_registered_component scalar "$scalar_source" "$scalar_wit_source" \
  recursive-producer-scalar "$scalar_generated_wat" "$scalar_generated_wit" \
  "$scalar_core_wasm" "$scalar_embedded" "$scalar_component"
build_registered_component tuple-list "$tuple_list_source" "$tuple_list_wit_source" \
  recursive-producer-tuple-list "$tuple_list_generated_wat" "$tuple_list_generated_wit" \
  "$tuple_list_core_wasm" "$tuple_list_embedded" "$tuple_list_component"
build_registered_component variant "$variant_source" "$variant_wit_source" \
  recursive-producer-variant "$variant_generated_wat" "$variant_generated_wit" \
  "$variant_core_wasm" "$variant_embedded" "$variant_component"

test -f "$variant_list_source"
test -f "$variant_list_wit_source"
DO_LIB_ROOT="$repo_root/lib" "$do_bin" build "$variant_list_source" \
  --p3-async-component --p3-wit-output "$variant_list_generated_wit" \
  -o "$variant_list_generated_wat"
cmp "$variant_list_wit_source" "$variant_list_generated_wit"
python3 - "$variant_list_generated_wit" "$variant_list_generated_wat" \
  "$variant_list_test_wit" "$variant_list_test_wat" <<'PY'
import pathlib
import re
import sys

generated_wit_path, generated_wat_path, test_wit_path, test_wat_path = map(
    pathlib.Path, sys.argv[1:]
)
wit = generated_wit_path.read_text()
world = re.compile(r"(world recursive-producer-variant-list\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(
        f"expected one recursive-producer-variant-list world, found {replacements}"
    )
test_wit_path.write_text(wit)

wat = generated_wat_path.read_text()
for global_name in ("$list-allocation-count", "$list-release-count"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing guest counter global {global_name}")
wat = wat.rstrip()
if not wat.endswith(")"):
    raise SystemExit("generated variant-list Core WAT does not end with a module delimiter")
counter_exports = (
    '\n  (func (export "allocation-count") (result i32)\n'
    '    global.get $list-allocation-count\n  )\n'
    '  (func (export "release-count") (result i32)\n'
    '    global.get $list-release-count\n  )\n'
)
test_wat_path.write_text(wat[:-1] + counter_exports + ")\n")
PY
"$toolchain_bin" parse-core "$variant_list_test_wat" -o "$variant_list_core_wasm"
"$toolchain_bin" embed-component "$variant_list_test_wit" "$variant_list_core_wasm" \
  recursive-producer-variant-list --features component-async-map -o "$variant_list_embedded"
"$toolchain_bin" new-component "$variant_list_embedded" -o "$variant_list_component"
"$toolchain_bin" validate-component "$variant_list_component" --features component-async-map
printf '\nvalidated recursive producer component=variant-list world=recursive-producer-variant-list\n'

python3 - "$variant_generated_wat" "$variant_unknown_wat" <<'PY'
import pathlib
import sys

source_path, injected_path = map(pathlib.Path, sys.argv[1:])
wat = source_path.read_text()
needle = "    call $make-entry\n    call $host-result-allocation-commit"
replacement = (
    "    call $make-entry\n"
    "    local.get $frame\n"
    "    i32.const 64\n"
    "    i32.add\n"
    "    i32.const 99\n"
    "    i32.store\n"
    "    call $host-result-allocation-commit"
)
if wat.count(needle) != 1:
    raise SystemExit(f"expected one source-result lowering boundary, found {wat.count(needle)}")
injected_path.write_text(wat.replace(needle, replacement, 1))
PY
"$toolchain_bin" parse-core "$variant_unknown_wat" -o "$variant_unknown_core_wasm"
"$toolchain_bin" embed-component "$variant_generated_wit" "$variant_unknown_core_wasm" \
  recursive-producer-variant --features component-async-map -o "$variant_unknown_embedded"
"$toolchain_bin" new-component "$variant_unknown_embedded" -o "$variant_unknown_component"
"$toolchain_bin" validate-component "$variant_unknown_component" --features component-async-map

if ! command -v cc >/dev/null 2>&1; then
  export CC="$runner_dir/zig-cc.sh"
  export CXX="$runner_dir/zig-cc.sh"
  export CARGO_TARGET_X86_64_UNKNOWN_LINUX_GNU_LINKER="$runner_dir/zig-cc.sh"
  export ZIG_GLOBAL_CACHE_DIR=${ZIG_GLOBAL_CACHE_DIR:-"$repo_root/.tmp/zig-gcache"}
  export ZIG_LOCAL_CACHE_DIR=${ZIG_LOCAL_CACHE_DIR:-"$repo_root/.tmp/zig-cache"}
fi

bin=recursive_producer_abi
cargo build --quiet --locked --manifest-path "$runner_dir/Cargo.toml" --bin "$bin"
cargo_target_dir=${CARGO_TARGET_DIR:-"$runner_dir/target"}
if [[ "$cargo_target_dir" != /* ]]; then
  cargo_target_dir="$PWD/$cargo_target_dir"
fi
runner="$cargo_target_dir/debug/$bin"
test -x "$runner"

run_case() {
  local case_name="$1"
  local expected_received="$2"
  local expected_result="$3"
  local expected_created="$4"
  local expected_drops="$5"
  local expected_sink_calls="$6"
  local expected_allocations="$7"
  local expected_releases="$8"
  local output
  output=$("$runner" "$component" "$case_name")
  printf '%s\n' "$output"
  rg -Fq "case=$case_name" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq "resource-created=$expected_created" <<<"$output"
  rg -Fq "resource-drops=$expected_drops" <<<"$output"
  rg -Fq "sink-calls=$expected_sink_calls" <<<"$output"
  rg -Fq "allocations=$expected_allocations releases=$expected_releases" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

run_typed_case() {
  local component_path="$1"
  local case_name="$2"
  local output
  output=$("$runner" "$component_path" "$case_name")
  printf '%s\n' "$output"
  rg -Fq "case=$case_name" <<<"$output"
  rg -Fq 'source-calls=1' <<<"$output"
  rg -Fq 'received-items=1' <<<"$output"
  rg -Fq 'value-match=true' <<<"$output"
  rg -Fq 'result=Ok(())' <<<"$output"
  rg -Fq 'sink-calls=1' <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

run_variant_case() {
  local component_path="$1"
  local case_name="$2"
  local expected_received="$3"
  local expected_result="$4"
  local expected_source_calls="$5"
  local expected_created="$6"
  local expected_guest_drops="$7"
  local expected_sink_calls="$8"
  local expected_pending_drops="$9"
  local expected_host_drops="${10}"
  local output
  output=$("$runner" "$component_path" "$case_name")
  printf '%s\n' "$output"
  rg -Fq "case=$case_name" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq "source-calls=$expected_source_calls" <<<"$output"
  rg -Fq "resource-created=$expected_created" <<<"$output"
  rg -Fq "guest-wit-destructor-calls=$expected_guest_drops" <<<"$output"
  rg -Fq "sink-calls=$expected_sink_calls" <<<"$output"
  rg -Fq "pending-future-drops=$expected_pending_drops" <<<"$output"
  rg -Fq "host-rust-drops=$expected_host_drops" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

run_variant_list_case() {
  local component_path="$1"
  local case_name="$2"
  local expected_received="$3"
  local expected_result="$4"
  local expected_source_calls="$5"
  local expected_created="$6"
  local expected_guest_drops="$7"
  local expected_sink_calls="$8"
  local expected_allocations="$9"
  local expected_releases="${10}"
  local expected_host_drops="${11}"
  local output
  output=$("$runner" "$component_path" "$case_name")
  printf '%s\n' "$output"
  rg -Fq "case=$case_name" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq "source-calls=$expected_source_calls" <<<"$output"
  rg -Fq "resource-created=$expected_created" <<<"$output"
  rg -Fq "guest-wit-destructor-calls=$expected_guest_drops" <<<"$output"
  rg -Fq "sink-calls=$expected_sink_calls" <<<"$output"
  rg -Fq "allocations=$expected_allocations releases=$expected_releases" <<<"$output"
  rg -Fq "host-rust-drops=$expected_host_drops" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

payload='[(1, 10, [100, 101]), (2, 20, [200])]'
run_case ready "[($payload, 111)]" 'Ok(())' 1 1 1 3 3
run_case empty-map '[([], 112)]' 'Ok(())' 1 1 1 0 0
run_case empty-list '[([(2, 20, [])], 113)]' 'Ok(())' 1 1 1 1 1
run_case nested-list-over-capacity '[]' 'Err(InvalidMode)' 1 1 0 2 2
run_case map-over-capacity '[]' 'Err(InvalidMode)' 1 1 0 5 5
run_case pending "[($payload, 222)]" 'Ok(())' 1 1 1 3 3
run_case sink-error-before '[]' 'Err(Pipe)' 1 1 1 3 3
run_case sink-error-after "[($payload, 333)]" 'Err(Pipe)' 1 1 1 3 3
run_case cancel-before-transfer '[]' 'Err(Pipe)' 1 1 1 3 3
run_case cancel-after-transfer "[($payload, 555)]" 'Err(Pipe)' 1 1 1 3 3
run_case early-drop-before-transfer '[]' 'Err(Pipe)' 1 1 1 3 3
run_case early-drop-after-transfer "[($payload, 777)]" 'Err(Pipe)' 1 1 1 3 3
run_case repeat "[($payload, 888), ($payload, 888), ($payload, 888), ($payload, 888)]" 'Ok(())' 4 4 4 12 12
run_case invalid '[]' 'Err(InvalidMode)' 0 0 0 0 0
run_typed_case "$scalar_component" scalar-zero
run_typed_case "$scalar_component" scalar-nonzero
run_typed_case "$tuple_list_component" tuple-list-empty
run_typed_case "$tuple_list_component" tuple-list-nonempty
run_variant_case "$variant_component" variant-ticket '[Ticket(901)]' 'Ok(())' 1 1 0 1 0 1
run_variant_case "$variant_component" variant-idle '[Idle]' 'Ok(())' 1 0 0 1 0 0
run_variant_case "$variant_component" variant-value '[Value(3735928559)]' 'Ok(())' 1 0 0 1 0 0
run_variant_case "$variant_component" variant-sink-error-before '[]' 'Err(Pipe)' 1 1 1 1 0 1
run_variant_case "$variant_component" variant-cancel-before-transfer '[]' 'Err(Pipe)' 1 1 1 1 1 1
run_variant_case "$variant_component" variant-cancel-after-transfer '[Ticket(901)]' 'Err(Pipe)' 1 1 0 1 1 1
run_variant_case "$variant_component" variant-early-drop-before-transfer '[]' 'Err(Pipe)' 1 1 1 1 1 1
run_variant_case "$variant_component" variant-early-drop-after-transfer '[Ticket(901)]' 'Err(Pipe)' 1 1 0 1 1 1
run_variant_case "$variant_component" variant-repeat '[Ticket(901), Ticket(901), Ticket(901), Ticket(901)]' 'Ok(())' 4 4 0 4 0 4
run_variant_list_case "$variant_list_component" variant-list-ticket '[Ticket(901)]' 'Ok(())' 1 1 0 1 0 0 1
run_variant_list_case "$variant_list_component" variant-list-idle '[Idle]' 'Ok(())' 1 0 0 1 0 0 0
run_variant_list_case "$variant_list_component" variant-list-values-empty '[Values([])]' 'Ok(())' 1 0 0 1 0 0 0
run_variant_list_case "$variant_list_component" variant-list-values-nonempty '[Values([10, 20, 30])]' 'Ok(())' 1 0 0 1 1 1 0
run_variant_list_case "$variant_list_component" variant-list-value '[Value(3735928559)]' 'Ok(())' 1 0 0 1 0 0 0
run_variant_list_case "$variant_list_component" variant-list-over-capacity '[]' 'Err(InvalidMode)' 1 0 0 0 1 1 0
run_variant_list_case "$variant_list_component" variant-list-sink-error-before '[]' 'Err(Pipe)' 1 0 0 1 1 1 0
run_variant_list_case "$variant_list_component" variant-list-repeat '[Values([7, 8, 9]), Values([7, 8, 9]), Values([7, 8, 9]), Values([7, 8, 9])]' 'Ok(())' 4 0 0 4 4 4 0
variant_unknown_output=$("$runner" "$variant_unknown_component" variant-unknown-tag)
printf '%s\n' "$variant_unknown_output"
rg -Fq 'case=variant-unknown-tag' <<<"$variant_unknown_output"
rg -Fq 'result=Err(InvalidMode) source-calls=1 resource-created=1' <<<"$variant_unknown_output"
rg -Fq 'guest-wit-destructor-calls=0 sink-calls=0' <<<"$variant_unknown_output"
rg -Fq 'table-empty-before-store-drop=false host-rust-drops-before-store-drop=0' <<<"$variant_unknown_output"
rg -Fq 'host-rust-drops-after-store-drop=1' <<<"$variant_unknown_output"

python3 - "$test_wit" "$failure_wit" "$host_lower_wit" <<'PY'
import pathlib
import re
import sys

test_wit_path, failure_wit_path, host_lower_wit_path = map(pathlib.Path, sys.argv[1:])
wit = test_wit_path.read_text()
world = re.compile(r"(world recursive-producer\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export test-realloc-count: func() -> u32;\n"
    r"  export test-release-count: func() -> u32;\n"
    r"  export test-release-order: func() -> u32;\n"
    r"  export test-source-return-count: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one recursive-producer world, found {replacements}")
failure_wit_path.write_text(wit)

trace_interfaces = """interface test-trace {
  trace-event: func(event: u32, pointer: u32);
}

"""
world_marker = "world recursive-producer {"
if wit.count(world_marker) != 1:
    raise SystemExit("expected one recursive-producer world marker")
host_wit = wit.replace(world_marker, trace_interfaces + world_marker, 1)
host_wit, replacements = world.subn(
    r"\1\2\n  import test-trace;\3",
    host_wit,
)
if replacements != 1:
    raise SystemExit(f"expected one host-lowering recursive-producer world, found {replacements}")
host_lower_wit_path.write_text(host_wit)
PY

python3 "$repo_root/examples/p3-runtime/inject_recursive_producer_test_allocator.py" \
  "$test_wat" "$failure_wat"
"$toolchain_bin" parse-core "$failure_wat" -o "$failure_core_wasm"
"$toolchain_bin" embed-component "$failure_wit" "$failure_core_wasm" recursive-producer \
  --features component-async-map -o "$failure_embedded"
"$toolchain_bin" new-component "$failure_embedded" -o "$failure_component"
"$toolchain_bin" validate-component "$failure_component" --features component-async-map

failure_output=$("$runner" "$failure_component" allocator-failure)
printf '%s\n' "$failure_output"
rg -Fq 'case=allocator-failure' <<<"$failure_output"
rg -Fq 'failure-surface=payload-span-validation result=Err(InvalidMode)' <<<"$failure_output"
rg -Fq 'source-calls=1' <<<"$failure_output"
rg -Fq 'resource-created=1 resource-drops=1' <<<"$failure_output"
rg -Fq 'sink-calls=0' <<<"$failure_output"
rg -Fq 'producer-allocations=2 producer-releases=2' <<<"$failure_output"
rg -Fq 'allocator-requests=3 allocator-releases=2 release-order=0x21' <<<"$failure_output"
rg -Fq 'valid-prior-spans-released=true' <<<"$failure_output"
rg -Fq 'table-empty=true' <<<"$failure_output"

python3 "$repo_root/examples/p3-runtime/inject_recursive_producer_test_allocator.py" \
  --boundary host-result-canonical-lowering "$test_wat" "$host_lower_wat"
"$toolchain_bin" parse-core "$host_lower_wat" -o "$host_lower_core_wasm"
"$toolchain_bin" embed-component "$host_lower_wit" "$host_lower_core_wasm" recursive-producer \
  --features component-async-map -o "$host_lower_embedded"
"$toolchain_bin" new-component "$host_lower_embedded" -o "$host_lower_component"
"$toolchain_bin" validate-component "$host_lower_component" --features component-async-map

host_lower_output=$("$runner" "$host_lower_component" host-lowering-failure)
printf '%s\n' "$host_lower_output"
rg -Fq 'case=host-lowering-failure failure-surface=host-result-canonical-lowering' <<<"$host_lower_output"
rg -Fq 'result=Err(Wasmtime) host-error=realloc-return-beyond-end-of-memory' <<<"$host_lower_output"
rg -Fq 'source-calls=1 resource-created=1 resource-drops=0' <<<"$host_lower_output"
rg -Fq 'sink-calls=0 source-return-count=0' <<<"$host_lower_output"
rg -Fq 'allocator-requests=3 allocator-releases=0 release-order=0x0' <<<"$host_lower_output"
rg -Fq 'oob-pointer=196612' <<<"$host_lower_output"
rg -Fq 'valid-oob-pointer=true valid-prior-spans-allocated=true valid-prior-spans-released=false table-empty=false' <<<"$host_lower_output"
rg -Fq 'host-rust-drops=1 guest-wit-destructor-after-store-drop=0 linear-memory-dropped=true' <<<"$host_lower_output"

python3 "$repo_root/examples/p3-runtime/inject_recursive_producer_test_allocator.py" \
  --boundary host-result-allocation-failure "$test_wat" "$host_alloc_failure_wat"
"$toolchain_bin" parse-core "$host_alloc_failure_wat" -o "$host_alloc_failure_core_wasm"
"$toolchain_bin" embed-component "$host_lower_wit" "$host_alloc_failure_core_wasm" recursive-producer \
  --features component-async-map -o "$host_alloc_failure_embedded"
"$toolchain_bin" new-component "$host_alloc_failure_embedded" -o "$host_alloc_failure_component"
"$toolchain_bin" validate-component "$host_alloc_failure_component" --features component-async-map

host_alloc_failure_output=$("$runner" "$host_alloc_failure_component" host-result-allocation-failure)
printf '%s\n' "$host_alloc_failure_output"
rg -Fq 'case=host-result-allocation-failure failure-surface=host-result-allocation-failure' <<<"$host_alloc_failure_output"
rg -Fq 'result=Err(Wasmtime) host-error=allocator-memory-growth-failed' <<<"$host_alloc_failure_output"
rg -Fq 'source-calls=1 resource-created=1 resource-drops=0 guest-wit-destructor-calls=0' <<<"$host_alloc_failure_output"
rg -Fq 'sink-calls=0 source-return-count=0' <<<"$host_alloc_failure_output"
rg -Fq 'allocator-requests=3 allocator-releases=2 release-order=0x21' <<<"$host_alloc_failure_output"
rg -Fq 'allocator-growth-failure=true reused-seeded-block=true' <<<"$host_alloc_failure_output"
rg -Fq 'valid-prior-spans-allocated=true valid-prior-spans-released=true table-empty=false host-rust-drops=1' <<<"$host_alloc_failure_output"

printf 'recursive producer Rust/Wasmtime lifecycle gate passed cases=39 map=map<u32,tuple<u32,list<u32>>> scalar=true tuple-list=true variant=true variant-list=true component-allocator-failure=true host-lowering-failure=true host-result-allocation-failure=true rollback-order=0x21 resource-table-nonempty=true host-rust-drop-on-store-destruction=true\n'
