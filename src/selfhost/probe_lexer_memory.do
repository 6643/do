lex_to_memory = @lib("./lexer.do", lex_to_memory)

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

fill_source(source_base usize, length usize) {
    index usize = 0
    loop {
        if @ge(index, length) break
        @linear_memory_store_u8(@add(source_base, index), 43)
        index = @add(index, 1)
    }
}

start() {
    old_pages usize = 0
    memory_grew bool = false
    old_pages, memory_grew = @linear_memory_grow(220)
    source_base usize = @mul(old_pages, 65536)
    token_base usize = @mul(@add(old_pages, 1), 65536)
    source [u8] = "alpha"
    source_length usize = store_source(source, source_base)
    token_capacity usize = @add(source_length, 1)
    token_count usize = 0
    diagnostic_code i32 = -1
    diagnostic_offset usize = 0
    token_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, source_length, token_base, token_capacity, 0)
    kinds_base usize = token_base
    starts_base usize = @add(token_base, @mul(token_capacity, 4))
    lengths_base usize = @add(token_base, @mul(token_capacity, 8))
    ok bool = memory_grew
    ok = @and(ok, @eq(diagnostic_code, 0))
    ok = @and(ok, @eq(diagnostic_offset, 0))
    ok = @and(ok, @eq(token_count, 2))
    ok = @and(ok, @eq(@linear_memory_load_u32(kinds_base), 1))
    ok = @and(ok, @eq(@linear_memory_load_u32(starts_base), 0))
    ok = @and(ok, @eq(@linear_memory_load_u32(lengths_base), 5))
    ok = @and(ok, @eq(@linear_memory_load_u32(@add(kinds_base, 4)), 4))
    ok = @and(ok, @eq(@linear_memory_load_u32(@add(starts_base, 4)), 5))
    ok = @and(ok, @eq(@linear_memory_load_u32(@add(lengths_base, 4)), 0))
    if @not(ok) {
        invalid [i32] = .{}
        _ = @get(invalid, 0)
        return
    }

    unaligned_source_base usize = @add(source_base, 128)
    unaligned_length usize = store_source(source, unaligned_source_base)
    unaligned_count usize = 0
    unaligned_count, diagnostic_code, diagnostic_offset = lex_to_memory(unaligned_source_base, unaligned_length, token_base, token_capacity, 0)
    unaligned_ok bool = @eq(diagnostic_code, 0)
    unaligned_ok = @and(unaligned_ok, @eq(unaligned_count, 2))
    if @not(unaligned_ok) {
        invalid_unaligned_source [i32] = .{}
        _ = @get(invalid_unaligned_source, 0)
        return
    }

    appended_source [u8] = "42"
    appended_length usize = store_source(appended_source, source_base)
    appended_count usize = 0
    appended_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, appended_length, token_base, token_capacity, token_count)
    append_starts_base usize = @add(token_base, @mul(token_capacity, 4))
    append_lengths_base usize = @add(token_base, @mul(token_capacity, 8))
    append_ok bool = @eq(diagnostic_code, 0)
    append_ok = @and(append_ok, @eq(appended_count, 2))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(token_base, 8)), 2))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(token_base, 12)), 4))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(append_starts_base, 8)), 0))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(append_starts_base, 12)), 2))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(append_lengths_base, 8)), 2))
    append_ok = @and(append_ok, @eq(@linear_memory_load_u32(@add(append_lengths_base, 12)), 0))
    if @not(append_ok) {
        invalid_append [i32] = .{}
        _ = @get(invalid_append, 0)
        return
    }
    number_source [u8] = "42"
    number_length usize = store_source(number_source, source_base)
    number_capacity usize = @add(number_length, 1)
    number_count usize = 0
    number_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, number_length, token_base, number_capacity, 0)
    number_starts_base usize = @add(token_base, @mul(number_capacity, 4))
    number_lengths_base usize = @add(token_base, @mul(number_capacity, 8))
    number_ok bool = @eq(diagnostic_code, 0)
    number_ok = @and(number_ok, @eq(number_count, 2))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(token_base), 2))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(number_starts_base), 0))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(number_lengths_base), 2))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(@add(token_base, 4)), 4))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(@add(number_starts_base, 4)), 2))
    number_ok = @and(number_ok, @eq(@linear_memory_load_u32(@add(number_lengths_base, 4)), 0))
    if @not(number_ok) {
        invalid_number [i32] = .{}
        _ = @get(invalid_number, 0)
        return
    }
    punctuation_source [u8] = "+"
    punctuation_length usize = store_source(punctuation_source, source_base)
    punctuation_capacity usize = 2
    punctuation_count usize = 0
    punctuation_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, punctuation_length, token_base, punctuation_capacity, 0)
    punctuation_starts_base usize = @add(token_base, @mul(punctuation_capacity, 4))
    punctuation_lengths_base usize = @add(token_base, @mul(punctuation_capacity, 8))
    punctuation_ok bool = @eq(diagnostic_code, 0)
    punctuation_ok = @and(punctuation_ok, @eq(punctuation_count, 2))
    punctuation_ok = @and(punctuation_ok, @eq(@linear_memory_load_u32(token_base), 43))
    punctuation_ok = @and(punctuation_ok, @eq(@linear_memory_load_u32(punctuation_starts_base), 0))
    punctuation_ok = @and(punctuation_ok, @eq(@linear_memory_load_u32(punctuation_lengths_base), 1))
    if @not(punctuation_ok) {
        invalid_punctuation [i32] = .{}
        _ = @get(invalid_punctuation, 0)
        return
    }
    repeated_punctuation [u8] = "++"
    repeated_punctuation_length usize = store_source(repeated_punctuation, source_base)
    repeated_punctuation_capacity usize = 3
    repeated_punctuation_count usize = 0
    repeated_punctuation_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, repeated_punctuation_length, token_base, repeated_punctuation_capacity, 0)
    repeated_punctuation_starts_base usize = @add(token_base, @mul(repeated_punctuation_capacity, 4))
    repeated_punctuation_lengths_base usize = @add(token_base, @mul(repeated_punctuation_capacity, 8))
    repeated_punctuation_ok bool = @eq(diagnostic_code, 0)
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(repeated_punctuation_count, 3))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(token_base), 43))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(token_base, 4)), 43))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(token_base, 8)), 4))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(repeated_punctuation_starts_base), 0))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(repeated_punctuation_starts_base, 4)), 1))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(repeated_punctuation_starts_base, 8)), 2))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(repeated_punctuation_lengths_base), 1))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(repeated_punctuation_lengths_base, 4)), 1))
    repeated_punctuation_ok = @and(repeated_punctuation_ok, @eq(@linear_memory_load_u32(@add(repeated_punctuation_lengths_base, 8)), 0))
    if @not(repeated_punctuation_ok) {
        invalid_repeated_punctuation [i32] = .{}
        _ = @get(invalid_repeated_punctuation, 0)
        return
    }
    string_source [u8] = "\"hi\""
    string_length usize = store_source(string_source, source_base)
    string_capacity usize = @add(string_length, 1)
    string_count usize = 0
    string_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, string_length, token_base, string_capacity, 0)
    string_starts_base usize = @add(token_base, @mul(string_capacity, 4))
    string_lengths_base usize = @add(token_base, @mul(string_capacity, 8))
    string_ok bool = @eq(diagnostic_code, 0)
    string_ok = @and(string_ok, @eq(string_count, 2))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(token_base), 3))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(string_starts_base), 0))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(string_lengths_base), 4))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(@add(token_base, 4)), 4))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(@add(string_starts_base, 4)), 4))
    string_ok = @and(string_ok, @eq(@linear_memory_load_u32(@add(string_lengths_base, 4)), 0))
    if @not(string_ok) {
        invalid_string [i32] = .{}
        _ = @get(invalid_string, 0)
        return
    }
    escaped_source [u8] = "\"a\\n\""
    escaped_length usize = store_source(escaped_source, source_base)
    escaped_capacity usize = @add(escaped_length, 1)
    escaped_count usize = 0
    escaped_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, escaped_length, token_base, escaped_capacity, 0)
    escaped_starts_base usize = @add(token_base, @mul(escaped_capacity, 4))
    escaped_lengths_base usize = @add(token_base, @mul(escaped_capacity, 8))
    escaped_ok bool = @eq(diagnostic_code, 0)
    escaped_ok = @and(escaped_ok, @eq(escaped_count, 2))
    escaped_ok = @and(escaped_ok, @eq(@linear_memory_load_u32(token_base), 3))
    escaped_ok = @and(escaped_ok, @eq(@linear_memory_load_u32(escaped_starts_base), 0))
    escaped_ok = @and(escaped_ok, @eq(@linear_memory_load_u32(escaped_lengths_base), 5))
    if @not(escaped_ok) {
        invalid_escape [i32] = .{}
        _ = @get(invalid_escape, 0)
        return
    }
    comment_source [u8] = "one // skip this\ntwo"
    comment_length usize = store_source(comment_source, source_base)
    comment_capacity usize = @add(comment_length, 1)
    comment_count usize = 0
    comment_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, comment_length, token_base, comment_capacity, 0)
    comment_starts_base usize = @add(token_base, @mul(comment_capacity, 4))
    comment_lengths_base usize = @add(token_base, @mul(comment_capacity, 8))
    comment_ok bool = @eq(diagnostic_code, 0)
    comment_ok = @and(comment_ok, @eq(comment_count, 3))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(token_base), 1))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(comment_starts_base), 0))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(comment_lengths_base), 3))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(token_base, 4)), 1))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(comment_starts_base, 4)), 17))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(comment_lengths_base, 4)), 3))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(token_base, 8)), 4))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(comment_starts_base, 8)), 20))
    comment_ok = @and(comment_ok, @eq(@linear_memory_load_u32(@add(comment_lengths_base, 8)), 0))
    if @not(comment_ok) {
        invalid_comments [i32] = .{}
        _ = @get(invalid_comments, 0)
        return
    }
    unterminated_source [u8] = "name \"open"
    unterminated_length usize = store_source(unterminated_source, source_base)
    unterminated_capacity usize = @add(unterminated_length, 1)
    unterminated_count usize = 0
    unterminated_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, unterminated_length, token_base, unterminated_capacity, 0)
    unterminated_starts_base usize = @add(token_base, @mul(unterminated_capacity, 4))
    unterminated_ok bool = @eq(diagnostic_code, 1)
    unterminated_ok = @and(unterminated_ok, @eq(diagnostic_offset, 5))
    unterminated_ok = @and(unterminated_ok, @eq(unterminated_count, 1))
    unterminated_ok = @and(unterminated_ok, @eq(@linear_memory_load_u32(token_base), 1))
    unterminated_ok = @and(unterminated_ok, @eq(@linear_memory_load_u32(unterminated_starts_base), 0))
    if @not(unterminated_ok) {
        invalid_unterminated [i32] = .{}
        _ = @get(invalid_unterminated, 0)
        return
    }
    invalid_source [u8] = .{255}
    invalid_length usize = store_source(invalid_source, source_base)
    invalid_capacity usize = @add(invalid_length, 1)
    invalid_count usize = 0
    invalid_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, invalid_length, token_base, invalid_capacity, 0)
    invalid_byte_ok bool = @eq(diagnostic_code, 2)
    invalid_byte_ok = @and(invalid_byte_ok, @eq(diagnostic_offset, 0))
    invalid_byte_ok = @and(invalid_byte_ok, @eq(invalid_count, 0))
    if @not(invalid_byte_ok) {
        invalid_byte [i32] = .{}
        _ = @get(invalid_byte, 0)
        return
    }
    unknown_escape_source [u8] = "\"\\q\""
    unknown_escape_length usize = store_source(unknown_escape_source, source_base)
    unknown_escape_capacity usize = @add(unknown_escape_length, 1)
    unknown_escape_count usize = 0
    unknown_escape_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, unknown_escape_length, token_base, unknown_escape_capacity, 0)
    unknown_escape_ok bool = @eq(diagnostic_code, 3)
    unknown_escape_ok = @and(unknown_escape_ok, @eq(diagnostic_offset, 1))
    unknown_escape_ok = @and(unknown_escape_ok, @eq(unknown_escape_count, 0))
    if @not(unknown_escape_ok) {
        invalid_unknown_escape [i32] = .{}
        _ = @get(invalid_unknown_escape, 0)
        return
    }
    undersized_source [u8] = "x"
    undersized_length usize = store_source(undersized_source, source_base)
    undersized_count usize = 0
    undersized_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, undersized_length, token_base, 0, 0)
    undersized_ok bool = @eq(diagnostic_code, 3)
    undersized_ok = @and(undersized_ok, @eq(diagnostic_offset, 0))
    undersized_ok = @and(undersized_ok, @eq(undersized_count, 0))
    if @not(undersized_ok) {
        invalid_undersized_capacity [i32] = .{}
        _ = @get(invalid_undersized_capacity, 0)
        return
    }
    insufficient_append_count usize = 0
    insufficient_append_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, undersized_length, token_base, 6, 5)
    insufficient_append_ok bool = @eq(diagnostic_code, 3)
    insufficient_append_ok = @and(insufficient_append_ok, @eq(insufficient_append_count, 0))
    if @not(insufficient_append_ok) {
        invalid_append_capacity [i32] = .{}
        _ = @get(invalid_append_capacity, 0)
        return
    }
    misaligned_count usize = 0
    misaligned_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, undersized_length, @add(token_base, 4), 2, 0)
    misaligned_ok bool = @eq(diagnostic_code, 3)
    misaligned_ok = @and(misaligned_ok, @eq(misaligned_count, 0))
    if @not(misaligned_ok) {
        invalid_alignment [i32] = .{}
        _ = @get(invalid_alignment, 0)
        return
    }
    overlapping_count usize = 0
    overlapping_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, undersized_length, source_base, 2, 0)
    overlapping_ok bool = @eq(diagnostic_code, 3)
    overlapping_ok = @and(overlapping_ok, @eq(overlapping_count, 0))
    if @not(overlapping_ok) {
        invalid_overlap [i32] = .{}
        _ = @get(invalid_overlap, 0)
        return
    }
    out_of_bounds_count usize = 0
    out_of_bounds_base usize = @mul(@linear_memory_size_pages(), 65536)
    out_of_bounds_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, undersized_length, out_of_bounds_base, 2, 0)
    out_of_bounds_ok bool = @eq(diagnostic_code, 3)
    out_of_bounds_ok = @and(out_of_bounds_ok, @eq(out_of_bounds_count, 0))
    if @not(out_of_bounds_ok) {
        invalid_token_memory [i32] = .{}
        _ = @get(invalid_token_memory, 0)
        return
    }
    out_of_bounds_source usize = out_of_bounds_base
    source_bounds_count usize = 0
    source_bounds_count, diagnostic_code, diagnostic_offset = lex_to_memory(out_of_bounds_source, undersized_length, token_base, 2, 0)
    source_bounds_ok bool = @eq(diagnostic_code, 3)
    source_bounds_ok = @and(source_bounds_ok, @eq(source_bounds_count, 0))
    if @not(source_bounds_ok) {
        invalid_source_memory [i32] = .{}
        _ = @get(invalid_source_memory, 0)
        return
    }
    empty_source [u8] = .{}
    empty_length usize = store_source(empty_source, source_base)
    empty_capacity usize = 1
    empty_count usize = 0
    empty_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, empty_length, token_base, empty_capacity, 0)
    empty_starts_base usize = @add(token_base, 4)
    empty_lengths_base usize = @add(token_base, 8)
    empty_ok bool = @eq(diagnostic_code, 0)
    empty_ok = @and(empty_ok, @eq(empty_count, 1))
    empty_ok = @and(empty_ok, @eq(@linear_memory_load_u32(token_base), 4))
    empty_ok = @and(empty_ok, @eq(@linear_memory_load_u32(empty_starts_base), 0))
    empty_ok = @and(empty_ok, @eq(@linear_memory_load_u32(empty_lengths_base), 0))
    if @not(empty_ok) {
        invalid_empty [i32] = .{}
        _ = @get(invalid_empty, 0)
        return
    }

    carriage_return_source [u8] = "one// comment\rtwo"
    carriage_return_length usize = store_source(carriage_return_source, source_base)
    carriage_return_capacity usize = @add(carriage_return_length, 1)
    carriage_return_count usize = 0
    carriage_return_count, diagnostic_code, diagnostic_offset = lex_to_memory(source_base, carriage_return_length, token_base, carriage_return_capacity, 0)
    carriage_return_starts_base usize = @add(token_base, @mul(carriage_return_capacity, 4))
    carriage_return_lengths_base usize = @add(token_base, @mul(carriage_return_capacity, 8))
    carriage_return_ok bool = @eq(diagnostic_code, 0)
    carriage_return_ok = @and(carriage_return_ok, @eq(carriage_return_count, 3))
    carriage_return_ok = @and(carriage_return_ok, @eq(@linear_memory_load_u32(@add(token_base, 4)), 1))
    carriage_return_ok = @and(carriage_return_ok, @eq(@linear_memory_load_u32(@add(carriage_return_starts_base, 4)), 14))
    carriage_return_ok = @and(carriage_return_ok, @eq(@linear_memory_load_u32(@add(carriage_return_lengths_base, 4)), 3))
    if @not(carriage_return_ok) {
        invalid_carriage_return [i32] = .{}
        _ = @get(invalid_carriage_return, 0)
        return
    }

    maximum_source_length usize = 1100000
    maximum_source_base usize = source_base
    maximum_token_base usize = @add(source_base, @mul(18, 65536))
    maximum_token_capacity usize = @add(maximum_source_length, 1)
    fill_source(maximum_source_base, maximum_source_length)
    maximum_count usize = 0
    maximum_count, diagnostic_code, diagnostic_offset = lex_to_memory(maximum_source_base, maximum_source_length, maximum_token_base, maximum_token_capacity, 0)
    maximum_ok bool = @eq(diagnostic_code, 0)
    maximum_ok = @and(maximum_ok, @eq(maximum_count, maximum_token_capacity))
    if @not(maximum_ok) {
        invalid_maximum_source [i32] = .{}
        _ = @get(invalid_maximum_source, 0)
        return
    }

    @linear_memory_store_u8(@add(maximum_source_base, maximum_source_length), 43)
    over_maximum_count usize = 0
    over_maximum_count, diagnostic_code, diagnostic_offset = lex_to_memory(maximum_source_base, @add(maximum_source_length, 1), maximum_token_base, @add(maximum_token_capacity, 1), 0)
    over_maximum_ok bool = @eq(diagnostic_code, 3)
    over_maximum_ok = @and(over_maximum_ok, @eq(over_maximum_count, 0))
    if @not(over_maximum_ok) {
        invalid_over_maximum_source [i32] = .{}
        _ = @get(invalid_over_maximum_source, 0)
        return
    }
}
