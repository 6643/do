lex_to_memory = @lib("./lexer.do", lex_to_memory)
parse_module = @lib("./parser.do", parse_module)
analyze_module_graph = @lib("./sema.do", analyze_module_graph)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

store_source(bytes [u8], source_base usize) -> usize {
    length usize = @len(bytes)
    index usize = 0
    loop {
        if @ge(index, length) break
        @linear_memory_store_u8(@add(source_base, index), @get(bytes, index))
        index = @add(index, 1)
    }
    return length
}

prepare_module(source [u8], graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, stack_base usize, stack_capacity usize) -> usize, usize, i32, usize {
    source_length usize = store_source(source, graph_base)
    token_count usize = 0
    node_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    token_count, diagnostic_code, diagnostic_offset = lex_to_memory(graph_base, source_length, token_base, token_capacity, 0)
    if @not(@eq(diagnostic_code, 0)) {
        return token_count, 0, diagnostic_code, diagnostic_offset
    }
    node_count, diagnostic_code, diagnostic_offset = parse_module(graph_base, source_length, token_base, token_capacity, 0, token_count, node_base, node_capacity, 0, 0, stack_base, stack_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        return token_count, node_count, diagnostic_code, diagnostic_offset
    }

    module_columns usize = @add(graph_base, 1310720)
    @linear_memory_store_u32(module_columns, 0)
    @linear_memory_store_u32(@add(module_columns, @mul(64, 8)), 0)
    @linear_memory_store_u32(@add(module_columns, @mul(64, 12)), @as(u32, source_length))
    @linear_memory_store_u32(@add(module_columns, @mul(64, 16)), 0)
    @linear_memory_store_u32(@add(module_columns, @mul(64, 20)), @as(u32, token_count))
    @linear_memory_store_u32(@add(module_columns, @mul(64, 24)), 0)
    @linear_memory_store_u32(@add(module_columns, @mul(64, 28)), @as(u32, node_count))
    header usize = @add(graph_base, 3801024)
    @linear_memory_store_u32(@add(header, 0), 1)
    @linear_memory_store_u32(@add(header, 4), @as(u32, token_count))
    @linear_memory_store_u32(@add(header, 8), @as(u32, node_count))
    @linear_memory_store_u32(@add(header, 12), 0)
    @linear_memory_store_u32(@add(header, 16), 0)
    @linear_memory_store_u32(@add(header, 20), 0)
    return token_count, node_count, 0, 0
}

check(condition bool, code i32) {
    if @not(condition) {
        proc_exit(code)
        invalid_probe_state [i32] = .{}
        _ = @get(invalid_probe_state, 0)
        return
    }
}

run_analysis(source [u8], graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, stack_base usize, stack_capacity usize, semantic_base usize, semantic_capacity usize) -> usize, i32, usize {
    token_count usize = 0
    node_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    token_count, node_count, diagnostic_code, diagnostic_offset = prepare_module(source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        return 0, diagnostic_code, diagnostic_offset
    }
    symbol_count usize = 0
    diagnostic_code = 0
    diagnostic_offset = 0
    symbol_count, diagnostic_code, diagnostic_offset = analyze_module_graph(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity)
    return symbol_count, diagnostic_code, diagnostic_offset
}

