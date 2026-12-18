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

token_equals(source_base usize, token_base usize, token_capacity usize, token_index usize, expected [u8]) -> bool {
    token_length usize = token_length_at(token_base, token_capacity, token_index)
    expected_length usize = @len(expected)
    if @not(@eq(token_length, expected_length)) return false

    source_start usize = token_start_at(token_base, token_capacity, token_index)
    index usize = 0
    loop {
        if @ge(index, expected_length) break
        source_byte u8 = @linear_memory_load_u8(@add(source_base, @add(source_start, index)))
        expected_byte u8 = @get(expected, index)
        if @not(@eq(source_byte, expected_byte)) return false
        index = @add(index, 1)
    }
    return true
}

tokens_share_line(source_base usize, token_base usize, token_capacity usize, left usize, right usize) -> bool {
    left_end usize = @add(token_start_at(token_base, token_capacity, left), token_length_at(token_base, token_capacity, left))
    right_start usize = token_start_at(token_base, token_capacity, right)
    if @ge(left_end, right_start) return true

    source_index usize = left_end
    loop {
        if @ge(source_index, right_start) break
        byte u8 = @linear_memory_load_u8(@add(source_base, source_index))
        if @or(@eq(byte, 10), @eq(byte, 13)) return false
        source_index = @add(source_index, 1)
    }
    return true
}

line_end_token(source_base usize, token_base usize, token_capacity usize, cursor usize, limit usize) -> usize {
    line_end usize = cursor
    scanning bool = true
    loop {
        if @or(@not(scanning), @ge(@add(line_end, 1), limit)) break
        next usize = @add(line_end, 1)
        if tokens_share_line(source_base, token_base, token_capacity, line_end, next) {
            line_end = next
        } else {
            scanning = false
        }
    }
    return line_end
}

find_token_kind(token_base usize, token_capacity usize, first_index usize, limit usize, target i32) -> usize {
    index usize = first_index
    loop {
        if @ge(index, limit) break
        if @eq(token_kind_at(token_base, token_capacity, index), target) return index
        index = @add(index, 1)
    }
    return 4294967295
}

find_if_body_open(source_base usize, token_base usize, token_capacity usize, first_index usize, limit usize) -> usize {
    cursor usize = first_index
    parenthesis_depth usize = 0
    bracket_depth usize = 0
    condition_complete bool = false
    loop {
        if @ge(cursor, limit) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @and(@eq(parenthesis_depth, 0), @eq(bracket_depth, 0)) {
            if @eq(kind, 123) return cursor
            if @or(token_equals(source_base, token_base, token_capacity, cursor, "return"), token_equals(source_base, token_base, token_capacity, cursor, "break")) return 4294967295
            if @and(condition_complete, @ge(cursor, @add(first_index, 1))) {
                if @not(tokens_share_line(source_base, token_base, token_capacity, @sub(cursor, 1), cursor)) return 4294967295
            }
        }
        if @eq(kind, 40) {
            parenthesis_depth = @add(parenthesis_depth, 1)
        } else if @and(@eq(kind, 41), @not(@eq(parenthesis_depth, 0))) {
            parenthesis_depth = @sub(parenthesis_depth, 1)
        } else if @eq(kind, 91) {
            bracket_depth = @add(bracket_depth, 1)
        } else if @and(@eq(kind, 93), @not(@eq(bracket_depth, 0))) {
            bracket_depth = @sub(bracket_depth, 1)
        }
        if @and(@eq(parenthesis_depth, 0), @eq(bracket_depth, 0)) {
            condition_complete = true
        }
        cursor = @add(cursor, 1)
    }
    return 4294967295
}

find_matching_paren(token_base usize, token_capacity usize, open_index usize, limit usize) -> usize {
    depth i32 = 0
    index usize = open_index
    loop {
        if @ge(index, limit) break
        kind i32 = token_kind_at(token_base, token_capacity, index)
        if @eq(kind, 40) {
            depth = @add(depth, 1)
        } else if @eq(kind, 41) {
            depth = @sub(depth, 1)
            if @eq(depth, 0) return index
            if @not(@ge(depth, 0)) return 4294967295
        }
        index = @add(index, 1)
    }
    return 4294967295
}

