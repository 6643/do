#!/usr/bin/env bash
set -euo pipefail

repo_root=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
do_bin=${DO_BIN:-"$repo_root/bin/do"}
toolchain_bin=${DO_TOOLCHAIN_BIN:-"$repo_root/bin/do-toolchain"}
runner_dir="$repo_root/examples/p3-runtime/rust-host-runner"
source="$repo_root/examples/p3-runtime/recursive-producer.do"
probe_wit="$repo_root/examples/p3-runtime/wit/recursive-producer.wit"
scalar_source="$repo_root/src/build/test/check/798_recursive_producer_scalar.do"
scalar_wit_source="$repo_root/src/build/recursive_producer_scalar.wit"
tuple_list_source="$repo_root/src/build/test/check/799_recursive_producer_tuple_list.do"
tuple_list_wit_source="$repo_root/src/build/recursive_producer_tuple_list.wit"
list_entry_source="$repo_root/src/build/test/check/800_recursive_producer_list_entry.do"
list_entry_wit_source="$repo_root/src/build/recursive_producer_list_entry.wit"
list_entry_wit_snapshot="$repo_root/examples/p3-runtime/wit/recursive-producer-list-entry.wit"
variant_source="$repo_root/src/build/test/check/805_recursive_producer_variant.do"
variant_wit_source="$repo_root/examples/p3-runtime/wit/recursive-producer-variant.wit"
variant_list_source="$repo_root/src/build/test/check/806_recursive_producer_variant_list.do"
variant_list_wit_source="$repo_root/examples/p3-runtime/wit/recursive-producer-variant-list.wit"

option_source="$repo_root/src/build/test/check/801_recursive_producer_option_u32.do"
option_wit_source="$repo_root/src/build/recursive_producer_option_u32.wit"
option_wit_snapshot="$repo_root/examples/p3-runtime/wit/recursive-producer-option-u32.wit"
option_text_source="$repo_root/src/build/test/check/802_recursive_producer_option_text.do"
option_text_wit_source="$repo_root/src/build/recursive_producer_option_text.wit"
option_text_wit_snapshot="$repo_root/examples/p3-runtime/wit/recursive-producer-option-text.wit"
option_list_source="$repo_root/src/build/test/check/803_recursive_producer_option_list.do"
option_list_wit_source="$repo_root/src/build/recursive_producer_option_list.wit"
option_list_wit_snapshot="$repo_root/examples/p3-runtime/wit/recursive-producer-option-list.wit"
option_resource_source="$repo_root/src/build/test/check/804_recursive_producer_option_resource.do"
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
allocation_failure_wat="$tmp_dir/host-result-allocation-failure.wat"
allocation_failure_core_wasm="$tmp_dir/host-result-allocation-failure.core.wasm"
allocation_failure_embedded="$tmp_dir/host-result-allocation-failure.embedded.wasm"
allocation_failure_component="$tmp_dir/host-result-allocation-failure.component.wasm"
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
list_entry_generated_wat="$tmp_dir/list-entry-generated.wat"
list_entry_generated_wit="$tmp_dir/list-entry-generated.wit"
list_entry_core_wasm="$tmp_dir/list-entry.core.wasm"
list_entry_embedded="$tmp_dir/list-entry.embedded.wasm"
list_entry_component="$tmp_dir/list-entry.component.wasm"
list_entry_test_wat="$tmp_dir/list-entry-test.wat"
list_entry_test_wit="$tmp_dir/list-entry-test.wit"
list_entry_test_core_wasm="$tmp_dir/list-entry-test.core.wasm"
list_entry_test_embedded="$tmp_dir/list-entry-test.embedded.wasm"
list_entry_test_component="$tmp_dir/list-entry-test.component.wasm"
list_entry_oob_wat="$tmp_dir/list-entry-first-oob.wat"
list_entry_oob_wit="$tmp_dir/list-entry-first-oob.wit"
list_entry_oob_core_wasm="$tmp_dir/list-entry-first-oob.core.wasm"
list_entry_oob_embedded="$tmp_dir/list-entry-first-oob.embedded.wasm"
list_entry_oob_component="$tmp_dir/list-entry-first-oob.component.wasm"
option_generated_wat="$tmp_dir/option-generated.wat"
option_generated_wit="$tmp_dir/option-generated.wit"
option_core_wasm="$tmp_dir/option.core.wasm"
option_embedded="$tmp_dir/option.embedded.wasm"
option_component="$tmp_dir/option.component.wasm"
option_test_wit="$tmp_dir/option-test.wit"
option_test_wat="$tmp_dir/option-test.wat"
option_test_core_wasm="$tmp_dir/option-test.core.wasm"
option_test_embedded="$tmp_dir/option-test.embedded.wasm"
option_test_component="$tmp_dir/option-test.component.wasm"
option_invalid_tag_wat="$tmp_dir/option-invalid-tag.wat"
option_invalid_tag_core_wasm="$tmp_dir/option-invalid-tag.core.wasm"
option_invalid_tag_embedded="$tmp_dir/option-invalid-tag.embedded.wasm"
option_invalid_tag_component="$tmp_dir/option-invalid-tag.component.wasm"
option_text_generated_wat="$tmp_dir/option-text-generated.wat"
option_text_generated_wit="$tmp_dir/option-text-generated.wit"
option_text_core_wasm="$tmp_dir/option-text.core.wasm"
option_text_embedded="$tmp_dir/option-text.embedded.wasm"
option_text_component="$tmp_dir/option-text.component.wasm"
option_text_test_wit="$tmp_dir/option-text-test.wit"
option_text_test_wat="$tmp_dir/option-text-test.wat"
option_text_test_core_wasm="$tmp_dir/option-text-test.core.wasm"
option_text_test_embedded="$tmp_dir/option-text-test.embedded.wasm"
option_text_test_component="$tmp_dir/option-text-test.component.wasm"
option_text_invalid_tag_wat="$tmp_dir/option-text-invalid-tag.wat"
option_text_invalid_tag_core_wasm="$tmp_dir/option-text-invalid-tag.core.wasm"
option_text_invalid_tag_embedded="$tmp_dir/option-text-invalid-tag.embedded.wasm"
option_text_invalid_tag_component="$tmp_dir/option-text-invalid-tag.component.wasm"
option_text_invalid_span_wat="$tmp_dir/option-text-invalid-span.wat"
option_text_invalid_span_core_wasm="$tmp_dir/option-text-invalid-span.core.wasm"
option_text_invalid_span_embedded="$tmp_dir/option-text-invalid-span.embedded.wasm"
option_text_invalid_span_component="$tmp_dir/option-text-invalid-span.component.wasm"
option_text_none_stale_wat="$tmp_dir/option-text-none-stale.wat"
option_text_none_stale_core_wasm="$tmp_dir/option-text-none-stale.core.wasm"
option_text_none_stale_embedded="$tmp_dir/option-text-none-stale.embedded.wasm"
option_text_none_stale_component="$tmp_dir/option-text-none-stale.component.wasm"
option_list_generated_wat="$tmp_dir/option-list-generated.wat"
option_list_generated_wit="$tmp_dir/option-list-generated.wit"
option_list_core_wasm="$tmp_dir/option-list.core.wasm"
option_list_embedded="$tmp_dir/option-list.embedded.wasm"
option_list_component="$tmp_dir/option-list.component.wasm"
option_list_test_wit="$tmp_dir/option-list-test.wit"
option_list_test_wat="$tmp_dir/option-list-test.wat"
option_list_test_core_wasm="$tmp_dir/option-list-test.core.wasm"
option_list_test_embedded="$tmp_dir/option-list-test.embedded.wasm"
option_list_test_component="$tmp_dir/option-list-test.component.wasm"
option_list_invalid_tag_wat="$tmp_dir/option-list-invalid-tag.wat"
option_list_invalid_tag_core_wasm="$tmp_dir/option-list-invalid-tag.core.wasm"
option_list_invalid_tag_embedded="$tmp_dir/option-list-invalid-tag.embedded.wasm"
option_list_invalid_tag_component="$tmp_dir/option-list-invalid-tag.component.wasm"
option_list_invalid_span_wat="$tmp_dir/option-list-invalid-span.wat"
option_list_invalid_span_core_wasm="$tmp_dir/option-list-invalid-span.core.wasm"
option_list_invalid_span_embedded="$tmp_dir/option-list-invalid-span.embedded.wasm"
option_list_invalid_span_component="$tmp_dir/option-list-invalid-span.component.wasm"
option_list_none_stale_wat="$tmp_dir/option-list-none-stale.wat"
option_list_none_stale_core_wasm="$tmp_dir/option-list-none-stale.core.wasm"
option_list_none_stale_embedded="$tmp_dir/option-list-none-stale.embedded.wasm"
option_list_none_stale_component="$tmp_dir/option-list-none-stale.component.wasm"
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

