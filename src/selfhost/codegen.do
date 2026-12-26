tokens_equal_across_modules = @lib("./module_graph.do", tokens_equal_across_modules)
token_equals = @lib("./module_graph.do", token_equals)

module_field_at(graph_base usize, column usize, module_index usize) -> usize {
    column_base usize = @add(graph_base, 1310720)
    column_base = @add(column_base, @mul(@mul(64, 4), column))
    return @as(usize, @linear_memory_load_u32(@add(column_base, @mul(module_index, 4))))
}

token_kind_at(token_base usize, token_index usize) -> i32 {
    return @as(i32, @linear_memory_load_u32(@add(token_base, @mul(token_index, 4))))
}

token_start_at(token_base usize, token_capacity usize, token_index usize) -> usize {
    return @as(usize, @linear_memory_load_u32(@add(@add(token_base, @mul(token_capacity, 4)), @mul(token_index, 4))))
}

token_length_at(token_base usize, token_capacity usize, token_index usize) -> usize {
    return @as(usize, @linear_memory_load_u32(@add(@add(token_base, @mul(token_capacity, 8)), @mul(token_index, 4))))
}

node_field_at(node_base usize, node_capacity usize, column usize, node_index usize) -> usize {
    column_base usize = @add(node_base, @mul(@mul(node_capacity, 4), column))
    return @as(usize, @linear_memory_load_u32(@add(column_base, @mul(node_index, 4))))
}

import_field_at(graph_base usize, column usize, import_index usize) -> usize {
    column_base usize = @add(graph_base, 1312768)
    column_base = @add(column_base, @mul(@mul(131072, 4), column))
    return @as(usize, @linear_memory_load_u32(@add(column_base, @mul(import_index, 4))))
}

write_byte(output_base usize, cursor usize, value usize) -> usize {
    @linear_memory_store_u8(@add(output_base, cursor), @as(u8, value))
    return @add(cursor, 1)
}

write_uleb(output_base usize, cursor usize, value usize) -> usize {
    position usize = cursor
    current usize = value
    done bool = false
    loop {
        digit usize = @rem(current, 128)
        current = @div(current, 128)
        if @not(@eq(current, 0)) {
            digit = @add(digit, 128)
        }
        position = write_byte(output_base, position, digit)
        done = @eq(current, 0)
        if done break
    }
    return position
}

begin_section(output_base usize, cursor usize, section_id usize) -> usize {
    position usize = write_byte(output_base, cursor, section_id)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 0)
    return position
}

begin_body(output_base usize, cursor usize) -> usize {
    position usize = write_byte(output_base, cursor, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    return write_byte(output_base, position, 0)
}

finish_section(output_base usize, payload_start usize, cursor usize) -> usize {
    size usize = @sub(cursor, payload_start)
    patch_index usize = @sub(payload_start, 5)
    patch_byte usize = @rem(size, 128)
    size = @div(size, 128)
    @linear_memory_store_u8(@add(output_base, patch_index), @as(u8, @add(patch_byte, 128)))
    patch_index = @add(patch_index, 1)
    patch_byte = @rem(size, 128)
    size = @div(size, 128)
    @linear_memory_store_u8(@add(output_base, patch_index), @as(u8, @add(patch_byte, 128)))
    patch_index = @add(patch_index, 1)
    patch_byte = @rem(size, 128)
    size = @div(size, 128)
    @linear_memory_store_u8(@add(output_base, patch_index), @as(u8, @add(patch_byte, 128)))
    patch_index = @add(patch_index, 1)
    patch_byte = @rem(size, 128)
    size = @div(size, 128)
    @linear_memory_store_u8(@add(output_base, patch_index), @as(u8, @add(patch_byte, 128)))
    patch_index = @add(patch_index, 1)
    @linear_memory_store_u8(@add(output_base, patch_index), @as(u8, @rem(size, 128)))
    return cursor
}

token_is_start(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 5)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 116)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 97)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 114)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 116)) return false
    return true
}

token_is_proc_exit_alias(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 9)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 112)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 114)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 99)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 95)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 5)), 101)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 6)), 120)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 7)), 105)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 8)), 116)) return false
    return true
}

token_is_zero(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_kind_at(token_base, token_index), 2)) return false
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 1)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    return @eq(@linear_memory_load_u8(token_start), 48)
}

same_token_text(source_base usize, token_base usize, token_capacity usize, left_token usize, right_token usize) -> bool {
    left_length usize = token_length_at(token_base, token_capacity, left_token)
    right_length usize = token_length_at(token_base, token_capacity, right_token)
    if @not(@eq(left_length, right_length)) return false
    left_start usize = @add(source_base, token_start_at(token_base, token_capacity, left_token))
    right_start usize = @add(source_base, token_start_at(token_base, token_capacity, right_token))
    index usize = 0
    loop {
        if @ge(index, left_length) break
        left_byte u8 = @linear_memory_load_u8(@add(left_start, index))
        right_byte u8 = @linear_memory_load_u8(@add(right_start, index))
        if @not(@eq(left_byte, right_byte)) return false
        index = @add(index, 1)
    }
    return true
}


token_is_proc_exit(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 11)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 34)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 112)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 114)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 99)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 5)), 95)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 6)), 101)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 7)), 120)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 8)), 105)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 9)), 116)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 10)), 34)) return false
    return true
}

token_is_fd_close(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 10)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 34)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 102)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 100)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 95)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 99)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 5)), 108)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 6)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 7)), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 8)), 101)) return false
    return @eq(@linear_memory_load_u8(@add(token_start, 9)), 34)
}

token_is_args_sizes_get(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 16)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 34)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 97)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 114)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 103)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 5)), 95)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 6)), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 7)), 105)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 8)), 122)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 9)), 101)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 10)), 115)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 11)), 95)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 12)), 103)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 13)), 101)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 14)), 116)) return false
    return @eq(@linear_memory_load_u8(@add(token_start, 15)), 34)
}

token_is_args_get(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "\"args_get\"")
}

token_is_path_open(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "\"path_open\"")
}

token_is_fd_read(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "\"fd_read\"")
}

token_is_fd_write(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "\"fd_write\"")
}

write_core_import_member(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, member_token usize) -> usize {
    member_length usize = @sub(token_length_at(token_base, token_capacity, member_token), 2)
    member_start usize = @add(source_base, @add(token_start_at(token_base, token_capacity, member_token), 1))
    position usize = write_uleb(output_base, cursor, member_length)
    member_index usize = 0
    loop {
        if @ge(member_index, member_length) break
        member_byte u8 = @linear_memory_load_u8(@add(member_start, member_index))
        position = write_byte(output_base, position, @as(usize, member_byte))
        member_index = @add(member_index, 1)
    }
    return position
}

emit_scalar_i32_function_type(output_base usize, cursor usize, parameter_count usize, result_count usize) -> usize {
    position usize = write_byte(output_base, cursor, 96)
    position = write_uleb(output_base, position, parameter_count)
    parameter_index usize = 0
    loop {
        if @ge(parameter_index, parameter_count) break
        position = write_byte(output_base, position, 127)
        parameter_index = @add(parameter_index, 1)
    }
    position = write_uleb(output_base, position, result_count)
    result_index usize = 0
    loop {
        if @ge(result_index, result_count) break
        position = write_byte(output_base, position, 127)
        result_index = @add(result_index, 1)
    }
    return position
}

emit_scalar_path_open_function_type(output_base usize, cursor usize) -> usize {
    position usize = write_byte(output_base, cursor, 96)
    position = write_uleb(output_base, position, 9)
    parameter_index usize = 0
    loop {
        if @ge(parameter_index, 5) break
        position = write_byte(output_base, position, 127)
        parameter_index = @add(parameter_index, 1)
    }
    position = write_byte(output_base, position, 126)
    position = write_byte(output_base, position, 126)
    position = write_byte(output_base, position, 127)
    position = write_byte(output_base, position, 127)
    position = write_uleb(output_base, position, 1)
    return write_byte(output_base, position, 127)
}

token_is_i32(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 3)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 105)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 51)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 50)) return false
    return true
}

token_is_bool(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 4)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 98)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 111)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 108)) return false
    return true
}

token_is_usize(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "usize")
}

token_is_false(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "false")
}

token_is_true(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    return token_equals(source_base, token_base, token_capacity, token_index, "true")
}

token_is_u8(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 2)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 117)) return false
    return @eq(@linear_memory_load_u8(@add(token_start, 1)), 56)
}

token_is_put(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 3)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 112)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 117)) return false
    return @eq(@linear_memory_load_u8(@add(token_start, 2)), 116)
}

token_is_get(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 3)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 103)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 101)) return false
    return @eq(@linear_memory_load_u8(@add(token_start, 2)), 116)
}

token_is_eq(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 2)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 101)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 113)) return false
    return true
}

token_is_value(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 5)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 118)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 97)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 108)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 3)), 117)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 4)), 101)) return false
    return true
}

token_is_add(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 3)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    if @not(@eq(@linear_memory_load_u8(token_start), 97)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 1)), 100)) return false
    if @not(@eq(@linear_memory_load_u8(@add(token_start, 2)), 100)) return false
    return true
}

token_is_one(source_base usize, token_base usize, token_capacity usize, token_index usize) -> bool {
    if @not(@eq(token_kind_at(token_base, token_index), 2)) return false
    if @not(@eq(token_length_at(token_base, token_capacity, token_index), 1)) return false
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    return @eq(@linear_memory_load_u8(token_start), 49)
}

small_decimal_value(source_base usize, token_base usize, token_capacity usize, token_index usize) -> usize {
    if @not(@eq(token_kind_at(token_base, token_index), 2)) return 42
    decimal_length usize = token_length_at(token_base, token_capacity, token_index)
    if @not(@or(@eq(decimal_length, 1), @eq(decimal_length, 2))) return 42
    token_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    first_digit u8 = @linear_memory_load_u8(token_start)
    if @or(@not(@ge(first_digit, 48)), @not(@le(first_digit, 57))) return 42
    first_value usize = @sub(@as(usize, first_digit), 48)
    if @eq(decimal_length, 1) return first_value
    second_digit u8 = @linear_memory_load_u8(@add(token_start, 1))
    if @or(@not(@ge(second_digit, 48)), @not(@le(second_digit, 57))) return 42
    second_value usize = @sub(@as(usize, second_digit), 48)
    value usize = @add(@mul(first_value, 10), second_value)
    return value
}

emit_empty_module(output_base usize) -> usize {
    cursor usize = 0
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)

    memory_start usize = begin_section(output_base, cursor, 5)
    cursor = memory_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, memory_start, cursor)

    export_start usize = begin_section(output_base, cursor, 7)
    cursor = export_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_uleb(output_base, cursor, 6)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 111)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 121)
    cursor = write_byte(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, export_start, cursor)
    return cursor
}

emit_proc_exit_start_module(output_base usize) -> usize {
    cursor usize = 0
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)

    type_start usize = begin_section(output_base, cursor, 1)
    cursor = type_start
    cursor = write_uleb(output_base, cursor, 2)
    cursor = write_byte(output_base, cursor, 96)
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 127)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 96)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, type_start, cursor)

    import_start usize = begin_section(output_base, cursor, 2)
    cursor = import_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_uleb(output_base, cursor, 22)
    cursor = write_byte(output_base, cursor, 119)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 105)
    cursor = write_byte(output_base, cursor, 95)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 110)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 112)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 104)
    cursor = write_byte(output_base, cursor, 111)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 95)
    cursor = write_byte(output_base, cursor, 112)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 118)
    cursor = write_byte(output_base, cursor, 105)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 119)
    cursor = write_byte(output_base, cursor, 49)
    cursor = write_uleb(output_base, cursor, 9)
    cursor = write_byte(output_base, cursor, 112)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 111)
    cursor = write_byte(output_base, cursor, 99)
    cursor = write_byte(output_base, cursor, 95)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 120)
    cursor = write_byte(output_base, cursor, 105)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, import_start, cursor)

    function_start usize = begin_section(output_base, cursor, 3)
    cursor = function_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_uleb(output_base, cursor, 1)
    cursor = finish_section(output_base, function_start, cursor)

    memory_start usize = begin_section(output_base, cursor, 5)
    cursor = memory_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, memory_start, cursor)

    export_start usize = begin_section(output_base, cursor, 7)
    cursor = export_start
    cursor = write_uleb(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 6)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 111)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 121)
    cursor = write_byte(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 6)
    cursor = write_byte(output_base, cursor, 95)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 1)
    cursor = finish_section(output_base, export_start, cursor)

    code_start usize = begin_section(output_base, cursor, 10)
    cursor = code_start
    cursor = write_uleb(output_base, cursor, 1)
    body_start usize = begin_body(output_base, cursor)
    cursor = body_start
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 65)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 16)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 11)
    cursor = finish_section(output_base, body_start, cursor)
    cursor = finish_section(output_base, code_start, cursor)
    return cursor
}

emit_empty_start_module(output_base usize) -> usize {
    cursor usize = 0
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)

    type_start usize = begin_section(output_base, cursor, 1)
    cursor = type_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 96)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, type_start, cursor)

    function_start usize = begin_section(output_base, cursor, 3)
    cursor = function_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, function_start, cursor)

    memory_start usize = begin_section(output_base, cursor, 5)
    cursor = memory_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, memory_start, cursor)

    export_start usize = begin_section(output_base, cursor, 7)
    cursor = export_start
    cursor = write_uleb(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 6)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 101)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 111)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 121)
    cursor = write_byte(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 6)
    cursor = write_byte(output_base, cursor, 95)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 114)
    cursor = write_byte(output_base, cursor, 116)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = finish_section(output_base, export_start, cursor)

    code_start usize = begin_section(output_base, cursor, 10)
    cursor = code_start
    cursor = write_uleb(output_base, cursor, 1)
    cursor = write_uleb(output_base, cursor, 2)
    cursor = write_uleb(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 11)
    cursor = finish_section(output_base, code_start, cursor)
    return cursor
}

write_module_header(output_base usize) -> usize {
    cursor usize = 0
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 97)
    cursor = write_byte(output_base, cursor, 115)
    cursor = write_byte(output_base, cursor, 109)
    cursor = write_byte(output_base, cursor, 1)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)
    cursor = write_byte(output_base, cursor, 0)
    return cursor
}

emit_scalar_type_section(output_base usize, cursor usize, max_parameter_count usize, multi_result_parameter_count usize, include_proc_exit bool, include_args bool, include_fd_io bool, include_path_open bool, include_multi_result bool, include_void_two_parameter bool, include_gc_array bool) -> usize {
    position usize = cursor
    type_start usize = begin_section(output_base, position, 1)
    position = type_start
    base_type_count usize = 2
    if @ge(max_parameter_count, 2) {
        base_type_count = @add(max_parameter_count, 1)
    }
    type_count usize = base_type_count
    if include_proc_exit {
        type_count = @add(type_count, 1)
    }
    if include_args {
        type_count = @add(type_count, 1)
    }
    if include_fd_io {
        type_count = @add(type_count, 1)
    }
    if include_path_open {
        type_count = @add(type_count, 1)
    }
    if include_multi_result {
        type_count = @add(type_count, 1)
    }
    if include_void_two_parameter {
        type_count = @add(type_count, 1)
    }
    if include_gc_array {
        type_count = @add(type_count, 1)
    }
    position = write_uleb(output_base, position, type_count)
    type_index usize = 0
    loop {
        if @ge(type_index, base_type_count) break
        position = write_byte(output_base, position, 96)
        parameter_count usize = 1
        if @eq(type_index, 1) {
            parameter_count = 0
        }
        if @ge(type_index, 2) {
            parameter_count = type_index
        }
        position = write_uleb(output_base, position, parameter_count)
        parameter_index usize = 0
        loop {
            if @ge(parameter_index, parameter_count) break
            position = write_byte(output_base, position, 127)
            parameter_index = @add(parameter_index, 1)
        }
        result_count usize = 1
        if @eq(type_index, 1) {
            result_count = 0
        }
        position = write_uleb(output_base, position, result_count)
        if @eq(result_count, 1) {
            position = write_byte(output_base, position, 127)
        }
        type_index = @add(type_index, 1)
    }
    if include_proc_exit {
        position = write_byte(output_base, position, 96)
        position = write_uleb(output_base, position, 1)
        position = write_byte(output_base, position, 127)
        position = write_uleb(output_base, position, 0)
    }
    if include_args {
        position = emit_scalar_i32_function_type(output_base, position, 2, 1)
    }
    if include_fd_io {
        position = emit_scalar_i32_function_type(output_base, position, 4, 1)
    }
    if include_path_open {
        position = emit_scalar_path_open_function_type(output_base, position)
    }
    if include_multi_result {
        position = emit_scalar_i32_function_type(output_base, position, multi_result_parameter_count, 2)
    }
    if include_void_two_parameter {
        position = emit_scalar_i32_function_type(output_base, position, 2, 0)
    }
    if include_gc_array {
        position = emit_gc_byte_array_type_definition(output_base, position)
    }
    position = finish_section(output_base, type_start, position)
    return position
}

emit_scalar_function_section(output_base usize, cursor usize) -> usize {
    position usize = cursor
    function_start usize = begin_section(output_base, position, 3)
    position = function_start
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 0)
    position = write_uleb(output_base, position, 1)
    position = finish_section(output_base, function_start, position)
    return position
}

emit_memory_section(output_base usize, cursor usize, initial_pages usize) -> usize {
    position usize = cursor
    memory_start usize = begin_section(output_base, position, 5)
    position = memory_start
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 0)
    position = write_uleb(output_base, position, initial_pages)
    position = finish_section(output_base, memory_start, position)
    return position
}

emit_memory_start_exports(output_base usize, cursor usize, start_function_index usize) -> usize {
    position usize = cursor
    export_start usize = begin_section(output_base, position, 7)
    position = export_start
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 6)
    position = write_byte(output_base, position, 109)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 109)
    position = write_byte(output_base, position, 111)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 121)
    position = write_byte(output_base, position, 2)
    position = write_uleb(output_base, position, 0)
    position = write_uleb(output_base, position, 6)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 0)
    position = write_uleb(output_base, position, start_function_index)
    position = finish_section(output_base, export_start, position)
    return position
}

emit_scalar_helper_body(output_base usize, cursor usize, helper_operation usize, helper_constant usize, helper_has_local bool) -> usize {
    position usize = cursor
    helper_body usize = begin_body(output_base, position)
    position = helper_body
    if helper_has_local {
        position = write_uleb(output_base, position, 1)
        position = write_uleb(output_base, position, 1)
        position = write_byte(output_base, position, 127)
    } else {
        position = write_uleb(output_base, position, 0)
    }
    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 0)
    if @not(@eq(helper_operation, 0)) {
        position = write_byte(output_base, position, 65)
        position = write_byte(output_base, position, helper_constant)
        operation_opcode usize = 70
        if @eq(helper_operation, 1) {
            operation_opcode = 106
        }
        position = write_byte(output_base, position, operation_opcode)
    }
    if helper_has_local {
        position = write_byte(output_base, position, 33)
        position = write_uleb(output_base, position, 1)
        position = write_byte(output_base, position, 32)
        position = write_uleb(output_base, position, 1)
    }
    position = write_byte(output_base, position, 15)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, helper_body, position)
}

