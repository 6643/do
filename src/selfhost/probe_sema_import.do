load_module_graph = @lib("./module_graph.do", load_module_graph)
analyze_module_graph = @lib("./sema.do", analyze_module_graph)
wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

check(condition bool, code i32) {
    if @not(condition) {
        proc_exit(code)
        invalid_import_sema [i32] = .{}
        _ = @get(invalid_import_sema, 0)
        return
    }
}

start() {
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(180)
    check(grew, 10)
    arena_base usize = @mul(old_pages, 65536)
    graph_base usize = arena_base
    token_base usize = @add(arena_base, @mul(54, 65536))
    node_base usize = @add(arena_base, @mul(79, 65536))
    node_capacity usize = 131136
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    semantic_base usize = @add(arena_base, @mul(129, 65536))
    semantic_capacity usize = 131136
    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    check(scratch_ok, 11)

    module_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    module_count, diagnostic_code, diagnostic_offset = load_module_graph("entry.do", scratch_base, graph_base, 3538944, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    graph_ok bool = @eq(diagnostic_code, 0)
    graph_ok = @and(graph_ok, @eq(module_count, 2))
    if @not(graph_ok) {
        proc_exit(20)
        invalid_import_graph [i32] = .{}
        _ = @get(invalid_import_graph, 0)
        return
    }
    symbol_count usize = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    sema_ok bool = @eq(diagnostic_code, 0)
    sema_ok = @and(sema_ok, @ge(symbol_count, 3))
    if @not(sema_ok) {
        proc_exit(21)
        invalid_import_analysis [i32] = .{}
        _ = @get(invalid_import_analysis, 0)
        return
    }

    module_count, diagnostic_code, diagnostic_offset = load_module_graph("bad-call.do", scratch_base, graph_base, 3538944, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(22)
        invalid_bad_call_graph [i32] = .{}
        _ = @get(invalid_bad_call_graph, 0)
        return
    }
    symbol_count = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    bad_call_rejected bool = @eq(diagnostic_code, 3)
    if @not(bad_call_rejected) {
        proc_exit(23)
        invalid_bad_import_call [i32] = .{}
        _ = @get(invalid_bad_import_call, 0)
        return
    }

    module_count, diagnostic_code, diagnostic_offset = load_module_graph("bad-core-call.do", scratch_base, graph_base, 3538944, token_base, 131136, node_base, node_capacity, delimiter_stack_base, 65536)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(24)
        invalid_bad_core_graph [i32] = .{}
        _ = @get(invalid_bad_core_graph, 0)
        return
    }
    symbol_count = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, 131136, node_base, node_capacity, semantic_base, semantic_capacity)
    bad_core_rejected bool = @eq(diagnostic_code, 3)
    if @not(bad_core_rejected) {
        proc_exit(25)
        invalid_bad_core_argument [i32] = .{}
        _ = @get(invalid_bad_core_argument, 0)
        return
    }
}
