module_field_at = @lib("./module_graph.do", module_field_at)
token_kind_at = @lib("./module_graph.do", token_kind_at)
token_start_at = @lib("./module_graph.do", token_start_at)
token_length_at = @lib("./module_graph.do", token_length_at)
token_equals = @lib("./module_graph.do", token_equals)
tokens_equal_across_modules = @lib("./module_graph.do", tokens_equal_across_modules)
import_field_at = @lib("./module_graph.do", import_field_at)

node_field_at(node_base usize, node_capacity usize, column usize, node_index usize) -> usize {
    column_base usize = @add(node_base, @mul(@mul(node_capacity, 4), column))
    address usize = @add(column_base, @mul(node_index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}

set_semantic_field(semantic_base usize, semantic_capacity usize, column usize, index usize, value usize) {
    column_base usize = @add(semantic_base, @mul(@mul(semantic_capacity, 4), column))
    address usize = @add(column_base, @mul(index, 4))
    @linear_memory_store_u32(address, @as(u32, value))
}

semantic_field_at(semantic_base usize, semantic_capacity usize, column usize, index usize) -> usize {
    column_base usize = @add(semantic_base, @mul(@mul(semantic_capacity, 4), column))
    address usize = @add(column_base, @mul(index, 4))
    return @as(usize, @linear_memory_load_u32(address))
}

node_kind(node_base usize, node_capacity usize, node_index usize) -> i32 {
    return @as(i32, node_field_at(node_base, node_capacity, 0, node_index))
}

type_info(source_base usize, token_base usize, token_capacity usize, first_token usize, limit usize) -> usize, usize {
    kind i32 = token_kind_at(token_base, token_capacity, first_token)
    if @eq(kind, 91) {
        element usize = 0
        consumed usize = 0
        element, consumed = type_info(source_base, token_base, token_capacity, @add(first_token, 1), limit)
        if @eq(consumed, 0) {
            return 0, 0
        }
        close_token usize = @add(first_token, @add(consumed, 1))
        if @not(@eq(token_kind_at(token_base, token_capacity, close_token), 93)) {
            return 0, 0
        }
        if @eq(element, 1) {
            return 8, @add(consumed, 2)
        }
        if @eq(element, 2) {
            return 9, @add(consumed, 2)
        }
        if @eq(element, 6) {
            return 10, @add(consumed, 2)
        }
        return 0, 0
    }
    if @ge(first_token, limit) {
        return 0, 0
    }
    if token_equals(source_base, token_base, token_capacity, first_token, "u8") return 1, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "i32") return 2, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "u32") return 3, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "i64") return 4, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "u64") return 5, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "usize") return 6, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "bool") return 7, 1
    if token_equals(source_base, token_base, token_capacity, first_token, "nil") return 11, 1
    return 0, 0
}

module_source_base(graph_base usize, module_index usize) -> usize {
    return @add(graph_base, module_field_at(graph_base, 2, module_index))
}

token_absolute_offset(graph_base usize, token_base usize, token_capacity usize, module_index usize, token_index usize) -> usize {
    module_offset usize = module_field_at(graph_base, 2, module_index)
    local_offset usize = token_start_at(token_base, token_capacity, token_index)
    return @add(module_offset, local_offset)
}

scope_contains_token(node_base usize, node_capacity usize, scope_node usize, token_index usize) -> bool {
    first_token usize = node_field_at(node_base, node_capacity, 1, scope_node)
    token_count usize = node_field_at(node_base, node_capacity, 2, scope_node)
    token_end usize = @add(first_token, token_count)
    return @and(@ge(token_index, first_token), @not(@ge(token_index, token_end)))
}

containing_function(node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, token_index usize) -> usize {
    module_node_end usize = @add(module_node_start, module_node_count)
    cursor usize = module_node_start
    best_function usize = 4294967295
    best_span usize = 4294967295
    loop {
        if @ge(cursor, module_node_end) break
        if @eq(node_kind(node_base, node_capacity, cursor), 3) {
            if scope_contains_token(node_base, node_capacity, cursor, token_index) {
                span usize = node_field_at(node_base, node_capacity, 2, cursor)
                if @not(@ge(span, best_span)) {
                    best_function = cursor
                    best_span = span
                }
            }
        }
        cursor = @add(cursor, 1)
    }
    return best_function
}

containing_block(node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, function_node usize, token_index usize) -> usize {
    module_node_end usize = @add(module_node_start, module_node_count)
    cursor usize = module_node_start
    best_block usize = function_node
    best_span usize = node_field_at(node_base, node_capacity, 2, function_node)
    loop {
        if @ge(cursor, module_node_end) break
        if @eq(node_kind(node_base, node_capacity, cursor), 13) {
            if scope_contains_token(node_base, node_capacity, cursor, token_index) {
                block_span usize = node_field_at(node_base, node_capacity, 2, cursor)
                if @not(@ge(block_span, best_span)) {
                    best_block = cursor
                    best_span = block_span
                }
            }
        }
        cursor = @add(cursor, 1)
    }
    return best_block
}

same_symbol_name(graph_base usize, token_base usize, token_capacity usize, semantic_base usize, semantic_capacity usize, left_module usize, left_token usize, symbol_index usize) -> bool {
    right_module usize = semantic_field_at(semantic_base, semantic_capacity, 3, symbol_index)
    right_token usize = semantic_field_at(semantic_base, semantic_capacity, 2, symbol_index)
    return tokens_equal_across_modules(graph_base, token_base, token_capacity, left_module, left_token, right_module, right_token)
}

add_symbol(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_index usize, name_token usize, scope_parent usize, symbol_type usize, declaration_node usize) -> usize, usize, i32, usize {
    cursor usize = 0
    loop {
        if @ge(cursor, symbol_count) break
        prior_module usize = semantic_field_at(semantic_base, semantic_capacity, 3, cursor)
        prior_scope usize = semantic_field_at(semantic_base, semantic_capacity, 4, cursor)
        if @and(@eq(prior_module, module_index), @eq(prior_scope, scope_parent)) {
            if same_symbol_name(graph_base, token_base, token_capacity, semantic_base, semantic_capacity, module_index, name_token, cursor) {
                return 0, symbol_count, 2, token_absolute_offset(graph_base, token_base, token_capacity, module_index, name_token)
            }
        }
        cursor = @add(cursor, 1)
    }
    if @ge(symbol_count, semantic_capacity) {
        return 0, symbol_count, 4, token_absolute_offset(graph_base, token_base, token_capacity, module_index, name_token)
    }
    set_semantic_field(semantic_base, semantic_capacity, 2, symbol_count, name_token)
    set_semantic_field(semantic_base, semantic_capacity, 3, symbol_count, module_index)
    set_semantic_field(semantic_base, semantic_capacity, 4, symbol_count, scope_parent)
    set_semantic_field(semantic_base, semantic_capacity, 5, symbol_count, symbol_type)
    if @not(@eq(declaration_node, 4294967295)) {
        set_semantic_field(semantic_base, semantic_capacity, 0, declaration_node, symbol_count)
        set_semantic_field(semantic_base, semantic_capacity, 1, declaration_node, symbol_type)
    }
    return symbol_count, @add(symbol_count, 1), 0, 0
}

find_containing_function_for_scope(node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, scope_node usize) -> usize {
    if @eq(node_kind(node_base, node_capacity, scope_node), 3) {
        return scope_node
    }
    scope_start usize = node_field_at(node_base, node_capacity, 1, scope_node)
    return containing_function(node_base, node_capacity, module_node_start, module_node_count, scope_start)
}

find_symbol(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_index usize, function_node usize, name_token usize, use_token usize) -> usize, usize {
    cursor usize = 0
    best_symbol usize = 4294967295
    best_type usize = 0
    best_scope_span usize = 4294967295
    module_node_start usize = module_field_at(graph_base, 6, module_index)
    module_node_count usize = module_field_at(graph_base, 7, module_index)
    loop {
        if @ge(cursor, symbol_count) break
        symbol_module usize = semantic_field_at(semantic_base, semantic_capacity, 3, cursor)
        if @eq(symbol_module, module_index) {
            if same_symbol_name(graph_base, token_base, token_capacity, semantic_base, semantic_capacity, module_index, name_token, cursor) {
                scope_node usize = semantic_field_at(semantic_base, semantic_capacity, 4, cursor)
                visible bool = false
                scope_span usize = 4294967295
                if @eq(scope_node, 4294967295) {
                    visible = true
                } else {
                    scope_function usize = find_containing_function_for_scope(node_base, node_capacity, module_node_start, module_node_count, scope_node)
                    visible = @eq(scope_function, function_node)
                    if visible {
                        visible = scope_contains_token(node_base, node_capacity, scope_node, use_token)
                        scope_span = node_field_at(node_base, node_capacity, 2, scope_node)
                        declaration_token usize = semantic_field_at(semantic_base, semantic_capacity, 2, cursor)
                        visible = @and(visible, @ge(use_token, declaration_token))
                    }
                }
                if visible {
                    if @or(@eq(best_symbol, 4294967295), @not(@ge(scope_span, best_scope_span))) {
                        best_symbol = cursor
                        best_type = semantic_field_at(semantic_base, semantic_capacity, 5, cursor)
                        best_scope_span = scope_span
                    }
                }
            }
        }
        cursor = @add(cursor, 1)
    }
    return best_symbol, best_type
}

