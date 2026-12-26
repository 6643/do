test "set updates multiple scalar array indexes" {
    values [u8] = .{1, 2, 3}
    changed [u8] = @set(values, .{0, 2}, 9)
    if @not(@eq(@get(changed, 0), 9)) return
    if @not(@eq(@get(changed, 1), 2)) return
    if @not(@eq(@get(changed, 2), 9)) return
    return
}
