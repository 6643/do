#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
DO_BIN="$ROOT_DIR/bin/do"
TOOLCHAIN="$ROOT_DIR/bin/do-toolchain"
PROBE="$ROOT_DIR/src/selfhost/probe_lexer_memory.do"
tmp_dir="$(mktemp -d "${TMPDIR:-/tmp}/do-stage1-lexer.XXXXXX")"
trap 'rm -rf -- "$tmp_dir"' EXIT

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
        source_capacity_bytes=1048576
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-multivalue.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 scalar multi-result call and local assignment emission'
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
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
        wasm-tools print "$codegen_workspace/generated.wasm" -o "$tmp_dir/generated.normalized.wat"
        cmp "$tmp_dir/generated.normalized.wat" "$ROOT_DIR/examples/self-hosting/scalar-core-imports.expected.normalized.wat"
        printf '%s\n' '[PASS] Stage 1 multiple pinned Core imports and imported function indexes'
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
        printf 'usage: %s {lexer|parser|modules|sema|codegen|codegen-empty|codegen-scalar|codegen-add|codegen-many|codegen-multivalue|codegen-string|codegen-many-modules|codegen-core-imports|driver}\n' "${BASH_SOURCE[0]}" >&2
        exit 2
        ;;
esac
