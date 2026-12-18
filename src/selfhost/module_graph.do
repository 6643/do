lex_to_memory = @lib("./lexer.do", lex_to_memory)
parse_module = @lib("./parser.do", parse_module)
wasi_open_read = @lib("wasi_p1_core.do", wasi_open_read)
wasi_read = @lib("wasi_p1_core.do", wasi_read)
wasi_close = @lib("wasi_p1_core.do", wasi_close)

module_field_address(graph_base usize, column usize, module_index usize) -> usize {
    module_column_base usize = @add(graph_base, 1310720)
    module_column_base = @add(module_column_base, @mul(@mul(64, 4), column))
    return @add(module_column_base, @mul(module_index, 4))
}

module_field_at(graph_base usize, column usize, module_index usize) -> usize {
    address usize = module_field_address(graph_base, column, module_index)
    return @as(usize, @linear_memory_load_u32(address))
}

set_module_field(graph_base usize, column usize, module_index usize, value usize) {
    address usize = module_field_address(graph_base, column, module_index)
    @linear_memory_store_u32(address, @as(u32, value))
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

set_import_field(graph_base usize, column usize, import_index usize, value usize) {
    address usize = import_field_address(graph_base, column, import_index)
    @linear_memory_store_u32(address, @as(u32, value))
}

finish_graph(graph_base usize, module_count usize, token_count usize, node_count usize, import_count usize, diagnostic_code i32, diagnostic_offset usize) -> usize, i32, usize {
    header_base usize = @add(graph_base, 3538880)
    @linear_memory_store_u32(@add(header_base, 0), @as(u32, module_count))
    @linear_memory_store_u32(@add(header_base, 4), @as(u32, token_count))
    @linear_memory_store_u32(@add(header_base, 8), @as(u32, node_count))
    @linear_memory_store_u32(@add(header_base, 12), @as(u32, import_count))
    @linear_memory_store_u32(@add(header_base, 16), @as(u32, diagnostic_code))
    @linear_memory_store_u32(@add(header_base, 20), @as(u32, diagnostic_offset))
    return module_count, diagnostic_code, diagnostic_offset
}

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
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), expected_length)) {
        return false
    }
    source_start usize = token_start_at(token_base, token_capacity, token_index)
    index usize = 0
    loop {
        if @ge(index, expected_length) break
        source_byte u8 = @linear_memory_load_u8(@add(source_base, @add(source_start, index)))
        expected_byte u8 = @get(expected, index)
        if @not(@eq(source_byte, expected_byte)) {
            return false
        }
        index = @add(index, 1)
    }
    return true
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

token_bytes(source_base usize, token_base usize, token_capacity usize, token_index usize, quoted bool) -> [u8], bool {
    bytes [u8] = .{}
    token_length usize = token_length_at(token_base, token_capacity, token_index)
    token_start usize = token_start_at(token_base, token_capacity, token_index)
    first usize = 0
    limit usize = token_length
    if quoted {
        if @not(@ge(token_length, 2)) {
            return bytes, false
        }
        if @not(@eq(@linear_memory_load_u8(@add(source_base, token_start)), 34)) {
            return bytes, false
        }
        if @not(@eq(@linear_memory_load_u8(@add(source_base, @add(token_start, @sub(token_length, 1)))), 34)) {
            return bytes, false
        }
        first = 1
        limit = @sub(token_length, 1)
    }
    index usize = first
    loop {
        if @ge(index, limit) break
        byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, index)))
        if @eq(byte, 92) {
            return bytes, false
        }
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    return bytes, true
}

memory_bytes(base usize, span_start usize, length usize) -> [u8] {
    bytes [u8] = .{}
    index usize = 0
    loop {
        if @ge(index, length) break
        byte u8 = @linear_memory_load_u8(@add(base, @add(span_start, index)))
        bytes = @put(bytes, byte)
        index = @add(index, 1)
    }
    return bytes
}