count_function_items(node_base usize, node_capacity usize, function_node usize, item_kind i32) -> usize {
    child usize = node_field_at(node_base, node_capacity, 3, function_node)
    count usize = 0
    loop {
        if @eq(child, 4294967295) break
        if @eq(node_kind(node_base, node_capacity, child), item_kind) {
            count = @add(count, 1)
        }
        child = node_field_at(node_base, node_capacity, 4, child)
    }
    return count
}

function_item_type(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize, item_kind i32, requested_index usize) -> usize {
    child usize = node_field_at(node_base, node_capacity, 3, function_node)
    index usize = 0
    loop {
        if @eq(child, 4294967295) break
        if @eq(node_kind(node_base, node_capacity, child), item_kind) {
            if @eq(index, requested_index) {
                first_token usize = node_field_at(node_base, node_capacity, 1, child)
                token_count usize = node_field_at(node_base, node_capacity, 2, child)
                type_id usize = 0
                consumed usize = 0
                if @eq(item_kind, 4) {
                    type_id, consumed = type_info(source_base, token_base, token_capacity, @add(first_token, 1), @add(first_token, token_count))
                } else {
                    type_id, consumed = type_info(source_base, token_base, token_capacity, first_token, @add(first_token, token_count))
                }
                return type_id
            }
            index = @add(index, 1)
        }
        child = node_field_at(node_base, node_capacity, 4, child)
    }
    return 0
}

type_is_integer(type_id usize) -> bool {
    return @and(@ge(type_id, 1), @le(type_id, 6))
}

expression_is_integer_literal(token_base usize, token_capacity usize, first_token usize, token_limit usize) -> bool {
    if @ge(first_token, token_limit) return false
    if @and(@eq(token_kind_at(token_base, token_capacity, first_token), 2), @eq(token_limit, @add(first_token, 1))) return true
    if @eq(token_kind_at(token_base, token_capacity, first_token), 45) {
        return @and(@eq(token_limit, @add(first_token, 2)), @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 2))
    }
    return false
}

expression_type_compatible(expected_type usize, actual_type usize, token_base usize, token_capacity usize, first_token usize, token_limit usize) -> bool {
    if @eq(expected_type, actual_type) return true
    if @and(type_is_integer(expected_type), expression_is_integer_literal(token_base, token_capacity, first_token, token_limit)) return true
    return false
}

types_comparable(left_type usize, right_type usize) -> bool {
    if @eq(left_type, right_type) return true
    return @and(type_is_integer(left_type), type_is_integer(right_type))
}

is_type_name(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if token_equals(source_base, token_base, token_capacity, token_index, "u8") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "i32") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "u32") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "i64") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "u64") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "usize") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "bool") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "nil") return true
    return false
}

find_matching_paren(token_base usize, token_capacity usize, open_token usize, token_limit usize) -> usize {
    if @not(@eq(token_kind_at(token_base, token_capacity, open_token), 40)) {
        return 4294967295
    }
    depth usize = 0
    cursor usize = open_token
    loop {
        if @ge(cursor, token_limit) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @eq(kind, 40) {
            depth = @add(depth, 1)
        } else if @eq(kind, 41) {
            depth = @sub(depth, 1)
            if @eq(depth, 0) {
                return cursor
            }
        }
        cursor = @add(cursor, 1)
    }
    return 4294967295
}

count_call_arguments(token_base usize, token_capacity usize, open_token usize, close_token usize) -> usize {
    if @eq(close_token, @add(open_token, 1)) {
        return 0
    }
    paren_depth usize = 0
    bracket_depth usize = 0
    brace_depth usize = 0
    argument_count usize = 1
    cursor usize = @add(open_token, 1)
    loop {
        if @ge(cursor, close_token) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @eq(kind, 40) {
            paren_depth = @add(paren_depth, 1)
        } else if @eq(kind, 41) {
            if @not(@eq(paren_depth, 0)) {
                paren_depth = @sub(paren_depth, 1)
            }
        } else if @eq(kind, 91) {
            bracket_depth = @add(bracket_depth, 1)
        } else if @eq(kind, 93) {
            if @not(@eq(bracket_depth, 0)) {
                bracket_depth = @sub(bracket_depth, 1)
            }
        } else if @eq(kind, 123) {
            brace_depth = @add(brace_depth, 1)
        } else if @eq(kind, 125) {
            if @not(@eq(brace_depth, 0)) {
                brace_depth = @sub(brace_depth, 1)
            }
        } else if @eq(kind, 44) {
            if @and(@and(@eq(paren_depth, 0), @eq(bracket_depth, 0)), @eq(brace_depth, 0)) {
                argument_count = @add(argument_count, 1)
            }
        }
        cursor = @add(cursor, 1)
    }
    return argument_count
}

call_argument_span(token_base usize, token_capacity usize, open_token usize, close_token usize, requested_argument usize) -> usize, usize, bool {
    if @eq(close_token, @add(open_token, 1)) {
        return close_token, close_token, false
    }
    paren_depth usize = 0
    bracket_depth usize = 0
    brace_depth usize = 0
    argument_index usize = 0
    argument_start usize = @add(open_token, 1)
    cursor usize = argument_start
    loop {
        if @ge(cursor, close_token) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @eq(kind, 40) {
            paren_depth = @add(paren_depth, 1)
        } else if @eq(kind, 41) {
            if @not(@eq(paren_depth, 0)) {
                paren_depth = @sub(paren_depth, 1)
            }
        } else if @eq(kind, 91) {
            bracket_depth = @add(bracket_depth, 1)
        } else if @eq(kind, 93) {
            if @not(@eq(bracket_depth, 0)) {
                bracket_depth = @sub(bracket_depth, 1)
            }
        } else if @eq(kind, 123) {
            brace_depth = @add(brace_depth, 1)
        } else if @eq(kind, 125) {
            if @not(@eq(brace_depth, 0)) {
                brace_depth = @sub(brace_depth, 1)
            }
        } else if @eq(kind, 44) {
            if @and(@and(@eq(paren_depth, 0), @eq(bracket_depth, 0)), @eq(brace_depth, 0)) {
                if @eq(argument_index, requested_argument) {
                    return argument_start, cursor, true
                }
                argument_index = @add(argument_index, 1)
                argument_start = @add(cursor, 1)
            }
        }
        cursor = @add(cursor, 1)
    }
    if @eq(argument_index, requested_argument) {
        return argument_start, close_token, true
    }
    return close_token, close_token, false
}

function_node_for_symbol(node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_node_start usize, module_node_count usize, symbol_id usize) -> usize {
    module_node_end usize = @add(module_node_start, module_node_count)
    cursor usize = module_node_start
    loop {
        if @ge(cursor, module_node_end) break
        if @and(@eq(node_kind(node_base, node_capacity, cursor), 3), @eq(semantic_field_at(semantic_base, semantic_capacity, 0, cursor), symbol_id)) {
            return cursor
        }
        cursor = @add(cursor, 1)
    }
    return 4294967295
}

core_result_count(graph_base usize, token_base usize, token_capacity usize, semantic_base usize, semantic_capacity usize, symbol_id usize) -> usize {
    module_index usize = semantic_field_at(semantic_base, semantic_capacity, 3, symbol_id)
    alias_token usize = semantic_field_at(semantic_base, semantic_capacity, 2, symbol_id)
    import_count usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 3538880), 12)))
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        imported_module usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 1312768), @mul(import_index, 4))))
        imported_alias usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, @add(1312768, @mul(131072, 8))), @mul(import_index, 4))))
        if @and(@eq(imported_module, module_index), @eq(imported_alias, alias_token)) {
            member_token usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, @add(1312768, @mul(131072, 12))), @mul(import_index, 4))))
            source_base usize = module_source_base(graph_base, module_index)
            if token_equals(source_base, token_base, token_capacity, member_token, "\"proc_exit\"") return 0
            return 1
        }
        import_index = @add(import_index, 1)
    }
    return 0
}

function_result_count(node_base usize, node_capacity usize, function_node usize) -> usize {
    return count_function_items(node_base, node_capacity, function_node, 5)
}

function_result_type(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize, requested_index usize) -> usize {
    return function_item_type(source_base, token_base, token_capacity, node_base, node_capacity, function_node, 5, requested_index)
}

function_parameter_count(node_base usize, node_capacity usize, function_node usize) -> usize {
    return count_function_items(node_base, node_capacity, function_node, 4)
}

function_parameter_type(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize, requested_index usize) -> usize {
    return function_item_type(source_base, token_base, token_capacity, node_base, node_capacity, function_node, 4, requested_index)
}