option_resource_wit_source="$repo_root/src/build/recursive_producer_option_resource.wit"
option_resource_wit_snapshot="$repo_root/examples/p3-runtime/wit/recursive-producer-option-resource.wit"
option_resource_abi_probe_wit="$tmp_dir/option-resource-abi-probe.wit"
option_resource_abi_probe_core_wat="$tmp_dir/option-resource-abi-probe.core.wat"
option_resource_abi_probe_core_wasm="$tmp_dir/option-resource-abi-probe.core.wasm"
option_resource_abi_probe_embedded="$tmp_dir/option-resource-abi-probe.embedded.wasm"
option_resource_abi_probe_component="$tmp_dir/option-resource-abi-probe.component.wasm"
option_resource_abi_probe_component_wit="$tmp_dir/option-resource-abi-probe.component.wit"
option_resource_generated_wat="$tmp_dir/option-resource-generated.wat"
option_resource_generated_wit="$tmp_dir/option-resource-generated.wit"
option_resource_core_wasm="$tmp_dir/option-resource.core.wasm"
option_resource_embedded="$tmp_dir/option-resource.embedded.wasm"
option_resource_component="$tmp_dir/option-resource.component.wasm"
option_resource_invalid_tag_wat="$tmp_dir/option-resource-invalid-tag.wat"
option_resource_invalid_tag_core_wasm="$tmp_dir/option-resource-invalid-tag.core.wasm"
option_resource_invalid_tag_embedded="$tmp_dir/option-resource-invalid-tag.embedded.wasm"
option_resource_invalid_tag_component="$tmp_dir/option-resource-invalid-tag.component.wasm"
option_resource_none_stale_wat="$tmp_dir/option-resource-none-stale.wat"
option_resource_none_stale_core_wasm="$tmp_dir/option-resource-none-stale.core.wasm"
option_resource_none_stale_embedded="$tmp_dir/option-resource-none-stale.embedded.wasm"
option_resource_none_stale_component="$tmp_dir/option-resource-none-stale.component.wasm"

test -x "$do_bin"
test -x "$toolchain_bin"
test -f "$source"
test -f "$probe_wit"
test -f "$runner_dir/Cargo.toml"
test -f "$runner_dir/src/bin/recursive_producer_abi.rs"
test -f "$option_resource_wit_source"
test -f "$option_resource_wit_snapshot"
cmp "$option_resource_wit_source" "$option_resource_wit_snapshot"

read -r option_resource_wit_hash _ < <(sha256sum "$option_resource_wit_source")
if [[ "$option_resource_wit_hash" != "ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b" ]]; then
  printf 'unexpected option-resource WIT hash %s\n' "$option_resource_wit_hash" >&2
  exit 1
fi

python3 - "$option_resource_wit_snapshot" "$option_resource_abi_probe_wit" <<'PY'
import pathlib
import re
import sys

source_path, output_path = map(pathlib.Path, sys.argv[1:])
source = source_path.read_text()
package = re.search(r"(?m)^package [^\n]+;$", source)
if package is None:
    raise SystemExit("missing option-resource WIT package declaration")

interfaces = []
for name in ("types", "source"):
    pattern = re.compile(rf"(?ms)^interface {re.escape(name)}\s*\{{.*?^\}}")
    matches = list(pattern.finditer(source))
    if len(matches) != 1:
        raise SystemExit(f"expected one option-resource {name} interface, found {len(matches)}")
    interfaces.append(matches[0].group(0))

world = """world option-resource-abi-probe {
  import types;
  import source;
  export inspect: func(seed: u32) -> u64;
}
"""
output_path.write_text(package.group(0) + "\n\n" + "\n\n".join(interfaces) + "\n\n" + world)
PY

cat > "$option_resource_abi_probe_core_wat" <<'WAT'
(module
  (type $make-ticket (func (param i32 i32)))
  (type $resource-drop (func (param i32)))
  (import "do:recursive-producer-option-resource/source@0.1.0" "make-ticket"
    (func $make-ticket (type $make-ticket)))
  (import "do:recursive-producer-option-resource/types@0.1.0" "[resource-drop]ticket"
    (func $ticket-drop (type $resource-drop)))
  (memory (export "memory") 1)
  (func (export "inspect") (param $seed i32) (result i64)
    (local $result-area i32)
    (local $tag i32)
    (local $ticket i32)
    i32.const 16
    local.set $result-area
    local.get $seed
    local.get $result-area
    call $make-ticket
    local.get $result-area
    i32.load8_u
    local.set $tag
    local.get $result-area
    i32.load offset=4
    local.set $ticket
    local.get $tag
    i32.const 1
    i32.eq
    if
      local.get $ticket
      call $ticket-drop
    end
    local.get $ticket
    i64.extend_i32_u
    i64.const 32
    i64.shl
    local.get $tag
    i64.extend_i32_u
    i64.or
  )
)
WAT

