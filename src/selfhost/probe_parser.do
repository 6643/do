lex_to_memory = @lib("./lexer.do", lex_to_memory)
parse_module = @lib("./parser.do", parse_module)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

store_source(bytes [u8], source_base usize) -> usize {
    length usize = @len(bytes)
    index usize = 0
    loop {
        if @ge(index, length) break
        byte u8 = @get(bytes, index)
        @linear_memory_store_u8(@add(source_base, index), byte)
        index = @add(index, 1)
    }
    return length
}

start() {
    old_pages usize = 0
    memory_grew bool = false
    old_pages, memory_grew = @linear_memory_grow(4)
    source_base usize = @mul(old_pages, 65536)
    token_base usize = @mul(@add(old_pages, 1), 65536)
    node_base usize = @mul(@add(old_pages, 2), 65536)

    source [u8] = "copy = @lib(\"./fixture.do\", copy)\nhelper(value i32) -> i32, i32 {\n    return value, -1\n}\nstart() {\n    values [i32] = .{}\n    values = @put(values, 7)\n    first, second = copy(@get(values, 0))\n    if @eq(first, second) {\n        loop {\n            break\n        }\n    } else {\n        return\n    }\n}"
    source_length usize = store_source(source, source_base)
    token_capacity usize = 4096
    token_count usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    token_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, source_length, token_base, token_capacity, 0)
    lex_ok bool = memory_grew
    lex_ok = @and(lex_ok, @eq(diagnostic_code, 0))
    if @not(lex_ok) {
        proc_exit(30)
        invalid_lexer [i32] = .{}
        _ = @get(invalid_lexer, 0)
        return
    }

    node_capacity usize = 256
    delimiter_stack_base usize = @add(node_base, @mul(node_capacity, 24))
    delimiter_stack_capacity usize = 1024
    node_count usize = 0
    node_count, diagnostic_code, diagnostic_offset = parse_module(source_base, source_length, token_base, token_capacity, 0, token_count, node_base, node_capacity, 0, 7, delimiter_stack_base, delimiter_stack_capacity)
    node_kinds usize = node_base
    first_token_base usize = @add(node_base, @mul(node_capacity, 4))
    node_span_count_base usize = @add(node_base, @mul(node_capacity, 8))
    first_child_base usize = @add(node_base, @mul(node_capacity, 12))
    next_sibling_base usize = @add(node_base, @mul(node_capacity, 16))
    owner_module_base usize = @add(node_base, @mul(node_capacity, 20))
    parse_ok bool = @eq(diagnostic_code, 0)
    parse_ok = @and(parse_ok, @eq(node_count, 20))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(node_kinds), 1))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(first_child_base), 1))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(owner_module_base), 7))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 4)), 2))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 8)), 3))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_token_base, 8)), 9))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_span_count_base, 8)), 17))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(next_sibling_base, 4)), 2))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 8)), 3))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 12)), 4))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 16)), 5))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 20)), 5))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 24)), 7))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 28)), 11))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(next_sibling_base, 8)), 8))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 32)), 9))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 40)), 6))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 44)), 7))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 48)), 7))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_kinds, 52)), 8))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 52)), 14))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(next_sibling_base, 56)), 18))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 56)), 15))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 64)), 17))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(first_child_base, 72)), 19))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_span_count_base, 28)), 5))
    parse_ok = @and(parse_ok, @eq(@linear_memory_load_u32(@add(node_span_count_base, 48)), 14))
    if @not(parse_ok) {
        proc_exit(31)
        invalid_parse_tree [i32] = .{}
        _ = @get(invalid_parse_tree, 0)
        return
    }

    guard_source [u8] = "proc_exit = @core_import(\"wasi_snapshot_preview1\", \"proc_exit\", (i32) -> nil)\nstart() {\n    loop {\n        if @eq(index, limit) break\n        if @eq(index, 0) return -1\n    }\n}"
    guard_source_length usize = store_source(guard_source, source_base)
    guard_token_start usize = token_count
    guard_token_count usize = 0
    guard_token_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, guard_source_length, token_base, token_capacity, guard_token_start)
    guard_lex_ok bool = @eq(diagnostic_code, 0)
    guard_lex_ok = @and(guard_lex_ok, @ge(guard_token_count, 1))
    if @not(guard_lex_ok) {
        proc_exit(37)
        invalid_guard_lexer [i32] = .{}
        _ = @get(invalid_guard_lexer, 0)
        return
    }

    guard_node_start usize = node_count
    guard_node_count usize = 0
    guard_node_count, diagnostic_code, diagnostic_offset = parse_module(source_base, guard_source_length, token_base, token_capacity, guard_token_start, guard_token_count, node_base, node_capacity, guard_node_start, 8, delimiter_stack_base, delimiter_stack_capacity)
    guard_node_kinds usize = node_base
    guard_first_token_base usize = @add(node_base, @mul(node_capacity, 4))
    guard_node_span_count_base usize = @add(node_base, @mul(node_capacity, 8))
    guard_first_child_base usize = @add(node_base, @mul(node_capacity, 12))
    guard_next_sibling_base usize = @add(node_base, @mul(node_capacity, 16))
    guard_ok bool = @eq(diagnostic_code, 0)
    guard_ok = @and(guard_ok, @eq(guard_node_count, 10))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(guard_node_start, 4))), 1))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_token_base, @mul(guard_node_start, 4))), @as(u32, guard_token_start)))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 1), 4))), 2))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_span_count_base, @mul(@add(guard_node_start, 1), 4))), 16))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_next_sibling_base, @mul(@add(guard_node_start, 1), 4))), @as(u32, @add(guard_node_start, 2))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_token_base, @mul(@add(guard_node_start, 2), 4))), @as(u32, @add(guard_token_start, 16))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 4), 4))), 9))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 6), 4))), 8))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 7), 4))), 10))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 8), 4))), 8))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_kinds, @mul(@add(guard_node_start, 9), 4))), 11))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_token_base, @mul(@add(guard_node_start, 6), 4))), @as(u32, @add(guard_token_start, 22))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_span_count_base, @mul(@add(guard_node_start, 6), 4))), 8))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_token_base, @mul(@add(guard_node_start, 7), 4))), @as(u32, @add(guard_token_start, 30))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_span_count_base, @mul(@add(guard_node_start, 7), 4))), 1))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_token_base, @mul(@add(guard_node_start, 8), 4))), @as(u32, @add(guard_token_start, 31))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_span_count_base, @mul(@add(guard_node_start, 8), 4))), 8))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_child_base, @mul(@add(guard_node_start, 5), 4))), @as(u32, @add(guard_node_start, 6))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_next_sibling_base, @mul(@add(guard_node_start, 6), 4))), @as(u32, @add(guard_node_start, 8))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_child_base, @mul(@add(guard_node_start, 6), 4))), @as(u32, @add(guard_node_start, 7))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_first_child_base, @mul(@add(guard_node_start, 8), 4))), @as(u32, @add(guard_node_start, 9))))
    guard_ok = @and(guard_ok, @eq(@linear_memory_load_u32(@add(guard_node_span_count_base, @mul(@add(guard_node_start, 9), 4))), 3))
    if @not(guard_ok) {
        proc_exit(38)
        invalid_guard_parse [i32] = .{}
        _ = @get(invalid_guard_parse, 0)
        return
    }

    else_if_source [u8] = "start() {\n    loop {\n        if @eq(index, 0) break\n        if @eq(index, 1) {\n            break\n        } else if @and(\n            @eq(index, 2),\n            @eq(index, 3)\n        ) {\n            break\n        } else if @eq(index, 4) {\n            break\n        } else {\n            break\n        }\n    }\n}"
    else_if_source_length usize = store_source(else_if_source, source_base)
    else_if_token_start usize = @add(guard_token_start, guard_token_count)
    else_if_token_count usize = 0
    else_if_token_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, else_if_source_length, token_base, token_capacity, else_if_token_start)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(40)
        invalid_else_if_lexer [i32] = .{}
        _ = @get(invalid_else_if_lexer, 0)
        return
    }
    else_if_node_start usize = @add(guard_node_start, guard_node_count)
    else_if_node_count usize = 0
    else_if_node_count, diagnostic_code, diagnostic_offset = parse_module(source_base, else_if_source_length, token_base, token_capacity, else_if_token_start, else_if_token_count, node_base, node_capacity, else_if_node_start, 9, delimiter_stack_base, delimiter_stack_capacity)
    else_if_ok bool = @eq(diagnostic_code, 0)
    else_if_ok = @and(else_if_ok, @not(@eq(else_if_node_count, 0)))
    if @not(else_if_ok) {
        proc_exit(41)
        invalid_else_if_parse [i32] = .{}
        _ = @get(invalid_else_if_parse, 0)
        return
    }

    malformed [u8] = "start() {\n    return 1"
    malformed_length usize = store_source(malformed, source_base)
    malformed_capacity usize = @add(malformed_length, 1)
    malformed_tokens usize = 0
    malformed_tokens, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, malformed_length, token_base, malformed_capacity, 0)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(32)
        invalid_malformed_lexer [i32] = .{}
        _ = @get(invalid_malformed_lexer, 0)
        return
    }
    malformed_nodes usize = 0
    malformed_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, malformed_length, token_base, malformed_capacity, 0, malformed_tokens, node_base, node_capacity, 0, 7, delimiter_stack_base, delimiter_stack_capacity)
    malformed_ok bool = @eq(diagnostic_code, 2)
    malformed_ok = @and(malformed_ok, @eq(diagnostic_offset, malformed_length))
    malformed_ok = @and(malformed_ok, @not(@eq(malformed_nodes, 0)))
    if @not(malformed_ok) {
        proc_exit(33)
        invalid_malformed [i32] = .{}
        _ = @get(invalid_malformed, 0)
        return
    }

    mismatched_source [u8] = "start() {\n    value i32 = @get(values, 0]\n}"
    mismatched_length usize = store_source(mismatched_source, source_base)
    mismatched_capacity usize = @add(mismatched_length, 1)
    mismatched_tokens usize = 0
    mismatched_tokens, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, mismatched_length, token_base, mismatched_capacity, 0)
    mismatched_prefix [u8] = "start() {\n    value i32 = @get(values, 0"
    mismatched_expected_offset usize = @len(mismatched_prefix)
    mismatched_nodes usize = 0
    mismatched_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, mismatched_length, token_base, mismatched_capacity, 0, mismatched_tokens, node_base, node_capacity, 0, 7, delimiter_stack_base, delimiter_stack_capacity)
    mismatched_ok bool = @eq(diagnostic_code, 2)
    mismatched_ok = @and(mismatched_ok, @eq(diagnostic_offset, mismatched_expected_offset))
    if @not(mismatched_ok) {
        proc_exit(35)
        invalid_mismatch [i32] = .{}
        _ = @get(invalid_mismatch, 0)
        return
    }

    malformed_length = store_source(malformed, source_base)
    malformed_tokens, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, malformed_length, token_base, malformed_capacity, 0)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(36)
        return
    }

    stack_overflow_nodes usize = 0
    stack_overflow_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, malformed_length, token_base, malformed_capacity, 0, malformed_tokens, node_base, node_capacity, 0, 7, delimiter_stack_base, 0)
    stack_overflow_ok bool = @eq(diagnostic_code, 3)
    stack_overflow_ok = @and(stack_overflow_ok, @eq(diagnostic_offset, 5))
    stack_overflow_ok = @and(stack_overflow_ok, @eq(stack_overflow_nodes, 1))
    if @not(stack_overflow_ok) {
        proc_exit(39)
        invalid_delimiter_capacity [i32] = .{}
        _ = @get(invalid_delimiter_capacity, 0)
        return
    }

    overflow_nodes usize = 0
    overflow_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, malformed_length, token_base, malformed_capacity, 0, malformed_tokens, node_base, 1, 0, 7, delimiter_stack_base, delimiter_stack_capacity)
    overflow_ok bool = @eq(diagnostic_code, 3)
    overflow_ok = @and(overflow_ok, @eq(overflow_nodes, 1))
    if @not(overflow_ok) {
        proc_exit(34)
        invalid_node_capacity [i32] = .{}
        _ = @get(invalid_node_capacity, 0)
        return
    }

    continue_source [u8] = "start() {\n    loop {\n        continue\n    }\n}"
    continue_length usize = store_source(continue_source, source_base)
    continue_tokens usize = 0
    continue_tokens, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, continue_length, token_base, token_capacity, 0)
    continue_nodes usize = 0
    continue_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, continue_length, token_base, token_capacity, 0, continue_tokens, node_base, node_capacity, 0, 10, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        proc_exit(43)
        invalid_continue_parse [i32] = .{}
        _ = @get(invalid_continue_parse, 0)
        return
    }
    if @not(@eq(continue_nodes, 6)) {
        proc_exit(44)
        invalid_continue_count [i32] = .{}
        _ = @get(invalid_continue_count, 0)
        return
    }
    continue_kind usize = @as(usize, @linear_memory_load_u32(@add(node_base, @mul(5, 4))))
    if @not(@eq(continue_kind, 14)) {
        proc_exit(45)
        invalid_continue_node [i32] = .{}
        _ = @get(invalid_continue_node, 0)
        return
    }
}
