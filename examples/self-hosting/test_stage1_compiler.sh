#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DO_BIN="${DO_BIN:-$ROOT_DIR/bin/do}"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
PROBE="$ROOT_DIR/src/selfhost/probe_lexer_memory.do"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-stage1-lexer.XXXXXX")"
cleanup_tmp_dir() {
    if [[ "${KEEP_STAGE1_ARTIFACTS:-0}" == "1" ]]; then
        printf 'preserved Stage 1 artifacts at %s\n' "$tmp_dir" >&2
        return
    fi
    rm -rf -- "$tmp_dir"
}
trap cleanup_tmp_dir EXIT

case "${1:-}" in
    lexer)
        "$DO_BIN" build "$PROBE" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled
        printf '%s\n' '[PASS] Stage 1 SoA lexer token spans and diagnostics'
        ;;
    parser)
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_parser.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled
        printf '%s\n' '[PASS] Stage 1 flat-node parser spans, links, and diagnostics'
        ;;
    modules)
        module_workspace="$tmp_dir/workspace"
        mkdir -p "$module_workspace/lib"
        cat > "$module_workspace/entry.do" <<'EOF'
leaf = @lib("./shared.do", leaf)
value = @lib("./sub/../shared.do", value)
pair = @lib("./branch.do", pair)
helper = @lib("fixture.do", helper)
args_sizes_get = @core_import("wasi_snapshot_preview1", "args_sizes_get", (i32, i32) -> i32)
args_get = @core_import("wasi_snapshot_preview1", "args_get", (i32, i32) -> i32)
path_open = @core_import("wasi_snapshot_preview1", "path_open", (i32, i32, i32, i32, i32, i64, i64, i32, i32) -> i32)
fd_read = @core_import("wasi_snapshot_preview1", "fd_read", (i32, i32, i32, i32) -> i32)
fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
start() {}
EOF
        cat > "$module_workspace/shared.do" <<'EOF'
leaf(value i32) -> i32 {
    return value
}
value(value i32) -> i32 {
    return value
}
EOF
        cat > "$module_workspace/branch.do" <<'EOF'
leaf = @lib("././shared.do", leaf)
pair(value i32) -> i32 {
    return leaf(value)
}
EOF
        cat > "$module_workspace/lib/fixture.do" <<'EOF'
helper(value i32) -> i32 {
    return value
}
EOF
        cat > "$module_workspace/missing-symbol.do" <<'EOF'
missing = @lib("./shared.do", absent)
EOF
        cat > "$module_workspace/missing-module.do" <<'EOF'
missing = @lib("./does-not-exist.do", missing)
EOF
        cat > "$module_workspace/cycle-a.do" <<'EOF'
to_b = @lib("./cycle-b.do", to_c)
EOF
        cat > "$module_workspace/cycle-b.do" <<'EOF'
to_c = @lib("./cycle-c.do", to_a)
EOF
        cat > "$module_workspace/cycle-c.do" <<'EOF'
to_a = @lib("./cycle-a.do", to_b)
EOF
        cat > "$module_workspace/unknown-core.do" <<'EOF'
bad = @core_import("wasi_snapshot_preview1", "not_a_member", (i32) -> i32)
EOF
        cat > "$module_workspace/drifted-core.do" <<'EOF'
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> i32)
EOF
        cat > "$module_workspace/duplicate-alias.do" <<'EOF'
same = @lib("./shared.do", leaf)
same = @lib("./shared.do", value)
EOF
        cat > "$module_workspace/path-escape.do" <<'EOF'
