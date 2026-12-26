replacement() -> u8 {
    return 9
}

start() {
    values [u8] = .{1, 2, 3}
    changed [u8] = @set(values, .{0, 2}, replacement())
    _ = changed
}
