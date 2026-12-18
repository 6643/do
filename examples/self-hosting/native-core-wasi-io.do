wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
wasi_arg_count = @lib("wasi_p1_core.do", wasi_arg_count)
wasi_arg = @lib("wasi_p1_core.do", wasi_arg)
wasi_open_read = @lib("wasi_p1_core.do", wasi_open_read)
wasi_open_write = @lib("wasi_p1_core.do", wasi_open_write)
wasi_read = @lib("wasi_p1_core.do", wasi_read)
wasi_write = @lib("wasi_p1_core.do", wasi_write)
wasi_close = @lib("wasi_p1_core.do", wasi_close)
wasi_exit = @lib("wasi_p1_core.do", wasi_exit)

fail(code i32) {
    wasi_exit(code)
}

start() {
    preallocated_old_pages usize = 0
    preallocated_grew bool = false
    preallocated_old_pages, preallocated_grew = @linear_memory_grow(1)
    if @not(preallocated_grew) {
        fail(21)
        return
    }
    @linear_memory_store_u32(0, 287454020)
    @linear_memory_store_u32(4, 1432778632)

    scratch_base usize = 0
    scratch_ok bool = false
    scratch_base, scratch_ok = wasi_scratch_init()
    if @not(scratch_ok) {
        fail(32)
        return
    }

    argc usize = 0
    status i32 = 0
    argc, status = wasi_arg_count(scratch_base)
    if @not(@eq(status, 0)) {
        fail(10)
        return
    }
    if @not(@eq(@linear_memory_load_u32(0), 287454020)) {
        fail(22)
        return
    }
    if @not(@eq(@linear_memory_load_u32(4), 1432778632)) {
        fail(23)
        return
    }
    if @not(@eq(argc, 3)) {
        fail(11)
        return
    }

    later_old_pages usize = 0
    later_grew bool = false
    later_old_pages, later_grew = @linear_memory_grow(1)
    if @not(later_grew) {
        fail(24)
        return
    }
    later_page_base usize = @mul(later_old_pages, 65536)
    @linear_memory_store_u32(later_page_base, 287454020)
    @linear_memory_store_u32(@add(later_page_base, 4), 1432778632)
    pages_before_repeated_call usize = @linear_memory_size_pages()
    repeated_argc usize = 0
    repeated_argc, status = wasi_arg_count(scratch_base)
    if @not(@eq(status, 0)) {
        fail(25)
        return
    }
    if @not(@eq(repeated_argc, argc)) {
        fail(26)
        return
    }
    if @not(@eq(@linear_memory_load_u32(later_page_base), 287454020)) {
        fail(27)
        return
    }
    if @not(@eq(@linear_memory_load_u32(@add(later_page_base, 4)), 1432778632)) {
        fail(28)
        return
    }
    pages_after_repeated_call usize = @linear_memory_size_pages()
    if @not(@eq(pages_after_repeated_call, pages_before_repeated_call)) {
        fail(31)
        return
    }

    input_path [u8] = .{}
    path_len usize = 0
    input_path, path_len, status = wasi_arg(scratch_base, 1)
    if @not(@eq(status, 0)) {
        fail(12)
        return
    }
    output_path [u8] = .{}
    output_path, path_len, status = wasi_arg(scratch_base, 2)
    if @not(@eq(status, 0)) {
        fail(13)
        return
    }

    input_fd i32 = 0
    input_fd, status = wasi_open_read(scratch_base, input_path)
    if @not(@eq(status, 0)) {
        fail(14)
        return
    }

    zero_read [u8] = .{}
    zero_count usize = 0
    zero_read, zero_count, status = wasi_read(scratch_base, input_fd, 0)
    if @not(@eq(status, 28)) {
        fail(29)
        return
    }
    if @not(@eq(zero_count, 0)) {
        fail(30)
        return
    }

    output_fd i32 = 0
    output_fd, status = wasi_open_write(scratch_base, output_path)
    if @not(@eq(status, 0)) {
        wasi_close(input_fd)
        fail(15)
        return
    }

    done bool = false
    loop {
        if done break
        chunk [u8] = .{}
        count usize = 0
        chunk, count, status = wasi_read(scratch_base, input_fd, 4096)
        if @not(@eq(status, 0)) {
            wasi_close(output_fd)
            wasi_close(input_fd)
            fail(16)
            return
        }
        if @eq(count, 0) {
            done = true
        } else {
            stdout_count usize = 0
            stdout_count, status = wasi_write(scratch_base, 1, chunk)
            if @not(@eq(status, 0)) {
                wasi_close(output_fd)
                wasi_close(input_fd)
                fail(17)
                return
            }
            file_count usize = 0
            file_count, status = wasi_write(scratch_base, output_fd, chunk)
            if @not(@eq(status, 0)) {
                wasi_close(output_fd)
                wasi_close(input_fd)
                fail(18)
                return
            }
        }
    }

    status = wasi_close(output_fd)
    if @not(@eq(status, 0)) {
        wasi_close(input_fd)
        fail(19)
        return
    }
    status = wasi_close(input_fd)
    if @not(@eq(status, 0)) {
        fail(20)
        return
    }
}