emit_scalar_start_body(output_base usize, cursor usize, call_argument usize, call_function_index usize, start_if bool, node_base usize, node_capacity usize, start_node usize, start_local_count usize) -> usize {
    position usize = cursor
    start_body usize = begin_body(output_base, position)
    position = start_body
    local_group_count usize = 0
    if @ge(start_local_count, 1) {
        local_group_count = 1
    }
    position = write_uleb(output_base, position, local_group_count)
    if @ge(start_local_count, 1) {
        position = write_uleb(output_base, position, start_local_count)
        position = write_byte(output_base, position, 127)
        local_node usize = node_field_at(node_base, node_capacity, 3, node_field_at(node_base, node_capacity, 3, start_node))
        local_index usize = 0
        loop {
            if @ge(local_index, start_local_count) break
            position = write_byte(output_base, position, 65)
            position = write_byte(output_base, position, 0)
            position = write_byte(output_base, position, 33)
            position = write_uleb(output_base, position, local_index)
            local_index = @add(local_index, 1)
            local_node = node_field_at(node_base, node_capacity, 4, local_node)
        }
    }
    is_multi_result_assignment bool = @eq(call_argument, 4294967295)
    if @not(is_multi_result_assignment) {
        position = write_byte(output_base, position, 65)
        position = write_scalar_i32_const(output_base, position, call_argument)
    }
    position = write_byte(output_base, position, 16)
    position = write_uleb(output_base, position, call_function_index)
    if is_multi_result_assignment {
        position = write_byte(output_base, position, 33)
        position = write_uleb(output_base, position, 1)
        position = write_byte(output_base, position, 33)
        position = write_uleb(output_base, position, 0)
    } else if start_if {
        position = write_byte(output_base, position, 4)
        position = write_byte(output_base, position, 64)
        position = write_byte(output_base, position, 11)
    } else {
        position = write_byte(output_base, position, 26)
    }
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, start_body, position)
}

emit_scalar_code_section(output_base usize, cursor usize, call_argument usize, helper_operation usize, helper_constant usize, helper_has_local bool, start_if bool) -> usize {
    position usize = cursor
    code_start usize = begin_section(output_base, position, 10)
    position = code_start
    position = write_uleb(output_base, position, 2)
    position = emit_scalar_helper_body(output_base, position, helper_operation, helper_constant, helper_has_local)
    position = emit_scalar_start_body(output_base, position, call_argument, 0, start_if, 0, 0, 0, 0)
    return finish_section(output_base, code_start, position)
}

emit_scalar_call_module(output_base usize, call_argument usize, helper_operation usize, helper_constant usize, helper_has_local bool, start_if bool) -> usize {
    cursor usize = write_module_header(output_base)
    cursor = emit_scalar_type_section(output_base, cursor, 0, 0, false, false, false, false, false, false, false)
    cursor = emit_scalar_function_section(output_base, cursor)
    cursor = emit_memory_section(output_base, cursor, 0)
    cursor = emit_memory_start_exports(output_base, cursor, 1)
    cursor = emit_scalar_code_section(output_base, cursor, call_argument, helper_operation, helper_constant, helper_has_local, start_if)
    return cursor
}

write_wasi_namespace(output_base usize, cursor usize) -> usize {
    position usize = write_uleb(output_base, cursor, 22)
    position = write_byte(output_base, position, 119)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 110)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 112)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 104)
    position = write_byte(output_base, position, 111)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 112)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 118)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 119)
    return write_byte(output_base, position, 49)
}

write_wasi_member(output_base usize, cursor usize, member_id usize) -> usize {
    position usize = cursor
    if @eq(member_id, 0) {
        position = write_uleb(output_base, position, 8)
        position = write_byte(output_base, position, 102)
        position = write_byte(output_base, position, 100)
        position = write_byte(output_base, position, 95)
        position = write_byte(output_base, position, 99)
        position = write_byte(output_base, position, 108)
        position = write_byte(output_base, position, 111)
        position = write_byte(output_base, position, 115)
        return write_byte(output_base, position, 101)
    }
    if @eq(member_id, 1) {
        position = write_uleb(output_base, position, 9)
        position = write_byte(output_base, position, 112)
        position = write_byte(output_base, position, 114)
        position = write_byte(output_base, position, 111)
        position = write_byte(output_base, position, 99)
        position = write_byte(output_base, position, 95)
        position = write_byte(output_base, position, 101)
        position = write_byte(output_base, position, 120)
        position = write_byte(output_base, position, 105)
        return write_byte(output_base, position, 116)
    }
    position = write_uleb(output_base, position, 14)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 103)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 122)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 103)
    position = write_byte(output_base, position, 101)
    return write_byte(output_base, position, 116)
}

emit_scalar_multi_core_import_section(output_base usize, cursor usize, graph_base usize, token_base usize, token_capacity usize, graph_import_count usize, core_import_count usize, proc_exit_type_index usize, args_type_index usize, fd_io_type_index usize, path_open_type_index usize) -> usize, i32, usize {
    position usize = begin_section(output_base, cursor, 2)
    section_start usize = position
    position = write_uleb(output_base, position, core_import_count)
    import_index usize = 0
    emitted_import_count usize = 0
    loop {
        if @ge(import_index, graph_import_count) break
        if @eq(import_field_at(graph_base, 1, import_index), 4294967295) {
            source_module usize = import_field_at(graph_base, 0, import_index)
            source_base usize = @add(graph_base, module_field_at(graph_base, 2, source_module))
            member_token usize = import_field_at(graph_base, 3, import_index)
            type_index usize = 0
            if token_is_proc_exit(source_base, token_base, token_capacity, member_token) {
                type_index = proc_exit_type_index
            } else if @or(token_is_args_sizes_get(source_base, token_base, token_capacity, member_token), token_is_args_get(source_base, token_base, token_capacity, member_token)) {
                type_index = args_type_index
            } else if @or(token_is_fd_read(source_base, token_base, token_capacity, member_token), token_is_fd_write(source_base, token_base, token_capacity, member_token)) {
                type_index = fd_io_type_index
            } else if token_is_path_open(source_base, token_base, token_capacity, member_token) {
                type_index = path_open_type_index
            } else if @not(token_is_fd_close(source_base, token_base, token_capacity, member_token)) {
                return 0, 4, token_start_at(token_base, token_capacity, member_token)
            }
            position = write_wasi_namespace(output_base, position)
            position = write_core_import_member(output_base, position, source_base, token_base, token_capacity, member_token)
            position = write_byte(output_base, position, 0)
            position = write_uleb(output_base, position, type_index)
            emitted_import_count = @add(emitted_import_count, 1)
        }
        import_index = @add(import_index, 1)
    }
    if @not(@eq(emitted_import_count, core_import_count)) return 0, 4, 0
    section_end usize = finish_section(output_base, section_start, position)
    return section_end, 0, 0
}

emit_scalar_core_import_type_section(output_base usize, cursor usize) -> usize {
    position usize = begin_section(output_base, cursor, 1)
    section_start usize = position
    position = write_uleb(output_base, position, 3)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 0)
    position = write_uleb(output_base, position, 0)
    return finish_section(output_base, section_start, position)
}

emit_scalar_core_import_section(output_base usize, cursor usize, graph_base usize, token_base usize, token_capacity usize, source_base usize, import_count usize) -> usize, i32, usize {
    position usize = begin_section(output_base, cursor, 2)
    section_start usize = position
    position = write_uleb(output_base, position, import_count)
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        member_token usize = import_field_at(graph_base, 3, import_index)
        member_id usize = 1
        if token_is_fd_close(source_base, token_base, token_capacity, member_token) {
            member_id = 0
        } else if @not(token_is_proc_exit(source_base, token_base, token_capacity, member_token)) {
            return 0, 4, token_start_at(token_base, token_capacity, member_token)
        }
        position = write_wasi_namespace(output_base, position)
        position = write_wasi_member(output_base, position, member_id)
        position = write_byte(output_base, position, 0)
        position = write_uleb(output_base, position, member_id)
        import_index = @add(import_index, 1)
    }
    section_end usize = finish_section(output_base, section_start, position)
    return section_end, 0, 0
}

emit_scalar_core_import_function_section(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize) -> usize {
    position usize = begin_section(output_base, cursor, 3)
    section_start usize = position
    position = write_uleb(output_base, position, count_module_functions(node_base, node_capacity, module_node_start, module_node_count))
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_name usize = node_field_at(node_base, node_capacity, 1, node_index)
            type_index usize = 0
            if token_is_start(source_base, token_base, token_capacity, function_name) {
                type_index = 2
            }
            position = write_uleb(output_base, position, type_index)
        }
        node_index = @add(node_index, 1)
    }
    return finish_section(output_base, section_start, position)
}

emit_scalar_proc_exit_start_body(output_base usize, cursor usize, call_function_index usize) -> usize {
    position usize = begin_body(output_base, cursor)
    body_start usize = position
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 65)
    position = write_scalar_i32_const(output_base, position, 0)
    position = write_byte(output_base, position, 16)
    position = write_uleb(output_base, position, call_function_index)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_start, position)
}

emit_scalar_core_import_code_section(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, start_node usize, proc_exit_function_index usize) -> usize, i32, usize {
    position usize = begin_section(output_base, cursor, 10)
    section_start usize = position
    position = write_uleb(output_base, position, count_module_functions(node_base, node_capacity, module_node_start, module_node_count))
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            if @eq(node_index, start_node) {
                position = emit_scalar_proc_exit_start_body(output_base, position, proc_exit_function_index)
            } else {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                position, diagnostic_code, diagnostic_offset = emit_scalar_helper_function_body(output_base, position, source_base, token_base, token_capacity, node_base, node_capacity, node_index)
                if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
            }
        }
        node_index = @add(node_index, 1)
    }
    position = finish_section(output_base, section_start, position)
    return position, 0, 0
}

function_parameter_count(node_base usize, node_capacity usize, function_node usize) -> usize {
    parameter_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    parameter_count usize = 0
    loop {
        if @eq(parameter_node, 4294967295) break
        if @not(@eq(node_field_at(node_base, node_capacity, 0, parameter_node), 4)) break
        parameter_count = @add(parameter_count, 1)
        parameter_node = node_field_at(node_base, node_capacity, 4, parameter_node)
    }
    return parameter_count
}

function_result_count(node_base usize, node_capacity usize, function_node usize) -> usize {
    result_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(result_node, 4294967295) break
        if @eq(node_field_at(node_base, node_capacity, 0, result_node), 4) {
            result_node = node_field_at(node_base, node_capacity, 4, result_node)
            continue
        }
        break
    }
    result_count usize = 0
    loop {
        if @eq(result_node, 4294967295) break
        if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 5)) break
        result_count = @add(result_count, 1)
        result_node = node_field_at(node_base, node_capacity, 4, result_node)
    }
    return result_count
}

function_two_result_i32_shape(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize) -> bool, usize {
    if @not(@eq(function_result_count(node_base, node_capacity, function_node), 2)) return false, 0
    result_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(result_node, 4294967295) return false, 0
        if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 4)) break
        result_node = node_field_at(node_base, node_capacity, 4, result_node)
    }
    first_type usize = node_field_at(node_base, node_capacity, 1, result_node)
    first_supported bool = @or(token_is_i32(source_base, token_base, token_capacity, first_type), @or(token_is_usize(source_base, token_base, token_capacity, first_type), token_is_bool(source_base, token_base, token_capacity, first_type)))
    if @not(first_supported) return false, token_start_at(token_base, token_capacity, first_type)
    result_node = node_field_at(node_base, node_capacity, 4, result_node)
    if @eq(result_node, 4294967295) return false, 0
    second_type usize = node_field_at(node_base, node_capacity, 1, result_node)
    second_supported bool = @or(token_is_i32(source_base, token_base, token_capacity, second_type), @or(token_is_usize(source_base, token_base, token_capacity, second_type), token_is_bool(source_base, token_base, token_capacity, second_type)))
    if @not(second_supported) return false, token_start_at(token_base, token_capacity, second_type)
    return true, 0
}

parse_two_constant_result_helper(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize) -> usize, usize, usize, i32, usize {
    parameter_count usize = function_parameter_count(node_base, node_capacity, function_node)
    if @not(@le(parameter_count, 1)) return 0, 0, 0, 4, 0
    if @ge(parameter_count, 1) {
        parameter_node usize = node_field_at(node_base, node_capacity, 3, function_node)
        parameter_name usize = node_field_at(node_base, node_capacity, 1, parameter_node)
        if @not(token_is_i32(source_base, token_base, token_capacity, @add(parameter_name, 1))) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(parameter_name, 1))
    }
    if @not(@eq(function_result_count(node_base, node_capacity, function_node), 2)) return 0, 0, 0, 4, 0

    result_shape_supported bool = false
    result_type_offset usize = 0
    result_shape_supported, result_type_offset = function_two_result_i32_shape(source_base, token_base, token_capacity, node_base, node_capacity, function_node)
    if @not(result_shape_supported) return 0, 0, 0, 4, result_type_offset

    body_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(body_node, 4294967295) return 0, 0, 0, 4, 0
        if @eq(node_field_at(node_base, node_capacity, 0, body_node), 13) break
        body_node = node_field_at(node_base, node_capacity, 4, body_node)
    }
    return_node usize = node_field_at(node_base, node_capacity, 3, body_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, return_node), 11)) return 0, 0, 0, 4, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 4, return_node), 4294967295)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, return_node))
    return_first usize = node_field_at(node_base, node_capacity, 1, return_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, return_node), 4)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, return_first)

    first_value_token usize = @add(return_first, 1)
    comma_token usize = @add(return_first, 2)
    second_value_token usize = @add(return_first, 3)
    if @not(@eq(token_kind_at(token_base, first_value_token), 2)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_value_token)
    if @not(@eq(token_kind_at(token_base, comma_token), 44)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, comma_token)
    if @not(@or(token_is_true(source_base, token_base, token_capacity, second_value_token), token_is_false(source_base, token_base, token_capacity, second_value_token))) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, second_value_token)

    first_value usize = small_decimal_value(source_base, token_base, token_capacity, first_value_token)
    second_value usize = 0
    if token_is_true(source_base, token_base, token_capacity, second_value_token) {
        second_value = 1
    }
    body_bytes usize = @add(10, @add(scalar_i32_sleb_length(first_value), scalar_i32_sleb_length(second_value)))
    return first_value, second_value, body_bytes, 0, 0
}

emit_two_constant_result_function_body(output_base usize, cursor usize, first_value usize, second_value usize) -> usize {
    body_payload_start usize = begin_body(output_base, cursor)
    position usize = body_payload_start
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 65)
    position = write_scalar_i32_const(output_base, position, first_value)
    position = write_byte(output_base, position, 65)
    position = write_scalar_i32_const(output_base, position, second_value)
    position = write_byte(output_base, position, 15)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_payload_start, position)
}

emit_scalar_module_function_types(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, is_start_module bool, max_parameter_count usize, multi_result_type_index usize, void_two_parameter_type_index usize) -> usize {
    position usize = cursor
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_name usize = node_field_at(node_base, node_capacity, 1, node_index)
            type_index usize = 0
            parameter_count usize = function_parameter_count(node_base, node_capacity, node_index)
            result_count usize = function_result_count(node_base, node_capacity, node_index)
            if @and(is_start_module, token_is_start(source_base, token_base, token_capacity, function_name)) {
                type_index = 1
            } else if @eq(result_count, 0) {
                type_index = void_two_parameter_type_index
            } else if @ge(result_count, 2) {
                type_index = multi_result_type_index
            } else if @and(@ge(max_parameter_count, 2), @ge(parameter_count, 2)) {
                type_index = parameter_count
            }
            position = write_uleb(output_base, position, type_index)
        }
        node_index = @add(node_index, 1)
    }
    return position
}

emit_scalar_multi_function_section(output_base usize, cursor usize, graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_count usize, max_parameter_count usize, multi_result_type_index usize, void_two_parameter_type_index usize) -> usize {
    position usize = begin_section(output_base, cursor, 3)
    section_start usize = position
    function_count usize = count_graph_functions(graph_base, node_base, node_capacity, module_count)
    position = write_uleb(output_base, position, function_count)
    module_index usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    loop {
        if @ge(module_index, module_count) break
        source_base usize = @add(graph_base, module_field_at(graph_base, 2, module_index))
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        is_start_module bool = @eq(module_index, 0)
        position = emit_scalar_module_function_types(output_base, position, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, is_start_module, max_parameter_count, multi_result_type_index, void_two_parameter_type_index)
        module_index = @add(module_index, 1)
    }
    return finish_section(output_base, section_start, position)
}

emit_scalar_helper_function_body(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, helper_node usize) -> usize, i32, usize {
    parameter_name usize = 0
    result_type_token usize = 0
    helper_body usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    parameter_name, result_type_token, helper_body, diagnostic_code, diagnostic_offset = parse_scalar_helper_signature(source_base, token_base, token_capacity, node_base, node_capacity, helper_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset

    helper_has_local bool = false
    helper_local_name usize = 0
    helper_operation usize = 0
    helper_constant usize = 0
    helper_has_local, helper_local_name, helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_helper_body(source_base, token_base, token_capacity, node_base, node_capacity, parameter_name, helper_body)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    _ = result_type_token
    _ = helper_local_name
    body_end usize = emit_scalar_helper_body(output_base, cursor, helper_operation, helper_constant, helper_has_local)
    return body_end, 0, 0
}

parse_multi_parameter_return_helper(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, helper_node usize) -> usize, usize, i32, usize {
    if @not(@eq(node_field_at(node_base, node_capacity, 0, helper_node), 3)) return 0, 0, 4, 0

    first_parameter usize = node_field_at(node_base, node_capacity, 3, helper_node)
    parameter_count usize = function_parameter_count(node_base, node_capacity, helper_node)
    if @not(@ge(parameter_count, 2)) return 0, 0, 4, 0

    function_first_token usize = node_field_at(node_base, node_capacity, 1, helper_node)
    function_token_count usize = node_field_at(node_base, node_capacity, 2, helper_node)
    function_token_end usize = @add(function_first_token, function_token_count)
    body_open_token usize = 4294967295
    signature_token usize = function_first_token
    loop {
        if @ge(signature_token, function_token_end) break
        if @eq(token_kind_at(token_base, signature_token), 123) {
            body_open_token = signature_token
            break
        }
        signature_token = @add(signature_token, 1)
    }
    if @eq(body_open_token, 4294967295) return 0, 0, 4, token_start_at(token_base, token_capacity, function_first_token)
    body_node usize = 4294967295
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @and(@eq(node_field_at(node_base, node_capacity, 0, node_index), 13), @eq(node_field_at(node_base, node_capacity, 1, node_index), body_open_token)) {
            body_node = node_index
            break
        }
        node_index = @add(node_index, 1)
    }
    if @eq(body_node, 4294967295) return 0, 0, 4, 0
    return_node usize = node_field_at(node_base, node_capacity, 3, body_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, return_node), 11)) return 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, return_node))
    return_first usize = node_field_at(node_base, node_capacity, 1, return_node)
    return_token_count usize = node_field_at(node_base, node_capacity, 2, return_node)
    if @eq(return_token_count, 2) {
        if @not(@eq(node_field_at(node_base, node_capacity, 4, return_node), 4294967295)) return 0, 0, 4, token_start_at(token_base, token_capacity, return_first)
        return_name usize = @add(return_first, 1)
        parameter_node usize = first_parameter
        parameter_index usize = 0
        loop {
            if @ge(parameter_index, parameter_count) break
            parameter_name usize = node_field_at(node_base, node_capacity, 1, parameter_node)
            if same_token_text(source_base, token_base, token_capacity, parameter_name, return_name) {
                return parameter_index, @add(9, uleb_byte_count(parameter_index)), 0, 0
            }
            parameter_index = @add(parameter_index, 1)
            parameter_node = node_field_at(node_base, node_capacity, 4, parameter_node)
        }
        return 0, 0, 4, token_start_at(token_base, token_capacity, return_name)
    }
    if @not(@eq(return_token_count, 8)) return 0, 0, 4, token_start_at(token_base, token_capacity, return_first)

    expression_first usize = @add(return_first, 1)
    if @not(token_is_add(source_base, token_base, token_capacity, @add(expression_first, 1))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(expression_first, 1))
    if @not(@eq(token_kind_at(token_base, @add(expression_first, 2)), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(expression_first, 2))
    if @not(@eq(token_kind_at(token_base, @add(expression_first, 4)), 44)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(expression_first, 4))
    if @not(@eq(token_kind_at(token_base, @add(expression_first, 6)), 41)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(expression_first, 6))

    left_name usize = @add(expression_first, 3)
    right_name usize = @add(expression_first, 5)
    first_parameter_name usize = node_field_at(node_base, node_capacity, 1, first_parameter)
    second_parameter usize = node_field_at(node_base, node_capacity, 4, first_parameter)
    second_parameter_name usize = node_field_at(node_base, node_capacity, 1, second_parameter)
    if @and(same_token_text(source_base, token_base, token_capacity, first_parameter_name, left_name), same_token_text(source_base, token_base, token_capacity, second_parameter_name, right_name)) return 4294967295, 13, 0, 0
    return 0, 0, 4, token_start_at(token_base, token_capacity, left_name)
}

