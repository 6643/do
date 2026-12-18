Token {
    kind i32
    source_start usize
    source_len usize
}

test "record array unsupported" {
    tokens [Token] = .{}
    tokens = @put(tokens, Token{kind = 1, source_start = 0, source_len = 1})
    token Token = @get(tokens, 0)
    if @eq(@get(token, .kind), 1) return
}
