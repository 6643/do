start() {
    token_kinds [i32] = .{1, 1, 2, 3, 3}
    state i32 = 0
    position usize = 0

    loop {
        if @ge(position, @len(token_kinds)) break

        token_kind i32 = @get(token_kinds, position)
        depth i32 = @div(state, 2)
        phase i32 = @rem(state, 2)
        phase_is_open bool = @eq(phase, 0)
        phase_is_close bool = @eq(phase, 1)
        token_is_open bool = @eq(token_kind, 1)
        token_is_leaf bool = @eq(token_kind, 2)
        token_is_close bool = @eq(token_kind, 3)
        has_open_depth bool = @ge(depth, 1)
        accepts_open bool = @and(phase_is_open, token_is_open)
        accepts_leaf_depth bool = @and(phase_is_open, token_is_leaf)
        accepts_leaf bool = @and(accepts_leaf_depth, has_open_depth)
        accepts_close_phase bool = @and(phase_is_close, token_is_close)
        accepts_close bool = @and(accepts_close_phase, has_open_depth)
        accepts_open_or_leaf bool = @or(accepts_open, accepts_leaf)
        accepts_token bool = @or(accepts_open_or_leaf, accepts_close)
        if @not(accepts_token) {
            invalid [i32] = .{}
            _ = @get(invalid, 0)
            return
        }

        token_delta i32 = @sub(3, token_kind)
        phase_delta i32 = @mul(phase, 2)
        delta i32 = @sub(token_delta, phase_delta)
        state = @add(state, delta)
        position = @add(position, 1)
    }

    if @not(@eq(state, 1)) {
        incomplete [i32] = .{}
        _ = @get(incomplete, 0)
        return
    }
}