validate_delimiters(source_base usize, source_length usize, token_base usize, token_capacity usize, first_token usize, token_limit usize, stack_base usize, stack_capacity usize) -> i32, usize {
    depth usize = 0
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        expected_close i32 = 0
        if @eq(kind, 40) {
            expected_close = 41
        } else if @eq(kind, 91) {
            expected_close = 93
        } else if @eq(kind, 123) {
            expected_close = 125
        } else if @or(@eq(kind, 41), @or(@eq(kind, 93), @eq(kind, 125))) {
            if @eq(depth, 0) return 2, token_start_at(token_base, token_capacity, cursor)
            expected_at_top u8 = @linear_memory_load_u8(@add(stack_base, @sub(depth, 1)))
            if @not(@eq(expected_at_top, @as(u8, kind))) return 2, token_start_at(token_base, token_capacity, cursor)
            depth = @sub(depth, 1)
        }

        if @not(@eq(expected_close, 0)) {
            if @ge(depth, stack_capacity) return 3, token_start_at(token_base, token_capacity, cursor)
            @linear_memory_store_u8(@add(stack_base, depth), @as(u8, expected_close))
            depth = @add(depth, 1)
        }
        cursor = @add(cursor, 1)
    }

    if @not(@eq(depth, 0)) {
        if @eq(first_token, token_limit) return 2, source_length
        last_token usize = @sub(token_limit, 1)
        last_end usize = @add(token_start_at(token_base, token_capacity, last_token), token_length_at(token_base, token_capacity, last_token))
        return 2, last_end
    }
    return 0, 0
}

node_field_address(node_base usize, node_capacity usize, column usize, node_index usize) -> usize {
    column_base usize = @add(node_base, @mul(@mul(node_capacity, 4), column))
    return @add(column_base, @mul(node_index, 4))
}

node_field_at(node_base usize, node_capacity usize, column usize, node_index usize) -> usize {
    return @as(usize, @linear_memory_load_u32(node_field_address(node_base, node_capacity, column, node_index)))
}

set_node_field(node_base usize, node_capacity usize, column usize, node_index usize, value usize) {
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, column, node_index), @as(u32, value))
}

append_node(node_base usize, node_capacity usize, node_start usize, node_count usize, node_kind i32, first_token usize, token_count usize, module_index usize) -> usize, usize, i32 {
    if @not(@le(node_start, node_capacity)) return 0, node_count, 3
    available usize = @sub(node_capacity, node_start)
    if @ge(node_count, available) return 0, node_count, 3

    node_index usize = @add(node_start, node_count)
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 0, node_index), @as(u32, node_kind))
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 1, node_index), @as(u32, first_token))
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 2, node_index), @as(u32, token_count))
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 3, node_index), 4294967295)
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 4, node_index), 4294967295)
    @linear_memory_store_u32(node_field_address(node_base, node_capacity, 5, node_index), @as(u32, module_index))
    return node_index, @add(node_count, 1), 0
}

link_child(node_base usize, node_capacity usize, parent usize, child usize) {
    first_child_address usize = node_field_address(node_base, node_capacity, 3, parent)
    first_child usize = node_field_at(node_base, node_capacity, 3, parent)
    if @eq(first_child, 4294967295) {
        @linear_memory_store_u32(first_child_address, @as(u32, child))
        return
    }

    current usize = first_child
    done bool = false
    loop {
        if done break
        next usize = node_field_at(node_base, node_capacity, 4, current)
        if @eq(next, 4294967295) {
            set_node_field(node_base, node_capacity, 4, current, child)
            done = true
        } else {
            current = next
        }
    }
}

token_is_import_alias(source_base usize, token_base usize, token_capacity usize, cursor usize, line_end usize) -> bool {
    if @not(@ge(line_end, @add(cursor, 3))) return false
    if @not(@and(@eq(token_kind_at(token_base, token_capacity, cursor), 1), @eq(token_kind_at(token_base, token_capacity, @add(cursor, 1)), 61))) return false
    if @not(@eq(token_kind_at(token_base, token_capacity, @add(cursor, 2)), 64)) return false
    import_name usize = @add(cursor, 3)
    return @or(token_equals(source_base, token_base, token_capacity, import_name, "lib"), token_equals(source_base, token_base, token_capacity, import_name, "core_import"))
}

append_signature_nodes(node_base usize, node_capacity usize, node_start usize, initial_node_count usize, module_index usize, parent usize, token_base usize, token_capacity usize, first_token usize, token_limit usize, node_kind i32) -> usize, i32, usize {
    node_count usize = initial_node_count
    cursor usize = first_token
    status i32 = 0
    loop {
        if @ge(cursor, token_limit) break
        comma usize = find_token_kind(token_base, token_capacity, cursor, token_limit, 44)
        if @eq(comma, 4294967295) {
            comma = token_limit
        }
        node usize = 0
        node, node_count, status = append_node(node_base, node_capacity, node_start, node_count, node_kind, cursor, @sub(comma, cursor), module_index)
        if @not(@eq(status, 0)) return node_count, status, cursor
        link_child(node_base, node_capacity, parent, node)
        cursor = @add(comma, 1)
    }
    return node_count, 0, 0
}