core_member_id(graph_base usize, token_base usize, token_capacity usize, semantic_base usize, semantic_capacity usize, symbol_id usize) -> usize {
    module_index usize = semantic_field_at(semantic_base, semantic_capacity, 3, symbol_id)
    alias_token usize = semantic_field_at(semantic_base, semantic_capacity, 2, symbol_id)
    import_count usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 3538880), 12)))
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        imported_module usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 1312768), @mul(import_index, 4))))
        imported_target usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 1312768), @add(@mul(131072, 4), @mul(import_index, 4)))))
        imported_alias usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 1312768), @add(@mul(131072, 8), @mul(import_index, 4)))))
        if @and(@and(@eq(imported_module, module_index), @eq(imported_target, 4294967295)), @eq(imported_alias, alias_token)) {
            member_token usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 1312768), @add(@mul(131072, 12), @mul(import_index, 4)))))
            source_base usize = module_source_base(graph_base, module_index)
            if token_equals(source_base, token_base, token_capacity, member_token, "\"args_sizes_get\"") return 1
            if token_equals(source_base, token_base, token_capacity, member_token, "\"args_get\"") return 2
            if token_equals(source_base, token_base, token_capacity, member_token, "\"path_open\"") return 3
            if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_read\"") return 4
            if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_write\"") return 5
            if token_equals(source_base, token_base, token_capacity, member_token, "\"fd_close\"") return 6
            if token_equals(source_base, token_base, token_capacity, member_token, "\"proc_exit\"") return 7
        }
        import_index = @add(import_index, 1)
    }
    return 0
}

core_parameter_count(member_id usize) -> usize {
    if @or(@eq(member_id, 1), @eq(member_id, 2)) return 2
    if @eq(member_id, 3) return 9
    if @or(@eq(member_id, 4), @eq(member_id, 5)) return 4
    if @or(@eq(member_id, 6), @eq(member_id, 7)) return 1
    return 0
}

core_parameter_type(member_id usize, parameter_index usize) -> usize {
    if @and(@eq(member_id, 3), @or(@eq(parameter_index, 5), @eq(parameter_index, 6))) return 4
    return 2
}

core_member_result_count(member_id usize) -> usize {
    if @eq(member_id, 7) return 0
    return 1
}

core_result_type(member_id usize, result_index usize) -> usize {
    if @and(@not(@eq(member_id, 7)), @eq(result_index, 0)) return 2
    return 11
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

is_boolean_literal(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return @or(token_equals(source_base, token_base, token_capacity, token_index, "true"), token_equals(source_base, token_base, token_capacity, token_index, "false"))
}

atomic_expression_type(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, function_node usize, first_token usize, token_limit usize) -> usize {
    if @ge(first_token, token_limit) {
        return 0
    }
    kind i32 = token_kind_at(token_base, token_capacity, first_token)
    if @eq(kind, 2) return 2
    if @eq(kind, 3) return 8
    source_base usize = module_source_base(graph_base, module_index)
    open_token usize = 0
    close_token usize = 0
    first_arg usize = 0
    arg_end usize = 0
    has_arg bool = false
    if is_boolean_literal(source_base, token_base, token_capacity, first_token) return 7
    if @eq(kind, 45) {
        if @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 2) return 2
    }
    if @eq(kind, 46) {
        if @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 123) return 0
    }
    if @eq(kind, 64) {
        name_token usize = @add(first_token, 1)
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_size_pages") return 6
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_grow") return 6
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u8") return 1
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u32") return 3
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u8"), token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u32")) return 11
        if token_equals(source_base, token_base, token_capacity, name_token, "len") return 6
        if token_equals(source_base, token_base, token_capacity, name_token, "eq") return 7
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "ge"), token_equals(source_base, token_base, token_capacity, name_token, "le")) return 7
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "and"), token_equals(source_base, token_base, token_capacity, name_token, "or")) return 7
        if token_equals(source_base, token_base, token_capacity, name_token, "not") return 7
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "min"), token_equals(source_base, token_base, token_capacity, name_token, "max")) {
            open_token = @add(name_token, 1)
            close_token = find_matching_paren(token_base, token_capacity, open_token, token_limit)
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                return atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
            }
        }
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "shl"), token_equals(source_base, token_base, token_capacity, name_token, "shr")) {
            open_token = @add(name_token, 1)
            close_token = find_matching_paren(token_base, token_capacity, open_token, token_limit)
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                return atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "get") {
            open_token = @add(name_token, 1)
            close_token = find_matching_paren(token_base, token_capacity, open_token, token_limit)
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                array_type usize = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
                if @eq(array_type, 8) return 1
                if @eq(array_type, 9) return 2
                if @eq(array_type, 10) return 6
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "put") {
            open_token = @add(name_token, 1)
            close_token = find_matching_paren(token_base, token_capacity, open_token, token_limit)
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                return atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "as") {
            open_token = @add(name_token, 1)
            type_id usize = 0
            consumed usize = 0
            type_id, consumed = type_info(source_base, token_base, token_capacity, @add(open_token, 1), token_limit)
            return type_id
        }
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "add"), @or(token_equals(source_base, token_base, token_capacity, name_token, "sub"), @or(token_equals(source_base, token_base, token_capacity, name_token, "mul"), @or(token_equals(source_base, token_base, token_capacity, name_token, "div"), token_equals(source_base, token_base, token_capacity, name_token, "rem"))))) {
            open_token = @add(name_token, 1)
            close_token = find_matching_paren(token_base, token_capacity, open_token, token_limit)
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                return atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
            }
        }
    }
    if @eq(kind, 1) {
        if is_type_name(source_base, token_base, token_capacity, first_token) {
            type_id usize = 0
            consumed usize = 0
            type_id, consumed = type_info(source_base, token_base, token_capacity, first_token, token_limit)
            return type_id
        }
        symbol_id usize = 0
        symbol_type usize = 0
        symbol_id, symbol_type = find_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, @as(usize, @linear_memory_load_u32(@sub(semantic_base, 4))), module_index, function_node, first_token, first_token)
        if @not(@eq(symbol_id, 4294967295)) {
            if @eq(symbol_type, 12) {
                if @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 40) {
                    module_node_start usize = module_field_at(graph_base, 6, module_index)
                    module_node_count usize = module_field_at(graph_base, 7, module_index)
                    function_node_for_call usize = function_node_for_symbol(node_base, node_capacity, semantic_base, semantic_capacity, module_node_start, module_node_count, symbol_id)
                    if @not(@eq(function_node_for_call, 4294967295)) {
                        return function_result_type(source_base, token_base, token_capacity, node_base, node_capacity, function_node_for_call, 0)
                    }
                }
                return 12
            }
            return symbol_type
        }
    }
    return 0
}

validate_intrinsic_types(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, function_node usize, name_token usize, open_token usize, close_token usize) -> i32, usize {
    source_base usize = module_source_base(graph_base, module_index)
    first_start usize = 0
    first_end usize = 0
    first_exists bool = false
    first_start, first_end, first_exists = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
    first_type usize = 0
    if first_exists {
        first_count usize = 0
        first_count, first_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_start, first_end)
        if @not(@eq(first_count, 1)) return 3, token_start_at(token_base, token_capacity, first_start)
    }
    second_start usize = 0
    second_end usize = 0
    second_exists bool = false
    second_start, second_end, second_exists = call_argument_span(token_base, token_capacity, open_token, close_token, 1)
    second_type usize = 0
    if second_exists {
        second_count usize = 0
        second_count, second_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, second_start, second_end)
        if @not(@eq(second_count, 1)) return 3, token_start_at(token_base, token_capacity, second_start)
    }

    if token_equals(source_base, token_base, token_capacity, name_token, "eq") {
        if @or(@eq(first_type, 0), @eq(second_type, 0)) return 3, token_start_at(token_base, token_capacity, first_start)
        if @not(types_comparable(first_type, second_type)) return 3, token_start_at(token_base, token_capacity, second_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "ge"), token_equals(source_base, token_base, token_capacity, name_token, "le")) {
        if @or(@not(type_is_integer(first_type)), @not(type_is_integer(second_type))) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "and"), token_equals(source_base, token_base, token_capacity, name_token, "or")) {
        if @or(@not(@eq(first_type, 7)), @not(@eq(second_type, 7))) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "not") {
        if @not(@eq(first_type, 7)) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "len") {
        if @or(@eq(first_type, 0), @not(@and(@ge(first_type, 8), @le(first_type, 10)))) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "min"), @or(token_equals(source_base, token_base, token_capacity, name_token, "max"), @or(token_equals(source_base, token_base, token_capacity, name_token, "add"), @or(token_equals(source_base, token_base, token_capacity, name_token, "sub"), @or(token_equals(source_base, token_base, token_capacity, name_token, "mul"), @or(token_equals(source_base, token_base, token_capacity, name_token, "div"), token_equals(source_base, token_base, token_capacity, name_token, "rem"))))))) {
        if @or(@not(type_is_integer(first_type)), @not(type_is_integer(second_type))) return 3, token_start_at(token_base, token_capacity, first_start)
        if @not(types_comparable(first_type, second_type)) return 3, token_start_at(token_base, token_capacity, second_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "shl"), token_equals(source_base, token_base, token_capacity, name_token, "shr")) {
        if @or(@not(type_is_integer(first_type)), @not(type_is_integer(second_type))) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "get") {
        if @not(@and(@ge(first_type, 8), @le(first_type, 10))) return 3, token_start_at(token_base, token_capacity, first_start)
        if @not(type_is_integer(second_type)) return 3, token_start_at(token_base, token_capacity, second_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "put") {
        if @not(@and(@ge(first_type, 8), @le(first_type, 10))) return 3, token_start_at(token_base, token_capacity, first_start)
        element_type usize = 0
        if @eq(first_type, 8) {
            element_type = 1
        }
        if @eq(first_type, 9) {
            element_type = 2
        }
        if @eq(first_type, 10) {
            element_type = 6
        }
        if @not(expression_type_compatible(element_type, second_type, token_base, token_capacity, second_start, second_end)) return 3, token_start_at(token_base, token_capacity, second_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "as") {
        cast_type usize = 0
        consumed usize = 0
        cast_type, consumed = type_info(source_base, token_base, token_capacity, first_start, first_end)
        if @or(@eq(cast_type, 0), @eq(second_type, 0)) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u8"), token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u32")) {
        if @not(type_is_integer(first_type)) return 3, token_start_at(token_base, token_capacity, first_start)
    } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u8"), token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u32")) {
        if @not(type_is_integer(first_type)) return 3, token_start_at(token_base, token_capacity, first_start)
        expected_value_type usize = 3
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u8") {
            expected_value_type = 1
        }
        if @not(expression_type_compatible(expected_value_type, second_type, token_base, token_capacity, second_start, second_end)) return 3, token_start_at(token_base, token_capacity, second_start)
    } else if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_grow") {
        if @not(type_is_integer(first_type)) return 3, token_start_at(token_base, token_capacity, first_start)
    }
    return 0, 0
}