normalize_guest_path(path [u8], base [u8], minimum_depth usize, output_base usize, output_capacity usize) -> usize, bool {
    path_length usize = @len(path)
    base_length usize = @len(base)
    if @or(@eq(path_length, 0), @ge(path_length, 4096)) {
        return 0, false
    }
    if @eq(@get(path, 0), 47) {
        return 0, false
    }

    combined [u8] = .{}
    index usize = 0
    byte u8 = 0
    loop {
        if @ge(index, base_length) break
        byte = @get(base, index)
        if @eq(byte, 92) {
            return 0, false
        }
        combined = @put(combined, byte)
        index = @add(index, 1)
    }
    if @and(@not(@eq(base_length, 0)), @not(@eq(@get(base, @sub(base_length, 1)), 47))) {
        combined = @put(combined, 47)
    }
    index = 0
    loop {
        if @ge(index, path_length) break
        byte = @get(path, index)
        if @or(@eq(byte, 0), @eq(byte, 92)) {
            return 0, false
        }
        combined = @put(combined, byte)
        index = @add(index, 1)
    }

    output_length usize = 0
    component_count usize = 0
    cursor usize = 0
    combined_length usize = @len(combined)
    loop {
        if @ge(cursor, combined_length) break
        if @eq(@get(combined, cursor), 47) {
            cursor = @add(cursor, 1)
        } else {
            component_start usize = cursor
            loop {
                if @ge(cursor, combined_length) break
                if @eq(@get(combined, cursor), 47) break
                cursor = @add(cursor, 1)
            }
            component_length usize = @sub(cursor, component_start)
            is_dot bool = @and(@eq(component_length, 1), @eq(@get(combined, component_start), 46))
            is_parent bool = @and(@eq(component_length, 2), @and(@eq(@get(combined, component_start), 46), @eq(@get(combined, @add(component_start, 1)), 46)))
            if is_parent {
                if @not(@ge(component_count, @add(minimum_depth, 1))) {
                    return 0, false
                }
                component_count = @sub(component_count, 1)
                removing_component bool = true
                loop {
                    if @or(@not(removing_component), @eq(output_length, 0)) break
                    previous u8 = @linear_memory_load_u8(@add(output_base, @sub(output_length, 1)))
                    output_length = @sub(output_length, 1)
                    if @eq(previous, 47) {
                        removing_component = false
                    }
                }
            } else if @not(is_dot) {
                component_count = @add(component_count, 1)
                if @not(@eq(component_count, 0)) {
                    if @ge(component_count, 2) {
                        if @ge(output_length, output_capacity) {
                            return 0, false
                        }
                        @linear_memory_store_u8(@add(output_base, output_length), 47)
                        output_length = @add(output_length, 1)
                    }
                    byte_index usize = 0
                    loop {
                        if @ge(byte_index, component_length) break
                        if @ge(output_length, output_capacity) {
                            return 0, false
                        }
                        byte = @get(combined, @add(component_start, byte_index))
                        @linear_memory_store_u8(@add(output_base, output_length), byte)
                        output_length = @add(output_length, 1)
                        byte_index = @add(byte_index, 1)
                    }
                }
            }
        }
    }
    if @eq(output_length, 0) {
        return 0, false
    }
    return output_length, true
}

module_path_equals(graph_base usize, module_index usize, path_base usize, path_length usize) -> bool {
    stored_start usize = module_field_at(graph_base, 0, module_index)
    stored_length usize = module_field_at(graph_base, 1, module_index)
    if @not(@eq(stored_length, path_length)) {
        return false
    }
    path_pool_base usize = @add(graph_base, 1048576)
    index usize = 0
    loop {
        if @ge(index, path_length) break
        left u8 = @linear_memory_load_u8(@add(path_base, index))
        right u8 = @linear_memory_load_u8(@add(path_pool_base, @add(stored_start, index)))
        if @not(@eq(left, right)) {
            return false
        }
        index = @add(index, 1)
    }
    return true
}

