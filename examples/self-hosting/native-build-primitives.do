Token {
    kind i32
    source_start usize
    source_len usize
}

start() {
    token_kinds [i32] = .{}
    token_starts [usize] = .{}
    token_lengths [usize] = .{}
    token_kinds = @put(token_kinds, 1)
    token_starts = @put(token_starts, 0)
    token_lengths = @put(token_lengths, 1)
    token_kinds = @put(token_kinds, 1)
    token_starts = @put(token_starts, 2)
    token_lengths = @put(token_lengths, 1)

    token Token = Token{kind = @get(token_kinds, 1), source_start = @get(token_starts, 1), source_len = @get(token_lengths, 1)}
    ok bool = @and(@eq(@len(token_kinds), 2), @eq(@get(token, .kind), 1))
    ok = @and(ok, @eq(@get(token, .source_start), 2))
    ok = @and(ok, @eq(@get(token, .source_len), 1))

    open_count usize = 0
    index usize = 0
    loop {
        if @ge(index, @len(token_kinds)) break
        if @eq(@get(token_kinds, index), 1) {
            open_count = @add(open_count, 1)
        }
        index = @add(index, 1)
    }
    ok = @and(ok, @eq(open_count, 2))

    if @not(ok) {
        bad [i32] = .{}
        _ = @get(bad, 0)
        return
    }
}