call_signature(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, function_node usize, name_token usize, open_token usize, token_limit usize) -> usize, usize, i32, usize {
    close_token usize = find_matching_paren(token_base, token_capacity, open_token, token_limit)
    if @eq(close_token, 4294967295) {
        return 0, 0, 3, token_start_at(token_base, token_capacity, name_token)
    }
    argument_count usize = count_call_arguments(token_base, token_capacity, open_token, close_token)
    source_base usize = module_source_base(graph_base, module_index)
    is_intrinsic bool = @eq(token_kind_at(token_base, token_capacity, @sub(name_token, 1)), 64)
    expected_count usize = 0
    result_count usize = 1
    result_type usize = 0
    symbol_count usize = 0
    symbol_id usize = 4294967295
    symbol_type usize = 0
    module_node_start usize = 0
    module_node_count usize = 0
    target_function usize = 4294967295
    target_module usize = module_index
    imported_index usize = 4294967295
    imported_found bool = false
    argument_index usize = 0
    expected_type usize = 0
    first_arg usize = 0
    arg_end usize = 0
    has_arg bool = false
    if is_intrinsic {
        if token_equals(source_base, token_base, token_capacity, name_token, "eq") {
            expected_count = 2
            result_type = 7
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "ge"), token_equals(source_base, token_base, token_capacity, name_token, "le")) {
            expected_count = 2
            result_type = 7
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "and"), token_equals(source_base, token_base, token_capacity, name_token, "or")) {
            expected_count = 2
            result_type = 7
        } else if token_equals(source_base, token_base, token_capacity, name_token, "not") {
            expected_count = 1
            result_type = 7
        } else if token_equals(source_base, token_base, token_capacity, name_token, "len") {
            expected_count = 1
            result_type = 6
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "min"), token_equals(source_base, token_base, token_capacity, name_token, "max")) {
            expected_count = 2
            result_type = 0
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "shl"), token_equals(source_base, token_base, token_capacity, name_token, "shr")) {
            expected_count = 2
            result_type = 0
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "add"), @or(token_equals(source_base, token_base, token_capacity, name_token, "sub"), @or(token_equals(source_base, token_base, token_capacity, name_token, "mul"), @or(token_equals(source_base, token_base, token_capacity, name_token, "div"), token_equals(source_base, token_base, token_capacity, name_token, "rem"))))) {
            expected_count = 2
            result_type = 0
        } else if token_equals(source_base, token_base, token_capacity, name_token, "get") {
            expected_count = 2
            result_type = 0
        } else if token_equals(source_base, token_base, token_capacity, name_token, "put") {
            expected_count = 2
            result_type = 0
        } else if token_equals(source_base, token_base, token_capacity, name_token, "as") {
            expected_count = 2
            result_type = 0
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u8"), token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u32")) {
            expected_count = 1
            result_type = 0
            if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u8") {
                result_type = 1
            }
            if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_load_u32") {
                result_type = 3
            }
        } else if @or(token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u8"), token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_store_u32")) {
            expected_count = 2
            result_type = 11
        } else if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_size_pages") {
            expected_count = 0
            result_type = 6
        } else if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_grow") {
            expected_count = 1
            result_count = 2
            result_type = 6
        } else {
            return 0, 0, 1, token_start_at(token_base, token_capacity, name_token)
        }
        if @not(@eq(argument_count, expected_count)) {
            return result_count, result_type, 3, token_start_at(token_base, token_capacity, name_token)
        }
        intrinsic_code i32 = 0
        intrinsic_offset usize = 0
        intrinsic_code, intrinsic_offset = validate_intrinsic_types(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, name_token, open_token, close_token)
        if @not(@eq(intrinsic_code, 0)) {
            return result_count, result_type, intrinsic_code, intrinsic_offset
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "as") {
            cast_start usize = 0
            cast_end usize = 0
            has_cast_type bool = false
            cast_start, cast_end, has_cast_type = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_cast_type {
                cast_type usize = 0
                consumed usize = 0
                cast_type, consumed = type_info(source_base, token_base, token_capacity, cast_start, cast_end)
                result_type = cast_type
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "get") {
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                array_type usize = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
                result_type = 0
                if @eq(array_type, 8) {
                    result_type = 1
                }
                if @eq(array_type, 9) {
                    result_type = 2
                }
                if @eq(array_type, 10) {
                    result_type = 6
                }
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "put") {
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                result_type = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
                value_start usize = 0
                value_end usize = 0
                has_value bool = false
                value_start, value_end, has_value = call_argument_span(token_base, token_capacity, open_token, close_token, 1)
                if has_value {
                    expected_type = 0
                    if @eq(result_type, 8) {
                        expected_type = 1
                    }
                    if @eq(result_type, 9) {
                        expected_type = 2
                    }
                    if @eq(result_type, 10) {
                        expected_type = 6
                    }
                    value_type usize = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, value_end)
                    if @and(@not(@eq(value_type, 0)), @not(expression_type_compatible(expected_type, value_type, token_base, token_capacity, value_start, value_end))) {
                        return result_count, result_type, 3, token_start_at(token_base, token_capacity, value_start)
                    }
                }
            }
        }
        if token_equals(source_base, token_base, token_capacity, name_token, "get") {
            index_start usize = 0
            index_end usize = 0
            has_index bool = false
            index_start, index_end, has_index = call_argument_span(token_base, token_capacity, open_token, close_token, 1)
            if has_index {
                index_type usize = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, index_start, index_end)
                if @and(@not(@eq(index_type, 0)), @not(type_is_integer(index_type))) {
                    return result_count, result_type, 3, token_start_at(token_base, token_capacity, index_start)
                }
            }
        }
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "add"), @or(token_equals(source_base, token_base, token_capacity, name_token, "sub"), @or(token_equals(source_base, token_base, token_capacity, name_token, "mul"), @or(token_equals(source_base, token_base, token_capacity, name_token, "div"), token_equals(source_base, token_base, token_capacity, name_token, "rem"))))) {
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                result_type = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
                if expression_is_integer_literal(token_base, token_capacity, first_arg, arg_end) {
                    second_arg_start usize = 0
                    second_arg_end usize = 0
                    has_second_arg bool = false
                    second_arg_start, second_arg_end, has_second_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 1)
                    if has_second_arg {
                        second_arg_type usize = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, second_arg_start, second_arg_end)
                        if type_is_integer(second_arg_type) {
                            result_type = second_arg_type
                        }
                    }
                }
            }
        }
        if @or(token_equals(source_base, token_base, token_capacity, name_token, "min"), @or(token_equals(source_base, token_base, token_capacity, name_token, "max"), @or(token_equals(source_base, token_base, token_capacity, name_token, "shl"), token_equals(source_base, token_base, token_capacity, name_token, "shr")))) {
            first_arg = 0
            arg_end = 0
            has_arg = false
            first_arg, arg_end, has_arg = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
            if has_arg {
                result_type = atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_arg, arg_end)
            }
        }
        return result_count, result_type, 0, 0
    }

    symbol_count = @as(usize, @linear_memory_load_u32(@sub(semantic_base, 4)))
    symbol_id, symbol_type = find_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, function_node, name_token, name_token)
    if @eq(symbol_id, 4294967295) {
        return 0, 0, 1, token_start_at(token_base, token_capacity, name_token)
    }
    if @eq(symbol_type, 13) {
        member_id usize = core_member_id(graph_base, token_base, token_capacity, semantic_base, semantic_capacity, symbol_id)
        if @eq(member_id, 0) {
            target_module, target_function, imported_index, imported_found = find_imported_function(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_id)
            if @not(imported_found) {
                return 0, 0, 1, token_start_at(token_base, token_capacity, name_token)
            }
        } else {
            expected_count = core_parameter_count(member_id)
            result_count = core_member_result_count(member_id)
            result_type = core_result_type(member_id, 0)
            if @not(@eq(argument_count, expected_count)) {
                return result_count, result_type, 3, token_start_at(token_base, token_capacity, name_token)
            }
            core_argument_index usize = 0
            loop {
                if @ge(core_argument_index, argument_count) break
                core_argument_start usize = 0
                core_argument_end usize = 0
                core_has_argument bool = false
                core_argument_start, core_argument_end, core_has_argument = call_argument_span(token_base, token_capacity, open_token, close_token, core_argument_index)
                if @not(core_has_argument) {
                    return result_count, result_type, 3, token_start_at(token_base, token_capacity, name_token)
                }
                core_actual_count usize = 0
                core_actual_type usize = 0
                core_actual_count, core_actual_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, core_argument_start, core_argument_end)
                core_expected_type usize = core_parameter_type(member_id, core_argument_index)
                if @or(@not(@eq(core_actual_count, 1)), @or(@eq(core_actual_type, 0), @not(expression_type_compatible(core_expected_type, core_actual_type, token_base, token_capacity, core_argument_start, core_argument_end)))) {
                    return result_count, result_type, 3, token_start_at(token_base, token_capacity, core_argument_start)
                }
                core_argument_index = @add(core_argument_index, 1)
            }
            return result_count, result_type, 0, 0
        }
    } else if @not(@eq(symbol_type, 12)) {
        return 0, 0, 3, token_start_at(token_base, token_capacity, name_token)
    } else {
        module_node_start = module_field_at(graph_base, 6, module_index)
        module_node_count = module_field_at(graph_base, 7, module_index)
        target_function = function_node_for_symbol(node_base, node_capacity, semantic_base, semantic_capacity, module_node_start, module_node_count, symbol_id)
    }

    if @eq(target_function, 4294967295) {
        return 0, 0, 1, token_start_at(token_base, token_capacity, name_token)
    }
    expected_count = function_parameter_count(node_base, node_capacity, target_function)
    result_count = function_result_count(node_base, node_capacity, target_function)
    target_source_base usize = module_source_base(graph_base, target_module)
    _ = imported_index
    if @not(@eq(argument_count, expected_count)) {
        return result_count, function_result_type(target_source_base, token_base, token_capacity, node_base, node_capacity, target_function, 0), 3, token_start_at(token_base, token_capacity, name_token)
    }
    argument_index = 0
    loop {
        if @ge(argument_index, argument_count) break
        argument_start usize = 0
        argument_end usize = 0
        has_argument bool = false
        argument_start, argument_end, has_argument = call_argument_span(token_base, token_capacity, open_token, close_token, argument_index)
        if has_argument {
            argument_count_for_type usize = 0
            argument_type usize = 0
            argument_count_for_type, argument_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, argument_start, argument_end)
            expected_type = function_parameter_type(target_source_base, token_base, token_capacity, node_base, node_capacity, target_function, argument_index)
            if @or(@not(@eq(argument_count_for_type, 1)), @or(@eq(argument_type, 0), @not(expression_type_compatible(expected_type, argument_type, token_base, token_capacity, argument_start, argument_end)))) {
                return result_count, function_result_type(target_source_base, token_base, token_capacity, node_base, node_capacity, target_function, 0), 3, token_start_at(token_base, token_capacity, argument_start)
            }
        }
        argument_index = @add(argument_index, 1)
    }
    result_type = function_result_type(target_source_base, token_base, token_capacity, node_base, node_capacity, target_function, 0)
    return result_count, result_type, 0, 0
}