"$toolchain_bin" parse-core "$option_resource_abi_probe_core_wat" \
  -o "$option_resource_abi_probe_core_wasm"
"$toolchain_bin" embed-component "$option_resource_abi_probe_wit" \
  "$option_resource_abi_probe_core_wasm" option-resource-abi-probe \
  --features none -o "$option_resource_abi_probe_embedded"
"$toolchain_bin" new-component "$option_resource_abi_probe_embedded" \
  -o "$option_resource_abi_probe_component"
"$toolchain_bin" validate-component "$option_resource_abi_probe_component" \
  --features none
"$toolchain_bin" component-wit "$option_resource_abi_probe_component" \
  > "$option_resource_abi_probe_component_wit"
rg -Fq 'make-ticket: func(seed: u32) -> option<ticket>' "$option_resource_abi_probe_component_wit"
rg -Fq 'export inspect: func(seed: u32) -> u64' "$option_resource_abi_probe_component_wit"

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
test -f "$list_entry_source"
test -f "$list_entry_wit_source"
test -f "$list_entry_wit_snapshot"
test -f "$option_source"
test -f "$option_wit_source"
test -f "$option_wit_snapshot"
cmp "$option_wit_source" "$option_wit_snapshot"
test -f "$option_text_source"
test -f "$option_text_wit_source"
test -f "$option_text_wit_snapshot"
cmp "$option_text_wit_source" "$option_text_wit_snapshot"
test -f "$option_list_source"
test -f "$option_list_wit_source"
test -f "$option_list_wit_snapshot"
cmp "$option_list_wit_source" "$option_list_wit_snapshot"
test -f "$option_resource_source"
build_registered_component scalar "$scalar_source" "$scalar_wit_source" \
  recursive-producer-scalar "$scalar_generated_wat" "$scalar_generated_wit" \
  "$scalar_core_wasm" "$scalar_embedded" "$scalar_component"
build_registered_component tuple-list "$tuple_list_source" "$tuple_list_wit_source" \
  recursive-producer-tuple-list "$tuple_list_generated_wat" "$tuple_list_generated_wit" \
  "$tuple_list_core_wasm" "$tuple_list_embedded" "$tuple_list_component"
build_registered_component list-entry "$list_entry_source" "$list_entry_wit_snapshot" \
  recursive-producer-list-entry "$list_entry_generated_wat" "$list_entry_generated_wit" \
  "$list_entry_core_wasm" "$list_entry_embedded" "$list_entry_component"
build_registered_component option-u32 "$option_source" "$option_wit_snapshot" \
  recursive-producer-option-u32 "$option_generated_wat" "$option_generated_wit" \
  "$option_core_wasm" "$option_embedded" "$option_component"
build_registered_component option-text "$option_text_source" "$option_text_wit_snapshot" \
  recursive-producer-option-text "$option_text_generated_wat" "$option_text_generated_wit" \
  "$option_text_core_wasm" "$option_text_embedded" "$option_text_component"
build_registered_component option-list "$option_list_source" "$option_list_wit_snapshot" \
  recursive-producer-option-list "$option_list_generated_wat" "$option_list_generated_wit" \
  "$option_list_core_wasm" "$option_list_embedded" "$option_list_component"