emit_scalar_parameter_return_function_body(output_base usize, cursor usize, parameter_index usize) -> usize {
    body_payload_start usize = begin_body(output_base, cursor)
    position usize = body_payload_start
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, parameter_index)
    position = write_byte(output_base, position, 15)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_payload_start, position)
}

emit_scalar_parameter_add_function_body(output_base usize, cursor usize) -> usize {
    body_payload_start usize = begin_body(output_base, cursor)
    position usize = body_payload_start
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 106)
    position = write_byte(output_base, position, 15)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_payload_start, position)
}

emit_scalar_multi_function_body(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, function_node usize, max_parameter_count usize, gc_array_type_index usize) -> usize, i32, usize {
    result_count usize = function_result_count(node_base, node_capacity, function_node)
    if @eq(result_count, 0) {
        if @not(@eq(function_parameter_count(node_base, node_capacity, function_node), 2)) return 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, function_node))
        has_gc_local bool = false
        string_token usize = 0
        decoded_length usize = 0
        scalar_local_count usize = 0
        body_length usize = 0
        diagnostic_code i32 = 0
        diagnostic_offset usize = 0
        has_gc_local, string_token, decoded_length, scalar_local_count, body_length, diagnostic_code, diagnostic_offset = parse_gc_string_local_body(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, function_node)
        if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
        _ = body_length
        if @eq(has_gc_local, true) {
            body_end usize = 0
            if @ge(string_token, 2147483648) {
                string_token = @rem(string_token, 16777216)
            }
            body_node usize = node_field_at(node_base, node_capacity, 3, function_node)
            loop {
                if @eq(body_node, 4294967295) return 0, 4, 0
                if @eq(node_field_at(node_base, node_capacity, 0, body_node), 13) break
                body_node = node_field_at(node_base, node_capacity, 4, body_node)
            }
            local_node usize = node_field_at(node_base, node_capacity, 3, body_node)
            string_local usize = node_field_at(node_base, node_capacity, 1, local_node)
            body_end, diagnostic_code, diagnostic_offset = emit_gc_string_local_with_if_body(output_base, cursor, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, function_node, string_local, string_token, decoded_length, gc_array_type_index, scalar_local_count)
            return body_end, diagnostic_code, diagnostic_offset
        }
        body_start usize = begin_body(output_base, cursor)
        position usize = write_uleb(output_base, body_start, 0)
        position = write_byte(output_base, position, 11)
        body_end usize = finish_section(output_base, body_start, position)
        return body_end, 0, 0
    }
    if @ge(result_count, 2) {
        first_value usize = 0
        second_value usize = 0
        body_length usize = 0
        diagnostic_code i32 = 0
        diagnostic_offset usize = 0
        first_value, second_value, body_length, diagnostic_code, diagnostic_offset = parse_two_constant_result_helper(source_base, token_base, token_capacity, node_base, node_capacity, function_node)
        if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
        _ = body_length
        body_end usize = emit_two_constant_result_function_body(output_base, cursor, first_value, second_value)
        return body_end, 0, 0
    }
    parameter_count usize = function_parameter_count(node_base, node_capacity, function_node)
    if @and(@ge(max_parameter_count, 2), @ge(parameter_count, 2)) {
        parameter_index usize = 0
        body_length usize = 0
        diagnostic_code i32 = 0
        diagnostic_offset usize = 0
        parameter_index, body_length, diagnostic_code, diagnostic_offset = parse_multi_parameter_return_helper(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, function_node)
        if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
        _ = body_length
        if @eq(parameter_index, 4294967295) {
            body_end usize = emit_scalar_parameter_add_function_body(output_base, cursor)
            return body_end, 0, 0
        }
        body_end usize = emit_scalar_parameter_return_function_body(output_base, cursor, parameter_index)
        return body_end, 0, 0
    }
    return emit_scalar_helper_function_body(output_base, cursor, source_base, token_base, token_capacity, node_base, node_capacity, function_node)
}

emit_scalar_module_code_bodies(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, is_start_module bool, start_node usize, call_argument usize, call_function_index usize, start_if bool, start_local_count usize, max_parameter_count usize, gc_array_type_index usize) -> usize, i32, usize {
    position usize = cursor
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            if @and(is_start_module, @eq(node_index, start_node)) {
                position = emit_scalar_start_body(output_base, position, call_argument, call_function_index, start_if, node_base, node_capacity, start_node, start_local_count)
            } else {
                diagnostic_code i32 = 0
                diagnostic_offset usize = 0
                position, diagnostic_code, diagnostic_offset = emit_scalar_multi_function_body(output_base, position, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, node_index, max_parameter_count, gc_array_type_index)
                if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
            }
        }
        node_index = @add(node_index, 1)
    }
    return position, 0, 0
}

emit_scalar_multi_function_code_section(output_base usize, cursor usize, graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_count usize, start_node usize, call_argument usize, call_function_index usize, start_if bool, start_local_count usize, max_parameter_count usize, gc_array_type_index usize) -> usize, i32, usize {
    position usize = begin_section(output_base, cursor, 10)
    section_start usize = position
    function_count usize = count_graph_functions(graph_base, node_base, node_capacity, module_count)
    position = write_uleb(output_base, position, function_count)
    module_index usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    loop {
        if @ge(module_index, module_count) break
        source_base usize = @add(graph_base, module_field_at(graph_base, 2, module_index))
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        is_start_module bool = @eq(module_index, 0)
        position, diagnostic_code, diagnostic_offset = emit_scalar_module_code_bodies(output_base, position, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, is_start_module, start_node, call_argument, call_function_index, start_if, start_local_count, max_parameter_count, gc_array_type_index)
        if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
        module_index = @add(module_index, 1)
    }
    position = finish_section(output_base, section_start, position)
    return position, 0, 0
}

emit_scalar_multi_function_module(output_base usize, graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_count usize, start_node usize, start_function_index usize, call_argument usize, call_function_index usize, start_if bool, max_parameter_count usize, multi_result_parameter_count usize, core_import_count usize, proc_exit_import_count usize, args_import_count usize, fd_io_import_count usize, path_open_import_count usize, include_multi_result bool, include_void_two_parameter bool, include_gc_array bool) -> usize, i32, usize {
    position usize = write_module_header(output_base)
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    graph_header usize = @add(graph_base, 3538880)
    graph_import_count usize = @as(usize, @linear_memory_load_u32(@add(graph_header, 12)))
    include_args bool = @ge(args_import_count, 1)
    include_fd_io bool = @ge(fd_io_import_count, 1)
    include_path_open bool = @ge(path_open_import_count, 1)
    position = emit_scalar_type_section(output_base, position, max_parameter_count, multi_result_parameter_count, @ge(proc_exit_import_count, 1), include_args, include_fd_io, include_path_open, include_multi_result, include_void_two_parameter, include_gc_array)
    base_type_count usize = 2
    if @ge(max_parameter_count, 2) {
        base_type_count = @add(max_parameter_count, 1)
    }
    multi_result_type_index usize = base_type_count
    if @ge(proc_exit_import_count, 1) {
        multi_result_type_index = @add(multi_result_type_index, 1)
    }
    if include_args {
        multi_result_type_index = @add(multi_result_type_index, 1)
    }
    if include_fd_io {
        multi_result_type_index = @add(multi_result_type_index, 1)
    }
    if include_path_open {
        multi_result_type_index = @add(multi_result_type_index, 1)
    }
    void_two_parameter_type_index usize = multi_result_type_index
    if include_multi_result {
        void_two_parameter_type_index = @add(void_two_parameter_type_index, 1)
    }
    gc_array_type_index usize = void_two_parameter_type_index
    if include_void_two_parameter {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if @ge(core_import_count, 1) {
        proc_exit_type_index usize = base_type_count
        args_type_index usize = base_type_count
        if @ge(proc_exit_import_count, 1) {
            args_type_index = @add(args_type_index, 1)
        }
        fd_io_type_index usize = args_type_index
        if include_args {
            fd_io_type_index = @add(fd_io_type_index, 1)
        }
        path_open_type_index usize = fd_io_type_index
        if include_fd_io {
            path_open_type_index = @add(path_open_type_index, 1)
        }
        position, diagnostic_code, diagnostic_offset = emit_scalar_multi_core_import_section(output_base, position, graph_base, token_base, token_capacity, graph_import_count, core_import_count, proc_exit_type_index, args_type_index, fd_io_type_index, path_open_type_index)
        if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    }
    position = emit_scalar_multi_function_section(output_base, position, graph_base, token_base, token_capacity, node_base, node_capacity, module_count, max_parameter_count, multi_result_type_index, void_two_parameter_type_index)
    position = emit_memory_section(output_base, position, 0)
    position = emit_memory_start_exports(output_base, position, @add(core_import_count, start_function_index))
    start_source_base usize = @add(graph_base, module_field_at(graph_base, 2, 0))
    start_local_count usize = 0
    first_statement usize = 0
    start_local_count, first_statement, diagnostic_code, diagnostic_offset = start_local_info(start_source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    _ = first_statement
    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_scalar_multi_function_code_section(output_base, position, graph_base, token_base, token_capacity, node_base, node_capacity, module_count, start_node, call_argument, @add(core_import_count, call_function_index), start_if, start_local_count, max_parameter_count, gc_array_type_index)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    return output_length, 0, 0
}

collect_byte_array_smoke_statements(node_base usize, node_capacity usize, start_node usize, token_base usize, token_capacity usize) -> usize, usize, usize, usize, usize, i32, usize {
    start_body usize = node_field_at(node_base, node_capacity, 3, start_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_body), 13)) return 0, 0, 0, 0, 0, 4, 0

    values_node usize = node_field_at(node_base, node_capacity, 3, start_body)
    put_node usize = node_field_at(node_base, node_capacity, 4, values_node)
    byte_node usize = node_field_at(node_base, node_capacity, 4, put_node)
    result_node usize = node_field_at(node_base, node_capacity, 4, byte_node)
    if_node usize = node_field_at(node_base, node_capacity, 4, result_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, values_node), 6)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, values_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 0, put_node), 7)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, put_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 0, byte_node), 6)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, byte_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 6)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, result_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 0, if_node), 8)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, if_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 4, if_node), 4294967295)) return 0, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, if_node))
    return values_node, put_node, byte_node, result_node, if_node, 0, 0
}

parse_byte_array_local(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, local_node usize) -> usize, i32, usize {
    local_name usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, local_node), 8)) return 0, 4, token_start_at(token_base, token_capacity, local_name)
    if @not(@eq(token_kind_at(token_base, @add(local_name, 1)), 91)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 1))
    if @not(token_is_u8(source_base, token_base, token_capacity, @add(local_name, 2))) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 2))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 3)), 93)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 3))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 4)), 61)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 4))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 5)), 46)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 5))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 6)), 123)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 6))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 7)), 125)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 7))
    return local_name, 0, 0
}

string_literal_decoded_length(source_base usize, token_base usize, token_capacity usize, string_token usize) -> usize, i32, usize {
    if @not(@eq(token_kind_at(token_base, string_token), 3)) return 0, 4, token_start_at(token_base, token_capacity, string_token)
    token_length usize = token_length_at(token_base, token_capacity, string_token)
    if @not(@ge(token_length, 2)) return 0, 4, token_start_at(token_base, token_capacity, string_token)
    token_start usize = token_start_at(token_base, token_capacity, string_token)
    if @not(@eq(@linear_memory_load_u8(@add(source_base, token_start)), 34)) return 0, 4, token_start
    last_index usize = @sub(token_length, 1)
    if @not(@eq(@linear_memory_load_u8(@add(source_base, @add(token_start, last_index))), 34)) return 0, 4, @add(token_start, last_index)
    cursor usize = 1
    content_end usize = @sub(token_length, 1)
    decoded_length usize = 0
    loop {
        if @ge(cursor, content_end) break
        byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, cursor)))
        if @eq(byte, 92) {
            escape_index usize = @add(cursor, 1)
            if @ge(escape_index, content_end) return 0, 4, @add(token_start, cursor)
            escape_byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, escape_index)))
            if @not(@or(@eq(escape_byte, 34), @or(@eq(escape_byte, 92), @or(@eq(escape_byte, 110), @or(@eq(escape_byte, 114), @eq(escape_byte, 116)))))) return 0, 4, @add(token_start, cursor)
            cursor = @add(cursor, 2)
        } else {
            cursor = @add(cursor, 1)
        }
        decoded_length = @add(decoded_length, 1)
    }
    return decoded_length, 0, 0
}

write_gc_string_literal_elements(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, string_token usize) -> usize, i32, usize {
    position usize = cursor
    token_start usize = token_start_at(token_base, token_capacity, string_token)
    token_length usize = token_length_at(token_base, token_capacity, string_token)
    cursor_index usize = 1
    content_end usize = @sub(token_length, 1)
    loop {
        if @ge(cursor_index, content_end) break
        byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, cursor_index)))
        if @eq(byte, 92) {
            escape_byte u8 = @linear_memory_load_u8(@add(source_base, @add(token_start, @add(cursor_index, 1))))
            if @eq(escape_byte, 110) {
                byte = 10
            } else if @eq(escape_byte, 114) {
                byte = 13
            } else if @eq(escape_byte, 116) {
                byte = 9
            } else if @eq(escape_byte, 34) {
                byte = 34
            } else if @eq(escape_byte, 92) {
                byte = 92
            } else {
                return 0, 4, @add(token_start, cursor_index)
            }
            cursor_index = @add(cursor_index, 2)
        } else {
            cursor_index = @add(cursor_index, 1)
        }
        position = write_nonnegative_i32_const(output_base, position, @as(usize, byte))
    }
    return position, 0, 0
}

gc_string_local_body_length(encoded_bytes usize, decoded_length usize, array_type_index usize, local_index usize, scalar_local_count usize) -> usize {
    body_length usize = 5
    body_length = @add(body_length, 3)
    body_length = @add(body_length, uleb_byte_count(array_type_index))
    body_length = @add(body_length, encoded_bytes)
    body_length = @add(body_length, 2)
    body_length = @add(body_length, uleb_byte_count(array_type_index))
    body_length = @add(body_length, uleb_byte_count(decoded_length))
    body_length = @add(body_length, 1)
    body_length = @add(body_length, uleb_byte_count(local_index))
    if @ge(scalar_local_count, 1) {
        body_length = @add(body_length, 1)
        body_length = @add(body_length, uleb_byte_count(scalar_local_count))
        scalar_index usize = 0
        loop {
            if @ge(scalar_index, scalar_local_count) break
            body_length = @add(body_length, 3)
            body_length = @add(body_length, uleb_byte_count(@add(@add(local_index, 1), scalar_index)))
            scalar_index = @add(scalar_index, 1)
        }
    }
    return @add(body_length, 1)
}

emit_gc_string_local_body(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, string_token usize, decoded_length usize, array_type_index usize, local_index usize, scalar_local_count usize) -> usize, i32, usize {
    body_start usize = begin_body(output_base, cursor)
    group_count usize = 1
    if @ge(scalar_local_count, 1) {
        group_count = 2
    }
    position usize = write_uleb(output_base, body_start, group_count)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 99)
    position = write_uleb(output_base, position, array_type_index)
    if @ge(scalar_local_count, 1) {
        position = write_uleb(output_base, position, scalar_local_count)
        position = write_byte(output_base, position, 127)
    }
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    position, diagnostic_code, diagnostic_offset = emit_gc_string_literal_value(output_base, position, source_base, token_base, token_capacity, string_token, decoded_length, array_type_index, local_index)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    position = write_byte(output_base, position, 11)
    body_end usize = finish_section(output_base, body_start, position)
    return body_end, 0, 0
}

parse_gc_scalar_local(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, local_node usize) -> usize, i32, usize {
    local_first usize = node_field_at(node_base, node_capacity, 1, local_node)
    local_token_count usize = node_field_at(node_base, node_capacity, 2, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, local_node), 6)) return 0, 4, token_start_at(token_base, token_capacity, local_first)
    if @not(@eq(local_token_count, 4)) return 0, 4, token_start_at(token_base, token_capacity, local_first)
    local_type usize = @add(local_first, 1)
    supported_type bool = @or(token_is_i32(source_base, token_base, token_capacity, local_type), @or(token_is_usize(source_base, token_base, token_capacity, local_type), token_is_bool(source_base, token_base, token_capacity, local_type)))
    if @not(supported_type) return 0, 4, token_start_at(token_base, token_capacity, local_type)
    assign_token usize = @add(local_first, 2)
    if @not(@eq(token_kind_at(token_base, assign_token), 61)) return 0, 4, token_start_at(token_base, token_capacity, assign_token)
    initial_token usize = @add(local_first, 3)
    if @not(@or(token_is_zero(source_base, token_base, token_capacity, initial_token), token_is_false(source_base, token_base, token_capacity, initial_token))) return 0, 4, token_start_at(token_base, token_capacity, initial_token)
    return 0, 0, 0
}

result_type_token(node_base usize, node_capacity usize, function_node usize, result_index usize) -> usize {
    result_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(result_node, 4294967295) return 4294967295
        if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 4)) break
        result_node = node_field_at(node_base, node_capacity, 4, result_node)
    }
    current usize = 0
    loop {
        if @eq(result_node, 4294967295) return 4294967295
        if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 5)) return 4294967295
        if @eq(current, result_index) return node_field_at(node_base, node_capacity, 1, result_node)
        current = @add(current, 1)
        result_node = node_field_at(node_base, node_capacity, 4, result_node)
    }
    return 4294967295
}

module_function_index(node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, target_node usize) -> usize {
    function_index usize = 0
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_index, target_node) return function_index
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_index = @add(function_index, 1)
        }
        node_index = @add(node_index, 1)
    }
    return 4294967295
}

