is_ascii_letter(byte u8) -> bool {
    uppercase bool = @and(@ge(byte, 65), @le(byte, 90))
    lowercase bool = @and(@ge(byte, 97), @le(byte, 122))
    return @or(uppercase, lowercase)
}

start() {
    ok bool = is_ascii_letter(65)
    if @not(ok) return
}