outside = @lib("../outside.do", outside)
EOF
        source_capacity_bytes=1300000
        source_module_count=9
        : > "$module_workspace/exact-source-capacity.do"
        : > "$module_workspace/source-capacity-overflow.do"
        for module_index in {1..9}; do
            printf 'module_%s = @lib("./exact-source-payload-%s.do", helper_%s)\n' "$module_index" "$module_index" "$module_index" >> "$module_workspace/exact-source-capacity.do"
            printf 'module_%s = @lib("./overflow-source-payload-%s.do", helper_%s)\n' "$module_index" "$module_index" "$module_index" >> "$module_workspace/source-capacity-overflow.do"
        done
        exact_entry_bytes="$(wc -c < "$module_workspace/exact-source-capacity.do")"
        exact_payload_total_bytes=$((source_capacity_bytes - exact_entry_bytes))
        exact_payload_base_bytes=$((exact_payload_total_bytes / source_module_count))
        exact_payload_extra_bytes=$((exact_payload_total_bytes % source_module_count))
        for module_index in {1..9}; do
            payload_prefix="helper_$module_index() {}"
            payload_prefix_bytes="$(printf '%s\n//' "$payload_prefix" | wc -c)"
            payload_bytes="$exact_payload_base_bytes"
            if ((module_index <= exact_payload_extra_bytes)); then
                payload_bytes=$((payload_bytes + 1))
            fi
            payload_padding_bytes=$((payload_bytes - payload_prefix_bytes))
            {
                printf '%s\n//' "$payload_prefix"
                awk -v count="$payload_padding_bytes" 'BEGIN { for (i = 0; i < count; i++) printf "a" }'
            } > "$module_workspace/exact-source-payload-$module_index.do"
        done
        overflow_entry_bytes="$(wc -c < "$module_workspace/source-capacity-overflow.do")"
        overflow_payload_total_bytes=$((source_capacity_bytes + 1 - overflow_entry_bytes))
        overflow_payload_base_bytes=$((overflow_payload_total_bytes / source_module_count))
        overflow_payload_extra_bytes=$((overflow_payload_total_bytes % source_module_count))
        for module_index in {1..9}; do
            payload_prefix="helper_$module_index() {}"
            payload_prefix_bytes="$(printf '%s\n//' "$payload_prefix" | wc -c)"
            payload_bytes="$overflow_payload_base_bytes"
            if ((module_index <= overflow_payload_extra_bytes)); then
                payload_bytes=$((payload_bytes + 1))
            fi
            payload_padding_bytes=$((payload_bytes - payload_prefix_bytes))
            {
                printf '%s\n//' "$payload_prefix"
                awk -v count="$payload_padding_bytes" 'BEGIN { for (i = 0; i < count; i++) printf "a" }'
            } > "$module_workspace/overflow-source-payload-$module_index.do"
        done
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_module_graph.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$module_workspace::/workspace" --
        printf '%s\n' '[PASS] Stage 1 module graph paths, imports, and diagnostics'
        ;;
    sema)
        sema_workspace="$tmp_dir/sema-workspace"
        mkdir -p "$sema_workspace/lib"
        cat > "$sema_workspace/entry.do" <<'EOF'
identity = @lib("./helper.do", identity)
close_status = @lib("./helper.do", close_status)
start() -> i32 {
    status i32 = close_status(identity(7))
    return status
}
EOF
        cat > "$sema_workspace/helper.do" <<'EOF'
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
identity(value i32) -> i32 {
    return value
}
close_status(value i32) -> i32 {
    status i32 = fd_close(value)
    return status
}
EOF
        cat > "$sema_workspace/bad-call.do" <<'EOF'
identity = @lib("./helper.do", identity)
start() -> i32 {
    return identity(true)
}
EOF
        cat > "$sema_workspace/bad-core-call.do" <<'EOF'
bad_close = @lib("./bad-core-helper.do", bad_close)
start() -> i32 {
    return bad_close(true)
}
EOF
        cat > "$sema_workspace/bad-core-helper.do" <<'EOF'
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
bad_close(value bool) -> i32 {
    return fd_close(value)
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_sema.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_sema_import.do" -o "$tmp_dir/import-probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/import-probe.wat" -o "$tmp_dir/import-probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/import-probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/import-probe.wasm" -o "$tmp_dir/import-probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/import-probe.cwasm" --allow-precompiled \
            --dir "$sema_workspace::/workspace" --
        printf '%s\n' '[PASS] Stage 1 symbol and type analysis diagnostics'
        ;;
    codegen)
        codegen_workspace="$tmp_dir/codegen-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/helper.do" <<'EOF'