parse_gc_scalar_pair_call(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, function_node usize, assignment_node usize) -> usize, usize, usize, usize, i32, usize {
    assignment_first usize = node_field_at(node_base, node_capacity, 1, assignment_node)
    assignment_count usize = node_field_at(node_base, node_capacity, 2, assignment_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, assignment_node), 7)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, assignment_first)
    if @not(@or(@eq(assignment_count, 7), @eq(assignment_count, 8))) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, assignment_first)
    if @not(@eq(token_kind_at(token_base, @add(assignment_first, 1)), 44)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(assignment_first, 1))
    if @not(@eq(token_kind_at(token_base, @add(assignment_first, 3)), 61)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(assignment_first, 3))
    if @not(@eq(token_kind_at(token_base, @add(assignment_first, 5)), 40)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(assignment_first, 5))
    call_parameter_count usize = @sub(assignment_count, 7)
    call_close_token usize = @add(assignment_first, @add(6, call_parameter_count))
    if @not(@eq(token_kind_at(token_base, call_close_token), 41)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_close_token)
    call_argument_token usize = @add(assignment_first, 6)
    if @ge(call_parameter_count, 1) {
        if @not(@eq(token_kind_at(token_base, call_argument_token), 2)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_argument_token)
    }

    call_name usize = @add(assignment_first, 4)
    call_node usize = find_module_function_by_name(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, call_name)
    if @eq(call_node, 4294967295) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_name)
    if @not(@eq(function_parameter_count(node_base, node_capacity, call_node), call_parameter_count)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_name)
    if @ge(call_parameter_count, 1) {
        parameter_node usize = node_field_at(node_base, node_capacity, 3, call_node)
        parameter_name usize = node_field_at(node_base, node_capacity, 1, parameter_node)
        if @not(token_is_i32(source_base, token_base, token_capacity, @add(parameter_name, 1))) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(parameter_name, 1))
    }
    if @not(@eq(function_result_count(node_base, node_capacity, call_node), 2)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_name)
    result_shape_supported bool = false
    result_type_offset usize = 0
    result_shape_supported, result_type_offset = function_two_result_i32_shape(source_base, token_base, token_capacity, node_base, node_capacity, call_node)
    if @not(result_shape_supported) return 0, 0, 0, 0, 4, result_type_offset
    first_result_type usize = result_type_token(node_base, node_capacity, call_node, 0)
    second_result_type usize = result_type_token(node_base, node_capacity, call_node, 1)
    if @or(@eq(first_result_type, 4294967295), @eq(second_result_type, 4294967295)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_name)

    first_target usize = @add(assignment_first, 0)
    second_target usize = @add(assignment_first, 2)
    first_local_index usize = 4294967295
    second_local_index usize = 4294967295
    first_local_type usize = 4294967295
    second_local_type usize = 4294967295
    body_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(body_node, 4294967295) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_target)
        if @eq(node_field_at(node_base, node_capacity, 0, body_node), 13) break
        body_node = node_field_at(node_base, node_capacity, 4, body_node)
    }
    local_node usize = node_field_at(node_base, node_capacity, 3, body_node)
    if @eq(local_node, 4294967295) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_target)
    local_node = node_field_at(node_base, node_capacity, 4, local_node)
    scalar_index usize = 0
    parameter_count usize = function_parameter_count(node_base, node_capacity, function_node)
    loop {
        if @eq(local_node, 4294967295) break
        if @eq(node_field_at(node_base, node_capacity, 0, local_node), 6) {
            local_name usize = node_field_at(node_base, node_capacity, 1, local_node)
            local_type usize = @add(local_name, 1)
            if same_token_text(source_base, token_base, token_capacity, local_name, first_target) {
                first_local_index = @add(@add(parameter_count, 1), scalar_index)
                first_local_type = local_type
            }
            if same_token_text(source_base, token_base, token_capacity, local_name, second_target) {
                second_local_index = @add(@add(parameter_count, 1), scalar_index)
                second_local_type = local_type
            }
            scalar_index = @add(scalar_index, 1)
        }
        local_node = node_field_at(node_base, node_capacity, 4, local_node)
    }
    if @or(@eq(first_local_index, 4294967295), @eq(second_local_index, 4294967295)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_target)
    if @or(@eq(first_local_type, 4294967295), @eq(second_local_type, 4294967295)) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_target)
    if @not(@and(same_token_text(source_base, token_base, token_capacity, first_local_type, first_result_type), same_token_text(source_base, token_base, token_capacity, second_local_type, second_result_type))) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_target)
    call_index usize = module_function_index(node_base, node_capacity, module_node_start, module_node_count, call_node)
    if @eq(call_index, 4294967295) return 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, call_name)
    body_bytes usize = @add(3, @add(uleb_byte_count(call_index), @add(uleb_byte_count(first_local_index), uleb_byte_count(second_local_index))))
    if @ge(call_parameter_count, 1) {
        body_bytes = @add(body_bytes, @add(1, scalar_i32_sleb_length(small_decimal_value(source_base, token_base, token_capacity, call_argument_token))))
    }
    return call_index, first_local_index, second_local_index, body_bytes, 0, 0
}

emit_gc_string_literal_value(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, string_token usize, decoded_length usize, array_type_index usize, local_index usize) -> usize, i32, usize {
    position usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    position, diagnostic_code, diagnostic_offset = write_gc_string_literal_elements(output_base, cursor, source_base, token_base, token_capacity, string_token)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    position = write_byte(output_base, position, 251)
    position = write_byte(output_base, position, 8)
    position = write_uleb(output_base, position, array_type_index)
    position = write_uleb(output_base, position, decoded_length)
    position = write_byte(output_base, position, 33)
    position = write_uleb(output_base, position, local_index)
    return position, 0, 0
}

gc_string_if_assignment_extra_length(parameter_index usize, condition_value usize, encoded_bytes usize, decoded_length usize, array_type_index usize, local_index usize) -> usize {
    body_length usize = 6
    body_length = @add(body_length, uleb_byte_count(parameter_index))
    body_length = @add(body_length, scalar_i32_sleb_length(condition_value))
    body_length = @add(body_length, encoded_bytes)
    body_length = @add(body_length, 2)
    body_length = @add(body_length, uleb_byte_count(array_type_index))
    body_length = @add(body_length, uleb_byte_count(decoded_length))
    body_length = @add(body_length, 1)
    body_length = @add(body_length, uleb_byte_count(local_index))
    return body_length
}

emit_gc_string_if_assignment(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize, string_local usize, control_node usize, array_type_index usize) -> usize, i32, usize {
    parameter_index usize = 0
    condition_value usize = 0
    replacement_token usize = 0
    replacement_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    parameter_index, condition_value, replacement_token, replacement_length, diagnostic_code, diagnostic_offset = gc_string_if_assignment_info(source_base, token_base, token_capacity, node_base, node_capacity, function_node, string_local, control_node)
    if @not(@eq(diagnostic_code, 0)) return cursor, diagnostic_code, diagnostic_offset
    if @eq(parameter_index, 4294967295) return cursor, 0, 0

    local_index usize = function_parameter_count(node_base, node_capacity, function_node)
    position usize = write_byte(output_base, cursor, 32)
    position = write_uleb(output_base, position, parameter_index)
    position = write_byte(output_base, position, 65)
    position = write_scalar_i32_const(output_base, position, condition_value)
    position = write_byte(output_base, position, 70)
    position = write_byte(output_base, position, 4)
    position = write_byte(output_base, position, 64)
    position, diagnostic_code, diagnostic_offset = emit_gc_string_literal_value(output_base, position, source_base, token_base, token_capacity, replacement_token, replacement_length, array_type_index, local_index)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    position = write_byte(output_base, position, 11)
    return position, 0, 0
}

emit_gc_string_local_with_if_body(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, function_node usize, string_local usize, string_token usize, decoded_length usize, array_type_index usize, scalar_local_count usize) -> usize, i32, usize {
    local_index usize = function_parameter_count(node_base, node_capacity, function_node)
    body_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(body_node, 4294967295) return 0, 4, 0
        if @eq(node_field_at(node_base, node_capacity, 0, body_node), 13) break
        body_node = node_field_at(node_base, node_capacity, 4, body_node)
    }
    local_node usize = node_field_at(node_base, node_capacity, 3, body_node)
    control_node usize = node_field_at(node_base, node_capacity, 4, local_node)
    body_start usize = begin_body(output_base, cursor)
    group_count usize = 1
    if @ge(scalar_local_count, 1) {
        group_count = 2
    }
    position usize = write_uleb(output_base, body_start, group_count)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 99)
    position = write_uleb(output_base, position, array_type_index)
    if @ge(scalar_local_count, 1) {
        position = write_uleb(output_base, position, scalar_local_count)
        position = write_byte(output_base, position, 127)
    }
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    scalar_index usize = 0
    position, diagnostic_code, diagnostic_offset = emit_gc_string_literal_value(output_base, position, source_base, token_base, token_capacity, string_token, decoded_length, array_type_index, local_index)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    loop {
        if @eq(control_node, 4294967295) break
        node_kind usize = node_field_at(node_base, node_capacity, 0, control_node)
        if @eq(node_kind, 8) {
            position, diagnostic_code, diagnostic_offset = emit_gc_string_if_assignment(output_base, position, source_base, token_base, token_capacity, node_base, node_capacity, function_node, string_local, control_node, array_type_index)
            if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
        } else if @eq(node_kind, 6) {
            initial_value usize = 0
            initial_value, diagnostic_code, diagnostic_offset = parse_gc_scalar_local(source_base, token_base, token_capacity, node_base, node_capacity, control_node)
            if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
            position = write_byte(output_base, position, 65)
            position = write_scalar_i32_const(output_base, position, initial_value)
            position = write_byte(output_base, position, 33)
            position = write_uleb(output_base, position, @add(@add(local_index, 1), scalar_index))
            scalar_index = @add(scalar_index, 1)
        } else if @eq(node_kind, 7) {
            call_index usize = 0
            first_local_index usize = 0
            second_local_index usize = 0
            body_bytes usize = 0
            call_index, first_local_index, second_local_index, body_bytes, diagnostic_code, diagnostic_offset = parse_gc_scalar_pair_call(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, function_node, control_node)
            if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
            _ = body_bytes
            assignment_first usize = node_field_at(node_base, node_capacity, 1, control_node)
            if @eq(node_field_at(node_base, node_capacity, 2, control_node), 8) {
                argument_value usize = small_decimal_value(source_base, token_base, token_capacity, @add(assignment_first, 6))
                position = write_byte(output_base, position, 65)
                position = write_scalar_i32_const(output_base, position, argument_value)
            }
            position = write_byte(output_base, position, 16)
            position = write_uleb(output_base, position, call_index)
            position = write_byte(output_base, position, 33)
            position = write_uleb(output_base, position, second_local_index)
            position = write_byte(output_base, position, 33)
            position = write_uleb(output_base, position, first_local_index)
        } else {
            return 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, control_node))
        }
        control_node = node_field_at(node_base, node_capacity, 4, control_node)
    }
    if @not(@eq(scalar_index, scalar_local_count)) return 0, 4, 0
    position = write_byte(output_base, position, 11)
    body_end usize = finish_section(output_base, body_start, position)
    return body_end, 0, 0
}

parse_gc_string_local(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, local_node usize) -> usize, usize, usize, i32, usize {
    first_token usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, local_node), 6)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(@eq(token_kind_at(token_base, @add(first_token, 1)), 91)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 1))
    if @not(token_is_u8(source_base, token_base, token_capacity, @add(first_token, 2))) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 2))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 3)), 93)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 3))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 4)), 61)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 4))
    string_token usize = @add(first_token, 5)
    decoded_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    decoded_length, diagnostic_code, diagnostic_offset = string_literal_decoded_length(source_base, token_base, token_capacity, string_token)
    if @not(@eq(diagnostic_code, 0)) return 0, 0, 0, diagnostic_code, diagnostic_offset
    return first_token, string_token, decoded_length, 0, 0
}

parse_gc_string_local_body(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, function_node usize) -> bool, usize, usize, usize, usize, i32, usize {
    body_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    loop {
        if @eq(body_node, 4294967295) return false, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, function_node))
        if @eq(node_field_at(node_base, node_capacity, 0, body_node), 13) break
        body_node = node_field_at(node_base, node_capacity, 4, body_node)
    }

    local_node usize = node_field_at(node_base, node_capacity, 3, body_node)
    if @eq(local_node, 4294967295) return false, 0, 0, 0, 0, 0, 0
    local_name usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, local_node), 6)) return false, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, local_name)

    string_local usize = 0
    string_token usize = 0
    decoded_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    string_local, string_token, decoded_length, diagnostic_code, diagnostic_offset = parse_gc_string_local(source_base, token_base, token_capacity, node_base, node_capacity, local_node)
    if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
    encoded_bytes usize = 0
    encoded_bytes, diagnostic_code, diagnostic_offset = string_literal_const_bytes(source_base, token_base, token_capacity, string_token)
    if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
    local_index usize = function_parameter_count(node_base, node_capacity, function_node)
    scalar_local_count usize = 0
    body_length usize = 0
    gc_if_count usize = 0
    control_node usize = node_field_at(node_base, node_capacity, 4, local_node)
    loop {
        if @eq(control_node, 4294967295) break
        node_kind usize = node_field_at(node_base, node_capacity, 0, control_node)
        if @eq(node_kind, 8) {
            parameter_index usize = 0
            condition_value usize = 0
            replacement_token usize = 0
            replacement_length usize = 0
            parameter_index, condition_value, replacement_token, replacement_length, diagnostic_code, diagnostic_offset = gc_string_if_assignment_info(source_base, token_base, token_capacity, node_base, node_capacity, function_node, string_local, control_node)
            if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
            if @eq(parameter_index, 4294967295) return false, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, control_node))
            replacement_bytes usize = 0
            replacement_bytes, diagnostic_code, diagnostic_offset = string_literal_const_bytes(source_base, token_base, token_capacity, replacement_token)
            if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
            body_length = @add(body_length, gc_string_if_assignment_extra_length(parameter_index, condition_value, replacement_bytes, replacement_length, 0, local_index))
            gc_if_count = @add(gc_if_count, 1)
        } else if @eq(node_kind, 6) {
            scalar_value usize = 0
            scalar_value, diagnostic_code, diagnostic_offset = parse_gc_scalar_local(source_base, token_base, token_capacity, node_base, node_capacity, control_node)
            if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
            _ = scalar_value
            scalar_local_count = @add(scalar_local_count, 1)
        } else if @eq(node_kind, 7) {
            call_index usize = 0
            first_local_index usize = 0
            second_local_index usize = 0
            call_body_length usize = 0
            call_index, first_local_index, second_local_index, call_body_length, diagnostic_code, diagnostic_offset = parse_gc_scalar_pair_call(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, function_node, control_node)
            if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, 0, diagnostic_code, diagnostic_offset
            _ = call_index
            _ = first_local_index
            _ = second_local_index
            body_length = @add(body_length, call_body_length)
        } else {
            return false, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, control_node))
        }
        control_node = node_field_at(node_base, node_capacity, 4, control_node)
    }
    if @not(@eq(control_node, 4294967295)) return false, 0, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, control_node))
    body_length = @add(body_length, gc_string_local_body_length(encoded_bytes, decoded_length, 0, local_index, scalar_local_count))
    if @ge(gc_if_count, 1) {
        string_token = @add(2147483648, @add(@mul(gc_if_count, 16777216), string_token))
    }
    return true, string_token, decoded_length, scalar_local_count, body_length, 0, 0
}

gc_string_if_assignment_info(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, function_node usize, string_local usize, control_node usize) -> usize, usize, usize, usize, i32, usize {
    if @not(@eq(node_field_at(node_base, node_capacity, 0, control_node), 8)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, control_node))

    condition_first usize = node_field_at(node_base, node_capacity, 1, control_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, control_node), 8)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_first)
    if @not(token_is_eq(source_base, token_base, token_capacity, @add(condition_first, 2))) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(condition_first, 2))
    if @not(@eq(token_kind_at(token_base, @add(condition_first, 3)), 40)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(condition_first, 3))
    if @not(@eq(token_kind_at(token_base, @add(condition_first, 5)), 44)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(condition_first, 5))
    condition_value_token usize = @add(condition_first, 6)
    if @not(@eq(token_kind_at(token_base, condition_value_token), 2)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_value_token)
    if @not(@eq(token_kind_at(token_base, @add(condition_first, 7)), 41)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(condition_first, 7))

    parameter_node usize = node_field_at(node_base, node_capacity, 3, function_node)
    parameter_index usize = 0
    matching_parameter_index usize = 4294967295
    parameter_count usize = function_parameter_count(node_base, node_capacity, function_node)
    loop {
        if @ge(parameter_index, parameter_count) break
        if same_token_text(source_base, token_base, token_capacity, node_field_at(node_base, node_capacity, 1, parameter_node), @add(condition_first, 4)) {
            matching_parameter_index = parameter_index
            break
        }
        parameter_index = @add(parameter_index, 1)
        parameter_node = node_field_at(node_base, node_capacity, 4, parameter_node)
    }
    if @eq(matching_parameter_index, 4294967295) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(condition_first, 4))

    branch_node usize = node_field_at(node_base, node_capacity, 3, control_node)
    if @eq(branch_node, 4294967295) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_first)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, branch_node), 13)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_first)
    if @not(@eq(node_field_at(node_base, node_capacity, 4, branch_node), 4294967295)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_first)
    assignment_node usize = node_field_at(node_base, node_capacity, 3, branch_node)
    if @eq(assignment_node, 4294967295) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, condition_first)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, assignment_node), 7)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, assignment_node))
    if @not(@eq(node_field_at(node_base, node_capacity, 4, assignment_node), 4294967295)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_field_at(node_base, node_capacity, 4, assignment_node)))
    assignment_first usize = node_field_at(node_base, node_capacity, 1, assignment_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, assignment_node), 3)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, assignment_first)
    if @not(same_token_text(source_base, token_base, token_capacity, string_local, assignment_first)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, assignment_first)
    if @not(@eq(token_kind_at(token_base, @add(assignment_first, 1)), 61)) return 4294967295, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(assignment_first, 1))
    replacement_token usize = @add(assignment_first, 2)
    decoded_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    decoded_length, diagnostic_code, diagnostic_offset = string_literal_decoded_length(source_base, token_base, token_capacity, replacement_token)
    if @not(@eq(diagnostic_code, 0)) return 4294967295, 0, 0, 0, diagnostic_code, diagnostic_offset
    condition_value usize = small_decimal_value(source_base, token_base, token_capacity, condition_value_token)
    return matching_parameter_index, condition_value, replacement_token, decoded_length, 0, 0
}

string_literal_const_bytes(source_base usize, token_base usize, token_capacity usize, string_token usize) -> usize, i32, usize {
    token_start usize = token_start_at(token_base, token_capacity, string_token)
    token_length usize = token_length_at(token_base, token_capacity, string_token)
    content_end usize = @sub(token_length, 1)
    source_start usize = @add(source_base, token_start)
    index usize = 1
    encoded_bytes usize = 0
    loop {
        if @ge(index, content_end) break
        byte u8 = @linear_memory_load_u8(@add(source_start, index))
        if @eq(byte, 92) {
            escape_index usize = @add(index, 1)
            if @ge(escape_index, content_end) return 0, 4, @add(token_start, index)
            escape_byte u8 = @linear_memory_load_u8(@add(source_start, escape_index))
            if @or(@or(@eq(escape_byte, 110), @eq(escape_byte, 114)), @or(@eq(escape_byte, 116), @or(@eq(escape_byte, 34), @eq(escape_byte, 92)))) {
                byte = escape_byte
                if @eq(escape_byte, 110) {
                    byte = 10
                }
                if @eq(escape_byte, 114) {
                    byte = 13
                }
                if @eq(escape_byte, 116) {
                    byte = 9
                }
                index = @add(index, 2)
            } else {
                return 0, 4, @add(token_start, index)
            }
        } else {
            index = @add(index, 1)
        }
        encoded_bytes = @add(encoded_bytes, @add(1, scalar_i32_sleb_length(@as(usize, byte))))
    }
    return encoded_bytes, 0, 0
}

emit_gc_string_literal_start_body(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, string_token usize, decoded_length usize) -> usize, i32, usize {
    body_end usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    body_end, diagnostic_code, diagnostic_offset = emit_gc_string_local_body(output_base, cursor, source_base, token_base, token_capacity, string_token, decoded_length, 0, 0, 0)
    return body_end, diagnostic_code, diagnostic_offset
}

emit_gc_string_literal_start_function_section(output_base usize, cursor usize) -> usize {
    position usize = begin_section(output_base, cursor, 3)
    section_start usize = position
    position = write_uleb(output_base, position, 1)
    position = write_uleb(output_base, position, 3)
    return finish_section(output_base, section_start, position)
}

