is_ascii_letter(byte u8) -> bool {
    uppercase bool = @and(@ge(byte, 65), @le(byte, 90))
    lowercase bool = @and(@ge(byte, 97), @le(byte, 122))
    return @or(uppercase, lowercase)
}

is_identifier_start(byte u8) -> bool {
    return @or(is_ascii_letter(byte), @eq(byte, 95))
}

is_identifier_continue(byte u8) -> bool {
    return @or(is_identifier_start(byte), @and(@ge(byte, 48), @le(byte, 57)))
}

is_ascii_digit(byte u8) -> bool {
    return @and(@ge(byte, 48), @le(byte, 57))
}

is_ascii_whitespace(byte u8) -> bool {
    return @or(@eq(byte, 32), @or(@eq(byte, 9), @or(@eq(byte, 10), @eq(byte, 13))))
}

is_allowed_string_escape(byte u8) -> bool {
    return @or(@eq(byte, 34), @or(@eq(byte, 92), @or(@eq(byte, 110), @or(@eq(byte, 114), @eq(byte, 116)))))
}

lex_to_memory(source_base usize, source_length usize, token_base usize, token_capacity usize, token_start usize) -> usize, i32, usize {
    if @not(@le(source_length, 1048575)) {
        return 0, 3, 0
    }
    minimum_capacity usize = @add(source_length, 1)
    if @not(@le(token_capacity, 1048576)) {
        return 0, 3, 0
    }
    if @not(@le(token_start, token_capacity)) {
        return 0, 3, 0
    }
    remaining_capacity usize = @sub(token_capacity, token_start)
    if @not(@le(minimum_capacity, remaining_capacity)) {
        return 0, 3, 0
    }
    if @not(@eq(@rem(token_base, 65536), 0)) {
        return 0, 3, 0
    }

    source_offset usize = @rem(source_base, 65536)
    source_span_bytes usize = @add(source_offset, source_length)
    source_pages usize = @div(@add(source_span_bytes, 65535), 65536)
    source_page usize = @div(source_base, 65536)
    final_source_page usize = @add(source_page, source_pages)
    token_bytes usize = @mul(token_capacity, 12)
    required_pages usize = @div(@add(token_bytes, 65535), 65536)
    token_page usize = @div(token_base, 65536)
    final_page usize = @add(token_page, required_pages)
    memory_pages usize = @linear_memory_size_pages()
    if @not(@and(@le(final_source_page, memory_pages), @le(final_page, memory_pages))) {
        return 0, 3, 0
    }
    source_before_tokens bool = @le(final_source_page, token_page)
    tokens_before_source bool = @le(final_page, source_page)
    if @and(@not(@eq(source_pages, 0)), @not(@eq(required_pages, 0))) {
        if @not(@or(source_before_tokens, tokens_before_source)) {
            return 0, 3, 0
        }
    }
    if @and(@eq(source_pages, 0), @eq(source_page, token_page)) {
        return 0, 3, 0
    }

    token_column_offset usize = @mul(token_start, 4)
    kinds_base usize = @add(token_base, token_column_offset)
    starts_base usize = @add(@add(token_base, @mul(token_capacity, 4)), token_column_offset)
    lengths_base usize = @add(@add(token_base, @mul(token_capacity, 8)), token_column_offset)
    token_count usize = 0
    index usize = 0
    diagnostic_code i32 = 0
    diagnostic_offset usize = 0

    loop {
        skipping bool = true
        loop {
            if @or(@not(skipping), @ge(index, source_length)) break
            byte u8 = @linear_memory_load_u8(@add(source_base, index))
            if is_ascii_whitespace(byte) {
                index = @add(index, 1)
            } else if @and(
                @eq(byte, 47),
                @and(
                    @not(@ge(@add(index, 1), source_length)),
                    @eq(@linear_memory_load_u8(@add(source_base, @add(index, 1))), 47),
                ),
            ) {
                index = @add(index, 2)
                comment_done bool = false
                loop {
                    if @or(comment_done, @ge(index, source_length)) break
                    comment_byte u8 = @linear_memory_load_u8(@add(source_base, index))
                    index = @add(index, 1)
                    if @or(@eq(comment_byte, 10), @eq(comment_byte, 13)) {
                        comment_done = true
                    }
                }
            } else {
                skipping = false
            }
        }

        if @ge(index, source_length) break
        token_source_start usize = index
        first_byte u8 = @linear_memory_load_u8(@add(source_base, index))
        token_kind i32 = 0

        if is_identifier_start(first_byte) {
            token_kind = 1
            index = @add(index, 1)
            scanning bool = true
            loop {
                if @or(@not(scanning), @ge(index, source_length)) break
                byte u8 = @linear_memory_load_u8(@add(source_base, index))
                if is_identifier_continue(byte) {
                    index = @add(index, 1)
                } else {
                    scanning = false
                }
            }
        } else if is_ascii_digit(first_byte) {
            token_kind = 2
            index = @add(index, 1)
            scanning_number bool = true
            loop {
                if @or(@not(scanning_number), @ge(index, source_length)) break
                byte u8 = @linear_memory_load_u8(@add(source_base, index))
                if is_ascii_digit(byte) {
                    index = @add(index, 1)
                } else {
                    scanning_number = false
                }
            }
        } else if @eq(first_byte, 34) {
            index = @add(index, 1)
            closed bool = false
            scanning_string bool = true
            loop {
                if @or(@not(scanning_string), @ge(index, source_length)) break
                byte u8 = @linear_memory_load_u8(@add(source_base, index))
                if @eq(byte, 34) {
                    index = @add(index, 1)
                    closed = true
                    scanning_string = false
                } else if @eq(byte, 92) {
                    escape_offset usize = index
                    next_index usize = @add(index, 1)
                    if @ge(next_index, source_length) {
                        diagnostic_code = 3
                        diagnostic_offset = escape_offset
                        scanning_string = false
                    } else {
                        escape_byte u8 = @linear_memory_load_u8(@add(source_base, next_index))
                        if is_allowed_string_escape(escape_byte) {
                            index = @add(index, 2)
                        } else {
                            diagnostic_code = 3
                            diagnostic_offset = escape_offset
                            scanning_string = false
                        }
                    }
                } else if @not(@ge(byte, 32)) {
                    diagnostic_code = 2
                    diagnostic_offset = index
                    scanning_string = false
                } else {
                    index = @add(index, 1)
                }
            }
            if @not(@eq(diagnostic_code, 0)) {
                return token_count, diagnostic_code, diagnostic_offset
            }
            if @not(closed) {
                return token_count, 1, token_source_start
            }
            token_kind = 3
        } else if @and(@ge(first_byte, 33), @le(first_byte, 126)) {
            token_kind = @as(i32, first_byte)
            index = @add(index, 1)
        } else {
            return token_count, 2, index
        }

        kind_address usize = @add(kinds_base, @mul(token_count, 4))
        start_address usize = @add(starts_base, @mul(token_count, 4))
        length_address usize = @add(lengths_base, @mul(token_count, 4))
        token_length usize = @sub(index, token_source_start)
        @linear_memory_store_u32(kind_address, @as(u32, token_kind))
        @linear_memory_store_u32(start_address, @as(u32, token_source_start))
        @linear_memory_store_u32(length_address, @as(u32, token_length))
        token_count = @add(token_count, 1)
    }

    eof_kind_address usize = @add(kinds_base, @mul(token_count, 4))
    eof_start_address usize = @add(starts_base, @mul(token_count, 4))
    eof_length_address usize = @add(lengths_base, @mul(token_count, 4))
    @linear_memory_store_u32(eof_kind_address, 4)
    @linear_memory_store_u32(eof_start_address, @as(u32, source_length))
    @linear_memory_store_u32(eof_length_address, 0)
    token_count = @add(token_count, 1)
    return token_count, 0, 0
}