append_import_node(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, root usize, cursor usize, line_end usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize {
    node_count usize = initial_node_count
    delimiter_code i32 = 0
    delimiter_offset usize = 0
    delimiter_code, delimiter_offset = validate_delimiters(source_base, source_length, token_base, token_capacity, cursor, @add(line_end, 1), delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(delimiter_code, 0)) return node_count, delimiter_code, delimiter_offset
    import_node usize = 0
    status i32 = 0
    import_node, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 2, cursor, @add(@sub(line_end, cursor), 1), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor)
    link_child(node_base, node_capacity, root, import_node)
    return node_count, 0, 0
}

parse_function_declaration(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, root usize, cursor usize, line_open usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize, usize, usize, usize, usize {
    node_count usize = initial_node_count
    delimiter_code i32 = 0
    delimiter_offset usize = 0
    delimiter_code, delimiter_offset = validate_delimiters(source_base, source_length, token_base, token_capacity, cursor, line_open, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(delimiter_code, 0)) return node_count, delimiter_code, delimiter_offset, 0, 0, 4294967295, cursor
    params_open usize = @add(cursor, 1)
    params_close usize = find_matching_paren(token_base, token_capacity, params_open, line_open)
    if @eq(params_close, 4294967295) return node_count, 2, source_length, 0, 0, 4294967295, cursor

    current_function usize = 0
    status i32 = 0
    current_function, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 3, cursor, @add(@sub(line_open, cursor), 1), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor), 0, 0, 4294967295, cursor
    link_child(node_base, node_capacity, root, current_function)

    parameter_first usize = @add(params_open, 1)
    diagnostic_offset usize = 0
    node_count, status, diagnostic_offset = append_signature_nodes(node_base, node_capacity, node_start, node_count, module_index, current_function, token_base, token_capacity, parameter_first, params_close, 4)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, diagnostic_offset), 0, 0, 4294967295, cursor

    result_arrow usize = @add(params_close, 1)
    has_result_arrow bool = @and(@not(@ge(@add(result_arrow, 1), line_open)), @and(@eq(token_kind_at(token_base, token_capacity, result_arrow), 45), @eq(token_kind_at(token_base, token_capacity, @add(result_arrow, 1)), 62)))
    if has_result_arrow {
        result_first usize = @add(result_arrow, 2)
        node_count, status, diagnostic_offset = append_signature_nodes(node_base, node_capacity, node_start, node_count, module_index, current_function, token_base, token_capacity, result_first, line_open, 5)
        if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, diagnostic_offset), 0, 0, 4294967295, cursor
    }

    function_body usize = 0
    function_body, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 13, line_open, 1, current_function)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, line_open), 0, 0, 4294967295, cursor
    link_child(node_base, node_capacity, current_function, function_body)
    set_node_field(node_base, node_capacity, 5, current_function, module_index)
    return node_count, 0, 0, current_function, cursor, function_body, @add(line_open, 1)
}

find_guard_control(source_base usize, token_base usize, token_capacity usize, first_token usize, token_limit usize) -> usize, i32 {
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        if token_equals(source_base, token_base, token_capacity, cursor, "return") return cursor, 11
        if token_equals(source_base, token_base, token_capacity, cursor, "break") return cursor, 10
        cursor = @add(cursor, 1)
    }
    return 4294967295, 0
}

parse_guard_if(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, line_end usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize, usize, usize {
    node_count usize = initial_node_count
    guard_index usize = 0
    guard_kind i32 = 0
    guard_index, guard_kind = find_guard_control(source_base, token_base, token_capacity, @add(cursor, 1), @add(line_end, 1))
    if @eq(guard_index, 4294967295) return node_count, 1, token_start_at(token_base, token_capacity, cursor), @add(line_end, 1), current_block
    delimiter_code i32 = 0
    delimiter_offset usize = 0
    delimiter_code, delimiter_offset = validate_delimiters(source_base, source_length, token_base, token_capacity, @add(cursor, 1), guard_index, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(delimiter_code, 0)) return node_count, delimiter_code, delimiter_offset, @add(line_end, 1), current_block
    guard_if usize = 0
    status i32 = 0
    guard_if, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 8, cursor, @sub(guard_index, cursor), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor), @add(line_end, 1), current_block
    link_child(node_base, node_capacity, current_block, guard_if)
    guard_statement usize = 0
    guard_statement, node_count, status = append_node(node_base, node_capacity, node_start, node_count, guard_kind, guard_index, @add(@sub(line_end, guard_index), 1), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, guard_index), @add(line_end, 1), current_block
    link_child(node_base, node_capacity, guard_if, guard_statement)
    return node_count, 0, 0, @add(line_end, 1), current_block
}