emit_gc_string_literal_start_code_section(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, string_token usize, decoded_length usize) -> usize, i32, usize {
    position usize = begin_section(output_base, cursor, 10)
    section_start usize = position
    position = write_uleb(output_base, position, 1)
    body_end usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    body_end, diagnostic_code, diagnostic_offset = emit_gc_string_literal_start_body(output_base, position, source_base, token_base, token_capacity, string_token, decoded_length)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    output_end usize = finish_section(output_base, section_start, body_end)
    return output_end, 0, 0
}

emit_gc_string_literal_start_module(output_base usize, source_base usize, token_base usize, token_capacity usize, string_token usize, decoded_length usize) -> usize, i32, usize {
    position usize = write_module_header(output_base)
    position = emit_gc_array_type_section(output_base, position)
    position = emit_gc_string_literal_start_function_section(output_base, position)
    position = emit_memory_section(output_base, position, 0)
    position = emit_memory_start_exports(output_base, position, 0)
    output_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_gc_string_literal_start_code_section(output_base, position, source_base, token_base, token_capacity, string_token, decoded_length)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    return output_length, 0, 0
}

try_emit_gc_string_literal_start_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_module_count usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize, output_capacity usize) -> bool, usize, i32, usize {
    if @not(@eq(graph_module_count, 1)) return false, 0, 0, 0
    if @not(@eq(import_count, 0)) return false, 0, 0, 0
    if @not(@eq(count_module_functions(node_base, node_capacity, module_node_start, module_node_count), 1)) return false, 0, 0, 0
    start_node usize = find_start_function_node(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @eq(start_node, 4294967295) return false, 0, 0, 0
    start_body usize = node_field_at(node_base, node_capacity, 3, start_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_body), 13)) return false, 0, 0, 0
    local_node usize = node_field_at(node_base, node_capacity, 3, start_body)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, local_node), 6)) return false, 0, 0, 0
    local_first usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(token_kind_at(token_base, @add(local_first, 1)), 91)) return false, 0, 0, 0
    if @not(token_is_u8(source_base, token_base, token_capacity, @add(local_first, 2))) return false, 0, 0, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 4, local_node), 4294967295)) return true, 0, 4, token_start_at(token_base, token_capacity, local_first)

    string_local usize = 0
    string_token usize = 0
    decoded_length usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    string_local, string_token, decoded_length, diagnostic_code, diagnostic_offset = parse_gc_string_local(source_base, token_base, token_capacity, node_base, node_capacity, local_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    encoded_bytes usize = 0
    encoded_bytes, diagnostic_code, diagnostic_offset = string_literal_const_bytes(source_base, token_base, token_capacity, string_token)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    body_content_bytes usize = @add(10, @add(encoded_bytes, uleb_byte_count(decoded_length)))
    required_capacity usize = @add(84, body_content_bytes)
    if @not(@le(required_capacity, output_capacity)) return true, 0, 3, required_capacity
    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_gc_string_literal_start_module(output_base, source_base, token_base, token_capacity, string_token, decoded_length)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    if @not(@eq(output_length, required_capacity)) return true, output_length, 4, required_capacity
    _ = string_local
    return true, output_length, 0, 0
}

parse_byte_array_put(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, put_node usize, array_name usize) -> usize, usize, i32, usize {
    first_token usize = node_field_at(node_base, node_capacity, 1, put_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, put_node), 9)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(same_token_text(source_base, token_base, token_capacity, array_name, first_token)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(@eq(token_kind_at(token_base, @add(first_token, 1)), 61)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 1))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 2)), 64)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 2))
    if @not(token_is_put(source_base, token_base, token_capacity, @add(first_token, 3))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 3))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 4)), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 4))
    if @not(same_token_text(source_base, token_base, token_capacity, array_name, @add(first_token, 5))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 5))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 6)), 44)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 6))
    value_token usize = @add(first_token, 7)
    if @not(@eq(token_kind_at(token_base, value_token), 2)) return 0, 0, 4, token_start_at(token_base, token_capacity, value_token)
    if @not(@eq(token_kind_at(token_base, @add(first_token, 8)), 41)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 8))
    return value_token, small_decimal_value(source_base, token_base, token_capacity, value_token), 0, 0
}

parse_byte_array_get_local(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, local_node usize, array_name usize) -> usize, i32, usize {
    local_name usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, local_node), 10)) return 0, 4, token_start_at(token_base, token_capacity, local_name)
    if @not(token_is_u8(source_base, token_base, token_capacity, @add(local_name, 1))) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 1))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 2)), 61)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 2))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 3)), 64)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 3))
    if @not(token_is_get(source_base, token_base, token_capacity, @add(local_name, 4))) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 4))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 5)), 40)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 5))
    if @not(same_token_text(source_base, token_base, token_capacity, array_name, @add(local_name, 6))) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 6))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 7)), 44)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 7))
    if @not(token_is_zero(source_base, token_base, token_capacity, @add(local_name, 8))) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 8))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 9)), 41)) return 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 9))
    return local_name, 0, 0
}

parse_helper_call_local(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, local_node usize, helper_name usize) -> usize, usize, i32, usize {
    local_name usize = node_field_at(node_base, node_capacity, 1, local_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, local_node), 7)) return 0, 0, 4, token_start_at(token_base, token_capacity, local_name)
    if @not(token_is_i32(source_base, token_base, token_capacity, @add(local_name, 1))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 1))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 2)), 61)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 2))
    if @not(same_token_text(source_base, token_base, token_capacity, helper_name, @add(local_name, 3))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 3))
    if @not(@eq(token_kind_at(token_base, @add(local_name, 4)), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 4))
    argument_token usize = @add(local_name, 5)
    if @not(@eq(token_kind_at(token_base, argument_token), 2)) return 0, 0, 4, token_start_at(token_base, token_capacity, argument_token)
    if @not(@eq(token_kind_at(token_base, @add(local_name, 6)), 41)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_name, 6))
    return local_name, small_decimal_value(source_base, token_base, token_capacity, argument_token), 0, 0
}

parse_proc_exit_if(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, if_node usize, result_name usize, proc_exit_name usize) -> usize, usize, i32, usize {
    first_token usize = node_field_at(node_base, node_capacity, 1, if_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 2, if_node), 8)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(@eq(token_kind_at(token_base, @add(first_token, 1)), 64)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 1))
    if @not(token_is_eq(source_base, token_base, token_capacity, @add(first_token, 2))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 2))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 3)), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 3))
    if @not(same_token_text(source_base, token_base, token_capacity, result_name, @add(first_token, 4))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 4))
    if @not(@eq(token_kind_at(token_base, @add(first_token, 5)), 44)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 5))
    condition_token usize = @add(first_token, 6)
    if @not(@eq(small_decimal_value(source_base, token_base, token_capacity, condition_token), 42)) return 0, 0, 4, token_start_at(token_base, token_capacity, condition_token)
    if @not(@eq(token_kind_at(token_base, @add(first_token, 7)), 41)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(first_token, 7))

    branch_node usize = node_field_at(node_base, node_capacity, 3, if_node)
    branch_kind usize = node_field_at(node_base, node_capacity, 0, branch_node)
    if @not(@eq(branch_kind, 13)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(@eq(node_field_at(node_base, node_capacity, 4, branch_node), 4294967295)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    exit_node usize = node_field_at(node_base, node_capacity, 3, branch_node)
    exit_first usize = node_field_at(node_base, node_capacity, 1, exit_node)
    exit_kind usize = node_field_at(node_base, node_capacity, 0, exit_node)
    exit_count usize = node_field_at(node_base, node_capacity, 2, exit_node)
    if @not(@eq(exit_kind, 12)) return 0, 0, 4, token_start_at(token_base, token_capacity, first_token)
    if @not(@eq(exit_count, 4)) return 0, 0, 4, token_start_at(token_base, token_capacity, exit_first)
    if @not(same_token_text(source_base, token_base, token_capacity, proc_exit_name, exit_first)) return 0, 0, 4, token_start_at(token_base, token_capacity, exit_first)
    if @not(@eq(token_kind_at(token_base, @add(exit_first, 1)), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, exit_first)
    if @not(token_is_zero(source_base, token_base, token_capacity, @add(exit_first, 2))) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(exit_first, 2))
    return 42, 0, 0, 0
}

write_nonnegative_i32_const(output_base usize, cursor usize, value usize) -> usize {
    position usize = write_byte(output_base, cursor, 65)
    if @ge(value, 64) {
        position = write_byte(output_base, position, @add(@rem(value, 128), 128))
        return write_byte(output_base, position, @div(value, 128))
    }
    return write_byte(output_base, position, value)
}

write_scalar_i32_const(output_base usize, cursor usize, value usize) -> usize {
    position usize = cursor
    current usize = value
    loop {
        digit usize = @rem(current, 128)
        current = @div(current, 128)
        final_byte bool = @and(@eq(current, 0), @not(@ge(digit, 64)))
        if @not(final_byte) {
            digit = @add(digit, 128)
        }
        position = write_byte(output_base, position, digit)
        if final_byte break
    }
    return position
}

emit_gc_byte_array_type_definition(output_base usize, cursor usize) -> usize {
    position usize = write_byte(output_base, cursor, 94)
    position = write_byte(output_base, position, 120)
    return write_byte(output_base, position, 1)
}

emit_gc_array_type_section(output_base usize, cursor usize) -> usize {
    position usize = begin_section(output_base, cursor, 1)
    section_start usize = position
    position = write_uleb(output_base, position, 4)
    position = emit_gc_byte_array_type_definition(output_base, position)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 127)
    position = write_byte(output_base, position, 96)
    position = write_uleb(output_base, position, 0)
    position = write_uleb(output_base, position, 0)
    return finish_section(output_base, section_start, position)
}

emit_proc_exit_import_section(output_base usize, cursor usize) -> usize {
    position usize = begin_section(output_base, cursor, 2)
    section_start usize = position
    position = write_uleb(output_base, position, 1)
    position = write_uleb(output_base, position, 22)
    position = write_byte(output_base, position, 119)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 110)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 112)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 104)
    position = write_byte(output_base, position, 111)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 112)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 118)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 119)
    position = write_byte(output_base, position, 49)
    position = write_uleb(output_base, position, 9)
    position = write_byte(output_base, position, 112)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 111)
    position = write_byte(output_base, position, 99)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 101)
    position = write_byte(output_base, position, 120)
    position = write_byte(output_base, position, 105)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 0)
    position = write_uleb(output_base, position, 1)
    return finish_section(output_base, section_start, position)
}

emit_gc_array_function_section(output_base usize, cursor usize) -> usize {
    position usize = begin_section(output_base, cursor, 3)
    section_start usize = position
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 3)
    return finish_section(output_base, section_start, position)
}

emit_gc_array_helper_body(output_base usize, cursor usize) -> usize {
    position usize = begin_body(output_base, cursor)
    body_start usize = position
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 0)
    position = write_nonnegative_i32_const(output_base, position, 1)
    position = write_byte(output_base, position, 106)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_start, position)
}

emit_gc_array_start_body(output_base usize, cursor usize, put_value usize, get_index usize, helper_argument usize, condition_value usize, exit_code usize) -> usize {
    position usize = begin_body(output_base, cursor)
    body_start usize = position
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 99)
    position = write_byte(output_base, position, 0)
    position = write_uleb(output_base, position, 2)
    position = write_byte(output_base, position, 127)

    position = write_nonnegative_i32_const(output_base, position, 1)
    position = write_byte(output_base, position, 251)
    position = write_byte(output_base, position, 7)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 33)
    position = write_uleb(output_base, position, 0)

    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 212)
    position = write_nonnegative_i32_const(output_base, position, 0)
    position = write_nonnegative_i32_const(output_base, position, put_value)
    position = write_byte(output_base, position, 251)
    position = write_byte(output_base, position, 14)
    position = write_uleb(output_base, position, 0)

    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 212)
    position = write_nonnegative_i32_const(output_base, position, get_index)
    position = write_byte(output_base, position, 251)
    position = write_byte(output_base, position, 13)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 33)
    position = write_uleb(output_base, position, 1)

    position = write_nonnegative_i32_const(output_base, position, helper_argument)
    position = write_byte(output_base, position, 16)
    position = write_uleb(output_base, position, 1)
    position = write_byte(output_base, position, 33)
    position = write_uleb(output_base, position, 2)

    position = write_byte(output_base, position, 32)
    position = write_uleb(output_base, position, 2)
    position = write_nonnegative_i32_const(output_base, position, condition_value)
    position = write_byte(output_base, position, 70)
    position = write_byte(output_base, position, 4)
    position = write_byte(output_base, position, 64)
    position = write_nonnegative_i32_const(output_base, position, exit_code)
    position = write_byte(output_base, position, 16)
    position = write_uleb(output_base, position, 0)
    position = write_byte(output_base, position, 11)
    position = write_byte(output_base, position, 11)
    return finish_section(output_base, body_start, position)
}

emit_gc_array_code_section(output_base usize, cursor usize, put_value usize, get_index usize, helper_argument usize, condition_value usize, exit_code usize) -> usize {
    position usize = begin_section(output_base, cursor, 10)
    section_start usize = position
    position = write_uleb(output_base, position, 2)
    position = emit_gc_array_helper_body(output_base, position)
    position = emit_gc_array_start_body(output_base, position, put_value, get_index, helper_argument, condition_value, exit_code)
    return finish_section(output_base, section_start, position)
}

uleb_byte_count(value usize) -> usize {
    byte_count usize = 1
    remaining usize = value
    loop {
        if @not(@ge(remaining, 128)) break
        remaining = @div(remaining, 128)
        byte_count = @add(byte_count, 1)
    }
    return byte_count
}

token_name_byte_count(token_base usize, token_capacity usize, token_index usize) -> usize {
    name_length usize = token_length_at(token_base, token_capacity, token_index)
    return @add(uleb_byte_count(name_length), name_length)
}

write_token_name(output_base usize, cursor usize, source_base usize, token_base usize, token_capacity usize, token_index usize) -> usize {
    position usize = cursor
    name_length usize = token_length_at(token_base, token_capacity, token_index)
    source_start usize = @add(source_base, token_start_at(token_base, token_capacity, token_index))
    position = write_uleb(output_base, position, name_length)
    name_index usize = 0
    loop {
        if @ge(name_index, name_length) break
        value u8 = @linear_memory_load_u8(@add(source_start, name_index))
        position = write_byte(output_base, position, @as(usize, value))
        name_index = @add(name_index, 1)
    }
    return position
}

begin_name_subsection(output_base usize, cursor usize, subsection_id usize) -> usize {
    position usize = write_byte(output_base, cursor, subsection_id)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    position = write_byte(output_base, position, 128)
    return write_byte(output_base, position, 0)
}

emit_gc_array_name_section(output_base usize, cursor usize, source_base usize, helper_source_base usize, token_base usize, token_capacity usize, proc_exit_name usize, helper_name usize, parameter_name usize, array_name usize, byte_name usize, result_name usize) -> usize {
    position usize = begin_section(output_base, cursor, 0)
    section_start usize = position
    position = write_uleb(output_base, position, 4)
    position = write_byte(output_base, position, 110)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 109)
    position = write_byte(output_base, position, 101)

    function_names_start usize = begin_name_subsection(output_base, position, 1)
    position = function_names_start
    position = write_uleb(output_base, position, 3)
    position = write_uleb(output_base, position, 0)
    position = write_token_name(output_base, position, source_base, token_base, token_capacity, proc_exit_name)
    position = write_uleb(output_base, position, 1)
    position = write_token_name(output_base, position, helper_source_base, token_base, token_capacity, helper_name)
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 6)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 115)
    position = write_byte(output_base, position, 116)
    position = write_byte(output_base, position, 97)
    position = write_byte(output_base, position, 114)
    position = write_byte(output_base, position, 116)
    position = finish_section(output_base, function_names_start, position)

    local_names_start usize = begin_name_subsection(output_base, position, 2)
    position = local_names_start
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 1)
    position = write_uleb(output_base, position, 1)
    position = write_uleb(output_base, position, 0)
    position = write_token_name(output_base, position, helper_source_base, token_base, token_capacity, parameter_name)
    position = write_uleb(output_base, position, 2)
    position = write_uleb(output_base, position, 3)
    position = write_uleb(output_base, position, 0)
    position = write_token_name(output_base, position, source_base, token_base, token_capacity, array_name)
    position = write_uleb(output_base, position, 1)
    position = write_token_name(output_base, position, source_base, token_base, token_capacity, byte_name)
    position = write_uleb(output_base, position, 2)
    position = write_token_name(output_base, position, source_base, token_base, token_capacity, result_name)
    position = finish_section(output_base, local_names_start, position)

    type_names_start usize = begin_name_subsection(output_base, position, 4)
    position = type_names_start
    position = write_uleb(output_base, position, 1)
    position = write_uleb(output_base, position, 0)
    position = write_uleb(output_base, position, 5)
    position = write_byte(output_base, position, 100)
    position = write_byte(output_base, position, 111)
    position = write_byte(output_base, position, 95)
    position = write_byte(output_base, position, 117)
    position = write_byte(output_base, position, 56)
    position = finish_section(output_base, type_names_start, position)
    return finish_section(output_base, section_start, position)
}

gc_array_module_required_capacity(token_base usize, token_capacity usize, proc_exit_name usize, helper_name usize, parameter_name usize, array_name usize, byte_name usize, result_name usize) -> usize {
    required_capacity usize = 249
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, proc_exit_name))
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, helper_name))
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, parameter_name))
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, array_name))
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, byte_name))
    required_capacity = @add(required_capacity, token_name_byte_count(token_base, token_capacity, result_name))
    return required_capacity
}

emit_gc_byte_array_module(output_base usize, source_base usize, helper_source_base usize, token_base usize, token_capacity usize, proc_exit_name usize, helper_name usize, parameter_name usize, array_name usize, byte_name usize, result_name usize, put_value usize, get_index usize, helper_argument usize, condition_value usize, exit_code usize) -> usize {
    position usize = write_module_header(output_base)
    position = emit_gc_array_type_section(output_base, position)
    position = emit_proc_exit_import_section(output_base, position)
    position = emit_gc_array_function_section(output_base, position)
    position = emit_memory_section(output_base, position, 1)
    position = emit_memory_start_exports(output_base, position, 2)
    position = emit_gc_array_code_section(output_base, position, put_value, get_index, helper_argument, condition_value, exit_code)
    return emit_gc_array_name_section(output_base, position, source_base, helper_source_base, token_base, token_capacity, proc_exit_name, helper_name, parameter_name, array_name, byte_name, result_name)
}

try_emit_empty_module(module_node_count usize, import_count usize, output_base usize) -> bool, usize {
    if @not(@eq(module_node_count, 1)) return false, 0
    if @not(@eq(import_count, 0)) return false, 0
    return true, emit_empty_module(output_base)
}

count_module_functions(node_base usize, node_capacity usize, module_node_start usize, module_node_count usize) -> usize {
    function_count usize = 0
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_count = @add(function_count, 1)
        }
        node_index = @add(node_index, 1)
    }
    return function_count
}

find_start_function_node(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize) -> usize {
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_name usize = node_field_at(node_base, node_capacity, 1, node_index)
            if token_is_start(source_base, token_base, token_capacity, function_name) return node_index
        }
        node_index = @add(node_index, 1)
    }
    return 4294967295
}