line_end_token(token_base usize, token_capacity usize, cursor usize, limit usize) -> usize {
    line_end usize = cursor
    scanning bool = true
    loop {
        if @or(@not(scanning), @ge(@add(line_end, 1), limit)) break
        current_end usize = @add(token_start_at(token_base, token_capacity, line_end), token_length_at(token_base, token_capacity, line_end))
        next_token usize = @add(line_end, 1)
        next_start usize = token_start_at(token_base, token_capacity, next_token)
        gap usize = @sub(next_start, current_end)
        index usize = 0
        loop {
            if @ge(index, gap) break
            byte u8 = @linear_memory_load_u8(@add(current_end, index))
            if @or(@eq(byte, 10), @eq(byte, 13)) {
                scanning = false
                break
            }
            index = @add(index, 1)
        }
        if scanning {
            line_end = next_token
        }
    }
    return line_end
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

load_module_source(path [u8], scratch_base usize, graph_base usize, source_offset usize, token_base usize, token_capacity usize, token_start usize, node_base usize, node_capacity usize, node_start usize, module_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize) -> usize, usize, usize, i32, usize {
    if @not(@le(source_offset, 1048576)) {
        return 0, 0, 0, 3, 0
    }
    fd i32 = -1
    status i32 = 0
    fd, status = wasi_open_read(scratch_base, path)
    if @not(@eq(status, 0)) {
        return 0, 0, 0, status, 0
    }

    source_length usize = 0
    done bool = false
    loop {
        if @or(done, @not(@eq(status, 0))) break
        source_end usize = @add(source_offset, source_length)
        if @not(@ge(source_end, source_offset)) {
            status = 3
            break
        }
        if @not(@le(source_end, 1048576)) {
            status = 3
            break
        }
        remaining usize = @sub(1048576, source_end)
        if @eq(remaining, 0) {
            extra_byte [u8] = .{}
            extra_count usize = 0
            extra_byte, extra_count, status = wasi_read(scratch_base, fd, 1)
            if @and(@eq(status, 0), @eq(extra_count, 0)) {
                done = true
            } else if @eq(status, 0) {
                status = 3
            }
        } else {
            chunk [u8] = .{}
            chunk_count usize = 0
            chunk, chunk_count, status = wasi_read(scratch_base, fd, @min(remaining, 4096))
            if @and(@eq(status, 0), @eq(chunk_count, 0)) {
                done = true
            } else if @eq(status, 0) {
                index usize = 0
                loop {
                    if @ge(index, chunk_count) break
                    byte u8 = @get(chunk, index)
                    @linear_memory_store_u8(@add(graph_base, @add(source_offset, source_length)), byte)
                    source_length = @add(source_length, 1)
                    index = @add(index, 1)
                }
            }
        }
    }
    close_status i32 = wasi_close(fd)
    if @and(@eq(status, 0), @not(@eq(close_status, 0))) {
        status = close_status
    }
    if @not(@eq(status, 0)) {
        return source_length, 0, 0, status, 0
    }

    source_base usize = @add(graph_base, source_offset)
    produced_tokens usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    produced_tokens, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, source_length, token_base, token_capacity, token_start)
    if @not(@eq(diagnostic_code, 0)) {
        return source_length, produced_tokens, 0, diagnostic_code, diagnostic_offset
    }
    produced_nodes usize = 0
    produced_nodes, diagnostic_code, diagnostic_offset = parse_module(source_base, source_length, token_base, token_capacity, token_start, produced_tokens, node_base, node_capacity, node_start, module_index, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        return source_length, produced_tokens, produced_nodes, diagnostic_code, diagnostic_offset
    }
    return source_length, produced_tokens, produced_nodes, 0, 0
}

