test "compiled set batch indexes updates a private copy" {
    values [u8] = .{1, 2, 3}
    changed [u8] = @set(values, .{0, 2}, 9)
    ok bool = true
    ok = @and(ok, @eq(@get(values, 0), 1))
    ok = @and(ok, @eq(@get(values, 2), 3))
    ok = @and(ok, @eq(@get(changed, 0), 9))
    ok = @and(ok, @eq(@get(changed, 1), 2))
    ok = @and(ok, @eq(@get(changed, 2), 9))
    if @not(ok) {
        empty [u8] = .{}
        _ = @get(empty, 0)
    }
    return
}