find_imported_function_node(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, import_index usize) -> usize {
    importing_module usize = import_field_at(graph_base, 0, import_index)
    target_module usize = import_field_at(graph_base, 1, import_index)
    imported_name usize = import_field_at(graph_base, 3, import_index)
    target_node usize = module_field_at(graph_base, 6, target_module)
    target_end usize = @add(target_node, module_field_at(graph_base, 7, target_module))
    loop {
        if @ge(target_node, target_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, target_node), 3) {
            target_name usize = node_field_at(node_base, node_capacity, 1, target_node)
            if tokens_equal_across_modules(graph_base, token_base, token_capacity, importing_module, imported_name, target_module, target_name) return target_node
        }
        target_node = @add(target_node, 1)
    }
    return 4294967295
}

locate_gc_byte_array_imports(source_base usize, token_base usize, token_capacity usize, graph_base usize, import_count usize) -> usize, usize, i32, usize {
    proc_exit_import usize = 4294967295
    helper_import usize = 4294967295
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        if @eq(import_field_at(graph_base, 0, import_index), 0) {
            target_module usize = import_field_at(graph_base, 1, import_index)
            if @eq(target_module, 4294967295) {
                member_token usize = import_field_at(graph_base, 3, import_index)
                if token_is_proc_exit(source_base, token_base, token_capacity, member_token) {
                    proc_exit_import = import_index
                }
            } else {
                helper_import = import_index
            }
        }
        import_index = @add(import_index, 1)
    }
    if @eq(proc_exit_import, 4294967295) return proc_exit_import, helper_import, 0, 0
    if @eq(helper_import, 4294967295) return 0, 0, 4, 0

    proc_exit_name usize = import_field_at(graph_base, 2, proc_exit_import)
    member_token usize = import_field_at(graph_base, 3, proc_exit_import)
    if @not(token_is_proc_exit(source_base, token_base, token_capacity, member_token)) return 0, 0, 4, token_start_at(token_base, token_capacity, member_token)
    if @not(token_is_proc_exit_alias(source_base, token_base, token_capacity, proc_exit_name)) return 0, 0, 4, token_start_at(token_base, token_capacity, proc_exit_name)
    if @not(@eq(import_field_at(graph_base, 1, helper_import), 1)) return 0, 0, 4, 0
    return proc_exit_import, helper_import, 0, 0
}

parse_gc_byte_array_helper(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, helper_import usize) -> usize, usize, usize, i32, usize {
    helper_module usize = import_field_at(graph_base, 1, helper_import)
    helper_source_base usize = @add(graph_base, module_field_at(graph_base, 2, helper_module))
    helper_node_start usize = module_field_at(graph_base, 6, helper_module)
    helper_node_count usize = module_field_at(graph_base, 7, helper_module)
    helper_alias usize = import_field_at(graph_base, 2, helper_import)
    if @not(@eq(count_module_functions(node_base, node_capacity, helper_node_start, helper_node_count), 1)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_alias)

    helper_node usize = find_imported_function_node(graph_base, token_base, token_capacity, node_base, node_capacity, helper_import)
    if @eq(helper_node, 4294967295) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_alias)
    helper_name usize = node_field_at(node_base, node_capacity, 1, helper_node)
    parameter_name usize = 0
    helper_result_type usize = 0
    helper_body usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    parameter_name, helper_result_type, helper_body, diagnostic_code, diagnostic_offset = parse_scalar_helper_signature(helper_source_base, token_base, token_capacity, node_base, node_capacity, helper_node)
    if @not(@eq(diagnostic_code, 0)) return 0, 0, 0, diagnostic_code, @add(diagnostic_offset, module_field_at(graph_base, 2, helper_module))
    if @not(token_is_i32(helper_source_base, token_base, token_capacity, helper_result_type)) return 0, 0, 0, 4, @add(token_start_at(token_base, token_capacity, helper_result_type), module_field_at(graph_base, 2, helper_module))

    helper_has_local bool = false
    helper_local_name usize = 0
    helper_operation usize = 0
    helper_constant usize = 0
    helper_has_local, helper_local_name, helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_helper_body(helper_source_base, token_base, token_capacity, node_base, node_capacity, parameter_name, helper_body)
    if @not(@eq(diagnostic_code, 0)) return 0, 0, 0, diagnostic_code, @add(diagnostic_offset, module_field_at(graph_base, 2, helper_module))
    if @or(helper_has_local, @not(@eq(helper_operation, 1))) return 0, 0, 0, 4, @add(token_start_at(token_base, token_capacity, helper_name), module_field_at(graph_base, 2, helper_module))
    if @not(@eq(helper_constant, 1)) return 0, 0, 0, 4, @add(token_start_at(token_base, token_capacity, helper_name), module_field_at(graph_base, 2, helper_module))
    _ = helper_local_name
    return helper_name, parameter_name, helper_source_base, 0, 0
}

try_emit_gc_byte_array_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_base usize, graph_module_count usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize, output_capacity usize) -> bool, usize, i32, usize {
    if @not(@eq(graph_module_count, 2)) return false, 0, 0, 0
    if @not(@eq(import_count, 2)) return false, 0, 0, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, module_node_start), 1)) return true, 0, 4, 0

    proc_exit_import usize = 0
    helper_import usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    proc_exit_import, helper_import, diagnostic_code, diagnostic_offset = locate_gc_byte_array_imports(source_base, token_base, token_capacity, graph_base, import_count)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    if @eq(proc_exit_import, 4294967295) return false, 0, 0, 0
    if @eq(helper_import, 4294967295) return true, 0, 4, 0
    candidate_member usize = import_field_at(graph_base, 3, proc_exit_import)
    if @not(token_is_proc_exit(source_base, token_base, token_capacity, candidate_member)) return false, 0, 0, 0
    proc_exit_name usize = import_field_at(graph_base, 2, proc_exit_import)
    helper_alias usize = import_field_at(graph_base, 2, helper_import)
    if @not(@eq(count_module_functions(node_base, node_capacity, module_node_start, module_node_count), 1)) return true, 0, 4, token_start_at(token_base, token_capacity, helper_alias)

    start_node usize = find_start_function_node(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @eq(start_node, 4294967295) return true, 0, 4, 0

    helper_name usize = 0
    parameter_name usize = 0
    helper_source_base usize = 0
    helper_name, parameter_name, helper_source_base, diagnostic_code, diagnostic_offset = parse_gc_byte_array_helper(graph_base, token_base, token_capacity, node_base, node_capacity, helper_import)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    values_node usize = 0
    put_node usize = 0
    byte_node usize = 0
    result_node usize = 0
    if_node usize = 0
    values_node, put_node, byte_node, result_node, if_node, diagnostic_code, diagnostic_offset = collect_byte_array_smoke_statements(node_base, node_capacity, start_node, token_base, token_capacity)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    array_name usize = 0
    array_name, diagnostic_code, diagnostic_offset = parse_byte_array_local(source_base, token_base, token_capacity, node_base, node_capacity, values_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    put_value_token usize = 0
    put_value usize = 0
    put_value_token, put_value, diagnostic_code, diagnostic_offset = parse_byte_array_put(source_base, token_base, token_capacity, node_base, node_capacity, put_node, array_name)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    byte_name usize = 0
    get_index usize = 0
    byte_name, diagnostic_code, diagnostic_offset = parse_byte_array_get_local(source_base, token_base, token_capacity, node_base, node_capacity, byte_node, array_name)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    get_index = 0

    result_name usize = 0
    helper_argument usize = 0
    result_name, helper_argument, diagnostic_code, diagnostic_offset = parse_helper_call_local(source_base, token_base, token_capacity, node_base, node_capacity, result_node, helper_alias)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    condition_value usize = 0
    exit_code usize = 0
    condition_value, exit_code, diagnostic_code, diagnostic_offset = parse_proc_exit_if(source_base, token_base, token_capacity, node_base, node_capacity, if_node, result_name, proc_exit_name)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset

    required_capacity usize = gc_array_module_required_capacity(token_base, token_capacity, proc_exit_name, helper_name, parameter_name, array_name, byte_name, result_name)
    if @not(@le(required_capacity, output_capacity)) return true, 0, 3, 0
    output_length usize = emit_gc_byte_array_module(output_base, source_base, helper_source_base, token_base, token_capacity, proc_exit_name, helper_name, parameter_name, array_name, byte_name, result_name, put_value, get_index, helper_argument, condition_value, exit_code)
    _ = put_value_token
    return true, output_length, 0, 0
}

try_emit_proc_exit_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_base usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize) -> bool, usize, i32, usize {
    if @not(@and(@eq(module_node_count, 5), @eq(import_count, 1))) return false, 0, 0, 0

    root_node usize = module_node_start
    import_node usize = node_field_at(node_base, node_capacity, 3, root_node)
    start_node usize = node_field_at(node_base, node_capacity, 4, import_node)
    alias_token usize = import_field_at(graph_base, 2, 0)
    member_token usize = import_field_at(graph_base, 3, 0)
    if @not(@eq(import_field_at(graph_base, 0, 0), 0)) return true, 0, 4, 0
    if @not(@eq(import_field_at(graph_base, 1, 0), 4294967295)) return true, 0, 4, 0
    if @not(token_is_proc_exit(source_base, token_base, token_capacity, member_token)) return true, 0, 4, token_start_at(token_base, token_capacity, member_token)
    if @not(token_is_proc_exit_alias(source_base, token_base, token_capacity, alias_token)) return true, 0, 4, token_start_at(token_base, token_capacity, alias_token)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, import_node), 2)) return true, 0, 4, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 1, import_node), alias_token)) return true, 0, 4, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_node), 3)) return true, 0, 4, 0

    start_name usize = node_field_at(node_base, node_capacity, 1, start_node)
    if @not(token_is_start(source_base, token_base, token_capacity, start_name)) return true, 0, 4, token_start_at(token_base, token_capacity, start_name)
    start_body usize = node_field_at(node_base, node_capacity, 3, start_node)
    call_node usize = node_field_at(node_base, node_capacity, 3, start_body)
    call_first usize = node_field_at(node_base, node_capacity, 1, call_node)
    call_count usize = node_field_at(node_base, node_capacity, 2, call_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_body), 13)) return true, 0, 4, token_start_at(token_base, token_capacity, start_name)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, call_node), 12)) return true, 0, 4, token_start_at(token_base, token_capacity, start_name)
    if @not(@eq(call_count, 4)) return true, 0, 4, token_start_at(token_base, token_capacity, call_first)
    if @not(token_is_proc_exit_alias(source_base, token_base, token_capacity, call_first)) return true, 0, 4, token_start_at(token_base, token_capacity, call_first)
    if @not(@eq(token_kind_at(token_base, @add(call_first, 1)), 40)) return true, 0, 4, token_start_at(token_base, token_capacity, call_first)
    if @not(token_is_zero(source_base, token_base, token_capacity, @add(call_first, 2))) return true, 0, 4, token_start_at(token_base, token_capacity, @add(call_first, 2))
    if @not(@eq(token_kind_at(token_base, @add(call_first, 3)), 41)) return true, 0, 4, token_start_at(token_base, token_capacity, call_first)

    return true, emit_proc_exit_start_module(output_base), 0, 0
}

try_emit_empty_start_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_module_count usize, module_node_start usize, module_node_count usize, output_base usize) -> bool, usize, i32, usize {
    if @not(@eq(graph_module_count, 1)) return false, 0, 0, 0
    if @not(@eq(module_node_count, 3)) return false, 0, 0, 0

    root_node usize = module_node_start
    function_node usize = node_field_at(node_base, node_capacity, 3, root_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, root_node), 1)) return true, 0, 4, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, function_node), 3)) return true, 0, 4, 0

    function_token usize = node_field_at(node_base, node_capacity, 1, function_node)
    if @not(token_is_start(source_base, token_base, token_capacity, function_token)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)
    if @not(@eq(token_kind_at(token_base, @add(function_token, 1)), 40)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)
    if @not(@eq(token_kind_at(token_base, @add(function_token, 2)), 41)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)
    if @not(@eq(token_kind_at(token_base, @add(function_token, 3)), 123)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)

    function_body usize = node_field_at(node_base, node_capacity, 3, function_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, function_body), 13)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)
    if @not(@eq(node_field_at(node_base, node_capacity, 3, function_body), 4294967295)) return true, 0, 4, token_start_at(token_base, token_capacity, function_token)

    return true, emit_empty_start_module(output_base), 0, 0
}

find_two_function_nodes(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize) -> usize, usize, i32, usize {
    start_node usize = 4294967295
    helper_node usize = 4294967295
    function_count usize = 0
    function_scan usize = module_node_start
    function_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(function_scan, function_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, function_scan), 3) {
            function_token usize = node_field_at(node_base, node_capacity, 1, function_scan)
            if token_is_start(source_base, token_base, token_capacity, function_token) {
                start_node = function_scan
            } else if @eq(helper_node, 4294967295) {
                helper_node = function_scan
            } else {
                return start_node, helper_node, 4, token_start_at(token_base, token_capacity, function_token)
            }
            function_count = @add(function_count, 1)
        }
        function_scan = @add(function_scan, 1)
    }
    if @not(@eq(function_count, 2)) return start_node, helper_node, 4, 0
    if @eq(start_node, 4294967295) return start_node, helper_node, 4, 0
    if @eq(helper_node, 4294967295) return start_node, helper_node, 4, 0
    return start_node, helper_node, 0, 0
}

parse_scalar_expression(source_base usize, token_base usize, token_capacity usize, expression_first usize, parameter_name usize) -> usize, usize, i32, usize {
    if @not(@eq(token_kind_at(token_base, expression_first), 64)) return 0, 0, 4, token_start_at(token_base, token_capacity, expression_first)

    operation_token usize = @add(expression_first, 1)
    operation usize = 0
    if token_is_add(source_base, token_base, token_capacity, operation_token) {
        operation = 1
    } else if token_is_eq(source_base, token_base, token_capacity, operation_token) {
        operation = 2
    } else {
        return 0, 0, 4, token_start_at(token_base, token_capacity, operation_token)
    }

    open_token usize = @add(expression_first, 2)
    value_token usize = @add(expression_first, 3)
    comma_token usize = @add(expression_first, 4)
    constant_token usize = @add(expression_first, 5)
    close_token usize = @add(expression_first, 6)
    if @not(@eq(token_kind_at(token_base, open_token), 40)) return 0, 0, 4, token_start_at(token_base, token_capacity, open_token)
    if @not(same_token_text(source_base, token_base, token_capacity, parameter_name, value_token)) return 0, 0, 4, token_start_at(token_base, token_capacity, value_token)
    if @not(@eq(token_kind_at(token_base, comma_token), 44)) return 0, 0, 4, token_start_at(token_base, token_capacity, comma_token)

    constant usize = 0
    if @eq(operation, 1) {
        if @not(token_is_one(source_base, token_base, token_capacity, constant_token)) return 0, 0, 4, token_start_at(token_base, token_capacity, constant_token)
        constant = 1
    } else {
        if @not(@eq(small_decimal_value(source_base, token_base, token_capacity, constant_token), 42)) return 0, 0, 4, token_start_at(token_base, token_capacity, constant_token)
        constant = 42
    }
    if @not(@eq(token_kind_at(token_base, close_token), 41)) return 0, 0, 4, token_start_at(token_base, token_capacity, close_token)
    return operation, constant, 0, 0
}

parse_scalar_helper_signature(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, helper_node usize) -> usize, usize, usize, i32, usize {
    helper_name usize = node_field_at(node_base, node_capacity, 1, helper_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, helper_node), 3)) return 0, 0, 0, 4, 0
    if @not(@eq(token_kind_at(token_base, @add(helper_name, 1)), 40)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)

    parameter_node usize = node_field_at(node_base, node_capacity, 3, helper_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, parameter_node), 4)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)
    parameter_name usize = node_field_at(node_base, node_capacity, 1, parameter_node)
    if @not(token_is_i32(source_base, token_base, token_capacity, @add(parameter_name, 1))) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(parameter_name, 1))

    result_node usize = node_field_at(node_base, node_capacity, 4, parameter_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, result_node), 5)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)
    if @not(@eq(token_kind_at(token_base, @add(helper_name, 5)), 45)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)
    if @not(@eq(token_kind_at(token_base, @add(helper_name, 6)), 62)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)

    result_type_token usize = node_field_at(node_base, node_capacity, 1, result_node)
    if @not(@or(token_is_i32(source_base, token_base, token_capacity, result_type_token), token_is_bool(source_base, token_base, token_capacity, result_type_token))) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, result_type_token)
    body_node usize = node_field_at(node_base, node_capacity, 4, result_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, body_node), 13)) return 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_name)
    return parameter_name, result_type_token, body_node, 0, 0
}

parse_scalar_helper_body(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, parameter_name usize, body_node usize) -> bool, usize, usize, usize, i32, usize {
    helper_statement usize = node_field_at(node_base, node_capacity, 3, body_node)
    helper_has_local bool = @eq(node_field_at(node_base, node_capacity, 0, helper_statement), 6)
    helper_local_name usize = 0
    helper_operation usize = 0
    helper_constant usize = 0
    return_node usize = helper_statement
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0

    if helper_has_local {
        helper_local_name = node_field_at(node_base, node_capacity, 1, helper_statement)
        local_token_count usize = node_field_at(node_base, node_capacity, 2, helper_statement)
        if @not(@eq(local_token_count, 10)) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_local_name)
        if @not(@eq(token_kind_at(token_base, @add(helper_local_name, 2)), 61)) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, helper_local_name)

        expression_first usize = @add(helper_local_name, 3)
        helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_expression(source_base, token_base, token_capacity, expression_first, parameter_name)
        if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, diagnostic_code, diagnostic_offset
        return_node = node_field_at(node_base, node_capacity, 4, helper_statement)
    }

    if @not(@eq(node_field_at(node_base, node_capacity, 0, return_node), 11)) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, return_node))
    return_first usize = node_field_at(node_base, node_capacity, 1, return_node)
    return_count usize = node_field_at(node_base, node_capacity, 2, return_node)
    if helper_has_local {
        if @not(@eq(return_count, 2)) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, return_first)
        if @not(same_token_text(source_base, token_base, token_capacity, helper_local_name, @add(return_first, 1))) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(return_first, 1))
        return true, helper_local_name, helper_operation, helper_constant, 0, 0
    }

    if @eq(return_count, 2) {
        if @not(same_token_text(source_base, token_base, token_capacity, parameter_name, @add(return_first, 1))) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, @add(return_first, 1))
        return false, 0, 0, 0, 0, 0
    }
    if @not(@eq(return_count, 8)) return false, 0, 0, 0, 4, token_start_at(token_base, token_capacity, return_first)

    expression_first usize = @add(return_first, 1)
    helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_expression(source_base, token_base, token_capacity, expression_first, parameter_name)
    if @not(@eq(diagnostic_code, 0)) return false, 0, 0, 0, diagnostic_code, diagnostic_offset
    return false, 0, helper_operation, helper_constant, 0, 0
}

start_local_info(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, start_node usize) -> usize, usize, i32, usize {
    start_body usize = node_field_at(node_base, node_capacity, 3, start_node)
    statement usize = node_field_at(node_base, node_capacity, 3, start_body)
    local_count usize = 0
    loop {
        if @not(@eq(node_field_at(node_base, node_capacity, 0, statement), 6)) break
        local_first usize = node_field_at(node_base, node_capacity, 1, statement)
        local_token_count usize = node_field_at(node_base, node_capacity, 2, statement)
        if @not(@eq(local_token_count, 4)) return 0, 0, 4, token_start_at(token_base, token_capacity, local_first)
        local_type usize = @add(local_first, 1)
        type_is_supported bool = @or(token_is_i32(source_base, token_base, token_capacity, local_type), @or(token_is_usize(source_base, token_base, token_capacity, local_type), token_is_bool(source_base, token_base, token_capacity, local_type)))
        if @not(type_is_supported) return 0, 0, 4, token_start_at(token_base, token_capacity, local_type)
        if @not(@eq(token_kind_at(token_base, @add(local_first, 2)), 61)) return 0, 0, 4, token_start_at(token_base, token_capacity, @add(local_first, 2))
        initializer usize = @add(local_first, 3)
        if @not(@or(token_is_zero(source_base, token_base, token_capacity, initializer), token_is_false(source_base, token_base, token_capacity, initializer))) return 0, 0, 4, token_start_at(token_base, token_capacity, initializer)
        local_count = @add(local_count, 1)
        if @ge(local_count, 128) return 0, 0, 4, token_start_at(token_base, token_capacity, local_first)
        statement = node_field_at(node_base, node_capacity, 4, statement)
        if @eq(statement, 4294967295) break
    }
    return local_count, statement, 0, 0
}