helper(value i32) -> i32 {
    return @add(value, 1)
}
EOF
        cat > "$codegen_workspace/bootstrap-smoke.do" <<'EOF'
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
next_helper = @lib("./helper.do", helper)
start() {
    values [u8] = .{}
    values = @put(values, 65)
    byte u8 = @get(values, 0)
    result i32 = next_helper(41)
    if @eq(result, 42) {
        proc_exit(0)
    }
}
EOF
        cat > "$codegen_workspace/empty-import-smoke.do" <<'EOF'
helper = @lib("./helper.do", helper)
start() {}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        wasm_opt_bin="${WASM_OPT_BIN:-$(command -v wasm-opt || true)}"
        expected_normalized="$ROOT_DIR/examples/self-hosting/bootstrap-smoke.expected.normalized.wat"
        if [[ -n "$wasm_opt_bin" ]]; then
            "$wasm_opt_bin" --enable-gc --enable-reference-types --vacuum "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.opt.wasm"
            cp "$tmp_dir/generated.opt.wasm" "$codegen_workspace/generated.wasm"
            expected_normalized="$ROOT_DIR/examples/self-hosting/bootstrap-smoke.expected.optimized.wat"
        fi
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$expected_normalized"
        printf '%s\n' '[PASS] Stage 1 direct Core GC Wasm binary code generation'
        ;;
    codegen-empty)
        codegen_workspace="$tmp_dir/codegen-empty-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/empty-smoke.do" <<'EOF'
start() {}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_empty.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/empty-start.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 source-driven empty start function Wasm emission'
        ;;
    codegen-scalar)
        codegen_workspace="$tmp_dir/codegen-scalar-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-smoke.do" <<'EOF'
matches(value i32) -> bool {
    matched bool = @eq(value, 42)
    return matched
}
start() {
    if matches(41) {}
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_scalar.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-call.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 scalar return and direct-call Wasm emission'
        ;;
    codegen-add)
        codegen_workspace="$tmp_dir/codegen-add-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-add.do" <<'EOF'
increment(value i32) -> i32 {
    return @add(value, 1)
}
start() {
    increment(41)
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_add.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-add.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 scalar addition and direct-call Wasm emission'
        ;;
    codegen-many)
        codegen_workspace="$tmp_dir/codegen-many-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-many.do" <<'EOF'
start() {
    result i32 = 0
    target(40)
}
increment(value i32) -> i32 {
    return @add(value, 1)
}
identity(item i32) -> i32 {
    return item
}
target(value i32) -> i32 {
    return @add(value, 1)
}
select_second(first i32, second i32) -> i32 {
    return @add(first, second)
}
select_third(first i32, second i32, third i32) -> i32 {
    return third
}
pair_values() -> i32, bool {
    return 7, true
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_many.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-many.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 multi-function scalar Wasm emission and direct-call indexing'
        ;;
    codegen-multivalue)
        codegen_workspace="$tmp_dir/codegen-multivalue-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-multivalue.do" <<'EOF'
start() {
    identity(7)
}
identity(item i32) -> i32 {
    return item
}
pair_values(seed i32) -> i32, bool {
    return 7, true
}
sum(first i32, second i32) -> i32 {
    return @add(first, second)
}
no_op(first i32, second i32) {
    message [u8] = "A\n\"\\\t\r0123456789abcdefghijklmnop"
    if @eq(first, 1) {
        message = "short"
    }
    if @eq(second, 2) {
        message = "medium"
    }
    if @eq(first, 3) {
        message = "long"
    }
    written usize = 0
    status bool = false
    first_result i32 = 0
    second_result bool = false
    first_result, second_result = pair_values(7)
    _ = first_result
    _ = second_result
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_multivalue.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-multivalue.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 scalar multi-result call and local assignment emission'
        ;;
    codegen-multi-arg)
        codegen_workspace="$tmp_dir/codegen-multi-arg-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-multi-arg.do" <<'EOF'
