wasi_write_progress = @lib("wasi_p1_core.do", wasi_write_progress)

start() {
    zero usize = wasi_write_progress(8, 0)
    partial usize = wasi_write_progress(8, 3)
    complete usize = wasi_write_progress(8, 8)
    impossible usize = wasi_write_progress(8, 9)

    ok bool = @eq(zero, 0)
    ok = @and(ok, @eq(partial, 3))
    ok = @and(ok, @eq(complete, 8))
    ok = @and(ok, @eq(impossible, 0))
    if @not(ok) {
        bad [i32] = .{}
        _ = @get(bad, 0)
    }
}