parse_scalar_start_call(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, start_node usize) -> usize, usize, bool, i32, usize {
    start_name usize = node_field_at(node_base, node_capacity, 1, start_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_node), 3)) return 0, 0, false, 4, 0
    if @not(token_is_start(source_base, token_base, token_capacity, start_name)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)
    if @not(@eq(token_kind_at(token_base, @add(start_name, 1)), 40)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)
    if @not(@eq(token_kind_at(token_base, @add(start_name, 2)), 41)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)
    if @not(@eq(token_kind_at(token_base, @add(start_name, 3)), 123)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)

    start_body usize = node_field_at(node_base, node_capacity, 3, start_node)
    if @not(@eq(node_field_at(node_base, node_capacity, 0, start_body), 13)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)
    local_count usize = 0
    start_statement usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    local_count, start_statement, diagnostic_code, diagnostic_offset = start_local_info(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return 0, 0, false, diagnostic_code, diagnostic_offset
    if @eq(start_statement, 4294967295) return 0, 0, false, 4, token_start_at(token_base, token_capacity, start_name)
    statement_kind usize = node_field_at(node_base, node_capacity, 0, start_statement)
    statement_first usize = node_field_at(node_base, node_capacity, 1, start_statement)
    statement_count usize = node_field_at(node_base, node_capacity, 2, start_statement)
    start_if bool = @eq(statement_kind, 8)
    call_first usize = statement_first

    if @eq(statement_kind, 7) {
        if @not(@eq(statement_count, 7)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        if @not(@eq(token_kind_at(token_base, @add(statement_first, 1)), 44)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, @add(statement_first, 1))
        if @not(@eq(token_kind_at(token_base, @add(statement_first, 3)), 61)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, @add(statement_first, 3))
        call_first = @add(statement_first, 4)
        if @not(@eq(token_kind_at(token_base, @add(call_first, 1)), 40)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, call_first)
        if @not(@eq(token_kind_at(token_base, @add(call_first, 2)), 41)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, @add(call_first, 2))
        if @not(@ge(local_count, 2)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        first_local_node usize = node_field_at(node_base, node_capacity, 3, start_body)
        second_local_node usize = node_field_at(node_base, node_capacity, 4, first_local_node)
        first_local_name usize = node_field_at(node_base, node_capacity, 1, first_local_node)
        second_local_name usize = node_field_at(node_base, node_capacity, 1, second_local_node)
        if @not(same_token_text(source_base, token_base, token_capacity, first_local_name, statement_first)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        if @not(same_token_text(source_base, token_base, token_capacity, second_local_name, @add(statement_first, 2))) return 0, 0, false, 4, token_start_at(token_base, token_capacity, @add(statement_first, 2))
        return call_first, 4294967295, false, 0, 0
    }

    if start_if {
        if @not(@eq(statement_count, 5)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        branch_node usize = node_field_at(node_base, node_capacity, 3, start_statement)
        if @not(@eq(node_field_at(node_base, node_capacity, 0, branch_node), 13)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        if @not(@eq(node_field_at(node_base, node_capacity, 3, branch_node), 4294967295)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        call_first = @add(call_first, 1)
    } else {
        if @not(@eq(statement_kind, 12)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
        if @not(@eq(statement_count, 4)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, statement_first)
    }

    if @not(@eq(token_kind_at(token_base, @add(call_first, 1)), 40)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, call_first)
    if @not(@eq(token_kind_at(token_base, @add(call_first, 3)), 41)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, call_first)

    argument_token usize = @add(call_first, 2)
    if @not(@eq(token_kind_at(token_base, argument_token), 2)) return 0, 0, false, 4, token_start_at(token_base, token_capacity, argument_token)
    argument_length usize = token_length_at(token_base, token_capacity, argument_token)
    if @not(@or(@eq(argument_length, 1), @eq(argument_length, 2))) return 0, 0, false, 4, token_start_at(token_base, token_capacity, argument_token)
    argument_value usize = small_decimal_value(source_base, token_base, token_capacity, argument_token)
    _ = local_count
    return call_first, argument_value, start_if, 0, 0
}

find_module_function_by_name(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, requested_name usize) -> usize {
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
            function_name usize = node_field_at(node_base, node_capacity, 1, node_index)
            if same_token_text(source_base, token_base, token_capacity, requested_name, function_name) return node_index
        }
        node_index = @add(node_index, 1)
    }
    return 4294967295
}

count_graph_functions(graph_base usize, node_base usize, node_capacity usize, module_count usize) -> usize {
    function_count usize = 0
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        module_function_count usize = count_module_functions(node_base, node_capacity, module_node_start, module_node_count)
        function_count = @add(function_count, module_function_count)
        module_index = @add(module_index, 1)
    }
    return function_count
}

function_index_for_graph_node(graph_base usize, node_base usize, node_capacity usize, module_count usize, target_module usize, target_node usize) -> usize {
    function_index usize = 0
    module_index usize = 0
    loop {
        if @ge(module_index, module_count) break
        module_node_start usize = module_field_at(graph_base, 6, module_index)
        module_node_count usize = module_field_at(graph_base, 7, module_index)
        node_index usize = module_node_start
        node_end usize = @add(module_node_start, module_node_count)
        loop {
            if @ge(node_index, node_end) break
            if @and(@eq(module_index, target_module), @eq(node_index, target_node)) return function_index
            if @eq(node_field_at(node_base, node_capacity, 0, node_index), 3) {
                function_index = @add(function_index, 1)
            }
            node_index = @add(node_index, 1)
        }
        module_index = @add(module_index, 1)
    }
    return 4294967295
}

find_local_import_for_alias(source_base usize, token_base usize, token_capacity usize, graph_base usize, import_count usize, source_module usize, alias_name usize) -> usize {
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        if @eq(import_field_at(graph_base, 0, import_index), source_module) {
            if @not(@eq(import_field_at(graph_base, 1, import_index), 4294967295)) {
                imported_alias usize = import_field_at(graph_base, 2, import_index)
                if same_token_text(source_base, token_base, token_capacity, imported_alias, alias_name) return import_index
            }
        }
        import_index = @add(import_index, 1)
    }
    return 4294967295
}

validate_scalar_helper_function(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, helper_node usize) -> usize, i32, usize {
    parameter_name usize = 0
    result_type_token usize = 0
    helper_body usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    parameter_name, result_type_token, helper_body, diagnostic_code, diagnostic_offset = parse_scalar_helper_signature(source_base, token_base, token_capacity, node_base, node_capacity, helper_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    if @not(@or(token_is_i32(source_base, token_base, token_capacity, result_type_token), token_is_bool(source_base, token_base, token_capacity, result_type_token))) return 0, 4, token_start_at(token_base, token_capacity, result_type_token)

    helper_has_local bool = false
    helper_local_name usize = 0
    helper_operation usize = 0
    helper_constant usize = 0
    helper_has_local, helper_local_name, helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_helper_body(source_base, token_base, token_capacity, node_base, node_capacity, parameter_name, helper_body)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    _ = helper_local_name
    body_length usize = scalar_helper_body_length(helper_operation, helper_constant, helper_has_local)
    return body_length, 0, 0
}

scalar_i32_sleb_length(value usize) -> usize {
    byte_count usize = 1
    remaining usize = value
    loop {
        if @not(@ge(remaining, 64)) break
        remaining = @div(remaining, 128)
        byte_count = @add(byte_count, 1)
    }
    return byte_count
}

scalar_helper_body_length(helper_operation usize, helper_constant usize, helper_has_local bool) -> usize {
    body_length usize = 5
    if helper_has_local {
        body_length = @add(body_length, 3)
    } else {
        body_length = @add(body_length, 1)
    }
    body_length = @add(body_length, 2)
    if @not(@eq(helper_operation, 0)) {
        constant_length usize = scalar_i32_sleb_length(helper_constant)
        operation_length usize = @add(2, constant_length)
        body_length = @add(body_length, operation_length)
    }
    if helper_has_local {
        body_length = @add(body_length, 4)
    }
    body_length = @add(body_length, 2)
    return body_length
}

scalar_start_body_length(call_argument usize, call_function_index usize, start_if bool, start_local_count usize) -> usize {
    body_length usize = 5
    if @ge(start_local_count, 1) {
        body_length = @add(body_length, @add(2, @mul(start_local_count, 4)))
    }
    body_length = @add(body_length, 1)
    if @eq(call_argument, 4294967295) {
        call_index_length usize = uleb_byte_count(call_function_index)
        body_length = @add(body_length, @add(1, call_index_length))
        body_length = @add(body_length, 4)
        return @add(body_length, 1)
    }
    argument_length usize = scalar_i32_sleb_length(call_argument)
    argument_expression_length usize = @add(1, argument_length)
    body_length = @add(body_length, argument_expression_length)
    call_index_length usize = uleb_byte_count(call_function_index)
    call_expression_length usize = @add(1, call_index_length)
    body_length = @add(body_length, call_expression_length)
    if start_if {
        body_length = @add(body_length, 3)
    } else {
        body_length = @add(body_length, 1)
    }
    return @add(body_length, 1)
}

scalar_multi_function_required_capacity(function_count usize, start_function_index usize, body_bytes usize) -> usize {
    required_capacity usize = 68
    function_count_length usize = uleb_byte_count(function_count)
    function_section_count_length usize = @mul(2, function_count_length)
    required_capacity = @add(required_capacity, function_section_count_length)
    required_capacity = @add(required_capacity, function_count)
    start_index_length usize = uleb_byte_count(start_function_index)
    required_capacity = @add(required_capacity, start_index_length)
    return @add(required_capacity, body_bytes)
}

scalar_core_import_required_capacity(helper_body_bytes usize) -> usize {
    fixed_section_bytes usize = 154
    start_body_bytes usize = 11
    return @add(fixed_section_bytes, @add(start_body_bytes, helper_body_bytes))
}

scalar_multi_parameter_type_extra_bytes(max_parameter_count usize) -> usize {
    type_count usize = 2
    if @ge(max_parameter_count, 2) {
        type_count = @add(max_parameter_count, 1)
    }
    extra_bytes usize = @sub(uleb_byte_count(type_count), uleb_byte_count(2))
    parameter_count usize = 2
    loop {
        if @not(@le(parameter_count, max_parameter_count)) break
        extra_bytes = @add(extra_bytes, @add(parameter_count, 4))
        parameter_count = @add(parameter_count, 1)
    }
    return extra_bytes
}

scalar_multi_result_type_extra_bytes(max_parameter_count usize, multi_result_parameter_count usize) -> usize {
    type_count usize = 2
    if @ge(max_parameter_count, 2) {
        type_count = @add(max_parameter_count, 1)
    }
    type_count_length usize = uleb_byte_count(type_count)
    result_type_count_length usize = uleb_byte_count(@add(type_count, 1))
    base_result_type_bytes usize = @add(5, multi_result_parameter_count)
    prefix_size_delta usize = @sub(result_type_count_length, type_count_length)
    return @add(base_result_type_bytes, prefix_size_delta)
}

try_emit_scalar_core_import_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_base usize, graph_module_count usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize, output_capacity usize) -> bool, usize, i32, usize {
    if @not(@eq(graph_module_count, 1)) return false, 0, 0, 0
    if @not(@eq(import_count, 2)) return false, 0, 0, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, module_node_start), 1)) return true, 0, 4, 0
    if @not(@eq(count_module_functions(node_base, node_capacity, module_node_start, module_node_count), 3)) return false, 0, 0, 0

    fd_close_import usize = 4294967295
    proc_exit_import usize = 4294967295
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        if @not(@eq(import_field_at(graph_base, 0, import_index), 0)) return true, 0, 4, 0
        if @not(@eq(import_field_at(graph_base, 1, import_index), 4294967295)) return true, 0, 4, 0
        member_token usize = import_field_at(graph_base, 3, import_index)
        if token_is_fd_close(source_base, token_base, token_capacity, member_token) {
            fd_close_import = import_index
        } else if token_is_proc_exit(source_base, token_base, token_capacity, member_token) {
            proc_exit_import = import_index
        } else {
            return true, 0, 4, token_start_at(token_base, token_capacity, member_token)
        }
        import_index = @add(import_index, 1)
    }
    if @or(@eq(fd_close_import, 4294967295), @eq(proc_exit_import, 4294967295)) return true, 0, 4, 0

    start_node usize = find_start_function_node(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @eq(start_node, 4294967295) return true, 0, 4, 0
    call_name usize = 0
    call_argument usize = 0
    start_if bool = false
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    call_name, call_argument, start_if, diagnostic_code, diagnostic_offset = parse_scalar_start_call(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    start_local_count usize = 0
    first_statement usize = 0
    start_local_count, first_statement, diagnostic_code, diagnostic_offset = start_local_info(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    _ = first_statement
    if @not(@eq(start_local_count, 0)) return true, 0, 4, 0
    proc_exit_alias usize = import_field_at(graph_base, 2, proc_exit_import)
    if @not(same_token_text(source_base, token_base, token_capacity, proc_exit_alias, call_name)) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    if @eq(start_if, true) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    if @not(@eq(call_argument, 0)) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)

    start_function_index usize = function_index_for_graph_node(graph_base, node_base, node_capacity, graph_module_count, 0, start_node)
    if @eq(start_function_index, 4294967295) return true, 0, 4, 0
    proc_exit_function_index usize = proc_exit_import

    helper_body_bytes usize = 0
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        if @and(@eq(node_field_at(node_base, node_capacity, 0, node_index), 3), @not(@eq(node_index, start_node))) {
            function_body_bytes usize = 0
            function_body_bytes, diagnostic_code, diagnostic_offset = validate_scalar_helper_function(source_base, token_base, token_capacity, node_base, node_capacity, node_index)
            if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
            helper_body_bytes = @add(helper_body_bytes, function_body_bytes)
        }
        node_index = @add(node_index, 1)
    }
    required_capacity usize = scalar_core_import_required_capacity(helper_body_bytes)
    if @not(@le(required_capacity, output_capacity)) return true, 0, 3, 0

    output_position usize = write_module_header(output_base)
    output_position = emit_scalar_core_import_type_section(output_base, output_position)
    output_position, diagnostic_code, diagnostic_offset = emit_scalar_core_import_section(output_base, output_position, graph_base, token_base, token_capacity, source_base, import_count)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    output_position = emit_scalar_core_import_function_section(output_base, output_position, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    output_position = emit_memory_section(output_base, output_position, 0)
    output_position = emit_memory_start_exports(output_base, output_position, @add(import_count, start_function_index))
    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_scalar_core_import_code_section(output_base, output_position, source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, start_node, proc_exit_function_index)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    if @not(@eq(output_length, required_capacity)) return true, 0, 4, 0
    _ = fd_close_import
    return true, output_length, 0, 0
}

try_emit_multi_parameter_scalar_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_base usize, graph_module_count usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize, output_capacity usize) -> bool, usize, i32, usize {
    if @not(@eq(graph_module_count, 1)) return false, 0, 0, 0
    if @not(@eq(import_count, 0)) return false, 0, 0, 0

    function_count usize = count_module_functions(node_base, node_capacity, module_node_start, module_node_count)
    if @not(@ge(function_count, 2)) return false, 0, 0, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, module_node_start), 1)) return true, 0, 4, 0

    start_node usize = find_start_function_node(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @eq(start_node, 4294967295) return true, 0, 4, 0
    max_parameter_count usize = 0
    is_helper_node bool = false
    function_parameter_total usize = 0
    node_index usize = module_node_start
    node_end usize = @add(module_node_start, module_node_count)
    loop {
        if @ge(node_index, node_end) break
        is_helper_node = @and(@eq(node_field_at(node_base, node_capacity, 0, node_index), 3), @not(@eq(node_index, start_node)))
        if is_helper_node {
            function_parameter_total = function_parameter_count(node_base, node_capacity, node_index)
            if @and(@ge(function_parameter_total, 2), @ge(function_parameter_total, max_parameter_count)) {
                max_parameter_count = function_parameter_total
            }
        }
        node_index = @add(node_index, 1)
    }
    if @not(@ge(max_parameter_count, 2)) return false, 0, 0, 0

    call_name usize = 0
    call_argument usize = 0
    start_if bool = false
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    call_name, call_argument, start_if, diagnostic_code, diagnostic_offset = parse_scalar_start_call(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    start_local_count usize = 0
    first_statement usize = 0
    start_local_count, first_statement, diagnostic_code, diagnostic_offset = start_local_info(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    _ = first_statement
    call_node usize = find_module_function_by_name(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, call_name)
    if @eq(call_node, 4294967295) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    if @eq(call_node, start_node) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)

    start_function_index usize = function_index_for_graph_node(graph_base, node_base, node_capacity, graph_module_count, 0, start_node)
    call_function_index usize = function_index_for_graph_node(graph_base, node_base, node_capacity, graph_module_count, 0, call_node)
    if @or(@eq(start_function_index, 4294967295), @eq(call_function_index, 4294967295)) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    call_result_count usize = function_result_count(node_base, node_capacity, call_node)
    if @eq(call_argument, 4294967295) {
        result_shape_supported bool = false
        result_type_offset usize = 0
        result_shape_supported, result_type_offset = function_two_result_i32_shape(source_base, token_base, token_capacity, node_base, node_capacity, call_node)
        if @not(result_shape_supported) return true, 0, 4, result_type_offset
    } else if @not(@eq(call_result_count, 1)) {
        return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    }

    body_bytes usize = scalar_start_body_length(call_argument, call_function_index, start_if, start_local_count)
    has_multi_result bool = false
    multi_result_parameter_count usize = 0
    has_void_two_parameter bool = false
    has_gc_array bool = false
    gc_string_local_count usize = 0
    gc_string_if_count usize = 0
    node_index = module_node_start
    loop {
        if @ge(node_index, node_end) break
        is_helper_node = @and(@eq(node_field_at(node_base, node_capacity, 0, node_index), 3), @not(@eq(node_index, start_node)))
        if is_helper_node {
            helper_body_bytes usize = 0
            parameter_count usize = function_parameter_count(node_base, node_capacity, node_index)
            result_count usize = function_result_count(node_base, node_capacity, node_index)
            if @ge(result_count, 2) {
                first_value usize = 0
                second_value usize = 0
                first_value, second_value, helper_body_bytes, diagnostic_code, diagnostic_offset = parse_two_constant_result_helper(source_base, token_base, token_capacity, node_base, node_capacity, node_index)
                _ = first_value
                _ = second_value
                if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
                helper_multi_result_parameter_count usize = function_parameter_count(node_base, node_capacity, node_index)
                if @and(has_multi_result, @not(@eq(multi_result_parameter_count, helper_multi_result_parameter_count))) return true, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_index))
                has_multi_result = true
                multi_result_parameter_count = helper_multi_result_parameter_count
            } else if @eq(result_count, 0) {
                if @not(@eq(parameter_count, 2)) return true, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_index))
                has_gc_local bool = false
                string_token usize = 0
                decoded_length usize = 0
                scalar_local_count usize = 0
                has_gc_local, string_token, decoded_length, scalar_local_count, helper_body_bytes, diagnostic_code, diagnostic_offset = parse_gc_string_local_body(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, node_index)
                if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
                if @eq(has_gc_local, true) {
                    has_gc_array = true
                    gc_string_local_count = @add(gc_string_local_count, 1)
                    gc_string_if_count = @add(gc_string_if_count, @rem(@div(string_token, 16777216), 128))
                }
                _ = scalar_local_count
                has_void_two_parameter = true
            } else if @ge(parameter_count, 2) {
                ignored_parameter_index usize = 0
                ignored_parameter_index, helper_body_bytes, diagnostic_code, diagnostic_offset = parse_multi_parameter_return_helper(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, node_index)
                _ = ignored_parameter_index
            } else if @eq(parameter_count, 1) {
                helper_body_bytes, diagnostic_code, diagnostic_offset = validate_scalar_helper_function(source_base, token_base, token_capacity, node_base, node_capacity, node_index)
            } else {
                return true, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_index))
            }
            if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
            body_bytes = @add(body_bytes, helper_body_bytes)
        }
        node_index = @add(node_index, 1)
    }

    type_bytes usize = scalar_multi_parameter_type_extra_bytes(max_parameter_count)
    if has_multi_result {
        type_bytes = @add(type_bytes, scalar_multi_result_type_extra_bytes(max_parameter_count, multi_result_parameter_count))
    }
    if has_void_two_parameter {
        type_count usize = 2
        if @ge(max_parameter_count, 2) {
            type_count = @add(max_parameter_count, 1)
        }
        if has_multi_result {
            type_count = @add(type_count, 1)
        }
        type_bytes = @add(type_bytes, @add(5, @sub(uleb_byte_count(@add(type_count, 1)), uleb_byte_count(type_count))))
    }
    if has_gc_array {
        gc_array_type_index usize = @add(max_parameter_count, 1)
        if has_multi_result {
            gc_array_type_index = @add(gc_array_type_index, 1)
        }
        if has_void_two_parameter {
            gc_array_type_index = @add(gc_array_type_index, 1)
        }
        type_bytes = @add(type_bytes, @add(3, @sub(uleb_byte_count(@add(gc_array_type_index, 1)), uleb_byte_count(gc_array_type_index))))
        local_type_index_extra_bytes usize = @sub(uleb_byte_count(gc_array_type_index), 1)
        gc_type_index_extra_count usize = @add(@mul(gc_string_local_count, 2), gc_string_if_count)
        body_bytes = @add(body_bytes, @mul(gc_type_index_extra_count, local_type_index_extra_bytes))
    }
    required_capacity usize = @add(scalar_multi_function_required_capacity(function_count, start_function_index, body_bytes), type_bytes)
    if @not(@le(required_capacity, output_capacity)) return true, 0, 3, 0
    output_length usize = 0
    output_length, diagnostic_code, diagnostic_offset = emit_scalar_multi_function_module(output_base, graph_base, token_base, token_capacity, node_base, node_capacity, graph_module_count, start_node, start_function_index, call_argument, call_function_index, start_if, max_parameter_count, multi_result_parameter_count, 0, 0, 0, 0, 0, has_multi_result, has_void_two_parameter, has_gc_array)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    if @not(@eq(output_length, required_capacity)) return true, 0, 4, 0
    return true, output_length, 0, 0
}