start() {
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(180)
    check(grew, 20)

    arena_base usize = @mul(old_pages, 65536)
    graph_base usize = arena_base
    token_base usize = @add(arena_base, @mul(58, 65536))
    node_base usize = @add(arena_base, @mul(83, 65536))
    node_capacity usize = 2048
    stack_base usize = @add(node_base, @mul(node_capacity, 24))
    stack_capacity usize = 4096
    semantic_base usize = @add(arena_base, @mul(133, 65536))
    semantic_capacity usize = 131136
    token_capacity usize = 4096

    valid_source [u8] = "identity(value i32) -> i32 {\n    return value\n}\naccept_u32(value u32) -> u32 {\n    return value\n}\nstart() -> i32 {\n    value i32 = identity(7)\n    accepted u32 = accept_u32(7)\n    if @eq(value, 7) {\n        value u32 = 8\n    }\n    return value\n}"
    symbol_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(valid_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(diagnostic_code)
        invalid_valid_code [i32] = .{}
        _ = @get(invalid_valid_code, 0)
        return
    }
    if @not(@ge(symbol_count, 4)) {
        proc_exit(@add(60, @as(i32, symbol_count)))
        invalid_valid_symbol_count [i32] = .{}
        _ = @get(invalid_valid_symbol_count, 0)
        return
    }
    valid_ok bool = @eq(diagnostic_code, 0)
    valid_ok = @and(valid_ok, @ge(symbol_count, 4))
    if @not(valid_ok) {
        proc_exit(21)
        invalid_valid_program [i32] = .{}
        _ = @get(invalid_valid_program, 0)
        return
    }

    nested_intrinsic_source [u8] = "start() {\n    one usize = 1\n    two usize = 2\n    fixed usize = @add(one, two)\n    delta usize = @sub(two, one)\n    value usize = @add(fixed, delta)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(nested_intrinsic_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(46)
        invalid_nested_intrinsic [i32] = .{}
        _ = @get(invalid_nested_intrinsic, 0)
        return
    }

    discard_source [u8] = "discard_value(value i32) {\n    _ = value\n}\nstart() {}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(discard_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    discard_ok bool = @eq(diagnostic_code, 0)
    if @not(discard_ok) {
        proc_exit(42)
        invalid_discard_assignment [i32] = .{}
        _ = @get(invalid_discard_assignment, 0)
        return
    }

    cast_source [u8] = "start() {\n    node_base usize = 1\n    node_capacity usize = 2\n    module_node_start usize = 3\n    root_child usize = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 12), @mul(module_node_start, 4)))))\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(cast_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    cast_ok bool = @eq(diagnostic_code, 0)
    if @not(cast_ok) {
        proc_exit(43)
        invalid_cast_assignment [i32] = .{}
        _ = @get(invalid_cast_assignment, 0)
        return
    }

    multi_array_source [u8] = "make_bytes(source_base usize, token_base usize, token_capacity usize, token_index usize, quoted bool) -> [u8], bool {\n    bytes [u8] = .{}\n    return bytes, quoted\n}\nstart() {\n    bytes [u8] = .{}\n    valid bool = false\n    bytes, valid = make_bytes(0, 0, 0, 0, true)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(multi_array_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    multi_array_ok bool = @eq(diagnostic_code, 0)
    if @not(multi_array_ok) {
        proc_exit(44)
        invalid_multi_array_call [i32] = .{}
        _ = @get(invalid_multi_array_call, 0)
        return
    }

    nested_multi_result_source [u8] = "range(first usize, last usize) -> usize, usize, bool {\n    return first, last, true\n}\nstart() {\n    if true {\n        value_start usize = 0\n        value_end usize = 0\n        has_value bool = false\n        value_start, value_end, has_value = range(1, 2)\n    }\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(nested_multi_result_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    nested_multi_result_ok bool = @eq(diagnostic_code, 0)
    if @not(nested_multi_result_ok) {
        proc_exit(45)
        invalid_nested_multi_result [i32] = .{}
        _ = @get(invalid_nested_multi_result, 0)
        return
    }

    mixed_call_return_source [u8] = "finish_section(output_base usize, body_start usize, position usize) -> usize {\n    return position\n}\nemit_section(output_base usize, body_start usize, position usize) -> usize, i32, usize {\n    return finish_section(output_base, body_start, position), 0, position\n}\nstart() -> usize, i32, usize {\n    return emit_section(0, 0, 0)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(mixed_call_return_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    mixed_call_return_ok bool = @eq(diagnostic_code, 0)
    if @not(mixed_call_return_ok) {
        proc_exit(47)
        invalid_mixed_call_return [i32] = .{}
        _ = @get(invalid_mixed_call_return, 0)
        return
    }

    multi_result_source [u8] = "pair() -> i32, bool {\n    return 1, true\n}\nstart() {\n    number i32 = 0\n    flag bool = false\n    number, flag = pair()\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(multi_result_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    multi_result_ok bool = @eq(diagnostic_code, 0)
    if @not(multi_result_ok) {
        proc_exit(37)
        invalid_multi_result [i32] = .{}
        _ = @get(invalid_multi_result, 0)
        return
    }

    duplicate_source [u8] = "start() {\n    value i32 = 1\n    value i32 = 2\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(duplicate_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    if @not(@eq(diagnostic_code, 2)) {
        proc_exit(@add(40, diagnostic_code))
        invalid_duplicate_code [i32] = .{}
        _ = @get(invalid_duplicate_code, 0)
        return
    }
    if @not(@eq(diagnostic_offset, 32)) {
        proc_exit(50)
        invalid_duplicate_offset [i32] = .{}
        _ = @get(invalid_duplicate_offset, 0)
        return
    }
    duplicate_ok bool = @eq(diagnostic_code, 2)
    duplicate_offset_ok bool = @eq(diagnostic_offset, 32)
    duplicate_ok = @and(duplicate_ok, duplicate_offset_ok)
    if @not(duplicate_ok) {
        proc_exit(22)
        invalid_duplicate [i32] = .{}
        _ = @get(invalid_duplicate, 0)
        return
    }

    unknown_source [u8] = "start() -> i32 {\n    return missing\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(unknown_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    if @not(@eq(diagnostic_code, 1)) {
        proc_exit(@add(40, diagnostic_code))
        invalid_unknown_code [i32] = .{}
        _ = @get(invalid_unknown_code, 0)
        return
    }
    if @not(@eq(diagnostic_offset, 28)) {
        proc_exit(50)
        invalid_unknown_offset [i32] = .{}
        _ = @get(invalid_unknown_offset, 0)
        return
    }
    unknown_ok bool = @eq(diagnostic_code, 1)
    unknown_offset_ok bool = @eq(diagnostic_offset, 28)
    unknown_ok = @and(unknown_ok, unknown_offset_ok)
    if @not(unknown_ok) {
        proc_exit(23)
        invalid_unknown_name [i32] = .{}
        _ = @get(invalid_unknown_name, 0)
        return
    }

    wrong_call_source [u8] = "identity(value i32) -> i32 {\n    return value\n}\nstart() -> i32 {\n    return identity()\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_call_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_call_ok bool = @eq(diagnostic_code, 3)
    wrong_call_offset_ok bool = @eq(diagnostic_offset, 76)
    wrong_call_ok = @and(wrong_call_ok, wrong_call_offset_ok)
    if @not(wrong_call_ok) {
        proc_exit(24)
        invalid_call_arity [i32] = .{}
        _ = @get(invalid_call_arity, 0)
        return
    }

    wrong_argument_source [u8] = "identity(value i32) -> i32 {\n    return value\n}\nstart() -> i32 {\n    return identity(true)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_argument_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_argument_ok bool = @eq(diagnostic_code, 3)
    wrong_argument_offset_ok bool = @eq(diagnostic_offset, 85)
    wrong_argument_ok = @and(wrong_argument_ok, wrong_argument_offset_ok)
    if @not(wrong_argument_ok) {
        proc_exit(25)
        invalid_call_argument [i32] = .{}
        _ = @get(invalid_call_argument, 0)
        return
    }

    wrong_assignment_source [u8] = "start() {\n    value i32 = true\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_assignment_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_assignment_ok bool = @eq(diagnostic_code, 3)
    wrong_assignment_offset_ok bool = @eq(diagnostic_offset, 26)
    wrong_assignment_ok = @and(wrong_assignment_ok, wrong_assignment_offset_ok)
    if @not(wrong_assignment_ok) {
        proc_exit(30)
        invalid_assignment_type [i32] = .{}
        _ = @get(invalid_assignment_type, 0)
        return
    }

    reassignment_source [u8] = "start() {\n    value i32 = 1\n    value = true\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(reassignment_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    reassignment_ok bool = @eq(diagnostic_code, 3)
    if @not(reassignment_ok) {
        proc_exit(31)
        invalid_reassignment_type [i32] = .{}
        _ = @get(invalid_reassignment_type, 0)
        return
    }

    wrong_return_source [u8] = "start() -> i32 {\n    return true\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_return_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_return_ok bool = @eq(diagnostic_code, 3)
    if @not(wrong_return_ok) {
        proc_exit(32)
        invalid_return_type [i32] = .{}
        _ = @get(invalid_return_type, 0)
        return
    }

    wrong_integer_call_source [u8] = "accept(value u32) -> u32 {\n    return value\n}\nstart() {\n    value i32 = 1\n    accept(value)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_integer_call_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_integer_call_ok bool = @eq(diagnostic_code, 3)
    if @not(wrong_integer_call_ok) {
        proc_exit(34)
        invalid_integer_call_type [i32] = .{}
        _ = @get(invalid_integer_call_type, 0)
        return
    }

    wrong_integer_assignment_source [u8] = "start() {\n    source i32 = 1\n    destination u32 = 1\n    destination = source\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_integer_assignment_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_integer_assignment_ok bool = @eq(diagnostic_code, 3)
    if @not(wrong_integer_assignment_ok) {
        proc_exit(35)
        invalid_integer_assignment_type [i32] = .{}
        _ = @get(invalid_integer_assignment_type, 0)
        return
    }

    wrong_integer_return_source [u8] = "start() -> u32 {\n    source i32 = 1\n    return source\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_integer_return_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_integer_return_ok bool = @eq(diagnostic_code, 3)
    if @not(wrong_integer_return_ok) {
        proc_exit(36)
        invalid_integer_return_type [i32] = .{}
        _ = @get(invalid_integer_return_type, 0)
        return
    }

    wrong_intrinsic_source [u8] = "start() {\n    flag bool = @eq(true, 1)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_intrinsic_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_intrinsic_ok bool = @eq(diagnostic_code, 3)
    if @not(wrong_intrinsic_ok) {
        proc_exit(33)
        invalid_intrinsic_types [i32] = .{}
        _ = @get(invalid_intrinsic_types, 0)
        return
    }

    result_arity_source [u8] = "one() -> i32 {\n    return 1\n}\nstart() {\n    first, second = one()\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(result_arity_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    result_arity_ok bool = @eq(diagnostic_code, 3)
    result_arity_offset_ok bool = @eq(diagnostic_offset, 58)
    result_arity_ok = @and(result_arity_ok, result_arity_offset_ok)
    if @not(result_arity_ok) {
        proc_exit(26)
        invalid_result_arity [i32] = .{}
        _ = @get(invalid_result_arity, 0)
        return
    }

    array_source [u8] = "start() {\n    values [i32] = .{}\n    values = @put(values, 7)\n    item i32 = @get(values, 0)\n    size usize = @len(values)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(array_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    array_ok bool = @eq(diagnostic_code, 0)
    if @not(array_ok) {
        proc_exit(27)
        invalid_array_program [i32] = .{}
        _ = @get(invalid_array_program, 0)
        return
    }

    wrong_element_source [u8] = "start() {\n    values [i32] = .{}\n    values = @put(values, true)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_element_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_element_ok bool = @eq(diagnostic_code, 3)
    wrong_element_offset_ok bool = @eq(diagnostic_offset, 46)
    wrong_element_ok = @and(wrong_element_ok, wrong_element_offset_ok)
    if @not(wrong_element_ok) {
        proc_exit(@add(40, diagnostic_code))
        invalid_array_element [i32] = .{}
        _ = @get(invalid_array_element, 0)
        return
    }

    wrong_index_source [u8] = "start() {\n    values [i32] = .{}\n    item i32 = @get(values, true)\n}"
    symbol_count, diagnostic_code, diagnostic_offset = run_analysis(wrong_index_source, graph_base, token_base, token_capacity, node_base, node_capacity, stack_base, stack_capacity, semantic_base, semantic_capacity)
    wrong_index_ok bool = @eq(diagnostic_code, 3)
    wrong_index_offset_ok bool = @eq(diagnostic_offset, 61)
    wrong_index_ok = @and(wrong_index_ok, wrong_index_offset_ok)
    if @not(wrong_index_ok) {
        proc_exit(@as(i32, @rem(diagnostic_offset, 100)))
        invalid_array_index [i32] = .{}
        _ = @get(invalid_array_index, 0)
        return
    }
}
