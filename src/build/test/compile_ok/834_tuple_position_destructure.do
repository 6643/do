start() {
    dark bool = true
    .{red, green, blue} Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
    _ = red
    _ = green
    _ = blue
}