build_registered_component option-resource "$option_resource_source" "$option_resource_wit_snapshot" \
  recursive-producer-option-resource "$option_resource_generated_wat" "$option_resource_generated_wit" \
  "$option_resource_core_wasm" "$option_resource_embedded" "$option_resource_component"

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
needle = "    call $producer-source\n"
replacement = needle + (
    "    local.get $payload\n"
    "    i32.const 99\n"
    "    i32.store8\n"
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

python3 - "$option_resource_generated_wat" "$option_resource_invalid_tag_wat" "$option_resource_none_stale_wat" <<'PY'
import pathlib
import re
import sys

generated_path, invalid_tag_path, none_stale_path = map(pathlib.Path, sys.argv[1:])
wat = generated_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option-resource source call, found {len(matches)}")

match = matches[0]
source_call_text = match.group(0)
invalid_tag_mutation = (
    source_call_text
    + "    (local.get $payload)\n"
    + "    i32.const 2\n"
    + "    i32.store8\n"
)
none_stale_mutation = (
    source_call_text
    + "    (local.get $payload)\n"
    + "    i32.const 2147483647\n"
    + "    i32.store offset=4\n"
)
invalid_tag_path.write_text(wat[:match.start()] + invalid_tag_mutation + wat[match.end():])
none_stale_path.write_text(wat[:match.start()] + none_stale_mutation + wat[match.end():])
PY

"$toolchain_bin" parse-core "$option_resource_invalid_tag_wat" -o "$option_resource_invalid_tag_core_wasm"
"$toolchain_bin" embed-component "$option_resource_generated_wit" "$option_resource_invalid_tag_core_wasm" recursive-producer-option-resource \
  --features component-async-map -o "$option_resource_invalid_tag_embedded"
"$toolchain_bin" new-component "$option_resource_invalid_tag_embedded" -o "$option_resource_invalid_tag_component"
"$toolchain_bin" validate-component "$option_resource_invalid_tag_component" --features component-async-map

"$toolchain_bin" parse-core "$option_resource_none_stale_wat" -o "$option_resource_none_stale_core_wasm"
"$toolchain_bin" embed-component "$option_resource_generated_wit" "$option_resource_none_stale_core_wasm" recursive-producer-option-resource \
  --features component-async-map -o "$option_resource_none_stale_embedded"
"$toolchain_bin" new-component "$option_resource_none_stale_embedded" -o "$option_resource_none_stale_component"
"$toolchain_bin" validate-component "$option_resource_none_stale_component" --features component-async-map

python3 - "$option_text_generated_wit" "$option_text_generated_wat" "$option_text_test_wit" "$option_text_test_wat" <<'PY'
import pathlib
import re
import sys

generated_wit, generated_wat, test_wit, test_wat = map(pathlib.Path, sys.argv[1:])
wit = generated_wit.read_text()
world = re.compile(r"(world recursive-producer-option-text\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\n"
    r"  export frame-free-head: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one option-text producer world, found {replacements}")
test_wit.write_text(wit)

wat = generated_wat.read_text().rstrip()
for global_name in ("$list-allocation-count", "$list-release-count", "$frame-free-head"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing option-text producer counter global {global_name}")
if not wat.endswith(")"):
    raise SystemExit("generated option-text Core WAT does not end with a module delimiter")
counter_exports = '''
  (func (export "allocation-count") (result i32)
    global.get $list-allocation-count
  )
  (func (export "release-count") (result i32)
    global.get $list-release-count
  )
  (func (export "frame-free-head") (result i32)
    global.get $frame-free-head
  )
'''
test_wat.write_text(wat[:-1] + counter_exports + ")\n")
PY

"$toolchain_bin" parse-core "$option_text_test_wat" -o "$option_text_test_core_wasm"
"$toolchain_bin" embed-component "$option_text_test_wit" "$option_text_test_core_wasm" recursive-producer-option-text \
  --features component-async-map -o "$option_text_test_embedded"
"$toolchain_bin" new-component "$option_text_test_embedded" -o "$option_text_test_component"
"$toolchain_bin" validate-component "$option_text_test_component" --features component-async-map

python3 - "$option_list_generated_wit" "$option_list_generated_wat" "$option_list_test_wit" "$option_list_test_wat" <<'PY'
import pathlib
import re
import sys

generated_wit, generated_wat, test_wit, test_wat = map(pathlib.Path, sys.argv[1:])
wit = generated_wit.read_text()
world = re.compile(r"(world recursive-producer-option-list\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one option-list producer world, found {replacements}")
test_wit.write_text(wit)

wat = generated_wat.read_text().rstrip()
for global_name in ("$list-allocation-count", "$list-release-count"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing option-list producer counter global {global_name}")
if not wat.endswith(")"):
    raise SystemExit("generated option-list Core WAT does not end with a module delimiter")
counter_exports = '''
  (func (export "allocation-count") (result i32)
    global.get $list-allocation-count
  )
  (func (export "release-count") (result i32)
    global.get $list-release-count
  )
'''
test_wat.write_text(wat[:-1] + counter_exports + ")\n")
PY

"$toolchain_bin" parse-core "$option_list_test_wat" -o "$option_list_test_core_wasm"
"$toolchain_bin" embed-component "$option_list_test_wit" "$option_list_test_core_wasm" recursive-producer-option-list \
  --features component-async-map -o "$option_list_test_embedded"
"$toolchain_bin" new-component "$option_list_test_embedded" -o "$option_list_test_component"
"$toolchain_bin" validate-component "$option_list_test_component" --features component-async-map

python3 - "$option_list_test_wat" "$option_list_invalid_tag_wat" "$option_list_invalid_span_wat" "$option_list_none_stale_wat" <<'PY'
import pathlib
import re
import sys

test_wat_path, invalid_tag_path, invalid_span_path, none_stale_path = map(pathlib.Path, sys.argv[1:])
wat = test_wat_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option-list source call, found {len(matches)}")

match = matches[0]

def insert_after_source_call(instructions):
    return wat[:match.end()] + instructions + wat[match.end():]


invalid_tag = (
    "    (local.get $payload)\n"
    "    i32.const 2\n"
    "    i32.store8\n"
)
invalid_tag_path.write_text(insert_after_source_call(invalid_tag))

invalid_span = (
    "    (local.get $payload)\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    i32.store offset=4\n"
    "    (local.get $payload)\n"
    "    i32.const 1\n"
    "    i32.store offset=8\n"
)
invalid_span_path.write_text(insert_after_source_call(invalid_span))

none_stale = (
    "    (local.get $payload)\n"
    "    i32.const 0\n"
    "    i32.store8\n"
    "    (local.get $payload)\n"
    "    memory.size\n"
    "    i32.const 16\n"
    "    i32.shl\n"
    "    i32.store offset=4\n"
    "    (local.get $payload)\n"
    "    i32.const 1\n"
    "    i32.store offset=8\n"
)
none_stale_path.write_text(insert_after_source_call(none_stale))
PY

"$toolchain_bin" parse-core "$option_list_invalid_tag_wat" -o "$option_list_invalid_tag_core_wasm"
"$toolchain_bin" embed-component "$option_list_test_wit" "$option_list_invalid_tag_core_wasm" recursive-producer-option-list \
  --features component-async-map -o "$option_list_invalid_tag_embedded"
"$toolchain_bin" new-component "$option_list_invalid_tag_embedded" -o "$option_list_invalid_tag_component"
"$toolchain_bin" validate-component "$option_list_invalid_tag_component" --features component-async-map

"$toolchain_bin" parse-core "$option_list_invalid_span_wat" -o "$option_list_invalid_span_core_wasm"
"$toolchain_bin" embed-component "$option_list_test_wit" "$option_list_invalid_span_core_wasm" recursive-producer-option-list \
  --features component-async-map -o "$option_list_invalid_span_embedded"
"$toolchain_bin" new-component "$option_list_invalid_span_embedded" -o "$option_list_invalid_span_component"
"$toolchain_bin" validate-component "$option_list_invalid_span_component" --features component-async-map

"$toolchain_bin" parse-core "$option_list_none_stale_wat" -o "$option_list_none_stale_core_wasm"
"$toolchain_bin" embed-component "$option_list_test_wit" "$option_list_none_stale_core_wasm" recursive-producer-option-list \
  --features component-async-map -o "$option_list_none_stale_embedded"
"$toolchain_bin" new-component "$option_list_none_stale_embedded" -o "$option_list_none_stale_component"
"$toolchain_bin" validate-component "$option_list_none_stale_component" --features component-async-map

python3 - "$option_text_test_wat" "$option_text_invalid_tag_wat" <<'PY'
import pathlib
import re
import sys

test_wat_path, invalid_tag_wat_path = map(pathlib.Path, sys.argv[1:])
wat = test_wat_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option-text source call, found {len(matches)}")

match = matches[0]
mutation = (
    match.group(0)
    + "    (local.get $payload)\n"
    + "    i32.const 2\n"
    + "    i32.store8\n"
)
invalid_tag_wat_path.write_text(wat[:match.start()] + mutation + wat[match.end():])
PY

"$toolchain_bin" parse-core "$option_text_invalid_tag_wat" -o "$option_text_invalid_tag_core_wasm"
"$toolchain_bin" embed-component "$option_text_test_wit" "$option_text_invalid_tag_core_wasm" recursive-producer-option-text \
  --features component-async-map -o "$option_text_invalid_tag_embedded"
"$toolchain_bin" new-component "$option_text_invalid_tag_embedded" -o "$option_text_invalid_tag_component"
"$toolchain_bin" validate-component "$option_text_invalid_tag_component" --features component-async-map

python3 - "$option_text_test_wat" "$option_text_invalid_span_wat" <<'PY'
import pathlib
import re
import sys

test_wat_path, invalid_span_wat_path = map(pathlib.Path, sys.argv[1:])
wat = test_wat_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option-text source call, found {len(matches)}")

match = matches[0]
mutation = (
    match.group(0)
    + "    (local.get $payload)\n"
    + "    memory.size\n"
    + "    i32.const 16\n"
    + "    i32.shl\n"
    + "    i32.store offset=4\n"
    + "    (local.get $payload)\n"
    + "    i32.const 1\n"
    + "    i32.store offset=8\n"
)
invalid_span_wat_path.write_text(wat[:match.start()] + mutation + wat[match.end():])
PY

"$toolchain_bin" parse-core "$option_text_invalid_span_wat" -o "$option_text_invalid_span_core_wasm"
"$toolchain_bin" embed-component "$option_text_test_wit" "$option_text_invalid_span_core_wasm" recursive-producer-option-text \
  --features component-async-map -o "$option_text_invalid_span_embedded"
"$toolchain_bin" new-component "$option_text_invalid_span_embedded" -o "$option_text_invalid_span_component"
"$toolchain_bin" validate-component "$option_text_invalid_span_component" --features component-async-map

python3 - "$option_text_test_wat" "$option_text_none_stale_wat" <<'PY'
import pathlib
import re
import sys

test_wat_path, none_stale_wat_path = map(pathlib.Path, sys.argv[1:])
wat = test_wat_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option-text source call, found {len(matches)}")

match = matches[0]
mutation = (
    match.group(0)
    + "    (local.get $payload)\n"
    + "    i32.const 0\n"
    + "    i32.store8\n"
    + "    (local.get $payload)\n"
    + "    memory.size\n"
    + "    i32.const 16\n"
    + "    i32.shl\n"
    + "    i32.store offset=4\n"
    + "    (local.get $payload)\n"
    + "    i32.const 1\n"
    + "    i32.store offset=8\n"
)
none_stale_wat_path.write_text(wat[:match.start()] + mutation + wat[match.end():])
PY

"$toolchain_bin" parse-core "$option_text_none_stale_wat" -o "$option_text_none_stale_core_wasm"
"$toolchain_bin" embed-component "$option_text_test_wit" "$option_text_none_stale_core_wasm" recursive-producer-option-text \
  --features component-async-map -o "$option_text_none_stale_embedded"
"$toolchain_bin" new-component "$option_text_none_stale_embedded" -o "$option_text_none_stale_component"
"$toolchain_bin" validate-component "$option_text_none_stale_component" --features component-async-map

python3 - "$option_generated_wit" "$option_generated_wat" "$option_test_wit" "$option_test_wat" <<'PY'
import pathlib
import re
import sys

generated_wit, generated_wat, test_wit, test_wat = map(pathlib.Path, sys.argv[1:])
wit = generated_wit.read_text()
world = re.compile(r"(world recursive-producer-option-u32\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\n"
    r"  export frame-free-head: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one option producer world, found {replacements}")
test_wit.write_text(wit)

wat = generated_wat.read_text().rstrip()
for global_name in ("$list-allocation-count", "$list-release-count", "$frame-free-head"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing option producer counter global {global_name}")
if not wat.endswith(")"):
    raise SystemExit("generated option Core WAT does not end with a module delimiter")
counter_exports = '''
  (func (export "allocation-count") (result i32)
    global.get $list-allocation-count
  )
  (func (export "release-count") (result i32)
    global.get $list-release-count
  )
  (func (export "frame-free-head") (result i32)
    global.get $frame-free-head
  )
'''
wat = wat[:-1] + counter_exports + ")\n"
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option source call, found {len(matches)}")

# Keep the canonical u8 discriminant but make its adjacent padding nonzero.
padding_mutation = (
    matches[0].group(0)
    + "    (local.get $payload)\n"
    + "    i32.const 255\n"
    + "    i32.store8 offset=1\n"
)
wat = source_call.sub(padding_mutation, wat, count=1)
test_wat.write_text(wat)
PY

"$toolchain_bin" parse-core "$option_test_wat" -o "$option_test_core_wasm"
"$toolchain_bin" embed-component "$option_test_wit" "$option_test_core_wasm" recursive-producer-option-u32 \
  --features component-async-map -o "$option_test_embedded"
"$toolchain_bin" new-component "$option_test_embedded" -o "$option_test_component"
"$toolchain_bin" validate-component "$option_test_component" --features component-async-map

python3 - "$option_test_wat" "$option_invalid_tag_wat" <<'PY'
import pathlib
import re
import sys

test_wat_path, invalid_tag_wat_path = map(pathlib.Path, sys.argv[1:])
wat = test_wat_path.read_text()
source_call = re.compile(
    r"    \(local\.get \$input-0\)\n"
    r"    \(local\.get \$payload\)\n"
    r"    call \$producer-source\n"
)
matches = list(source_call.finditer(wat))
if len(matches) != 1:
    raise SystemExit(f"expected one option source call, found {len(matches)}")

mutation = (
    matches[0].group(0)
    + "    (local.get $payload)\n"
    + "    i32.const 2\n"
    + "    i32.store8\n"
)
invalid_tag_wat_path.write_text(source_call.sub(mutation, wat, count=1))
PY

"$toolchain_bin" parse-core "$option_invalid_tag_wat" -o "$option_invalid_tag_core_wasm"
"$toolchain_bin" embed-component "$option_test_wit" "$option_invalid_tag_core_wasm" recursive-producer-option-u32 \
  --features component-async-map -o "$option_invalid_tag_embedded"
"$toolchain_bin" new-component "$option_invalid_tag_embedded" -o "$option_invalid_tag_component"
"$toolchain_bin" validate-component "$option_invalid_tag_component" --features component-async-map

python3 - "$list_entry_generated_wit" "$list_entry_generated_wat" "$list_entry_test_wit" "$list_entry_test_wat" <<'PY'
import pathlib
import re
import sys

generated_wit, generated_wat, test_wit, test_wat = map(pathlib.Path, sys.argv[1:])
wit = generated_wit.read_text()
world = re.compile(r"(world recursive-producer-list-entry\s*\{)([\s\S]*?)(\n\})")
wit, replacements = world.subn(
    r"\1\2\n  export allocation-count: func() -> u32;\n"
    r"  export release-count: func() -> u32;\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one ListEntry producer world, found {replacements}")
test_wit.write_text(wit)

wat = generated_wat.read_text().rstrip()
for global_name in ("$list-allocation-count", "$list-release-count"):
    if f"(global {global_name}" not in wat:
        raise SystemExit(f"missing guest counter global {global_name}")
if not wat.endswith(")"):
    raise SystemExit("generated ListEntry core WAT does not end with a module delimiter")
counter_exports = '''
  (func (export "allocation-count") (result i32)
    global.get $list-allocation-count
  )
  (func (export "release-count") (result i32)
    global.get $list-release-count
  )
'''
test_wat.write_text(wat[:-1] + counter_exports + ")\n")
PY

python3 - "$list_entry_test_wit" "$list_entry_oob_wit" <<'PY'
import pathlib
import re
import sys

test_wit_path, oob_wit_path = map(pathlib.Path, sys.argv[1:])
wit = test_wit_path.read_text()
world = re.compile(r"(world recursive-producer-list-entry\s*\{)([\s\S]*?)(\n\})")
extra_exports = (
    "  export test-realloc-count: func() -> u32;\n"
    "  export test-release-count: func() -> u32;\n"
    "  export test-release-order: func() -> u32;\n"
    "  export test-source-return-count: func() -> u32;\n"
    "  export test-oob-pointer: func() -> u32;\n"
    "  export test-memory-pages: func() -> u32;"
)
wit, replacements = world.subn(
    r"\1\2\n" + extra_exports + r"\3",
    wit,
)
if replacements != 1:
    raise SystemExit(f"expected one ListEntry producer world, found {replacements}")
oob_wit_path.write_text(wit)
PY

"$toolchain_bin" parse-core "$list_entry_test_wat" -o "$list_entry_test_core_wasm"
"$toolchain_bin" embed-component "$list_entry_test_wit" "$list_entry_test_core_wasm" recursive-producer-list-entry \
  --features component-async-map -o "$list_entry_test_embedded"
"$toolchain_bin" new-component "$list_entry_test_embedded" -o "$list_entry_test_component"
"$toolchain_bin" validate-component "$list_entry_test_component" --features component-async-map
python3 "$repo_root/examples/p3-runtime/inject_recursive_producer_test_allocator.py" \
  --boundary list-entry-first-allocation-oob "$list_entry_test_wat" "$list_entry_oob_wat"
"$toolchain_bin" parse-core "$list_entry_oob_wat" -o "$list_entry_oob_core_wasm"
"$toolchain_bin" embed-component "$list_entry_oob_wit" "$list_entry_oob_core_wasm" recursive-producer-list-entry \
  --features component-async-map -o "$list_entry_oob_embedded"
"$toolchain_bin" new-component "$list_entry_oob_embedded" -o "$list_entry_oob_component"
"$toolchain_bin" validate-component "$list_entry_oob_component" --features component-async-map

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

option_resource_abi_output=$("$runner" "$option_resource_abi_probe_component" option-resource-abi \
  "$option_resource_abi_probe_component_wit")
printf '%s\n' "$option_resource_abi_output"
rg -Fq 'case=option-resource-abi' <<<"$option_resource_abi_output"
rg -Fq 'none-tag=0' <<<"$option_resource_abi_output"
rg -Fq 'some-tag=1' <<<"$option_resource_abi_output"
rg -Fq 'root-tag-offset=0 root-payload-offset=4 root-byte-size=8 root-alignment=4' \
  <<<"$option_resource_abi_output"
rg -Fq 'handle-type=i32 core-words=[i32, i32] source-core-signature=(i32, i32) -> []' \
  <<<"$option_resource_abi_output"
rg -Fq 'resource-drop=[resource-drop]ticket' <<<"$option_resource_abi_output"
rg -Fq 'source-calls=2 resource-created=1 resource-drops=1 sink-calls=0 table-empty-after-none=true table-empty-after-some=true' \
  <<<"$option_resource_abi_output"

list_entry_bin=do-p3-g6-2-list-owned-record-producer-abi
cargo build --quiet --locked --manifest-path "$runner_dir/Cargo.toml" --bin "$list_entry_bin"
list_entry_runner="$cargo_target_dir/debug/$list_entry_bin"
test -x "$list_entry_runner"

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

run_option_mode() {
  local mode="$1"
  local output
  output=$("$runner" "$option_test_component" "option-$mode")
  printf '%s\n' "$output"
  rg -Fq "case=option-$mode" <<<"$output"
  rg -Fq 'resource-created=0 resource-drops=0' <<<"$output"
  rg -Fq 'allocations=0 releases=0' <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
  if [[ "$mode" == ready ]]; then
    rg -Fq 'received=[Some(41), None]' <<<"$output"
    rg -Fq 'stale-frame-reused=true' <<<"$output"
  fi
}

run_option_text_mode() {
  local mode="$1"
  local expected_received="$2"
  local expected_result="$3"
  local expected_source_calls="$4"
  local expected_sink_calls="$5"
  local expected_allocations="$6"
  local expected_releases="$7"
  local output
  output=$("$runner" "$option_text_test_component" "option-text-$mode")
  printf '%s\n' "$output"
  rg -Fq "case=option-text-$mode" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq "source-calls=$expected_source_calls" <<<"$output"
  rg -Fq "sink-calls=$expected_sink_calls" <<<"$output"
  rg -Fq "allocations=$expected_allocations releases=$expected_releases" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
  if [[ "$mode" == ready ]]; then
    rg -Fq 'stale-frame-reused=true' <<<"$output"
  fi
}

run_option_list_mode() {
  local component="$1"
  shift
  local mode="$1"
  local expected_received="$2"
  local expected_result="$3"
  local expected_source_calls="$4"
  local expected_sink_calls="$5"
  local expected_allocations="$6"
  local expected_releases="$7"
  local output
  output=$("$runner" "$component" "option-list-$mode")
  printf '%s\n' "$output"
  rg -Fq "case=option-list-$mode" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq "source-calls=$expected_source_calls" <<<"$output"
  rg -Fq "sink-calls=$expected_sink_calls" <<<"$output"
  rg -Fq "allocations=$expected_allocations releases=$expected_releases" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

run_option_resource_mode() {
  local component="$1"
  shift
  local mode="$1"
  local expected_received="$2"
  local expected_result="$3"
  local expected_source_calls="$4"
  local expected_created="$5"
  local expected_guest_drops="$6"
  local expected_host_drops="$7"
  local expected_sink_calls="$8"
  local output
  output=$("$runner" "$component" "option-resource-$mode")
  printf '%s\n' "$output"
  rg -Fq "case=option-resource-$mode received=$expected_received" <<<"$output"
  rg -Fq "source-calls=$expected_source_calls resource-created=$expected_created guest-resource-drops=$expected_guest_drops host-resource-drops=$expected_host_drops sink-calls=$expected_sink_calls" \
    <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
}

run_option_text_mode ready '[Some("hello"), Some(""), None]' 'Ok(())' 3 3 1 1
run_option_text_mode pending '[Some("hello")]' 'Ok(())' 1 1 1 1
run_option_text_mode sink-error-before '[]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode sink-error-after '[Some("hello")]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode cancel-before-transfer '[]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode cancel-after-transfer '[Some("hello")]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode early-drop-before-transfer '[]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode early-drop-after-transfer '[Some("hello")]' 'Err(Pipe)' 1 1 1 1
run_option_text_mode repeat '[Some("hello"), Some("hello"), Some("hello"), Some("hello")]' 'Ok(())' 4 4 4 4
run_option_text_mode invalid '[]' 'Err(InvalidMode)' 0 0 0 0

option_text_invalid_tag_output=$("$runner" "$option_text_invalid_tag_component" option-text-invalid-tag)
printf '%s\n' "$option_text_invalid_tag_output"
rg -Fq 'case=option-text-invalid-tag failure=wasmtime-trap' <<<"$option_text_invalid_tag_output"
rg -Fq 'source-calls=1' <<<"$option_text_invalid_tag_output"
rg -Fq 'sink-calls=0' <<<"$option_text_invalid_tag_output"
rg -Fq 'table-empty=true' <<<"$option_text_invalid_tag_output"

option_text_invalid_span_output=$("$runner" "$option_text_invalid_span_component" option-text-invalid-span)
printf '%s\n' "$option_text_invalid_span_output"
rg -Fq 'case=option-text-invalid-span failure=payload-span-validation result=Err(InvalidMode)' <<<"$option_text_invalid_span_output"
rg -Fq 'source-calls=1 sink-calls=0' <<<"$option_text_invalid_span_output"
rg -Fq 'allocations=1 releases=0' <<<"$option_text_invalid_span_output"
rg -Fq 'table-empty=true' <<<"$option_text_invalid_span_output"

option_text_none_stale_output=$("$runner" "$option_text_none_stale_component" option-text-none-stale)
printf '%s\n' "$option_text_none_stale_output"
rg -Fq 'case=option-text-none-stale' <<<"$option_text_none_stale_output"
rg -Fq 'received=[None]' <<<"$option_text_none_stale_output"
rg -Fq 'result=Ok(())' <<<"$option_text_none_stale_output"
rg -Fq 'source-calls=1' <<<"$option_text_none_stale_output"
rg -Fq 'sink-calls=1' <<<"$option_text_none_stale_output"
rg -Fq 'allocations=0 releases=0' <<<"$option_text_none_stale_output"
rg -Fq 'table-empty=true' <<<"$option_text_none_stale_output"

run_list_entry_mode() {
  local mode="$1"
  local expected_received="$2"
  local expected_result="$3"
  local expected_created="$4"
  local expected_guest_spans="$5"
  local output
  output=$("$list_entry_runner" "$list_entry_test_component" "$mode" "do:recursive-producer-list-entry")
  printf '%s\n' "$output"
  rg -Fq "mode=$mode" <<<"$output"
  rg -Fq "received=$expected_received" <<<"$output"
  rg -Fq "resource-created=$expected_created resource-drops=$expected_created" <<<"$output"
  rg -Fq "guest-list-spans allocated=$expected_guest_spans released=$expected_guest_spans" <<<"$output"
  rg -Fq "result=$expected_result" <<<"$output"
  rg -Fq 'table-empty=true' <<<"$output"
  rg -Fq 'layout=record-offset:64 record-byte-size:12 record-alignment:4 values-pointer-offset:0 values-length-offset:4 ticket-offset:8 list-stride:4 list-capacity:3 stream-capacity:1' <<<"$output"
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
run_option_mode ready
run_option_mode pending
run_option_mode sink-error-before
run_option_mode sink-error-after
run_option_mode cancel-before-transfer
run_option_mode cancel-after-transfer
run_option_mode early-drop-before-transfer
run_option_mode early-drop-after-transfer
run_option_mode repeat
run_option_mode invalid
option_invalid_tag_output=$("$runner" "$option_invalid_tag_component" option-invalid-tag)
printf '%s\n' "$option_invalid_tag_output"
rg -Fq 'case=option-invalid-tag failure=wasmtime-trap' <<<"$option_invalid_tag_output"
rg -Fq 'source-calls=1' <<<"$option_invalid_tag_output"
rg -Fq 'resource-created=0 resource-drops=0 sink-calls=0' <<<"$option_invalid_tag_output"
rg -Fq 'table-empty=true' <<<"$option_invalid_tag_output"
run_list_entry_mode ready '[([], 111)]' 'Ok(())' 1 0
run_list_entry_mode pending '[([11, 22], 222)]' 'Ok(())' 1 1
run_list_entry_mode sink-error-before '[]' 'Err(Pipe)' 1 1
run_list_entry_mode sink-error-after '[([12], 333)]' 'Err(Pipe)' 1 1
run_list_entry_mode cancel-before-transfer '[]' 'Err(Pipe)' 1 1
run_list_entry_mode cancel-after-transfer '[([16], 555)]' 'Err(Pipe)' 1 1
run_list_entry_mode early-drop-before-transfer '[]' 'Err(Pipe)' 1 1
run_list_entry_mode early-drop-after-transfer '[([19, 20, 21], 777)]' 'Err(Pipe)' 1 1
run_list_entry_mode repeat '[([22, 23], 888), ([22, 23], 888)]' 'Ok(())' 2 2
run_list_entry_mode invalid '[]' 'Err(InvalidMode)' 0 0

list_entry_oob_output=$("$list_entry_runner" "$list_entry_oob_component" host-result-first-allocation-oob "do:recursive-producer-list-entry")
printf '%s\n' "$list_entry_oob_output"
rg -Fq 'case=host-result-first-allocation-oob failure-surface=host-result-canonical-lowering result=Err(Wasmtime) host-error=realloc-return-beyond-end-of-memory' <<<"$list_entry_oob_output"
rg -Fq 'source-calls=1 nonempty-source-lists=1 resource-created=1 resource-drops=0 sink-calls=0' <<<"$list_entry_oob_output"
rg -Fq 'nonempty-source-lists=1' <<<"$list_entry_oob_output"
rg -Fq 'source-return-count=0 allocator-requests=1 allocator-releases=0 release-order=0x0' <<<"$list_entry_oob_output"
rg -Fq 'guest-destructor-count=0' <<<"$list_entry_oob_output"
rg -Fq 'valid-oob-pointer=true' <<<"$list_entry_oob_output"
rg -Fq 'table-empty=false host-drop-count-before-store=0 host-drop-count=1' <<<"$list_entry_oob_output"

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
    r"  export test-source-return-count: func() -> u32;\n"
    r"  export test-seed-free-block: func();\3",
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
rg -Fq 'table-empty=false host-drop-count=1' <<<"$host_lower_output"
rg -Fq 'sink-calls=0 source-return-count=0' <<<"$host_lower_output"
rg -Fq 'allocator-requests=3 allocator-releases=0 release-order=0x0' <<<"$host_lower_output"
rg -Fq 'oob-pointer=196612' <<<"$host_lower_output"
rg -Fq 'valid-oob-pointer=true valid-prior-spans-allocated=true valid-prior-spans-released=false table-empty=false' <<<"$host_lower_output"

python3 "$repo_root/examples/p3-runtime/inject_recursive_producer_test_allocator.py" \
  --boundary host-result-allocation-failure "$test_wat" "$allocation_failure_wat"
"$toolchain_bin" parse-core "$allocation_failure_wat" -o "$allocation_failure_core_wasm"
"$toolchain_bin" embed-component "$host_lower_wit" "$allocation_failure_core_wasm" recursive-producer \
  --features component-async-map -o "$allocation_failure_embedded"
"$toolchain_bin" new-component "$allocation_failure_embedded" -o "$allocation_failure_component"
"$toolchain_bin" validate-component "$allocation_failure_component" --features component-async-map

allocation_failure_output=$("$runner" "$allocation_failure_component" host-result-allocation-failure)
printf '%s\n' "$allocation_failure_output"
rg -Fq 'case=host-result-allocation-failure failure-surface=host-result-allocation result=Err(Wasmtime) host-error=allocator-memory-grow-failure' <<<"$allocation_failure_output"
rg -Fq 'source-calls=1 resource-created=1 resource-drops=0 sink-calls=0' <<<"$allocation_failure_output"
rg -Fq 'source-return-count=0 allocator-requests=3 allocator-releases=2 release-order=0x21' <<<"$allocation_failure_output"
rg -Fq 'valid-prior-spans-allocated=true valid-prior-spans-released=true seed-block-reused=true table-empty=false host-drop-count=1' <<<"$allocation_failure_output"

run_option_list_mode "$option_list_test_component" ready '[Some([]), Some([10]), Some([10, 20, 30]), None]' 'Ok(())' 4 4 2 2
run_option_list_mode "$option_list_test_component" pending '[Some([10])]' 'Ok(())' 1 1 1 1
run_option_list_mode "$option_list_test_component" sink-error-before '[]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" sink-error-after '[Some([10])]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" cancel-before-transfer '[]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" cancel-after-transfer '[Some([10])]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" early-drop-before-transfer '[]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" early-drop-after-transfer '[Some([10])]' 'Err(Pipe)' 1 1 1 1
run_option_list_mode "$option_list_test_component" repeat '[Some([10]), Some([10]), Some([10]), Some([10])]' 'Ok(())' 4 4 4 4
run_option_list_mode "$option_list_test_component" invalid '[]' 'Err(InvalidMode)' 0 0 0 0
run_option_list_mode "$option_list_test_component" over-capacity '[]' 'Err(InvalidMode)' 1 0 1 1
run_option_list_mode "$option_list_none_stale_component" none-stale '[None]' 'Ok(())' 1 1 0 0

run_option_resource_mode "$option_resource_component" ready '[Some(41), None]' 'Ok(())' 2 1 0 1 2
run_option_resource_mode "$option_resource_component" pending '[Some(41)]' 'Ok(())' 1 1 0 1 1
run_option_resource_mode "$option_resource_component" sink-error-before '[]' 'Err(Pipe)' 1 1 1 1 1
run_option_resource_mode "$option_resource_component" sink-error-after '[Some(41)]' 'Err(Pipe)' 1 1 0 1 1
run_option_resource_mode "$option_resource_component" cancel-before-transfer '[]' 'Err(Pipe)' 1 1 1 1 1
run_option_resource_mode "$option_resource_component" cancel-after-transfer '[Some(41)]' 'Err(Pipe)' 1 1 0 1 1
run_option_resource_mode "$option_resource_component" early-drop-before-transfer '[]' 'Err(Pipe)' 1 1 1 1 1
run_option_resource_mode "$option_resource_component" early-drop-after-transfer '[Some(41)]' 'Err(Pipe)' 1 1 0 1 1
run_option_resource_mode "$option_resource_component" repeat '[Some(41), Some(41), Some(41), Some(41)]' 'Ok(())' 4 4 0 4 4
run_option_resource_mode "$option_resource_component" invalid '[]' 'Err(InvalidMode)' 0 0 0 0 0

option_resource_invalid_tag_output=$("$runner" "$option_resource_invalid_tag_component" option-resource-invalid-tag)
printf '%s\n' "$option_resource_invalid_tag_output"
rg -Fq 'case=option-resource-invalid-tag failure=wasmtime-trap' <<<"$option_resource_invalid_tag_output"
rg -Fq 'source-calls=1 resource-created=0 guest-resource-drops=0 host-resource-drops=0 sink-calls=0 received=[] table-empty=true' \
  <<<"$option_resource_invalid_tag_output"

option_resource_none_stale_output=$("$runner" "$option_resource_none_stale_component" option-resource-none-stale)
printf '%s\n' "$option_resource_none_stale_output"
rg -Fq 'case=option-resource-none-stale result=Ok(())' <<<"$option_resource_none_stale_output"
rg -Fq 'source-calls=1 resource-created=0 guest-resource-drops=0 host-resource-drops=0 sink-calls=1 received=[None] table-empty=true' \
  <<<"$option_resource_none_stale_output"

option_list_invalid_tag_output=$("$runner" "$option_list_invalid_tag_component" option-list-invalid-tag)
printf '%s\n' "$option_list_invalid_tag_output"
rg -Fq 'case=option-list-invalid-tag failure=wasmtime-trap' <<<"$option_list_invalid_tag_output"
rg -Fq 'source-calls=1' <<<"$option_list_invalid_tag_output"
rg -Fq 'sink-calls=0' <<<"$option_list_invalid_tag_output"
rg -Fq 'table-empty=true' <<<"$option_list_invalid_tag_output"

option_list_invalid_span_output=$("$runner" "$option_list_invalid_span_component" option-list-invalid-span)
printf '%s\n' "$option_list_invalid_span_output"
rg -Fq 'case=option-list-invalid-span failure=payload-span-validation result=Err(InvalidMode)' <<<"$option_list_invalid_span_output"
rg -Fq 'source-calls=1 sink-calls=0' <<<"$option_list_invalid_span_output"
rg -Fq 'allocations=1 releases=0' <<<"$option_list_invalid_span_output"
rg -Fq 'table-empty=true' <<<"$option_list_invalid_span_output"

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

printf 'recursive producer Rust/Wasmtime lifecycle gate passed cases=100 map=map<u32,tuple<u32,list<u32>>> scalar=true tuple-list=true list-entry-modes=10 variant=true variant-list=true option-modes=10 option-invalid-tag=true option-text-modes=10 option-text-invalid-tag=true option-text-invalid-span=true option-text-none-stale=true option-list-modes=10 option-list-invalid-tag=true option-list-invalid-span=true option-list-none-stale=true option-list-over-capacity=true option-resource-modes=10 option-resource-invalid-tag=true option-resource-none-stale=true list-entry-first-oob=true component-allocator-failure=true host-lowering-failure=true host-result-allocation-failure=true allocator-rollback-order=0x21 host-rust-drop=1 host-lowering-prior-frees=0 resource-table-nonempty=true\n'
