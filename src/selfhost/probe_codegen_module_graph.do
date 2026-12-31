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
    if @not(@eq(status, 0)) return status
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
    token_base usize = @add(arena_base, @mul(58, 65536))
    node_base usize = @add(arena_base, @mul(83, 65536))
    node_capacity usize = 131136
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    semantic_base usize = @add(arena_base, @mul(133, 65536))
    semantic_capacity usize = 131136
    output_base usize = @add(arena_base, @mul(182, 65536))
    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    check(scratch_ok, 21)

    module_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    module_count, diagnostic_code, diagnostic_offset = load_module_graph("module-graph-helpers.do", scratch_base, graph_base, 3801088, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    _ = diagnostic_offset
    check(@and(@eq(diagnostic_code, 0), @eq(module_count, 2)), 22)
    symbol_count usize = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    _ = symbol_count
    _ = diagnostic_offset
    check(@eq(diagnostic_code, 0), 23)

    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 2097152)
    if @not(@eq(diagnostic_code, 0)) {
        @linear_memory_store_u32(output_base, @as(u32, diagnostic_code))
        @linear_memory_store_u32(@add(output_base, 4), @as(u32, diagnostic_offset))
        diagnostic_write_status i32 = write_output(scratch_base, output_base, 8)
        _ = diagnostic_write_status
        proc_exit(44)
    }
    check(@ge(output_length, 1), 24)
    @linear_memory_store_u8(output_base, 91)
    limited_length usize = 0
    limited_offset usize = 0
    limited_length, diagnostic_code, limited_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, @sub(output_length, 1))
    _ = limited_offset
    if @not(@and(@eq(diagnostic_code, 3), @and(@eq(limited_length, 0), @eq(@linear_memory_load_u8(output_base), 91)))) {
        @linear_memory_store_u32(output_base, @as(u32, diagnostic_code))
        @linear_memory_store_u32(@add(output_base, 4), @as(u32, diagnostic_offset))
        @linear_memory_store_u32(@add(output_base, 8), @as(u32, limited_length))
        @linear_memory_store_u32(@add(output_base, 12), @as(u32, @linear_memory_load_u8(output_base)))
        diagnostic_write_status i32 = write_output(scratch_base, output_base, 16)
        _ = diagnostic_write_status
        proc_exit(26)
    }
    exact_length usize = 0
    exact_offset usize = 0
    exact_length, diagnostic_code, exact_offset = emit_module_wasm(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity, output_base, output_length)
    _ = exact_offset
    check(@and(@eq(diagnostic_code, 0), @eq(exact_length, output_length)), 27)
    write_status i32 = write_output(scratch_base, output_base, output_length)
    check(@eq(write_status, 0), 25)
}