load_module_graph(entry_path [u8], scratch_base usize, graph_base usize, graph_capacity usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, delimiter_stack_base usize, delimiter_stack_capacity usize) -> usize, i32, usize {
    if @not(@ge(graph_capacity, 3538944)) {
        return 0, 3, 0
    }
    memory_bytes_total usize = @mul(@linear_memory_size_pages(), 65536)
    graph_end usize = @add(graph_base, 3538944)
    graph_valid bool = @ge(graph_end, graph_base)
    graph_valid = @and(graph_valid, @eq(@and(graph_base, 65535), 0))
    graph_valid = @and(graph_valid, @le(graph_end, memory_bytes_total))
    if @not(graph_valid) {
        return 0, 3, 0
    }

    if @not(@eq(node_capacity, 131136)) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if @not(@le(delimiter_stack_capacity, 65536)) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }

    token_plane_bytes usize = @mul(token_capacity, 12)
    token_end usize = @add(token_base, token_plane_bytes)
    node_bytes usize = @mul(node_capacity, 24)
    node_end usize = @add(node_base, node_bytes)
    stack_end usize = @add(delimiter_stack_base, delimiter_stack_capacity)
    scratch_end usize = @add(scratch_base, 65536)
    if @or(@not(@ge(token_end, token_base)), @not(@ge(node_end, node_base))) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if @or(@not(@ge(stack_end, delimiter_stack_base)), @not(@ge(scratch_end, scratch_base))) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if @or(@not(@le(token_end, memory_bytes_total)), @or(@not(@le(node_end, memory_bytes_total)), @or(@not(@le(stack_end, memory_bytes_total)), @not(@le(scratch_end, memory_bytes_total))))) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if @or(@not(@eq(@and(token_base, 65535), 0)), @not(@eq(@and(scratch_base, 65535), 0))) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }

    if memory_ranges_overlap(graph_base, graph_end, token_base, token_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(graph_base, graph_end, node_base, node_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(graph_base, graph_end, delimiter_stack_base, stack_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(token_base, token_end, node_base, node_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(token_base, token_end, delimiter_stack_base, stack_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(node_base, node_end, delimiter_stack_base, stack_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(scratch_base, scratch_end, graph_base, graph_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(scratch_base, scratch_end, token_base, token_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(scratch_base, scratch_end, node_base, node_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }
    if memory_ranges_overlap(scratch_base, scratch_end, delimiter_stack_base, stack_end) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }

    module_count usize = 0
    token_count usize = 0
    node_count usize = 0
    import_count usize = 0
    source_total usize = 0
    path_total usize = 0
    source_module usize = 0
    target_module usize = 0
    alias_token usize = 0
    matrix_offset usize = 0
    copy_index usize = 0
    byte u8 = 0
    graph_path_pool usize = @add(graph_base, 1048576)
    normalized_path_base usize = @add(graph_base, 3414016)
    empty_base [u8] = .{}
    normalized_length usize = 0
    normalized_ok bool = false
    normalized_length, normalized_ok = normalize_guest_path(entry_path, empty_base, 0, normalized_path_base, 4096)
    if @not(normalized_ok) {
        return finish_graph(graph_base, 0, 0, 0, 0, 1, 0)
    }
    if @not(@le(normalized_length, 262144)) {
        return finish_graph(graph_base, 0, 0, 0, 0, 3, 0)
    }

    entry_module_path [u8] = memory_bytes(normalized_path_base, 0, normalized_length)
    path_start usize = path_total
    index usize = 0
    loop {
        if @ge(index, normalized_length) break
        byte = @linear_memory_load_u8(@add(normalized_path_base, index))
        @linear_memory_store_u8(@add(graph_path_pool, @add(path_total, index)), byte)
        index = @add(index, 1)
    }
    path_total = @add(path_total, normalized_length)

    source_length usize = 0
    produced_tokens usize = 0
    produced_nodes usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    source_length, produced_tokens, produced_nodes, diagnostic_code, diagnostic_offset = load_module_source(entry_module_path, scratch_base, graph_base, source_total, token_base, token_capacity, token_count, node_base, node_capacity, node_count, module_count, delimiter_stack_base, delimiter_stack_capacity)
    if @not(@eq(diagnostic_code, 0)) {
        return finish_graph(graph_base, 0, produced_tokens, produced_nodes, 0, diagnostic_code, diagnostic_offset)
    }
    set_module_field(graph_base, 0, module_count, path_start)
    set_module_field(graph_base, 1, module_count, normalized_length)
    set_module_field(graph_base, 2, module_count, source_total)
    set_module_field(graph_base, 3, module_count, source_length)
    set_module_field(graph_base, 4, module_count, token_count)
    set_module_field(graph_base, 5, module_count, produced_tokens)
    set_module_field(graph_base, 6, module_count, node_count)
    set_module_field(graph_base, 7, module_count, produced_nodes)
    module_count = @add(module_count, 1)
    token_count = @add(token_count, produced_tokens)
    node_count = @add(node_count, produced_nodes)
    source_total = @add(source_total, source_length)

    module_cursor usize = 0
    while_modules bool = true
    loop {
        if @or(@not(while_modules), @ge(module_cursor, module_count)) break
        module_source_start usize = module_field_at(graph_base, 2, module_cursor)
        module_source_base usize = @add(graph_base, module_source_start)
        module_token_start usize = module_field_at(graph_base, 4, module_cursor)
        module_token_count usize = module_field_at(graph_base, 5, module_cursor)
        module_token_limit usize = @add(module_token_start, module_token_count)
        module_node_start usize = module_field_at(graph_base, 6, module_cursor)
        module_node_count usize = module_field_at(graph_base, 7, module_cursor)
        module_node_limit usize = @add(module_node_start, module_node_count)
        root_child usize = 4294967295
        if @not(@eq(module_node_count, 0)) {
            root_child = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 12), @mul(module_node_start, 4)))))
        }

        import_node usize = root_child
        loop {
            if @eq(import_node, 4294967295) break
            node_kind i32 = @as(i32, @linear_memory_load_u32(@add(node_base, @mul(import_node, 4))))
            if @eq(node_kind, 2) {
                import_first_token usize = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 4), @mul(import_node, 4)))))
                import_token_count usize = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 8), @mul(import_node, 4)))))
                import_line_end usize = @add(import_first_token, @sub(import_token_count, 1))
                import_is_lib bool = @and(@ge(import_token_count, 9), @and(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 1)), 61), @and(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 2)), 64), token_equals(module_source_base, token_base, token_capacity, @add(import_first_token, 3), "lib"))))
                import_is_core bool = @and(@ge(import_token_count, 11), @and(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 1)), 61), @and(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 2)), 64), token_equals(module_source_base, token_base, token_capacity, @add(import_first_token, 3), "core_import"))))
                if @not(@or(import_is_lib, import_is_core)) {
                    return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, import_first_token))
                }
                alias_token = import_first_token
                prior_import usize = 0
                loop {
                    if @ge(prior_import, import_count) break
                    if @eq(import_field_at(graph_base, 0, prior_import), module_cursor) {
                        prior_alias usize = import_field_at(graph_base, 2, prior_import)
                        if tokens_equal_across_modules(graph_base, token_base, token_capacity, module_cursor, alias_token, module_cursor, prior_alias) {
                            return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, alias_token))
                        }
                    }
                    prior_import = @add(prior_import, 1)
                }
                if @ge(import_count, 131072) {
                    return finish_graph(graph_base, module_count, token_count, node_count, import_count, 3, token_start_at(token_base, token_capacity, alias_token))
                }

                if import_is_core {
                    namespace_token usize = @add(import_first_token, 5)
                    member_token usize = @add(import_first_token, 7)
                    signature_start usize = @add(import_first_token, 9)
                    core_namespace_ok bool = token_equals(module_source_base, token_base, token_capacity, namespace_token, "\"wasi_snapshot_preview1\"")
                    core_signature_ok bool = core_import_signature_matches(module_source_base, token_base, token_capacity, member_token, signature_start, import_line_end)
                    if @not(core_namespace_ok) {
                        return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, namespace_token))
                    }
                    if @not(core_signature_ok) {
                        return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, member_token))
                    }
                    set_import_field(graph_base, 0, import_count, module_cursor)
                    set_import_field(graph_base, 1, import_count, 4294967295)
                    set_import_field(graph_base, 2, import_count, alias_token)
                    set_import_field(graph_base, 3, import_count, member_token)
                    import_count = @add(import_count, 1)
                } else {
                    if @or(@not(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 4)), 40)), @or(@not(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 6)), 44)), @or(@not(@eq(token_kind_at(token_base, token_capacity, @add(import_first_token, 8)), 41)), @not(@eq(import_token_count, 9))))) {
                        return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, import_first_token))
                    }
                    path_token usize = @add(import_first_token, 5)
                    import_path [u8] = .{}
                    import_path_ok bool = false
                    import_path, import_path_ok = token_bytes(module_source_base, token_base, token_capacity, path_token, true)
                    if @not(import_path_ok) {
                        return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, path_token))
                    }
                    import_path_length usize = @len(import_path)
                    relative_import bool = @and(@ge(import_path_length, 2), @and(@eq(@get(import_path, 0), 46), @eq(@get(import_path, 1), 47)))
                    import_base [u8] = .{}
                    if relative_import {
                        module_path_start usize = module_field_at(graph_base, 0, module_cursor)
                        module_path_length usize = module_field_at(graph_base, 1, module_cursor)
                        module_path [u8] = memory_bytes(graph_path_pool, module_path_start, module_path_length)
                        slash_index usize = 0
                        scan_path usize = 0
                        loop {
                            if @ge(scan_path, module_path_length) break
                            if @eq(@get(module_path, scan_path), 47) {
                                slash_index = @add(scan_path, 1)
                            }
                            scan_path = @add(scan_path, 1)
                        }
                        copy_index = 0
                        loop {
                            if @ge(copy_index, slash_index) break
                            import_base = @put(import_base, @get(module_path, copy_index))
                            copy_index = @add(copy_index, 1)
                        }
                    } else {
                        import_base = "lib"
                    }
                    normalized_path_base = @add(graph_base, 3414016)
                    normalized_length = 0
                    normalized_ok = false
                    minimum_depth usize = 0
                    if @not(relative_import) {
                        minimum_depth = 1
                    }
                    normalized_length, normalized_ok = normalize_guest_path(import_path, import_base, minimum_depth, normalized_path_base, 4096)
                    if @not(normalized_ok) {
                        return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, path_token))
                    }
                    if @not(relative_import) {
                        is_lib_path bool = @ge(normalized_length, 5)
                        if is_lib_path {
                            is_lib_path = @and(@eq(@linear_memory_load_u8(normalized_path_base), 108), @and(@eq(@linear_memory_load_u8(@add(normalized_path_base, 1)), 105), @and(@eq(@linear_memory_load_u8(@add(normalized_path_base, 2)), 98), @eq(@linear_memory_load_u8(@add(normalized_path_base, 3)), 47))))
                        }
                        if @not(is_lib_path) {
                            return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, path_token))
                        }
                    }

                    target_module = 4294967295
                    candidate_module usize = 0
                    loop {
                        if @ge(candidate_module, module_count) break
                        if module_path_equals(graph_base, candidate_module, normalized_path_base, normalized_length) {
                            target_module = candidate_module
                            break
                        }
                        candidate_module = @add(candidate_module, 1)
                    }
                    if @eq(target_module, 4294967295) {
                        if @ge(module_count, 64) {
                            return finish_graph(graph_base, module_count, token_count, node_count, import_count, 3, token_start_at(token_base, token_capacity, path_token))
                        }
                        path_bytes_available usize = @sub(262144, path_total)
                        if @not(@le(normalized_length, path_bytes_available)) {
                            return finish_graph(graph_base, module_count, token_count, node_count, import_count, 3, token_start_at(token_base, token_capacity, path_token))
                        }
                        path_start = path_total
                        copy_index = 0
                        loop {
                            if @ge(copy_index, normalized_length) break
                            byte = @linear_memory_load_u8(@add(normalized_path_base, copy_index))
                            @linear_memory_store_u8(@add(graph_path_pool, @add(path_total, copy_index)), byte)
                            copy_index = @add(copy_index, 1)
                        }
                        path_total = @add(path_total, normalized_length)
                        child_path [u8] = memory_bytes(graph_path_pool, path_start, normalized_length)
                        source_length = 0
                        produced_tokens = 0
                        produced_nodes = 0
                        diagnostic_code = 0
                        diagnostic_offset = 0
                        source_length, produced_tokens, produced_nodes, diagnostic_code, diagnostic_offset = load_module_source(child_path, scratch_base, graph_base, source_total, token_base, token_capacity, token_count, node_base, node_capacity, node_count, module_count, delimiter_stack_base, delimiter_stack_capacity)
                        if @not(@eq(diagnostic_code, 0)) {
                            return finish_graph(graph_base, module_count, token_count, node_count, import_count, diagnostic_code, diagnostic_offset)
                        }
                        set_module_field(graph_base, 0, module_count, path_start)
                        set_module_field(graph_base, 1, module_count, normalized_length)
                        set_module_field(graph_base, 2, module_count, source_total)
                        set_module_field(graph_base, 3, module_count, source_length)
                        set_module_field(graph_base, 4, module_count, token_count)
                        set_module_field(graph_base, 5, module_count, produced_tokens)
                        set_module_field(graph_base, 6, module_count, node_count)
                        set_module_field(graph_base, 7, module_count, produced_nodes)
                        target_module = module_count
                        module_count = @add(module_count, 1)
                        token_count = @add(token_count, produced_tokens)
                        node_count = @add(node_count, produced_nodes)
                        source_total = @add(source_total, source_length)
                    }
                    set_import_field(graph_base, 0, import_count, module_cursor)
                    set_import_field(graph_base, 1, import_count, target_module)
                    set_import_field(graph_base, 2, import_count, alias_token)
                    set_import_field(graph_base, 3, import_count, @add(import_first_token, 7))
                    import_count = @add(import_count, 1)
                }
            }
            next_sibling usize = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 16), @mul(import_node, 4)))))
            import_node = next_sibling
        }
        module_cursor = @add(module_cursor, 1)
        while_modules = true
    }

    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        target_module = import_field_at(graph_base, 1, import_index)
        if @not(@eq(target_module, 4294967295)) {
            source_module = import_field_at(graph_base, 0, import_index)
            source_symbol usize = import_field_at(graph_base, 3, import_index)
            target_first_node usize = module_field_at(graph_base, 6, target_module)
            target_node_count usize = module_field_at(graph_base, 7, target_module)
            target_node usize = 4294967295
            if @not(@eq(target_node_count, 0)) {
                target_node = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 12), @mul(target_first_node, 4)))))
            }
            found_symbol bool = false
            loop {
                if @eq(target_node, 4294967295) break
                target_kind i32 = @as(i32, @linear_memory_load_u32(@add(node_base, @mul(target_node, 4))))
                if @or(@eq(target_kind, 2), @eq(target_kind, 3)) {
                    target_symbol usize = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 4), @mul(target_node, 4)))))
                    if tokens_equal_across_modules(graph_base, token_base, token_capacity, source_module, source_symbol, target_module, target_symbol) {
                        found_symbol = true
                        break
                    }
                }
                target_node = @as(usize, @linear_memory_load_u32(@add(node_base, @add(@mul(node_capacity, 16), @mul(target_node, 4)))))
            }
            if @not(found_symbol) {
                alias_token = import_field_at(graph_base, 2, import_index)
                return finish_graph(graph_base, module_count, token_count, node_count, import_count, 1, token_start_at(token_base, token_capacity, alias_token))
            }
        }
        import_index = @add(import_index, 1)
    }

    reachability_base usize = @add(graph_base, 3409920)
    matrix_index usize = 0
    loop {
        if @ge(matrix_index, @mul(module_count, module_count)) break
        @linear_memory_store_u8(@add(reachability_base, matrix_index), 0)
        matrix_index = @add(matrix_index, 1)
    }
    import_index = 0
    loop {
        if @ge(import_index, import_count) break
        target_module = import_field_at(graph_base, 1, import_index)
        if @not(@eq(target_module, 4294967295)) {
            source_module = import_field_at(graph_base, 0, import_index)
            matrix_offset = @add(@mul(source_module, module_count), target_module)
            @linear_memory_store_u8(@add(reachability_base, matrix_offset), 1)
        }
        import_index = @add(import_index, 1)
    }
    middle usize = 0
    loop {
        if @ge(middle, module_count) break
        source_module = 0
        loop {
            if @ge(source_module, module_count) break
            left_offset usize = @add(@mul(source_module, module_count), middle)
            path_exists bool = @not(@eq(@linear_memory_load_u8(@add(reachability_base, left_offset)), 0))
            if path_exists {
                target_module = 0
                loop {
                    if @ge(target_module, module_count) break
                    right_offset usize = @add(@mul(middle, module_count), target_module)
                    if @not(@eq(@linear_memory_load_u8(@add(reachability_base, right_offset)), 0)) {
                        matrix_offset = @add(@mul(source_module, module_count), target_module)
                        @linear_memory_store_u8(@add(reachability_base, matrix_offset), 1)
                    }
                    target_module = @add(target_module, 1)
                }
            }
            source_module = @add(source_module, 1)
        }
        middle = @add(middle, 1)
    }
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        cycle_offset usize = @add(@mul(module_index, module_count), module_index)
        if @not(@eq(@linear_memory_load_u8(@add(reachability_base, cycle_offset)), 0)) {
            return finish_graph(graph_base, module_count, token_count, node_count, import_count, 4, 0)
        }
        module_index = @add(module_index, 1)
    }

    return finish_graph(graph_base, module_count, token_count, node_count, import_count, 0, 0)
}
