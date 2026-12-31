test "tuple position destructuring binds each scalar slot" {
    dark bool = true
    .{red, green, blue,} Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
    if @and(@eq(red, 95), @and(@eq(green, 17), @eq(blue, 17))) return

    empty [u8] = .{}
    index usize = 0
    _ = @get(empty, index)
}

test "tuple position destructuring selects the else branch" {
    dark bool = false
    .{red, green, blue} Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
    if @and(@eq(red, 95), @and(@eq(green, 17), @eq(blue, 225))) return

    empty [u8] = .{}
    index usize = 0
    _ = @get(empty, index)
}

test "tuple position destructuring reads a supported tuple local" {
    enabled bool = true
    source Tuple<u8, u8> = if enabled Tuple<u8, u8>{8, 13} else .{1, 2}
    .{left, right} Tuple<u8, u8> = source
    if @and(@eq(left, 8), @eq(right, 13)) return

    empty [u8] = .{}
    index usize = 0
    _ = @get(empty, index)
}