infer_expression_type(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, function_node usize, first_token usize, token_limit usize) -> usize, usize {
    source_base usize = module_source_base(graph_base, module_index)
    result_count usize = 0
    result_type usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    if @ge(first_token, token_limit) {
        return 0, 0
    }
    if @eq(token_kind_at(token_base, token_capacity, first_token), 64) {
        name_token usize = @add(first_token, 1)
        open_token usize = @add(name_token, 1)
        result_count = 0
        result_type = 0
        diagnostic_code = 0
        diagnostic_offset = 0
        result_count, result_type, diagnostic_code, diagnostic_offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, name_token, open_token, token_limit)
        if @eq(diagnostic_code, 0) {
            return result_count, result_type
        }
    }
    if @and(@eq(token_kind_at(token_base, token_capacity, first_token), 1), @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 40)) {
        result_count = 0
        result_type = 0
        diagnostic_code = 0
        diagnostic_offset = 0
        result_count, result_type, diagnostic_code, diagnostic_offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_token, @add(first_token, 1), token_limit)
        if @eq(diagnostic_code, 0) {
            return result_count, result_type
        }
        return result_count, 0
    }
    return 1, atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_token, token_limit)
}

comparable_types(left_type usize, right_type usize) -> bool {
    if @eq(left_type, right_type) return true
    return @and(type_is_integer(left_type), type_is_integer(right_type))
}

expression_result_type_at(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, function_node usize, first_token usize, token_limit usize, result_index usize) -> usize {
    source_base usize = module_source_base(graph_base, module_index)
    count usize = 0
    result_type usize = 0
    code i32 = 0
    offset usize = 0
    if @ge(first_token, token_limit) {
        return 0
    }
    if @eq(token_kind_at(token_base, token_capacity, first_token), 64) {
        name_token usize = @add(first_token, 1)
        if token_equals(source_base, token_base, token_capacity, name_token, "linear_memory_grow") {
            if @eq(result_index, 0) return 6
            if @eq(result_index, 1) return 7
            return 0
        }
        if @not(@eq(result_index, 0)) return 0
        count = 0
        result_type = 0
        code = 0
        offset = 0
        count, result_type, code, offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, name_token, @add(name_token, 1), token_limit)
        if @not(@eq(code, 0)) return 0
        return result_type
    }
    if @and(@eq(token_kind_at(token_base, token_capacity, first_token), 1), @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 40)) {
        count = 0
        result_type = 0
        code = 0
        offset = 0
        count, result_type, code, offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_token, @add(first_token, 1), token_limit)
        if @not(@eq(code, 0)) return 0
        if @not(@eq(result_index, 0)) {
            symbol_count usize = @as(usize, @linear_memory_load_u32(@sub(semantic_base, 4)))
            symbol_id usize = 4294967295
            symbol_type usize = 0
            symbol_id, symbol_type = find_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, function_node, first_token, first_token)
            if @eq(symbol_id, 4294967295) return 0
            target_module usize = module_index
            target_function usize = 4294967295
            imported_index usize = 4294967295
            imported_found bool = false
            if @eq(symbol_type, 12) {
                module_node_start usize = module_field_at(graph_base, 6, module_index)
                module_node_count usize = module_field_at(graph_base, 7, module_index)
                target_function = function_node_for_symbol(node_base, node_capacity, semantic_base, semantic_capacity, module_node_start, module_node_count, symbol_id)
            } else if @eq(symbol_type, 13) {
                member_id usize = core_member_id(graph_base, token_base, token_capacity, semantic_base, semantic_capacity, symbol_id)
                if @eq(member_id, 0) {
                    target_module, target_function, imported_index, imported_found = find_imported_function(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_id)
                    if @not(imported_found) return 0
                } else {
                    return core_result_type(member_id, result_index)
                }
            } else {
                return 0
            }
            if @eq(target_function, 4294967295) return 0
            target_source_base usize = module_source_base(graph_base, target_module)
            _ = imported_index
            return function_result_type(target_source_base, token_base, token_capacity, node_base, node_capacity, target_function, result_index)
        }
        return result_type
    }
    if @not(@eq(result_index, 0)) return 0
    return atomic_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_token, token_limit)
}

top_level_comma_count(token_base usize, token_capacity usize, first_token usize, token_limit usize) -> usize {
    paren_depth usize = 0
    bracket_depth usize = 0
    brace_depth usize = 0
    commas usize = 0
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @eq(kind, 40) {
            paren_depth = @add(paren_depth, 1)
        } else if @eq(kind, 41) {
            if @not(@eq(paren_depth, 0)) {
                paren_depth = @sub(paren_depth, 1)
            }
        } else if @eq(kind, 91) {
            bracket_depth = @add(bracket_depth, 1)
        } else if @eq(kind, 93) {
            if @not(@eq(bracket_depth, 0)) {
                bracket_depth = @sub(bracket_depth, 1)
            }
        } else if @eq(kind, 123) {
            brace_depth = @add(brace_depth, 1)
        } else if @eq(kind, 125) {
            if @not(@eq(brace_depth, 0)) {
                brace_depth = @sub(brace_depth, 1)
            }
        } else if @eq(kind, 44) {
            if @and(@and(@eq(paren_depth, 0), @eq(bracket_depth, 0)), @eq(brace_depth, 0)) {
                commas = @add(commas, 1)
            }
        }
        cursor = @add(cursor, 1)
    }
    return commas
}

