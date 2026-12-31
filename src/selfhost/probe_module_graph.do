load_module_graph = @lib("./module_graph.do", load_module_graph)
wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

check(condition bool, code i32) {
    if @not(condition) {
        proc_exit(code)
        invalid_probe_state [i32] = .{}
        _ = @get(invalid_probe_state, 0)
        return
    }
}

start() {
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(160)
    check(grew, 20)

    graph_base usize = @mul(old_pages, 65536)
    token_base usize = @add(graph_base, @mul(58, 65536))
    node_base usize = @add(graph_base, @mul(100, 65536))
    node_capacity usize = 131136
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    delimiter_stack_capacity usize = 65536
    graph_capacity usize = 3801088
    token_capacity usize = 200000

    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    check(scratch_ok, 21)

    graph_module_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("entry.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    valid_graph bool = @eq(diagnostic_code, 0)
    valid_graph = @and(valid_graph, @eq(graph_module_count, 4))
    header_base usize = @add(graph_base, 3801024)
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(header_base, 0)), 4))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(header_base, 12)), 12))
    valid_graph = @and(valid_graph, @ge(@linear_memory_load_u32(@add(header_base, 4)), 1))
    valid_graph = @and(valid_graph, @ge(@linear_memory_load_u32(@add(header_base, 8)), 1))
    path_columns_base usize = @add(graph_base, 1310720)
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(path_columns_base), 0))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_columns_base, 4)), 8))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_columns_base, 8)), 17))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_columns_base, 12)), 26))
    path_lengths_base usize = @add(path_columns_base, @mul(64, 4))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(path_lengths_base), 8))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_lengths_base, 4)), 9))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_lengths_base, 8)), 9))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u32(@add(path_lengths_base, 12)), 14))
    graph_path_pool usize = @add(graph_base, 3538880)
    shared_path usize = @add(graph_path_pool, 8)
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(shared_path), 115))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 1)), 104))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 2)), 97))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 3)), 114))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 4)), 101))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 5)), 100))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 6)), 46))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 7)), 100))
    valid_graph = @and(valid_graph, @eq(@linear_memory_load_u8(@add(shared_path, 8)), 111))
    if @not(valid_graph) {
        proc_exit(22)
        invalid_valid_graph [i32] = .{}
        _ = @get(invalid_valid_graph, 0)
        return
    }

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("missing-symbol.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 23)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("missing-module.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 24)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("cycle-a.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    cycle_rejected bool = @eq(diagnostic_code, 4)
    cycle_rejected = @and(cycle_rejected, @eq(@linear_memory_load_u32(@add(header_base, 16)), 4))
    if @not(cycle_rejected) {
        proc_exit(25)
        invalid_cycle [i32] = .{}
        _ = @get(invalid_cycle, 0)
        return
    }

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("unknown-core.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 26)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("drifted-core.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 27)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("duplicate-alias.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 28)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("path-escape.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    check(@not(@eq(diagnostic_code, 0)), 29)

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("exact-source-capacity.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    exact_capacity_ok bool = @eq(diagnostic_code, 0)
    exact_capacity_ok = @and(exact_capacity_ok, @eq(graph_module_count, 10))
    source_starts_base usize = @add(path_columns_base, @mul(64, 8))
    source_lengths_base usize = @add(path_columns_base, @mul(64, 12))
    last_module_source_start usize = @as(usize, @linear_memory_load_u32(@add(source_starts_base, 36)))
    last_module_source_length usize = @as(usize, @linear_memory_load_u32(@add(source_lengths_base, 36)))
    exact_capacity_ok = @and(exact_capacity_ok, @eq(@add(last_module_source_start, last_module_source_length), 1300000))
    if @not(exact_capacity_ok) {
        proc_exit(30)
        invalid_exact_source_capacity [i32] = .{}
        _ = @get(invalid_exact_source_capacity, 0)
        return
    }

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("source-capacity-overflow.do", scratch_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    overflow_rejected bool = @eq(diagnostic_code, 3)
    overflow_rejected = @and(overflow_rejected, @eq(graph_module_count, 9))
    if @not(overflow_rejected) {
        proc_exit(31)
        invalid_source_overflow [i32] = .{}
        _ = @get(invalid_source_overflow, 0)
        return
    }

    outside_graph_base usize = @mul(@linear_memory_size_pages(), 65536)
    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("entry.do", scratch_base, outside_graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    invalid_graph_rejected bool = @eq(diagnostic_code, 3)
    invalid_graph_rejected = @and(invalid_graph_rejected, @eq(graph_module_count, 0))
    if @not(invalid_graph_rejected) {
        proc_exit(33)
        invalid_graph_region [i32] = .{}
        _ = @get(invalid_graph_region, 0)
        return
    }

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("entry.do", @add(scratch_base, 1), graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    invalid_scratch_rejected bool = @eq(diagnostic_code, 3)
    invalid_scratch_rejected = @and(invalid_scratch_rejected, @eq(graph_module_count, 0))
    if @not(invalid_scratch_rejected) {
        proc_exit(34)
        invalid_scratch_base [i32] = .{}
        _ = @get(invalid_scratch_base, 0)
        return
    }

    graph_module_count, diagnostic_code, diagnostic_offset = load_module_graph("entry.do", graph_base, graph_base, graph_capacity, token_base, token_capacity, node_base, node_capacity, delimiter_stack_base, delimiter_stack_capacity)
    scratch_overlap_rejected bool = @eq(diagnostic_code, 3)
    scratch_overlap_rejected = @and(scratch_overlap_rejected, @eq(graph_module_count, 0))
    if @not(scratch_overlap_rejected) {
        proc_exit(32)
        invalid_scratch_overlap [i32] = .{}
        _ = @get(invalid_scratch_overlap, 0)
        return
    }
}