parse_block_if(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, open_block usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize, usize, usize {
    node_count usize = initial_node_count
    delimiter_code i32 = 0
    delimiter_offset usize = 0
    delimiter_code, delimiter_offset = validate_delimiters(source_base, source_length, token_base, token_capacity, @add(cursor, 1), open_block, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(delimiter_code, 0)) return node_count, delimiter_code, delimiter_offset, @add(open_block, 1), current_block
    control usize = 0
    status i32 = 0
    control, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 8, cursor, @sub(open_block, cursor), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor), @add(open_block, 1), current_block
    link_child(node_base, node_capacity, current_block, control)
    set_node_field(node_base, node_capacity, 5, control, current_block)
    branch usize = 0
    branch, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 13, open_block, 1, control)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, open_block), @add(open_block, 1), current_block
    link_child(node_base, node_capacity, control, branch)
    return node_count, 0, 0, @add(open_block, 1), branch
}

parse_if_statement(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, line_end usize, eof_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize, node_count usize) -> usize, i32, usize, usize, usize {
    open_block usize = find_if_body_open(source_base, token_base, token_capacity, @add(cursor, 1), eof_index)
    if @eq(open_block, 4294967295) return parse_guard_if(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, line_end, delimiter_stack_base, delimiter_stack_capacity, node_count)
    return parse_block_if(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, open_block, delimiter_stack_base, delimiter_stack_capacity, node_count)
}

parse_loop_statement(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, line_end usize, initial_node_count usize) -> usize, i32, usize, usize, usize {
    node_count usize = initial_node_count
    open_block usize = find_token_kind(token_base, token_capacity, @add(cursor, 1), @add(line_end, 1), 123)
    if @eq(open_block, 4294967295) return node_count, 1, token_start_at(token_base, token_capacity, cursor), @add(line_end, 1), current_block
    control usize = 0
    status i32 = 0
    control, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 9, cursor, @sub(open_block, cursor), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor), @add(open_block, 1), current_block
    link_child(node_base, node_capacity, current_block, control)
    set_node_field(node_base, node_capacity, 5, control, current_block)
    branch usize = 0
    branch, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 13, open_block, 1, control)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, open_block), @add(open_block, 1), current_block
    link_child(node_base, node_capacity, control, branch)
    return node_count, 0, 0, @add(open_block, 1), branch
}

statement_kind(source_base usize, token_base usize, token_capacity usize, cursor usize, line_end usize) -> i32 {
    if token_equals(source_base, token_base, token_capacity, cursor, "return") return 11
    if token_equals(source_base, token_base, token_capacity, cursor, "break") return 10
    if token_equals(source_base, token_base, token_capacity, cursor, "continue") return 14
    if @ge(@add(cursor, 1), @add(line_end, 1)) return 12
    if @not(@eq(token_kind_at(token_base, token_capacity, cursor), 1)) return 12
    second_kind i32 = token_kind_at(token_base, token_capacity, @add(cursor, 1))
    if @or(@eq(second_kind, 1), @eq(second_kind, 91)) return 6
    if @or(@eq(second_kind, 61), @eq(second_kind, 44)) return 7
    return 12
}

append_simple_statement(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, line_end usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize {
    node_count usize = initial_node_count
    kind i32 = statement_kind(source_base, token_base, token_capacity, cursor, line_end)
    delimiter_code i32 = 0
    delimiter_offset usize = 0
    delimiter_code, delimiter_offset = validate_delimiters(source_base, source_length, token_base, token_capacity, cursor, @add(line_end, 1), delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(delimiter_code, 0)) return node_count, delimiter_code, delimiter_offset
    statement usize = 0
    status i32 = 0
    statement, node_count, status = append_node(node_base, node_capacity, node_start, node_count, kind, cursor, @add(@sub(line_end, cursor), 1), module_index)
    if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, cursor)
    link_child(node_base, node_capacity, current_block, statement)
    return node_count, 0, 0
}

