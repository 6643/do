Token {
    kind i32
    source_start usize
    source_len usize
}

start() {
    kinds [i32] = .{}
    starts [usize] = .{}
    lengths [usize] = .{}
    kinds = @put(kinds, 1)
    starts = @put(starts, 0)
    lengths = @put(lengths, 1)
    kinds = @put(kinds, 1)
    starts = @put(starts, 2)
    lengths = @put(lengths, 1)
    kinds = @put(kinds, 2)
    starts = @put(starts, 4)
    lengths = @put(lengths, 0)
    token Token = Token{kind = @get(kinds, 1), source_start = @get(starts, 1), source_len = @get(lengths, 1)}
    ok bool = @and(@eq(@get(token, .kind), 1), @eq(@get(token, .source_start), 2))
    if @not(ok) {
        bad [i32] = .{}
        _ = @get(bad, 0)
        return
    }

    // The Core build route currently rejects generic loop lowering here.
    // Leave a pending state visible to the AOT probe's normal entry path.
}
