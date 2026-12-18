load_module_graph = @lib("./module_graph.do", load_module_graph)
analyze_module_graph = @lib("./sema.do", analyze_module_graph)
emit_module_wasm = @lib("./codegen.do", emit_module_wasm)
wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
wasi_arg_count = @lib("wasi_p1_core.do", wasi_arg_count)
wasi_arg = @lib("wasi_p1_core.do", wasi_arg)
wasi_open_write = @lib("wasi_p1_core.do", wasi_open_write)
wasi_write = @lib("wasi_p1_core.do", wasi_write)
wasi_close = @lib("wasi_p1_core.do", wasi_close)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

write_error(scratch_base usize, code i32) {
    message [u8] = "stage1 compiler failed\n"
    if @eq(code, 1) {
        message = "stage1 compiler rejected source\n"
    }
    if @eq(code, 2) {
        message = "stage1 compiler found duplicate declaration\n"
    }
    if @eq(code, 3) {
        message = "stage1 compiler found invalid source type\n"
    }
    written usize = 0
    status i32 = 0
    written, status = wasi_write(scratch_base, 2, message)
    _ = written
    _ = status
    proc_exit(code)
    invalid_error [i32] = .{}
    _ = @get(invalid_error, 0)
    return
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

start() {
    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    if @not(scratch_ok) {
        proc_exit(28)
        invalid_scratch [i32] = .{}
        _ = @get(invalid_scratch, 0)
        return
    }

    argument_count usize = 0
    argument_status i32 = 0
    argument_count, argument_status = wasi_arg_count(scratch_base)
    if @not(@eq(argument_status, 0)) {
        write_error(scratch_base, argument_status)
        return
    }
    if @not(@eq(argument_count, 3)) {
        write_error(scratch_base, 64)
        return
    }

    entry_path [u8] = .{}
    output_path [u8] = .{}
    entry_length usize = 0
    output_length usize = 0
    entry_status i32 = 0
    output_status i32 = 0
    entry_path, entry_length, entry_status = wasi_arg(scratch_base, 1)
    output_path, output_length, output_status = wasi_arg(scratch_base, 2)
    _ = entry_length
    _ = output_length
    if @not(@eq(entry_status, 0)) {
        write_error(scratch_base, entry_status)
        return
    }
    if @not(@eq(output_status, 0)) {
        write_error(scratch_base, output_status)
        return
    }

    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(256)
    if @not(grew) {
        write_error(scratch_base, 28)
        return
    }
    arena_base usize = @mul(old_pages, 65536)
    graph_base usize = arena_base
    token_base usize = @add(arena_base, @mul(54, 65536))
    token_capacity usize = 250000
    node_base usize = @add(arena_base, @mul(101, 65536))
    node_capacity usize = 131136
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    semantic_base usize = @add(arena_base, @mul(152, 65536))
    semantic_capacity usize = 131136
    output_base usize = @add(arena_base, @mul(201, 65536))

    module_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    module_count, diagnostic_code, diagnostic_offset = load_module_graph(entry_path, scratch_base, graph_base, 3538944, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, 65536)
    _ = module_count
    _ = diagnostic_offset
    if @not(@eq(diagnostic_code, 0)) {
        write_error(scratch_base, diagnostic_code)
        return
    }

    symbol_count usize = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity)
    _ = symbol_count
    _ = diagnostic_offset
    if @not(@eq(diagnostic_code, 0)) {
        write_error(scratch_base, diagnostic_code)
        return
    }

    generated_length usize = 0
    generated_length, diagnostic_code, diagnostic_offset = emit_module_wasm(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, output_base, 2097152)
    _ = diagnostic_offset
    if @not(@eq(diagnostic_code, 0)) {
        write_error(scratch_base, diagnostic_code)
        return
    }

    output_bytes [u8] = copy_output(output_base, generated_length)
    output_fd i32 = -1
    output_open_status i32 = 0
    output_fd, output_open_status = wasi_open_write(scratch_base, output_path)
    if @not(@eq(output_open_status, 0)) {
        write_error(scratch_base, output_open_status)
        return
    }
    written usize = 0
    write_status i32 = 0
    written, write_status = wasi_write(scratch_base, output_fd, output_bytes)
    _ = written
    close_status i32 = wasi_close(output_fd)
    if @not(@eq(write_status, 0)) {
        write_error(scratch_base, write_status)
        return
    }
    if @not(@eq(close_status, 0)) {
        write_error(scratch_base, close_status)
        return
    }
}