top_level_value_span(token_base usize, token_capacity usize, first_token usize, token_limit usize, requested_index usize) -> usize, usize, bool {
    paren_depth usize = 0
    bracket_depth usize = 0
    brace_depth usize = 0
    value_index usize = 0
    value_start usize = first_token
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        kind i32 = token_kind_at(token_base, token_capacity, cursor)
        if @eq(kind, 40) {
            paren_depth = @add(paren_depth, 1)
        } else if @eq(kind, 41) {
            if @not(@eq(paren_depth, 0)) {
                paren_depth = @sub(paren_depth, 1)
            }
        } else if @eq(kind, 91) {
            bracket_depth = @add(bracket_depth, 1)
        } else if @eq(kind, 93) {
            if @not(@eq(bracket_depth, 0)) {
                bracket_depth = @sub(bracket_depth, 1)
            }
        } else if @eq(kind, 123) {
            brace_depth = @add(brace_depth, 1)
        } else if @eq(kind, 125) {
            if @not(@eq(brace_depth, 0)) {
                brace_depth = @sub(brace_depth, 1)
            }
        } else if @eq(kind, 44) {
            if @and(@and(@eq(paren_depth, 0), @eq(bracket_depth, 0)), @eq(brace_depth, 0)) {
                if @eq(value_index, requested_index) return value_start, cursor, true
                value_index = @add(value_index, 1)
                value_start = @add(cursor, 1)
            }
        }
        cursor = @add(cursor, 1)
    }
    if @eq(value_index, requested_index) return value_start, token_limit, true
    return token_limit, token_limit, false
}

find_token_kind_in_range(token_base usize, token_capacity usize, first_token usize, token_limit usize, target_kind i32) -> usize {
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        if @eq(token_kind_at(token_base, token_capacity, cursor), target_kind) {
            return cursor
        }
        cursor = @add(cursor, 1)
    }
    return 4294967295
}

is_non_value_identifier(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if is_type_name(source_base, token_base, token_capacity, token_index) return true
    if is_boolean_literal(source_base, token_base, token_capacity, token_index) return true
    if token_equals(source_base, token_base, token_capacity, token_index, "if") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "else") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "loop") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "return") return true
    if token_equals(source_base, token_base, token_capacity, token_index, "break") return true
    return false
}

validate_expression_range(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_index usize, first_token usize, token_limit usize) -> i32, usize {
    module_node_start usize = module_field_at(graph_base, 6, module_index)
    module_node_count usize = module_field_at(graph_base, 7, module_index)
    call_result_count usize = 0
    call_result_type usize = 0
    call_code i32 = 0
    call_offset usize = 0
    absolute_offset usize = 0
    source_base usize = 0
    function_node usize = 4294967295
    expression_start usize = 0
    expression_code i32 = 0
    expression_offset usize = 0
    equal_token usize = 0
    previous_is_at bool = false
    next_is_open bool = false
    cursor usize = first_token
    loop {
        if @ge(cursor, token_limit) break
        if @eq(token_kind_at(token_base, token_capacity, cursor), 1) {
            source_base = module_source_base(graph_base, module_index)
            if @not(is_non_value_identifier(source_base, token_base, token_capacity, cursor)) {
                function_node = containing_function(node_base, node_capacity, module_node_start, module_node_count, cursor)
                if @eq(function_node, 4294967295) {
                    return 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, cursor)
                }
                previous_is_at = false
                if @not(@eq(cursor, 0)) {
                    previous_is_at = @eq(token_kind_at(token_base, token_capacity, @sub(cursor, 1)), 64)
                }
                next_is_open = @eq(token_kind_at(token_base, token_capacity, @add(cursor, 1)), 40)
                if @and(previous_is_at, next_is_open) {
                    _ = call_result_count
                } else if next_is_open {
                    _ = call_result_type
                } else if @not(previous_is_at) {
                    resolved_symbol usize = 0
                    resolved_type usize = 0
                    resolved_symbol, resolved_type = find_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, function_node, cursor, cursor)
                    if @eq(resolved_symbol, 4294967295) {
                        return 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, cursor)
                    }
                }
            }
        }
        cursor = @add(cursor, 1)
    }
    return 0, 0
}

validate_local_initializer(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_index usize, local_node usize) -> i32, usize {
    first_token usize = node_field_at(node_base, node_capacity, 1, local_node)
    token_count usize = node_field_at(node_base, node_capacity, 2, local_node)
    token_limit usize = @add(first_token, token_count)
    equal_token usize = find_token_kind_in_range(token_base, token_capacity, @add(first_token, 1), token_limit, 61)
    if @eq(equal_token, 4294967295) {
        return 0, 0
    }
    module_node_start usize = module_field_at(graph_base, 6, module_index)
    module_node_count usize = module_field_at(graph_base, 7, module_index)
    function_node usize = containing_function(node_base, node_capacity, module_node_start, module_node_count, first_token)
    source_base usize = module_source_base(graph_base, module_index)
    expected_type usize = 0
    consumed usize = 0
    call_result_count usize = 0
    call_result_type usize = 0
    call_code i32 = 0
    call_offset usize = 0
    absolute_offset usize = 0
    expected_type, consumed = type_info(source_base, token_base, token_capacity, @add(first_token, 1), equal_token)
    if @eq(expected_type, 0) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, @add(first_token, 1))
    }
    value_start usize = @add(equal_token, 1)
    if @ge(value_start, token_limit) {
        return 0, 0
    }
    if @eq(token_kind_at(token_base, token_capacity, value_start), 64) {
        call_name usize = @add(value_start, 1)
        if token_equals(source_base, token_base, token_capacity, call_name, "eq") {
            call_result_count = 0
            call_result_type = 0
            call_code = 0
            call_offset = 0
            call_result_count, call_result_type, call_code, call_offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, call_name, @add(call_name, 1), token_limit)
            if @not(@eq(call_code, 0)) {
                return call_code, token_absolute_offset(graph_base, token_base, token_capacity, module_index, call_offset)
            }
        }
    } else if @and(@eq(token_kind_at(token_base, token_capacity, value_start), 1), @eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 40)) {
        call_result_count = 0
        call_result_type = 0
        call_code = 0
        call_offset = 0
        call_result_count, call_result_type, call_code, call_offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, @add(value_start, 1), token_limit)
        _ = call_result_type
    }
    if @and(@eq(token_kind_at(token_base, token_capacity, value_start), 64), token_equals(source_base, token_base, token_capacity, @add(value_start, 1), "get")) {
        _ = call_result_count
    }
    value_count usize = 0
    actual_type usize = 0
    value_count, actual_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, token_limit)
    if @not(@eq(value_count, 1)) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
    }
    if @eq(actual_type, 0) {
        empty_array_literal bool = @and(@eq(token_kind_at(token_base, token_capacity, value_start), 46), @eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 123))
        if @and(empty_array_literal, @ge(expected_type, 8)) {
            return 0, 0
        }
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
    }
    if @not(expression_type_compatible(expected_type, actual_type, token_base, token_capacity, value_start, token_limit)) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
    }
    return 0, 0
}

validate_assignment_arity(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_index usize, assignment_node usize) -> i32, usize {
    absolute_offset usize = 0
    module_node_start usize = 0
    module_node_count usize = 0
    function_node usize = 4294967295
    first_token usize = node_field_at(node_base, node_capacity, 1, assignment_node)
    token_count usize = node_field_at(node_base, node_capacity, 2, assignment_node)
    token_limit usize = @add(first_token, token_count)
    equal_token usize = find_token_kind_in_range(token_base, token_capacity, first_token, token_limit, 61)
    if @eq(equal_token, 4294967295) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, first_token)
    }
    target_count usize = 0
    cursor usize = first_token
    loop {
        if @ge(cursor, equal_token) break
        if @eq(token_kind_at(token_base, token_capacity, cursor), 1) {
            target_count = @add(target_count, 1)
        }
        cursor = @add(cursor, 1)
    }
    value_start usize = @add(equal_token, 1)
    value_count usize = 0
    value_type usize = 0
    call_result_count usize = 0
    call_result_type usize = 0
    call_code i32 = 0
    call_offset usize = 0
    if @not(@ge(value_start, token_limit)) {
        module_node_start = module_field_at(graph_base, 6, module_index)
        module_node_count = module_field_at(graph_base, 7, module_index)
        function_node = containing_function(node_base, node_capacity, module_node_start, module_node_count, first_token)
        _ = function_node
        value_count, value_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, token_limit)
    }
    if @not(@eq(target_count, value_count)) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, equal_token)
    }
    module_node_start = module_field_at(graph_base, 6, module_index)
    module_node_count = module_field_at(graph_base, 7, module_index)
    function_node = containing_function(node_base, node_capacity, module_node_start, module_node_count, first_token)
    if @eq(function_node, 4294967295) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, first_token)
    }
    source_base usize = module_source_base(graph_base, module_index)
    target_token usize = first_token
    target_index usize = 0
    loop {
        if @ge(target_token, equal_token) break
        if @eq(token_kind_at(token_base, token_capacity, target_token), 1) {
            if token_equals(source_base, token_base, token_capacity, target_token, "_") {
                target_index = @add(target_index, 1)
            } else {
                target_symbol usize = 4294967295
                target_type usize = 0
                target_symbol, target_type = find_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, function_node, target_token, target_token)
                if @or(@eq(target_symbol, 4294967295), @or(@eq(target_type, 0), @ge(target_type, 12))) {
                    return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, target_token)
                }
                value_type_at_target usize = expression_result_type_at(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, token_limit, target_index)
                value_start_for_target usize = 0
                value_end_for_target usize = 0
                has_value_for_target bool = false
                value_start_for_target, value_end_for_target, has_value_for_target = top_level_value_span(token_base, token_capacity, value_start, token_limit, target_index)
                if @and(@not(has_value_for_target), @ge(value_count, 2)) {
                    value_start_for_target = value_start
                    value_end_for_target = token_limit
                    has_value_for_target = true
                }
                if @or(@not(has_value_for_target), @or(@eq(value_type_at_target, 0), @not(expression_type_compatible(target_type, value_type_at_target, token_base, token_capacity, value_start_for_target, value_end_for_target)))) {
                    return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
                }
                target_index = @add(target_index, 1)
            }
        }
        target_token = @add(target_token, 1)
    }
    return 0, 0
}