write = @lib("./io.do", write)
wasi_write = @lib("./io.do", wasi_write)
start() {
    run(0)
}
run(value i32) -> i32 {
    return value
}
output(first usize, second i32) {
    message [u8] = "x"
    scalar_count usize = 0
    scalar_status bool = false
    scalar_count, scalar_status = write(first, 7, second)
    written usize = 0
    write_status i32 = 0
    written, write_status = wasi_write(first, 7, message)
}
EOF
        cat > "$codegen_workspace/io.do" <<'EOF'
write(scratch_base usize, amount i32, status i32) -> usize, bool {
    return 0, false
}
wasi_write(scratch_base usize, fd i32, bytes [u8]) -> usize, i32 {
    return 0, 0
}
module_field_address(graph_base usize, column usize, module_index usize) -> usize {
    module_column_base usize = @add(graph_base, 1310720)
    module_column_base = @add(module_column_base, @mul(@mul(64, 4), column))
    return @add(module_column_base, @mul(module_index, 4))
}
module_field_at(graph_base usize, column usize, module_index usize) -> usize {
    address usize = module_field_address(graph_base, column, module_index)
    return @as(usize, @linear_memory_load_u32(address))
}
set_module_field(graph_base usize, column usize, module_index usize, value usize) {
    address usize = module_field_address(graph_base, column, module_index)
    @linear_memory_store_u32(address, @as(u32, value))
}
import_field_address(graph_base usize, column usize, import_index usize) -> usize {
    import_column_base usize = @add(graph_base, 1312768)
    import_column_base = @add(import_column_base, @mul(@mul(131072, 4), column))
    return @add(import_column_base, @mul(import_index, 4))
}
import_field_at(graph_base usize, column usize, import_index usize) -> usize {
    address usize = import_field_address(graph_base, column, import_index)
    return @as(usize, @linear_memory_load_u32(address))
}
set_import_field(graph_base usize, column usize, import_index usize, value usize) {
    address usize = import_field_address(graph_base, column, import_index)
    @linear_memory_store_u32(address, @as(u32, value))
}
finish_graph(graph_base usize, module_count usize, token_count usize, node_count usize, import_count usize, diagnostic_code i32, diagnostic_offset usize) -> usize, i32, usize {
    header_base usize = @add(graph_base, 3801024)
    @linear_memory_store_u32(@add(header_base, 0), @as(u32, module_count))
    @linear_memory_store_u32(@add(header_base, 4), @as(u32, token_count))
    @linear_memory_store_u32(@add(header_base, 8), @as(u32, node_count))
    @linear_memory_store_u32(@add(header_base, 12), @as(u32, import_count))
    @linear_memory_store_u32(@add(header_base, 16), @as(u32, diagnostic_code))
    @linear_memory_store_u32(@add(header_base, 20), @as(u32, diagnostic_offset))
    return module_count, diagnostic_code, diagnostic_offset
}
token_kind_at(token_base usize, token_capacity usize, token_index usize) -> i32 {
    address usize = @add(token_base, @mul(token_index, 4))
    return @as(i32, @linear_memory_load_u32(address))
}
token_start_at(token_base usize, token_capacity usize, token_index usize) -> usize {
    column_base usize = @add(token_base, @mul(token_capacity, 4))
    address usize = @add(column_base, @mul(token_index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}
token_length_at(token_base usize, token_capacity usize, token_index usize) -> usize {
    column_base usize = @add(token_base, @mul(token_capacity, 8))
    address usize = @add(column_base, @mul(token_index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}
token_is_bool(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 4)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 98)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 108)) return false
    return true
}
token_equals(source_base usize, token_base usize, token_capacity usize, token_index usize, expected [u8]) -> bool {
    expected_length usize = @len(expected)
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), expected_length)) {
        return false
    }
    source_start usize = token_start_at(token_base, token_capacity, token_index)
    index usize = 0
    loop {
        if @ge(index, expected_length) break
        source_byte u8 = @linear_memory_load_u8(@add(source_base, @add(source_start, index)))
        expected_byte u8 = @get(expected, index)
        if @not(@eq(source_byte, expected_byte)) {
            return false
        }
        index = @add(index, 1)
    }
    return true
}
core_expected_argument(member_source usize, member_token_base usize, token_capacity usize, member_token usize, argument_index usize) -> [u8] {
    if @and(token_equals(member_source, member_token_base, token_capacity, member_token, "\"path_open\""), @or(@eq(argument_index, 5), @eq(argument_index, 6))) {
        return "i64"
    }
    return "i32"
}
token_is_start(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 5)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 116)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 97)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 114)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 116)) return false
    return true
}
token_bytes(source_base usize, token_base usize, token_capacity usize, token_index usize, quoted bool) -> [u8], bool {
    bytes [u8] = .{}
    token_length usize = token_length_at(token_base, token_capacity, token_index)
    token_start usize = token_start_at(token_base, token_capacity, token_index)
    first usize = 0
    limit usize = token_length
    if quoted {
        if @not(@ge(token_length, 2)) {
            return bytes, false
        }
        if @not(@eq(@linear_memory_load_u8(@add(source_base, token_start)), 34)) {
            return bytes, false
        }
        if @not(@eq(@linear_memory_load_u8(@add(source_base, @add(token_start, @sub(token_length, 1)))), 34)) {
            return bytes, false
        }
        first = 1
        limit = @sub(token_length, 1)
    }
    index usize = first
    loop {
        if @ge(index, limit) break
        byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, index)))
        if @eq(byte, 92) {
            return bytes, false
        }
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    return bytes, true
}
memory_bytes(base usize, span_start usize, length usize) -> [u8] {
    bytes [u8] = .{}
    index usize = 0
    loop {
        if @ge(index, length) break
        byte u8 = @linear_memory_load_u8(@add(base, @add(span_start, index)))
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    return bytes
}
normalize_guest_path(path [u8], base [u8], minimum_depth usize, output_base usize, output_capacity usize) -> usize, bool {
    path_length usize = @len(path)
    base_length usize = @len(base)
    if @or(@eq(path_length, 0), @ge(path_length, 4096)) {
        return 0, false
    }
    if @eq(@get(path, 0), 47) {
        return 0, false
    }

    combined [u8] = .{}
    index usize = 0
    byte u8 = 0
    loop {
        if @ge(index, base_length) break
        byte = @get(base, index)
        if @eq(byte, 92) {
            return 0, false
        }
        combined = @put(combined, byte)
        index = @add(index, 1)
    }
    if @and(@not(@eq(base_length, 0)), @not(@eq(@get(base, @sub(base_length, 1)), 47))) {
        combined = @put(combined, 47)
    }
    index = 0
    loop {
        if @ge(index, path_length) break
        byte = @get(path, index)
        if @or(@eq(byte, 0), @eq(byte, 92)) {
            return 0, false
        }
        combined = @put(combined, byte)
        index = @add(index, 1)
    }

    output_length usize = 0
    component_count usize = 0
    cursor usize = 0
    combined_length usize = @len(combined)
    loop {
        if @ge(cursor, combined_length) break
        if @eq(@get(combined, cursor), 47) {
            cursor = @add(cursor, 1)
        } else {
            component_start usize = cursor
            loop {
                if @ge(cursor, combined_length) break
                if @eq(@get(combined, cursor), 47) break
                cursor = @add(cursor, 1)
            }
            component_length usize = @sub(cursor, component_start)
            is_dot bool = @and(@eq(component_length, 1), @eq(@get(combined, component_start), 46))
            is_parent bool = @and(@eq(component_length, 2), @and(@eq(@get(combined, component_start), 46), @eq(@get(combined, @add(component_start, 1)), 46)))
            if is_parent {
                if @not(@ge(component_count, @add(minimum_depth, 1))) {
                    return 0, false
                }
                component_count = @sub(component_count, 1)
                removing_component bool = true
                loop {
                    if @or(@not(removing_component), @eq(output_length, 0)) break
                    previous u8 = @linear_memory_load_u8(@add(output_base, @sub(output_length, 1)))
                    output_length = @sub(output_length, 1)
                    if @eq(previous, 47) {
                        removing_component = false
                    }
                }
            } else if @not(is_dot) {
                component_count = @add(component_count, 1)
                if @not(@eq(component_count, 0)) {
                    if @ge(component_count, 2) {
                        if @ge(output_length, output_capacity) {
                            return 0, false
                        }
                        @linear_memory_store_u8(@add(output_base, output_length), 47)
                        output_length = @add(output_length, 1)
                    }
                    byte_index usize = 0
                    loop {
                        if @ge(byte_index, component_length) break
                        if @ge(output_length, output_capacity) {
                            return 0, false
                        }
                        byte = @get(combined, @add(component_start, byte_index))
                        @linear_memory_store_u8(@add(output_base, output_length), byte)
                        output_length = @add(output_length, 1)
                        byte_index = @add(byte_index, 1)
                    }
                }
            }
        }
    }
    if @eq(output_length, 0) {
        return 0, false
    }
    return output_length, true
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_multi_arg.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-multi-arg.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 cross-module multi-result call with a GC byte-array argument'
        ;;
    codegen-array-return)
        codegen_workspace="$tmp_dir/codegen-array-return-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-array-return.do" <<'EOF'
start() {
    run(0)
}
run(value i32) -> i32 {
    return value
}
copy_output(output_base usize, output_length usize) -> [u8] {
    bytes [u8] = .{}
    index usize = 0
    loop {
        if @ge(index, output_length) break
        byte u8 = @linear_memory_load_u8(@add(output_base, index))
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    return bytes
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_array_return.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-array-return.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 GC byte-array return and bounded append loop'
        ;;
    codegen-string)
        codegen_workspace="$tmp_dir/codegen-string-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/string-smoke.do" <<'EOF'
start() {
    message [u8] = "A\n\"\\\t\r0123456789abcdefghijklmnop"
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_string.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-string.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 GC byte-string local initialization and escaping'
        ;;
    codegen-many-modules)
        codegen_workspace="$tmp_dir/codegen-many-modules-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-many-modules.do" <<'EOF'
next_target = @lib("./target.do", target)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
identity(value i32) -> i32 {
    return value
}
start() {
    next_target(40)
}
EOF
        cat > "$codegen_workspace/target.do" <<'EOF'
args_sizes_get = @core_import("wasi_snapshot_preview1", "args_sizes_get", (i32, i32) -> i32)
args_get = @core_import("wasi_snapshot_preview1", "args_get", (i32, i32) -> i32)
path_open = @core_import("wasi_snapshot_preview1", "path_open", (i32, i32, i32, i32, i32, i64, i64, i32, i32) -> i32)
fd_read = @core_import("wasi_snapshot_preview1", "fd_read", (i32, i32, i32, i32) -> i32)
fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
target(item i32) -> i32 {
    return @add(item, 1)
}
gc_string(first i32, second i32) {
    message [u8] = "A"
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_many_modules.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-many-modules.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 multi-module scalar emission and imported-function linking'
        ;;
    codegen-core-imports)
        codegen_workspace="$tmp_dir/codegen-core-imports-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/scalar-core-imports.do" <<'EOF'
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
start() {
    proc_exit(0)
}
increment(value i32) -> i32 {
    return @add(value, 1)
}
identity(item i32) -> i32 {
    return item
}
EOF
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_core_imports.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        "$TOOLCHAIN" print-core "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-core-imports.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 multiple pinned Core imports and imported function indexes'
        ;;
    codegen-module-graph)
        codegen_workspace="$tmp_dir/codegen-module-graph-workspace"
        mkdir -p "$codegen_workspace/lib"
        cat > "$codegen_workspace/module-graph-helpers.do" <<'EOF'
signature_matches = @lib("./signature.do", core_import_signature_matches)
token_equals = @lib("./signature.do", token_equals)
start() {
    identity(0)
}
identity(value i32) -> i32 {
    return value
}
token_kind_at(token_base usize, token_index usize) -> i32 {
    address usize = @add(token_base, @mul(token_index, 4))
    return @as(i32, @linear_memory_load_u32(address))
}
import_field_at(graph_base usize, column usize, import_index usize) -> usize {
    address usize = import_field_address(graph_base, column, import_index)
    return @as(usize, @linear_memory_load_u32(address))
}
import_field_address(graph_base usize, column usize, import_index usize) -> usize {
    column_base usize = @add(graph_base, 1312768)
    column_base = @add(column_base, @mul(@mul(131072, 4), column))
    return @add(column_base, @mul(import_index, 4))
}
write_byte(output_base usize, cursor usize, value usize) -> usize {
    @linear_memory_store_u8(@add(output_base, cursor), @as(u8, value))
    return @add(cursor, 1)
}
section_summary(cursor usize, present bool, source_offset usize) -> usize, i32, usize {
    if @not(present) return 0, 4, source_offset
    return @add(cursor, 1), 0, 0
}
section_offset(source_offset usize) -> usize, i32, usize {
    return 0, 4, source_offset
}
section_consumer(cursor usize, present bool) -> usize {
    position usize = 0
    status i32 = 0
    position, status, _ = section_summary(cursor, present, 90)
    if @not(@eq(status, 0)) return 0
    return position
}
section_pair(cursor usize, valid bool) -> usize, bool {
    return cursor, valid
}
section_defaults() -> i32, bool {
    return 7, true
}
EOF
        awk '/^(write_uleb|write_scalar_i32_const|token_is_args_get|void_helper_type_count|void_helper_type_bytes|emit_type_name_token_equals_call)\(/ { emit = 1 } emit { print } emit && /^}/ { emit = 0 }' \
            "$ROOT_DIR/src/selfhost/codegen.do" >> "$codegen_workspace/module-graph-helpers.do"
        cp "$ROOT_DIR/examples/self-hosting/module-graph-codegen-helpers.do" "$codegen_workspace/signature.do"
        awk '/^containing_function\(/ { emit = 1 } emit { print } emit && /^}/ { exit }' \
            "$ROOT_DIR/src/selfhost/sema.do" >> "$codegen_workspace/signature.do"
        awk '/^token_is_(start|proc_exit_alias|bool)\(/ { emit = 1 } emit { print } emit && /^}/ { emit = 0 }' \
            "$ROOT_DIR/src/selfhost/codegen.do" >> "$codegen_workspace/signature.do"
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_module_graph.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$codegen_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$codegen_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled
        printf '%s\n' '[PASS] Stage 1 module graph and source-driven helper lowering'
        ;;
    codegen-load-module-graph)
        bootstrap_workspace="$tmp_dir/codegen-load-module-graph-workspace"
        mkdir -p "$bootstrap_workspace/src/selfhost" "$bootstrap_workspace/lib"
        cp "$ROOT_DIR"/src/selfhost/*.do "$bootstrap_workspace/src/selfhost/"
        cp "$ROOT_DIR"/src/selfhost/*.do "$bootstrap_workspace/"
        cp "$ROOT_DIR/lib/wasi_p1_core.do" "$bootstrap_workspace/lib/"
        cp "$ROOT_DIR/examples/self-hosting/helper.do" "$bootstrap_workspace/"
        cp "$ROOT_DIR/examples/self-hosting/bootstrap-smoke.do" "$bootstrap_workspace/"
        "$DO_BIN" build "$ROOT_DIR/src/selfhost/probe_codegen_load_module_graph.do" -o "$tmp_dir/probe.wat"
        "$TOOLCHAIN" parse-core "$tmp_dir/probe.wat" -o "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/probe.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/probe.wasm" -o "$tmp_dir/probe.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/probe.cwasm" --allow-precompiled \
            --dir "$bootstrap_workspace::/workspace" --
        "$TOOLCHAIN" validate-core "$bootstrap_workspace/generated.wasm"
        "$TOOLCHAIN" compile-core-gc "$bootstrap_workspace/generated.wasm" -o "$tmp_dir/generated.cwasm"
        "$TOOLCHAIN" run-core-gc "$tmp_dir/generated.cwasm" --allow-precompiled \
            --dir "$bootstrap_workspace::/workspace" -- main.do stage2.wasm
        "$TOOLCHAIN" validate-core "$bootstrap_workspace/stage2.wasm"
        printf '%s\n' '[PASS] Stage 1 full-source load_module_graph lowering and Stage 2 emission'
        ;;
    driver)
        driver_workspace="$tmp_dir/driver-workspace"
        mkdir -p "$driver_workspace/lib" "$driver_workspace/sub dir"
        cat > "$driver_workspace/entry.do" <<'EOF'
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
start() {
    proc_exit(0)
}
EOF
        cat > "$driver_workspace/sub dir/space.do" <<'EOF'
start() {}
EOF
        awk 'BEGIN { for (i = 0; i < 5000; i++) print "// source" }' > "$driver_workspace/large.do"
        cat > "$driver_workspace/malformed.do" <<'EOF'
start( {
EOF
        (cd "$ROOT_DIR" && "$DO_BIN" build "$ROOT_DIR/src/selfhost/main.do" -o "$tmp_dir/stage1.wat")
        "$TOOLCHAIN" parse-core "$tmp_dir/stage1.wat" -o "$tmp_dir/stage1.wasm"
        "$TOOLCHAIN" validate-core "$tmp_dir/stage1.wasm"
        "$TOOLCHAIN" compile-core-gc "$tmp_dir/stage1.wasm" -o "$tmp_dir/stage1.cwasm"
        set +e
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" --
        no_args_status=$?
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- entry.do out.wasm
        valid_status=$?
        set -e
        test "$no_args_status" -ne 0
        test "$valid_status" -eq 0
        test -s "$driver_workspace/out.wasm"
        "$TOOLCHAIN" validate-core "$driver_workspace/out.wasm"
        "$TOOLCHAIN" compile-core-gc "$driver_workspace/out.wasm" -o "$tmp_dir/out.cwasm"
        set +e
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- entry.do out-too-many.wasm extra
        too_many_status=$?
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- "sub dir/space.do" space.wasm
        spaces_status=$?
        set -e
        test "$too_many_status" -ne 0
        test "$spaces_status" -eq 0
        test -s "$driver_workspace/space.wasm"
        test ! -e "$driver_workspace/invalid.wasm"
        set +e
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- missing.do invalid.wasm
        missing_status=$?
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- large.do large-out.wasm
        large_status=$?
        set -e
        test "$missing_status" -ne 0
        test "$large_status" -eq 0
        test -s "$driver_workspace/large-out.wasm"
        "$TOOLCHAIN" validate-core "$driver_workspace/large-out.wasm"
        set +e
        "$TOOLCHAIN" run-core-gc "$tmp_dir/stage1.cwasm" --allow-precompiled --dir "$driver_workspace::/workspace" -- malformed.do malformed.wasm
        malformed_status=$?
        set -e
        test "$malformed_status" -ne 0
        test ! -e "$driver_workspace/malformed.wasm"
        printf '%s\n' '[PASS] Stage 1 WASI command driver arguments, chunked source, and diagnostics'
        ;;
    *)
        printf 'usage: %s {lexer|parser|modules|sema|codegen|codegen-empty|codegen-scalar|codegen-add|codegen-many|codegen-multivalue|codegen-multi-arg|codegen-array-return|codegen-string|codegen-many-modules|codegen-core-imports|codegen-module-graph|codegen-load-module-graph|driver}\n' "${BASH_SOURCE[0]}" >&2
        exit 2
        ;;
esac