parent_after_implicit_else(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, initial_parent_block usize) -> usize {
    parent_block usize = initial_parent_block
    loop {
        if @eq(parent_block, 4294967295) break
        if @not(@eq(node_field_at(node_base, node_capacity, 0, parent_block), 13)) break
        implicit_else_token usize = node_field_at(node_base, node_capacity, 1, parent_block)
        if @not(token_equals(source_base, token_base, token_capacity, implicit_else_token, "else")) break
        implicit_else_control usize = node_field_at(node_base, node_capacity, 5, parent_block)
        if @eq(implicit_else_control, 4294967295) break
        if @not(@eq(node_field_at(node_base, node_capacity, 0, implicit_else_control), 8)) break
        parent_block = node_field_at(node_base, node_capacity, 5, implicit_else_control)
    }
    return parent_block
}

parse_closed_block(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, cursor usize, eof_index usize, function_start usize, current_function usize, current_block usize, initial_node_count usize) -> usize, i32, usize, usize, usize, usize {
    node_count usize = initial_node_count
    control_node usize = node_field_at(node_base, node_capacity, 5, current_block)
    parent_block usize = node_field_at(node_base, node_capacity, 5, control_node)
    control_kind i32 = @as(i32, @linear_memory_load_u32(node_field_address(node_base, node_capacity, 0, control_node)))
    block_open usize = node_field_at(node_base, node_capacity, 1, current_block)
    set_node_field(node_base, node_capacity, 2, current_block, @add(@sub(cursor, block_open), 1))
    set_node_field(node_base, node_capacity, 5, current_block, module_index)

    else_index usize = @add(cursor, 1)
    has_else bool = @and(@eq(control_kind, 8), @and(@not(@ge(else_index, eof_index)), @and(tokens_share_line(source_base, token_base, token_capacity, cursor, else_index), token_equals(source_base, token_base, token_capacity, else_index, "else"))))
    if has_else {
        else_body usize = @add(else_index, 1)
        implicit_else bool = token_equals(source_base, token_base, token_capacity, else_body, "if")
        if @and(@not(implicit_else), @not(@eq(token_kind_at(token_base, token_capacity, else_body), 123))) return node_count, 1, token_start_at(token_base, token_capacity, else_body), @add(cursor, 1), current_function, current_block
        else_node usize = 0
        status i32 = 0
        else_first usize = else_body
        if implicit_else {
            else_first = else_index
        }
        else_node, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 13, else_first, 1, control_node)
        if @not(@eq(status, 0)) return node_count, status, token_start_at(token_base, token_capacity, else_first), @add(cursor, 1), current_function, current_block
        link_child(node_base, node_capacity, control_node, else_node)
        next_cursor usize = @add(else_body, 1)
        if implicit_else {
            next_cursor = else_body
        }
        return node_count, 0, 0, next_cursor, current_function, else_node
    }

    set_node_field(node_base, node_capacity, 5, control_node, module_index)
    if @eq(control_kind, 3) {
        function_tokens usize = @add(@sub(cursor, function_start), 1)
        set_node_field(node_base, node_capacity, 2, current_function, function_tokens)
        return node_count, 0, 0, @add(cursor, 1), 4294967295, 4294967295
    }
    parent_block = parent_after_implicit_else(source_base, token_base, token_capacity, node_base, node_capacity, parent_block)
    return node_count, 0, 0, @add(cursor, 1), current_function, parent_block
}

