get_length(source [u8]) -> usize {
    return @len(source)
}

get_length_and_status(source [u8]) -> usize, i32, usize {
    return @len(source), 0, 0
}

get_length_with_capacity(source [u8], base usize, capacity usize) -> usize, i32, usize {
    return @len(source), @as(i32, base), capacity
}

start() {
    source [u8] = "bytes"
    length usize = get_length(source)
    measured_length usize = 0
    status i32 = -1
    offset usize = 1
    measured_length, status, offset = get_length_and_status(source)
    measured_length, status, offset = get_length_with_capacity(source, 0, 0)
    if @not(@eq(length, 5)) {
        invalid [i32] = .{}
        _ = @get(invalid, 0)
        return
    }
    if @not(@and(@eq(measured_length, 5), @and(@eq(status, 0), @eq(offset, 0)))) {
        invalid_result [i32] = .{}
        _ = @get(invalid_result, 0)
        return
    }
}