validate_return_shape(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_index usize, return_node usize) -> i32, usize {
    first_token usize = node_field_at(node_base, node_capacity, 1, return_node)
    token_count usize = node_field_at(node_base, node_capacity, 2, return_node)
    token_limit usize = @add(first_token, token_count)
    module_node_start usize = module_field_at(graph_base, 6, module_index)
    module_node_count usize = module_field_at(graph_base, 7, module_index)
    function_node usize = containing_function(node_base, node_capacity, module_node_start, module_node_count, first_token)
    if @eq(function_node, 4294967295) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, first_token)
    }
    expected_count usize = function_result_count(node_base, node_capacity, function_node)
    value_start usize = @add(first_token, 1)
    actual_count usize = 0
    actual_first_type usize = 0
    is_call_result bool = false
    call_result_count usize = 0
    call_result_type usize = 0
    call_code i32 = 0
    call_offset usize = 0
    call_count usize = 0
    call_type usize = 0
    if @not(@ge(value_start, token_limit)) {
        if @and(@eq(token_kind_at(token_base, token_capacity, value_start), 1), @eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 40)) {
            _ = call_result_count
        }
        call_count = 0
        call_type = 0
        call_count, call_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, token_limit)
        actual_first_type = call_type
        is_call_result = @or(@and(@eq(token_kind_at(token_base, token_capacity, value_start), 1), @eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 40)), @and(@eq(token_kind_at(token_base, token_capacity, value_start), 64), @eq(call_count, 2)))
        if @ge(call_count, 2) {
            actual_count = call_count
        } else {
            actual_count = @add(top_level_comma_count(token_base, token_capacity, value_start, token_limit), 1)
        }
    }
    if @not(@eq(actual_count, expected_count)) {
        return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, first_token)
    }
    result_index usize = 0
    loop {
        if @ge(result_index, expected_count) break
        expected_type usize = function_result_type(module_source_base(graph_base, module_index), token_base, token_capacity, node_base, node_capacity, function_node, result_index)
        actual_type usize = 0
        expression_start usize = 0
        expression_end usize = 0
        has_expression bool = false
        expression_start, expression_end, has_expression = top_level_value_span(token_base, token_capacity, value_start, token_limit, result_index)
        if @and(@and(@not(has_expression), is_call_result), @ge(actual_count, 2)) {
            expression_start = value_start
            expression_end = token_limit
            has_expression = true
        }
        if is_call_result {
            actual_type = expression_result_type_at(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, value_start, token_limit, result_index)
        } else {
            if has_expression {
                expression_count usize = 0
                expression_count, actual_type = infer_expression_type(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, expression_start, expression_end)
            }
        }
        if @eq(actual_type, 0) {
            if @and(@eq(token_kind_at(token_base, token_capacity, value_start), 1), @not(@eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 40))) {
                return 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
            }
            if @and(@eq(token_kind_at(token_base, token_capacity, value_start), 1), @eq(token_kind_at(token_base, token_capacity, @add(value_start, 1)), 40)) {
                open_token usize = @add(value_start, 1)
                close_token usize = find_matching_paren(token_base, token_capacity, open_token, token_limit)
                if @not(@eq(close_token, 4294967295)) {
                    if @not(@eq(count_call_arguments(token_base, token_capacity, open_token, close_token), 0)) {
                        argument_start usize = 0
                        argument_end usize = 0
                        has_argument bool = false
                        argument_start, argument_end, has_argument = call_argument_span(token_base, token_capacity, open_token, close_token, 0)
                        if has_argument {
                            return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, argument_start)
                        }
                    }
                }
            }
            return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
        }
        if @or(@not(has_expression), @not(expression_type_compatible(expected_type, actual_type, token_base, token_capacity, expression_start, expression_end))) {
            return 3, token_absolute_offset(graph_base, token_base, token_capacity, module_index, value_start)
        }
        result_index = @add(result_index, 1)
    }
    return 0, 0
}

validate_local_nodes(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_count usize) -> i32, usize {
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_node_end usize = @add(module_node_start, module_node_count)
        cursor usize = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            if @eq(node_kind(node_base, node_capacity, cursor), 6) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_local_initializer(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return @add(diagnostic_code, 10), diagnostic_offset
                }
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 0, 0
}

validate_statement_nodes(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_count usize) -> i32, usize {
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_node_end usize = @add(module_node_start, module_node_count)
        cursor usize = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            kind i32 = node_kind(node_base, node_capacity, cursor)
            if @eq(kind, 7) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_assignment_arity(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return diagnostic_code, diagnostic_offset
                }
            }
            if @eq(kind, 11) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_return_shape(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return diagnostic_code, diagnostic_offset
                }
            }
            if @eq(kind, 12) {
                first_token usize = node_field_at(node_base, node_capacity, 1, cursor)
                token_count usize = node_field_at(node_base, node_capacity, 2, cursor)
                token_limit usize = @add(first_token, token_count)
                if @and(@and(@eq(token_kind_at(token_base, token_capacity, first_token), 1), @not(@ge(@add(first_token, 1), token_limit))), @eq(token_kind_at(token_base, token_capacity, @add(first_token, 1)), 40)) {
                    module_node_start = module_field_at(graph_base, 6, module_index)
                    module_node_count = module_field_at(graph_base, 7, module_index)
                    function_node usize = containing_function(node_base, node_capacity, module_node_start, module_node_count, first_token)
                    call_result_count usize = 0
                    call_result_type usize = 0
                    call_code i32 = 0
                    call_offset usize = 0
                    call_result_count, call_result_type, call_code, call_offset = call_signature(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, function_node, first_token, @add(first_token, 1), token_limit)
                    if @not(@eq(call_code, 0)) {
                        if @eq(call_code, 3) {
                            close_token usize = find_matching_paren(token_base, token_capacity, @add(first_token, 1), token_limit)
                            if @not(@eq(close_token, 4294967295)) {
                                if @not(@eq(count_call_arguments(token_base, token_capacity, @add(first_token, 1), close_token), 0)) {
                                    argument_start usize = 0
                                    argument_end usize = 0
                                    has_argument bool = false
                                    argument_start, argument_end, has_argument = call_argument_span(token_base, token_capacity, @add(first_token, 1), close_token, 0)
                                    if has_argument {
                                        return call_code, token_absolute_offset(graph_base, token_base, token_capacity, module_index, argument_start)
                                    }
                                }
                            }
                            return call_code, token_absolute_offset(graph_base, token_base, token_capacity, module_index, first_token)
                        }
                        return call_code, token_absolute_offset(graph_base, token_base, token_capacity, module_index, call_offset)
                    }
                }
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 0, 0
}

validate_assignment_nodes(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_count usize) -> i32, usize {
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_node_end usize = @add(module_node_start, module_node_count)
        cursor usize = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            if @eq(node_kind(node_base, node_capacity, cursor), 7) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_assignment_arity(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return @add(diagnostic_code, 20), diagnostic_offset
                }
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 0, 0
}

validate_return_nodes(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, module_count usize) -> i32, usize {
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_node_end usize = @add(module_node_start, module_node_count)
        cursor usize = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            if @eq(node_kind(node_base, node_capacity, cursor), 11) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_return_shape(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, module_index, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return @add(diagnostic_code, 30), diagnostic_offset
                }
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 0, 0
}

