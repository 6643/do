start() {
    input [i32] = .{1, 1, 2, 3, 3}
    position usize = 0
    depth usize = 0
    saw_value bool = false
    loop {
        if @ge(position, @len(input)) break
        token_kind i32 = @get(input, position)
        if @not(saw_value) {
            if @eq(token_kind, 1) {
                depth = @add(depth, 1)
            } else if @eq(token_kind, 2) {
                saw_value = true
            } else {
                return
            }
        } else {
            if @ne(token_kind, 3) return
            if @eq(depth, 0) return
            depth = @sub(depth, 1)
        }
        position = @add(position, 1)
    }
    if @and(saw_value, @eq(depth, 0)) return
}
