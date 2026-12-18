load_module_graph = @lib("./module_graph.do", load_module_graph)
analyze_module_graph = @lib("./sema.do", analyze_module_graph)
emit_module_wasm = @lib("./codegen.do", emit_module_wasm)
wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
wasi_open_write = @lib("wasi_p1_core.do", wasi_open_write)
wasi_write = @lib("wasi_p1_core.do", wasi_write)
wasi_close = @lib("wasi_p1_core.do", wasi_close)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

check(condition bool, code i32) {
    if @not(condition) {
        proc_exit(code)
        invalid_codegen [i32] = .{}
        _ = @get(invalid_codegen, 0)
        return
    }
}

write_output(scratch_base usize, output_base usize, output_length usize) -> i32 {
    bytes [u8] = .{}
    index usize = 0
    loop {
        if @ge(index, output_length) break
        byte u8 = @linear_memory_load_u8(@add(output_base, index))
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    fd i32 = -1
    status i32 = 0
    fd, status = wasi_open_write(scratch_base, "generated.wasm")
    if @not(@eq(status, 0)) {
        return status
    }
    written usize = 0
    written, status = wasi_write(scratch_base, fd, bytes)
    _ = written
    close_status i32 = wasi_close(fd)
    if @eq(status, 0) {
        status = close_status
    }
    return status
}

start() {
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(220)
    check(grew, 20)
    arena_base usize = @mul(old_pages, 65536)
    graph_base usize = arena_base
    token_base usize = @add(arena_base, @mul(54, 65536))
    node_base usize = @add(arena_base, @mul(79, 65536))
    node_capacity usize = 131136
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    semantic_base usize = @add(arena_base, @mul(129, 65536))
    semantic_capacity usize = 131136
    output_base usize = @add(arena_base, @mul(178, 65536))
    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    check(scratch_ok, 21)

    module_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    module_count, diagnostic_code, diagnostic_offset = load_module_graph("bootstrap-smoke.do", scratch_base, graph_base, 3538944, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    _ = diagnostic_offset
    check(@and(@eq(diagnostic_code, 0), @eq(module_count, 2)), 22)
    symbol_count usize = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    _ = symbol_count
    _ = diagnostic_offset
    check(@eq(diagnostic_code, 0), 23)
    @linear_memory_store_u8(output_base, 90)
    limited_length usize = 0
    limited_code i32 = 0
    limited_offset usize = 0
    limited_length, limited_code, limited_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 290)
    _ = limited_offset
    capacity_ok bool = @and(@eq(limited_code, 3), @and(@eq(limited_length, 0), @eq(@linear_memory_load_u8(output_base), 90)))
    check(capacity_ok, 26)
    exact_length usize = 0
    exact_code i32 = 0
    exact_offset usize = 0
    exact_length, exact_code, exact_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 291)
    _ = exact_offset
    check(@and(@eq(exact_code, 0), @eq(exact_length, 291)), 27)
    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 2097152)
    _ = diagnostic_offset
    check(@and(@eq(diagnostic_code, 0), @not(@eq(output_length, 0))), 24)
    write_status i32 = write_output(scratch_base, output_base, output_length)
    check(@eq(write_status, 0), 25)

    module_count, diagnostic_code, diagnostic_offset = load_module_graph("empty-import-smoke.do", scratch_base, graph_base, 3538944, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    _ = diagnostic_offset
    check(@and(@eq(diagnostic_code, 0), @eq(module_count, 2)), 28)
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    _ = symbol_count
    _ = diagnostic_offset
    check(@eq(diagnostic_code, 0), 29)
    @linear_memory_store_u8(output_base, 91)
    rejected_length usize = 0
    rejected_offset usize = 0
    rejected_length, diagnostic_code, rejected_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 291)
    _ = rejected_offset
    check(@and(@eq(diagnostic_code, 4), @and(@eq(rejected_length, 0), @eq(@linear_memory_load_u8(output_base), 91))), 30)
}