validate_expression_nodes(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, symbol_count usize, module_count usize) -> i32, usize {
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_node_end usize = @add(module_node_start, module_node_count)
        cursor usize = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            kind i32 = node_kind(node_base, node_capacity, cursor)
            scan_expression bool = @eq(kind, 12)
            if scan_expression {
                first_token usize = node_field_at(node_base, node_capacity, 1, cursor)
                token_count usize = node_field_at(node_base, node_capacity, 2, cursor)
                token_limit usize = @add(first_token, token_count)
                expression_start usize = first_token
                if @or(@eq(kind, 8), @eq(kind, 11)) {
                    expression_start = @add(first_token, 1)
                }
                if @eq(kind, 7) {
                    equal_token usize = find_token_kind_in_range(token_base, token_capacity, first_token, token_limit, 61)
                    if @not(@eq(equal_token, 4294967295)) {
                        expression_start = @add(equal_token, 1)
                    } else {
                        expression_start = token_limit
                    }
                }
                if @not(@ge(expression_start, token_limit)) {
                    diagnostic_code i32 = 0
                    diagnostic_offset usize = 0
                    diagnostic_code, diagnostic_offset = validate_expression_range(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, expression_start, token_limit)
                    if @not(@eq(diagnostic_code, 0)) {
                        return diagnostic_code, diagnostic_offset
                    }
                }
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 0, 0
}

analyze_module_graph(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize) -> usize, i32, usize {
    if @not(@eq(@linear_memory_load_u32(@add(@add(graph_base, 3538880), 16)), 0)) {
        return 0, 4, 0
    }
    module_count usize = @as(usize, @linear_memory_load_u32(@add(graph_base, 3538880)))
    node_count usize = @as(usize, @linear_memory_load_u32(@add(@add(graph_base, 3538880), 8)))
    module_node_start usize = 0
    module_node_count usize = 0
    module_node_end usize = 0
    cursor usize = 0
    source_base usize = 0
    function_node usize = 4294967295
    expression_start usize = 0
    expression_code i32 = 0
    expression_offset usize = 0
    equal_token usize = 0
    if @or(@ge(module_count, 65), @ge(node_count, semantic_capacity)) {
        return 0, 4, 0
    }

    node_index usize = 0
    loop {
        if @ge(node_index, node_count) break
        set_semantic_field(semantic_base, semantic_capacity, 0, node_index, 4294967295)
        set_semantic_field(semantic_base, semantic_capacity, 1, node_index, 0)
        node_index = @add(node_index, 1)
    }

    symbol_count usize = 0
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start = module_field_at(graph_base, 6, module_index)
        module_node_count = module_field_at(graph_base, 7, module_index)
        module_node_end = @add(module_node_start, module_node_count)
        cursor = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            kind i32 = node_kind(node_base, node_capacity, cursor)
            if @or(@eq(kind, 2), @eq(kind, 3)) {
                name_token usize = node_field_at(node_base, node_capacity, 1, cursor)
                new_symbol usize = 0
                next_count usize = 0
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                symbol_type usize = 13
                if @eq(kind, 3) {
                    symbol_type = 12
                }
                new_symbol, next_count, diagnostic_code, diagnostic_offset = add_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, name_token, 4294967295, symbol_type, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return symbol_count, diagnostic_code, diagnostic_offset
                }
                symbol_count = next_count
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }

    module_index = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start = module_field_at(graph_base, 6, module_index)
        module_node_count = module_field_at(graph_base, 7, module_index)
        module_node_end = @add(module_node_start, module_node_count)
        cursor = module_node_start
        source_base = module_source_base(graph_base, module_index)
        loop {
            if @ge(cursor, module_node_end) break
            if @eq(node_kind(node_base, node_capacity, cursor), 3) {
                function_node = cursor
                function_name_token usize = node_field_at(node_base, node_capacity, 1, function_node)
                function_symbol usize = semantic_field_at(semantic_base, semantic_capacity, 0, function_node)
                child usize = node_field_at(node_base, node_capacity, 3, function_node)
                loop {
                    if @eq(child, 4294967295) break
                    if @eq(node_kind(node_base, node_capacity, child), 4) {
                        parameter_first usize = node_field_at(node_base, node_capacity, 1, child)
                        parameter_type usize = 0
                        consumed usize = 0
                        parameter_count usize = node_field_at(node_base, node_capacity, 2, child)
                        parameter_type, consumed = type_info(source_base, token_base, token_capacity, @add(parameter_first, 1), @add(parameter_first, parameter_count))
                        if @eq(parameter_type, 0) {
                            return symbol_count, 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, @add(parameter_first, 1))
                        }
                        parameter_symbol usize = 0
                        next_count usize = 0
                        diagnostic_code i32 = 0
                        diagnostic_offset usize = 0
                        parameter_symbol, next_count, diagnostic_code, diagnostic_offset = add_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, parameter_first, function_node, parameter_type, child)
                        if @not(@eq(diagnostic_code, 0)) {
                            return symbol_count, diagnostic_code, diagnostic_offset
                        }
                        symbol_count = next_count
                        set_semantic_field(semantic_base, semantic_capacity, 0, child, parameter_symbol)
                        set_semantic_field(semantic_base, semantic_capacity, 1, child, parameter_type)
                    }
                    child = node_field_at(node_base, node_capacity, 4, child)
                }
                _ = function_name_token
                _ = function_symbol
            }
            cursor = @add(cursor, 1)
        }

        cursor = module_node_start
        loop {
            if @ge(cursor, module_node_end) break
            if @eq(node_kind(node_base, node_capacity, cursor), 6) {
                local_first usize = node_field_at(node_base, node_capacity, 1, cursor)
                local_count usize = node_field_at(node_base, node_capacity, 2, cursor)
                function_node = containing_function(node_base, node_capacity, module_node_start, module_node_count, local_first)
                if @eq(function_node, 4294967295) {
                    return symbol_count, 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, local_first)
                }
                local_type usize = 0
                consumed usize = 0
                local_type, consumed = type_info(source_base, token_base, token_capacity, @add(local_first, 1), @add(local_first, local_count))
                if @eq(local_type, 0) {
                    return symbol_count, 1, token_absolute_offset(graph_base, token_base, token_capacity, module_index, @add(local_first, 1))
                }
                local_scope usize = containing_block(node_base, node_capacity, module_node_start, module_node_count, function_node, local_first)
                local_symbol usize = 0
                next_count usize = 0
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                local_symbol, next_count, diagnostic_code, diagnostic_offset = add_symbol(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, local_first, local_scope, local_type, cursor)
                if @not(@eq(diagnostic_code, 0)) {
                    return symbol_count, diagnostic_code, diagnostic_offset
                }
                symbol_count = next_count
                set_semantic_field(semantic_base, semantic_capacity, 0, cursor, local_symbol)
                set_semantic_field(semantic_base, semantic_capacity, 1, cursor, local_type)
            }
            cursor = @add(cursor, 1)
        }
        module_index = @add(module_index, 1)
    }

    @linear_memory_store_u32(@sub(semantic_base, 4), @as(u32, symbol_count))
    statement_code i32 = 0
    statement_offset usize = 0
    statement_code, statement_offset = validate_statement_nodes(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_count)
    if @not(@eq(statement_code, 0)) {
        return symbol_count, statement_code, statement_offset
    }
    module_index = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start = module_field_at(graph_base, 6, module_index)
        module_node_end = @add(module_node_start, module_field_at(graph_base, 7, module_index))
        semantic_node_index usize = module_node_start
        loop {
            if @ge(semantic_node_index, module_node_end) break
            kind i32 = node_kind(node_base, node_capacity, semantic_node_index)
            first_token usize = node_field_at(node_base, node_capacity, 1, semantic_node_index)
            token_count usize = node_field_at(node_base, node_capacity, 2, semantic_node_index)
            token_limit usize = @add(first_token, token_count)
            if @eq(kind, 6) {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                diagnostic_code, diagnostic_offset = validate_local_initializer(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, semantic_node_index)
                if @not(@eq(diagnostic_code, 0)) {
                    return symbol_count, diagnostic_code, diagnostic_offset
                }
            }
            if @or(@eq(kind, 12), @or(@eq(kind, 8), @eq(kind, 11))) {
                expression_start = first_token
                if @or(@eq(kind, 8), @eq(kind, 11)) {
                    expression_start = @add(first_token, 1)
                }
                if @not(@ge(expression_start, token_limit)) {
                    expression_code = 0
                    expression_offset = 0
                    expression_code, expression_offset = validate_expression_range(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, expression_start, token_limit)
                    if @not(@eq(expression_code, 0)) {
                        return symbol_count, expression_code, expression_offset
                    }
                }
            }
            if @eq(kind, 7) {
                equal_token = find_token_kind_in_range(token_base, token_capacity, first_token, token_limit, 61)
                if @not(@eq(equal_token, 4294967295)) {
                    expression_start = @add(equal_token, 1)
                    if @not(@ge(expression_start, token_limit)) {
                        expression_code = 0
                        expression_offset = 0
                        expression_code, expression_offset = validate_expression_range(graph_base, token_base, token_capacity, node_base, node_capacity, semantic_base, semantic_capacity, symbol_count, module_index, expression_start, token_limit)
                        if @not(@eq(expression_code, 0)) {
                            return symbol_count, expression_code, expression_offset
                        }
                    }
                }
            }
            semantic_node_index = @add(semantic_node_index, 1)
        }
        module_index = @add(module_index, 1)
    }
    return symbol_count, 0, 0
}