parse_root_item(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, root usize, cursor usize, eof_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_function_start usize, initial_node_count usize) -> usize, i32, usize, usize, usize, usize, usize {
    node_count usize = initial_node_count
    function_start usize = initial_function_start
    if @eq(token_kind_at(token_base, token_capacity, cursor), 125) return node_count, 2, token_start_at(token_base, token_capacity, cursor), 4294967295, function_start, 4294967295, cursor
    line_end usize = line_end_token(source_base, token_base, token_capacity, cursor, eof_index)
    if token_is_import_alias(source_base, token_base, token_capacity, cursor, line_end) {
        status i32 = 0
        diagnostic_offset usize = 0
        node_count, status, diagnostic_offset = append_import_node(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, root, cursor, line_end, delimiter_stack_base, delimiter_stack_capacity, node_count)
        return node_count, status, diagnostic_offset, 4294967295, function_start, 4294967295, @add(line_end, 1)
    }
    if @not(@and(@eq(token_kind_at(token_base, token_capacity, cursor), 1), @and(@not(@ge(@add(cursor, 1), eof_index)), @eq(token_kind_at(token_base, token_capacity, @add(cursor, 1)), 40)))) {
        return node_count, 1, token_start_at(token_base, token_capacity, cursor), 4294967295, function_start, 4294967295, cursor
    }
    line_open usize = find_token_kind(token_base, token_capacity, cursor, @add(line_end, 1), 123)
    if @eq(line_open, 4294967295) return node_count, 1, token_start_at(token_base, token_capacity, cursor), 4294967295, function_start, 4294967295, cursor
    current_function usize = 4294967295
    current_block usize = 4294967295
    next_cursor usize = cursor
    status i32 = 0
    diagnostic_offset usize = 0
    node_count, status, diagnostic_offset, current_function, function_start, current_block, next_cursor = parse_function_declaration(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, root, cursor, line_open, delimiter_stack_base, delimiter_stack_capacity, node_count)
    return node_count, status, diagnostic_offset, current_function, function_start, current_block, next_cursor
}

parse_block_item(source_base usize, source_length usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, node_start usize, module_index usize, current_block usize, cursor usize, eof_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize, initial_node_count usize) -> usize, i32, usize, usize, usize {
    node_count usize = initial_node_count
    line_end usize = line_end_token(source_base, token_base, token_capacity, cursor, eof_index)
    next_cursor usize = @add(line_end, 1)
    if token_equals(source_base, token_base, token_capacity, cursor, "if") {
        return parse_if_statement(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, line_end, eof_index, delimiter_stack_base, delimiter_stack_capacity, node_count)
    }
    if token_equals(source_base, token_base, token_capacity, cursor, "loop") {
        return parse_loop_statement(source_base, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, line_end, node_count)
    }
    status i32 = 0
    diagnostic_offset usize = 0
    node_count, status, diagnostic_offset = append_simple_statement(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, line_end, delimiter_stack_base, delimiter_stack_capacity, node_count)
    return node_count, status, diagnostic_offset, next_cursor, current_block
}

parse_module(source_base usize, source_length usize, token_base usize, token_capacity usize, token_start usize, token_count usize, node_base usize, node_capacity usize, node_start usize, module_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize) -> usize, i32, usize {
    if @eq(token_count, 0) return 0, 1, 0
    if @not(@le(node_start, node_capacity)) return 0, 3, 0

    token_limit usize = @add(token_start, token_count)
    eof_index usize = @sub(token_limit, 1)
    if @not(@eq(token_kind_at(token_base, token_capacity, eof_index), 4)) return 0, 1, source_length

    root usize = 0
    node_count usize = 0
    status i32 = 0
    diagnostic_offset usize = 0
    root, node_count, status = append_node(node_base, node_capacity, node_start, node_count, 1, token_start, token_count, module_index)
    if @not(@eq(status, 0)) return node_count, status, 0

    cursor usize = token_start
    current_block usize = 4294967295
    current_function usize = 4294967295
    function_start usize = token_start
    next_cursor usize = 0
    loop {
        if @ge(cursor, eof_index) break
        if @eq(current_block, 4294967295) {
            node_count, status, diagnostic_offset, current_function, function_start, current_block, next_cursor = parse_root_item(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, root, cursor, eof_index, delimiter_stack_base, delimiter_stack_capacity, function_start, node_count)
            if @not(@eq(status, 0)) return node_count, status, diagnostic_offset
            cursor = next_cursor
            continue
        }
        if @eq(token_kind_at(token_base, token_capacity, cursor), 125) {
            node_count, status, diagnostic_offset, next_cursor, current_function, current_block = parse_closed_block(source_base, token_base, token_capacity, node_base, node_capacity, node_start, module_index, cursor, eof_index, function_start, current_function, current_block, node_count)
            if @not(@eq(status, 0)) return node_count, status, diagnostic_offset
            cursor = next_cursor
            continue
        }
        node_count, status, diagnostic_offset, next_cursor, current_block = parse_block_item(source_base, source_length, token_base, token_capacity, node_base, node_capacity, node_start, module_index, current_block, cursor, eof_index, delimiter_stack_base, delimiter_stack_capacity, node_count)
        if @not(@eq(status, 0)) return node_count, status, diagnostic_offset
        cursor = next_cursor
    }

    if @not(@eq(current_block, 4294967295)) return node_count, 2, source_length
    return node_count, 0, 0
}
