get_length = @lib("./probe_array_parameter.do", get_length)
get_length_and_status = @lib("./probe_array_parameter.do", get_length_and_status)

start() {
    source [u8] = "bytes"
    length usize = get_length(source)
    measured_length usize = 0
    status i32 = -1
    offset usize = 1
    measured_length, status, offset = get_length_and_status(source)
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
