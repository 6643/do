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
    expected_length usize = @len(expected)
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), expected_length)) return false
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

core_expected_argument(member_source usize, member_token_base usize, token_capacity usize, member_token usize, argument_index usize) -> [u8] {
    if @and(token_equals(member_source, member_token_base, token_capacity, member_token, "\"path_open\""), @or(@eq(argument_index, 5), @eq(argument_index, 6))) {
        return "i64"
    }
    return "i32"
}

core_import_signature_matches(source_base usize, token_base usize, token_capacity usize, member_token usize, signature_start usize, line_end usize) -> bool {
    if @eq(token_kind_at(token_base, token_capacity, signature_start), 40) {
        member_count usize = 0
        if token_equals(source_base, token_base, token_capacity, member_token, "\"args_sizes_get\"") {
            member_count = 2
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"args_get\"") {
            member_count = 2
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"path_open\"") {
            member_count = 9
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_read\"") {
            member_count = 4
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_write\"") {
            member_count = 4
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_close\"") {
            member_count = 1
        } else if token_equals(source_base, token_base, token_capacity, member_token, "\"proc_exit\"") {
            member_count = 1
        } else {
            return false
        }

        cursor usize = @add(signature_start, 1)
        argument_index usize = 0
        loop {
            if @ge(argument_index, member_count) break
            expected_type [u8] = core_expected_argument(source_base, token_base, token_capacity, member_token, argument_index)
            if @not(token_equals(source_base, token_base, token_capacity, cursor, expected_type)) {
                return false
            }
            cursor = @add(cursor, 1)
            if @not(@eq(argument_index, @sub(member_count, 1))) {
                if @not(@eq(token_kind_at(token_base, token_capacity, cursor), 44)) {
                    return false
                }
                cursor = @add(cursor, 1)
            }
            argument_index = @add(argument_index, 1)
        }
        if @not(@eq(token_kind_at(token_base, token_capacity, cursor), 41)) {
            return false
        }
        cursor = @add(cursor, 1)
        if @not(@and(@eq(token_kind_at(token_base, token_capacity, cursor), 45), @eq(token_kind_at(token_base, token_capacity, @add(cursor, 1)), 62))) {
            return false
        }
        cursor = @add(cursor, 2)
        if token_equals(source_base, token_base, token_capacity, member_token, "\"proc_exit\"") {
            if @not(token_equals(source_base, token_base, token_capacity, cursor, "nil")) {
                return false
            }
        } else if @not(token_equals(source_base, token_base, token_capacity, cursor, "i32")) {
            return false
        }
        cursor = @add(cursor, 1)
        if @not(@eq(token_kind_at(token_base, token_capacity, cursor), 41)) {
            return false
        }
        return @eq(cursor, line_end)
    }
    return false
}

memory_ranges_overlap(left_start usize, left_end usize, right_start usize, right_end usize) -> bool {
    if @or(@eq(left_start, left_end), @eq(right_start, right_end)) {
        return false
    }
    left_before_right_end bool = @not(@ge(left_start, right_end))
    right_before_left_end bool = @not(@ge(right_start, left_end))
    return @and(left_before_right_end, right_before_left_end)
}

node_field_at(node_base usize, node_capacity usize, column usize, node_index usize) -> usize {
    column_base usize = @add(node_base, @mul(@mul(node_capacity, 4), column))
    address usize = @add(column_base, @mul(node_index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}

semantic_field_at(semantic_base usize, semantic_capacity usize, column usize, index usize) -> usize {
    column_base usize = @add(semantic_base, @mul(@mul(semantic_capacity, 4), column))
    address usize = @add(column_base, @mul(index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}

node_kind(node_base usize, node_capacity usize, node_index usize) -> i32 {
    return @as(i32, node_field_at(node_base, node_capacity, 0, node_index))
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

import_field_address(graph_base usize, column usize, import_index usize) -> usize {
    import_column_base usize = @add(graph_base, 1312768)
    import_column_base = @add(import_column_base, @mul(@mul(131072, 4), column))
    return @add(import_column_base, @mul(import_index, 4))
}

import_field_at(graph_base usize, column usize, import_index usize) -> usize {
    address usize = import_field_address(graph_base, column, import_index)
    return @as(usize, @linear_memory_load_u32(address))
}

tokens_equal_across_modules(graph_base usize, token_base usize, token_capacity usize, left_module usize, left_token usize, right_module usize, right_token usize) -> bool {
    left_source_start usize = module_field_at(graph_base, 2, left_module)
    right_source_start usize = module_field_at(graph_base, 2, right_module)
    left_source_base usize = @add(graph_base, left_source_start)
    right_source_base usize = @add(graph_base, right_source_start)
    left_length usize = token_length_at(token_base, token_capacity, left_token)
    right_length usize = token_length_at(token_base, token_capacity, right_token)
    if @not(@eq(left_length, right_length)) {
        return false
    }
    left_start usize = token_start_at(token_base, token_capacity, left_token)
    right_start usize = token_start_at(token_base, token_capacity, right_token)
    index usize = 0
    loop {
        if @ge(index, left_length) break
        left_byte u8 = @linear_memory_load_u8(@add(left_source_base, @add(left_start, index)))
        right_byte u8 = @linear_memory_load_u8(@add(right_source_base, @add(right_start, index)))
        if @not(@eq(left_byte, right_byte)) {
            return false
        }
        index = @add(index, 1)
    }
    return true
}

find_imported_function(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_id usize) -> usize, usize, usize, bool {
    source_module usize = semantic_field_at(semantic_base, semantic_capacity, 3, symbol_id)
    alias_token usize = semantic_field_at(semantic_base, semantic_capacity, 2, symbol_id)
    import_count usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 3538880), 12)))
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        import_source usize = import_field_at(graph_base, 0, import_index)
        import_target usize = import_field_at(graph_base, 1, import_index)
        import_alias usize = import_field_at(graph_base, 2, import_index)
        if @and(@and(@eq(import_source, source_module), @not(@eq(import_target, 4294967295))), @eq(import_alias, alias_token)) {
            target_symbol usize = import_field_at(graph_base, 3, import_index)
            target_node_start usize = module_field_at(graph_base, 6, import_target)
            target_node_count usize = module_field_at(graph_base, 7, import_target)
            target_node_end usize = @add(target_node_start, target_node_count)
            target_node usize = target_node_start
            loop {
                if @ge(target_node, target_node_end) break
                if @eq(node_kind(node_base, node_capacity, target_node), 3) {
                    target_name usize = node_field_at(node_base, node_capacity, 1, target_node)
                    if tokens_equal_across_modules(graph_base, token_base, token_capacity, source_module, target_symbol, import_target, target_name) {
                        return import_target, target_node, import_index, true
                    }
                }
                target_node = @add(target_node, 1)
            }
            return import_target, 4294967295, import_index, false
        }
        import_index = @add(import_index, 1)
    }
    return 4294967295, 4294967295, 4294967295, false
}
