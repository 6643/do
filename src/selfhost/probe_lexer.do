lex = @lib("./lexer.do", lex)

start() {
    source [u8] = "alpha 42 \"hi\" +\nbeta"
    result = lex(source)
    kinds [i32] = @get(result, .token_kinds)
    starts [usize] = @get(result, .token_starts)
    lengths [usize] = @get(result, .token_lengths)
    diagnostic_code i32 = @get(result, .diagnostic_code)
    diagnostic_offset usize = @get(result, .diagnostic_offset)

    ok bool = @eq(diagnostic_code, 0)
    ok = @and(ok, @eq(diagnostic_offset, 0))
    ok = @and(ok, @eq(@len(kinds), 6))
    ok = @and(ok, @eq(@get(kinds, 0), 1))
    ok = @and(ok, @eq(@get(starts, 0), 0))
    ok = @and(ok, @eq(@get(lengths, 0), 5))
    ok = @and(ok, @eq(@get(kinds, 1), 2))
    ok = @and(ok, @eq(@get(starts, 1), 6))
    ok = @and(ok, @eq(@get(lengths, 1), 2))
    ok = @and(ok, @eq(@get(kinds, 2), 3))
    ok = @and(ok, @eq(@get(starts, 2), 9))
    ok = @and(ok, @eq(@get(lengths, 2), 4))
    ok = @and(ok, @eq(@get(kinds, 3), 43))
    ok = @and(ok, @eq(@get(starts, 3), 14))
    ok = @and(ok, @eq(@get(kinds, 4), 1))
    ok = @and(ok, @eq(@get(starts, 4), 16))
    ok = @and(ok, @eq(@get(lengths, 4), 4))
    ok = @and(ok, @eq(@get(kinds, 5), 4))
    ok = @and(ok, @eq(@get(starts, 5), 20))
    ok = @and(ok, @eq(@get(lengths, 5), 0))
    if @not(ok) {
        invalid [i32] = .{}
        _ = @get(invalid, 0)
        return
    }

    comments [u8] = "one // skip this\ntwo"
    comment_result = lex(comments)
    comment_kinds [i32] = @get(comment_result, .token_kinds)
    comment_starts [usize] = @get(comment_result, .token_starts)
    comment_lengths [usize] = @get(comment_result, .token_lengths)
    comments_ok bool = @eq(@len(comment_kinds), 3)
    comments_ok = @and(comments_ok, @eq(@get(comment_kinds, 0), 1))
    comments_ok = @and(comments_ok, @eq(@get(comment_starts, 1), 17))
    comments_ok = @and(comments_ok, @eq(@get(comment_lengths, 1), 3))
    comments_ok = @and(comments_ok, @eq(@get(comment_kinds, 2), 4))
    if @not(comments_ok) {
        invalid_comments [i32] = .{}
        _ = @get(invalid_comments, 0)
        return
    }

    unterminated [u8] = "name \"open"
    unterminated_result = lex(unterminated)
    unterminated_kinds [i32] = @get(unterminated_result, .token_kinds)
    unterminated_starts [usize] = @get(unterminated_result, .token_starts)
    unterminated_code i32 = @get(unterminated_result, .diagnostic_code)
    unterminated_offset usize = @get(unterminated_result, .diagnostic_offset)
    unterminated_ok bool = @eq(unterminated_code, 1)
    unterminated_ok = @and(unterminated_ok, @eq(unterminated_offset, 5))
    unterminated_ok = @and(unterminated_ok, @eq(@len(unterminated_kinds), 1))
    unterminated_ok = @and(unterminated_ok, @eq(@get(unterminated_kinds, 0), 1))
    unterminated_ok = @and(unterminated_ok, @eq(@get(unterminated_starts, 0), 0))
    if @not(unterminated_ok) {
        invalid_string [i32] = .{}
        _ = @get(invalid_string, 0)
        return
    }
}