try_emit_scalar_multi_function_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, graph_base usize, graph_module_count usize, module_node_start usize, module_node_count usize, import_count usize, output_base usize, output_capacity usize) -> bool, usize, i32, usize {
    if @not(@ge(graph_module_count, 1)) return false, 0, 0, 0
    if @not(@eq(node_field_at(node_base, node_capacity, 0, module_node_start), 1)) return true, 0, 4, 0
    function_count usize = count_graph_functions(graph_base, node_base, node_capacity, graph_module_count)
    if @not(@ge(function_count, 3)) return false, 0, 0, 0

    core_import_count usize = 0
    fd_close_import_count usize = 0
    proc_exit_import_count usize = 0
    args_sizes_get_import_count usize = 0
    args_get_import_count usize = 0
    fd_read_import_count usize = 0
    fd_write_import_count usize = 0
    path_open_import_count usize = 0
    import_index usize = 0
    loop {
        if @ge(import_index, import_count) break
        if @eq(import_field_at(graph_base, 1, import_index), 4294967295) {
            import_source_module usize = import_field_at(graph_base, 0, import_index)
            import_source_base usize = @add(graph_base, module_field_at(graph_base, 2, import_source_module))
            member_token usize = import_field_at(graph_base, 3, import_index)
            if token_is_fd_close(import_source_base, token_base, token_capacity, member_token) {
                fd_close_import_count = @add(fd_close_import_count, 1)
            } else if token_is_proc_exit(import_source_base, token_base, token_capacity, member_token) {
                proc_exit_import_count = @add(proc_exit_import_count, 1)
            } else if token_is_args_sizes_get(import_source_base, token_base, token_capacity, member_token) {
                args_sizes_get_import_count = @add(args_sizes_get_import_count, 1)
            } else if token_is_args_get(import_source_base, token_base, token_capacity, member_token) {
                args_get_import_count = @add(args_get_import_count, 1)
            } else if token_is_fd_read(import_source_base, token_base, token_capacity, member_token) {
                fd_read_import_count = @add(fd_read_import_count, 1)
            } else if token_is_fd_write(import_source_base, token_base, token_capacity, member_token) {
                fd_write_import_count = @add(fd_write_import_count, 1)
            } else if token_is_path_open(import_source_base, token_base, token_capacity, member_token) {
                path_open_import_count = @add(path_open_import_count, 1)
            } else {
                return false, 0, 0, 0
            }
            core_import_count = @add(core_import_count, 1)
        }
        import_index = @add(import_index, 1)
    }
    if @and(@not(@eq(core_import_count, 0)), @not(@eq(fd_close_import_count, 1))) return false, 0, 0, 0
    args_import_count usize = @add(args_sizes_get_import_count, args_get_import_count)
    fd_io_import_count usize = @add(fd_read_import_count, fd_write_import_count)

    start_node usize = find_start_function_node(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @eq(start_node, 4294967295) return true, 0, 4, 0
    call_name usize = 0
    call_argument usize = 0
    start_if bool = false
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    call_name, call_argument, start_if, diagnostic_code, diagnostic_offset = parse_scalar_start_call(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    start_local_count usize = 0
    first_statement usize = 0
    start_local_count, first_statement, diagnostic_code, diagnostic_offset = start_local_info(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    _ = first_statement

    call_module usize = 0
    call_node usize = find_module_function_by_name(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, call_name)
    if @eq(call_node, 4294967295) {
        call_import usize = find_local_import_for_alias(source_base, token_base, token_capacity, graph_base, import_count, 0, call_name)
        if @eq(call_import, 4294967295) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
        call_module = import_field_at(graph_base, 1, call_import)
        call_node = find_imported_function_node(graph_base, token_base, token_capacity, node_base, node_capacity, call_import)
    }
    if @or(@eq(call_node, 4294967295), @and(@eq(call_module, 0), @eq(call_node, start_node))) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    start_function_index usize = function_index_for_graph_node(graph_base, node_base, node_capacity, graph_module_count, 0, start_node)
    call_function_index usize = function_index_for_graph_node(graph_base, node_base, node_capacity, graph_module_count, call_module, call_node)
    if @or(@eq(start_function_index, 4294967295), @eq(call_function_index, 4294967295)) return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    call_source_base usize = @add(graph_base, module_field_at(graph_base, 2, call_module))
    call_result_count usize = function_result_count(node_base, node_capacity, call_node)
    if @eq(call_argument, 4294967295) {
        result_shape_supported bool = false
        result_type_offset usize = 0
        result_shape_supported, result_type_offset = function_two_result_i32_shape(call_source_base, token_base, token_capacity, node_base, node_capacity, call_node)
        if @not(result_shape_supported) return true, 0, 4, result_type_offset
    } else if @not(@eq(call_result_count, 1)) {
        return true, 0, 4, token_start_at(token_base, token_capacity, call_name)
    }

    body_bytes usize = scalar_start_body_length(call_argument, call_function_index, start_if, start_local_count)
    has_multi_result bool = false
    multi_result_parameter_count usize = 0
    has_void_two_parameter bool = false
    has_gc_array bool = false
    gc_string_local_count usize = 0
    gc_string_if_count usize = 0
    module_index usize = 0
    loop {
        if @ge(module_index, graph_module_count) break
        helper_source_base usize = @add(graph_base, module_field_at(graph_base, 2, module_index))
        helper_node_start usize = module_field_at(graph_base, 6, module_index)
        helper_node_count usize = module_field_at(graph_base, 7, module_index)
        node_index usize = helper_node_start
        node_end usize = @add(helper_node_start, helper_node_count)
        loop {
            if @ge(node_index, node_end) break
            is_start_node bool = @and(@eq(module_index, 0), @eq(node_index, start_node))
            if @and(@eq(node_field_at(node_base, node_capacity, 0, node_index), 3), @not(is_start_node)) {
                helper_body_bytes usize = 0
                result_count usize = function_result_count(node_base, node_capacity, node_index)
                if @ge(result_count, 2) {
                    first_value usize = 0
                    second_value usize = 0
                    first_value, second_value, helper_body_bytes, diagnostic_code, diagnostic_offset = parse_two_constant_result_helper(helper_source_base, token_base, token_capacity, node_base, node_capacity, node_index)
                    _ = first_value
                    _ = second_value
                    helper_multi_result_parameter_count usize = function_parameter_count(node_base, node_capacity, node_index)
                    if @and(has_multi_result, @not(@eq(multi_result_parameter_count, helper_multi_result_parameter_count))) return true, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_index))
                    has_multi_result = true
                    multi_result_parameter_count = helper_multi_result_parameter_count
                } else if @eq(result_count, 0) {
                    if @not(@eq(function_parameter_count(node_base, node_capacity, node_index), 2)) return true, 0, 4, token_start_at(token_base, token_capacity, node_field_at(node_base, node_capacity, 1, node_index))
                    has_gc_local bool = false
                    string_token usize = 0
                    decoded_length usize = 0
                    scalar_local_count usize = 0
                    has_gc_local, string_token, decoded_length, scalar_local_count, helper_body_bytes, diagnostic_code, diagnostic_offset = parse_gc_string_local_body(helper_source_base, token_base, token_capacity, node_base, node_capacity, helper_node_start, helper_node_count, node_index)
                    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
                    string_local usize = 0
                    if @eq(has_gc_local, true) {
                        has_gc_array = true
                        gc_string_local_count = @add(gc_string_local_count, 1)
                    }
                    _ = scalar_local_count
                    gc_string_if_count = @add(gc_string_if_count, @rem(@div(string_token, 16777216), 128))
                    has_void_two_parameter = true
                } else {
                    helper_body_bytes, diagnostic_code, diagnostic_offset = validate_scalar_helper_function(helper_source_base, token_base, token_capacity, node_base, node_capacity, node_index)
                }
                if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
                body_bytes = @add(body_bytes, helper_body_bytes)
            }
            node_index = @add(node_index, 1)
        }
        module_index = @add(module_index, 1)
    }

    required_capacity usize = scalar_multi_function_required_capacity(function_count, start_function_index, body_bytes)
    if @ge(fd_close_import_count, 1) {
        required_capacity = @add(required_capacity, 41)
    }
    if @ge(proc_exit_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(proc_exit_import_count, 35))
        required_capacity = @add(required_capacity, 4)
    }
    if @ge(args_sizes_get_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(args_sizes_get_import_count, 40))
        required_capacity = @add(required_capacity, 6)
    }
    if @ge(args_get_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(args_get_import_count, 34))
    }
    if @ge(fd_read_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(fd_read_import_count, 33))
    }
    if @ge(fd_write_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(fd_write_import_count, 34))
    }
    if @ge(fd_io_import_count, 1) {
        required_capacity = @add(required_capacity, 8)
    }
    if @ge(path_open_import_count, 1) {
        required_capacity = @add(required_capacity, @mul(path_open_import_count, 35))
        required_capacity = @add(required_capacity, 13)
    }
    if has_multi_result {
        type_count usize = 2
        if @ge(proc_exit_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(args_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(fd_io_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(path_open_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        base_result_type_bytes usize = @add(5, multi_result_parameter_count)
        result_type_count_delta usize = @sub(uleb_byte_count(@add(type_count, 1)), uleb_byte_count(type_count))
        result_type_bytes usize = @add(base_result_type_bytes, result_type_count_delta)
        required_capacity = @add(required_capacity, result_type_bytes)
    }
    if has_void_two_parameter {
        type_count usize = 2
        if @ge(proc_exit_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(args_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(fd_io_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if @ge(path_open_import_count, 1) {
            type_count = @add(type_count, 1)
        }
        if has_multi_result {
            type_count = @add(type_count, 1)
        }
        required_capacity = @add(required_capacity, @add(5, @sub(uleb_byte_count(@add(type_count, 1)), uleb_byte_count(type_count))))
    }
    gc_array_type_index usize = 2
    if @ge(proc_exit_import_count, 1) {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if @ge(args_import_count, 1) {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if @ge(fd_io_import_count, 1) {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if @ge(path_open_import_count, 1) {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if has_multi_result {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if has_void_two_parameter {
        gc_array_type_index = @add(gc_array_type_index, 1)
    }
    if has_gc_array {
        type_bytes usize = @add(3, @sub(uleb_byte_count(@add(gc_array_type_index, 1)), uleb_byte_count(gc_array_type_index)))
        required_capacity = @add(required_capacity, type_bytes)
        local_type_index_extra_bytes usize = @sub(uleb_byte_count(gc_array_type_index), 1)
        gc_type_index_extra_count usize = @add(@mul(gc_string_local_count, 2), gc_string_if_count)
        gc_body_extra_bytes usize = @mul(gc_type_index_extra_count, local_type_index_extra_bytes)
        required_capacity = @add(required_capacity, gc_body_extra_bytes)
    }
    if @not(@le(required_capacity, output_capacity)) return true, 0, 3, 0
    output_length usize = 0
    base_type_count usize = 2
    fd_io_type_index usize = base_type_count
    if @ge(proc_exit_import_count, 1) {
        fd_io_type_index = @add(fd_io_type_index, 1)
    }
    if @ge(args_import_count, 1) {
        fd_io_type_index = @add(fd_io_type_index, 1)
    }
    path_open_type_index usize = fd_io_type_index
    if @ge(fd_io_import_count, 1) {
        path_open_type_index = @add(path_open_type_index, 1)
    }
    output_length, diagnostic_code, diagnostic_offset = emit_scalar_multi_function_module(output_base, graph_base, token_base, token_capacity, node_base, node_capacity, graph_module_count, start_node, start_function_index, call_argument, call_function_index, start_if, 0, multi_result_parameter_count, core_import_count, proc_exit_import_count, args_import_count, fd_io_import_count, path_open_import_count, has_multi_result, has_void_two_parameter, has_gc_array)
    if @not(@eq(diagnostic_code, 0)) return true, 0, diagnostic_code, diagnostic_offset
    if @not(@eq(output_length, required_capacity)) return true, 0, 4, 0
    return true, output_length, 0, 0
}

emit_two_function_scalar_module(source_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, module_node_start usize, module_node_count usize, output_base usize) -> usize, i32, usize {
    start_node usize = 4294967295
    helper_node usize = 4294967295
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    start_node, helper_node, diagnostic_code, diagnostic_offset = find_two_function_nodes(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    root_kind usize = node_field_at(node_base, node_capacity, 0, module_node_start)
    if @not(@eq(root_kind, 1)) return 0, 4, 0

    helper_name usize = node_field_at(node_base, node_capacity, 1, helper_node)
    parameter_name usize = 0
    result_type_token usize = 0
    helper_body usize = 0
    parameter_name, result_type_token, helper_body, diagnostic_code, diagnostic_offset = parse_scalar_helper_signature(source_base, token_base, token_capacity, node_base, node_capacity, helper_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset

    helper_has_local bool = false
    helper_local_name usize = 0
    helper_operation usize = 0
    helper_constant usize = 0
    helper_has_local, helper_local_name, helper_operation, helper_constant, diagnostic_code, diagnostic_offset = parse_scalar_helper_body(source_base, token_base, token_capacity, node_base, node_capacity, parameter_name, helper_body)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset

    call_name usize = 0
    call_argument usize = 0
    start_if bool = false
    call_name, call_argument, start_if, diagnostic_code, diagnostic_offset = parse_scalar_start_call(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    start_local_count usize = 0
    first_statement usize = 0
    start_local_count, first_statement, diagnostic_code, diagnostic_offset = start_local_info(source_base, token_base, token_capacity, node_base, node_capacity, start_node)
    if @not(@eq(diagnostic_code, 0)) return 0, diagnostic_code, diagnostic_offset
    _ = first_statement
    if @not(@eq(start_local_count, 0)) return 0, 4, 0
    if @not(same_token_text(source_base, token_base, token_capacity, helper_name, call_name)) return 0, 4, token_start_at(token_base, token_capacity, call_name)

    _ = result_type_token
    _ = helper_local_name
    output_length usize = emit_scalar_call_module(output_base, call_argument, helper_operation, helper_constant, helper_has_local, start_if)
    return output_length, 0, 0
}

emit_module_wasm(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, output_base usize, output_capacity usize) -> usize, i32, usize {
    graph_header usize = @add(graph_base, 3538880)
    graph_diagnostic i32 = @as(i32, @linear_memory_load_u32(@add(graph_header, 16)))
    graph_offset usize = @as(usize, @linear_memory_load_u32(@add(graph_header, 20)))
    if @not(@eq(graph_diagnostic, 0)) return 0, graph_diagnostic, graph_offset

    graph_module_count usize = @as(usize, @linear_memory_load_u32(graph_header))
    if @not(@ge(graph_module_count, 1)) return 0, 4, 0

    module_node_start usize = module_field_at(graph_base, 6, 0)
    module_node_count usize = module_field_at(graph_base, 7, 0)
    source_base usize = @add(graph_base, module_field_at(graph_base, 2, 0))
    if @not(@le(128, output_capacity)) return 0, 3, 0

    import_count usize = @as(usize, @linear_memory_load_u32(@add(graph_header, 12)))
    empty_module bool = false
    output_length usize = 0
    empty_module, output_length = try_emit_empty_module(module_node_count, import_count, output_base)
    if @eq(empty_module, true) return output_length, 0, 0

    handled bool = false
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0
    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_proc_exit_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_base, module_node_start, module_node_count, import_count, output_base)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_empty_start_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_module_count, module_node_start, module_node_count, output_base)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_gc_string_literal_start_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_module_count, module_node_start, module_node_count, import_count, output_base, output_capacity)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_gc_byte_array_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_base, graph_module_count, module_node_start, module_node_count, import_count, output_base, output_capacity)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_scalar_core_import_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_base, graph_module_count, module_node_start, module_node_count, import_count, output_base, output_capacity)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_multi_parameter_scalar_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_base, graph_module_count, module_node_start, module_node_count, import_count, output_base, output_capacity)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    handled, output_length, diagnostic_code, diagnostic_offset = try_emit_scalar_multi_function_module(source_base, token_base, token_capacity, node_base, node_capacity, graph_base, graph_module_count, module_node_start, module_node_count, import_count, output_base, output_capacity)
    if @eq(handled, true) return output_length, diagnostic_code, diagnostic_offset

    if @not(@eq(graph_module_count, 1)) return 0, 4, 0
    if @not(@ge(module_node_count, 3)) return 0, 4, 0
    _ = semantic_base
    _ = semantic_capacity
    return emit_two_function_scalar_module(source_base, token_base, token_capacity, node_base, node_capacity, module_node_start, module_node_count, output_base)
}
