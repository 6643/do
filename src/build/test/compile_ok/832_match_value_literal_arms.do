start() {
    value u8 = 2
    result u8 = match value {
        1 => 10
        2 => @eq(value, 2) -> 20
        _ => 30
    }
}
