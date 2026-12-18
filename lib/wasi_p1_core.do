args_sizes_get = @core_import("wasi_snapshot_preview1", "args_sizes_get", (i32, i32) -> i32)
args_get = @core_import("wasi_snapshot_preview1", "args_get", (i32, i32) -> i32)
path_open = @core_import("wasi_snapshot_preview1", "path_open", (i32, i32, i32, i32, i32, i64, i64, i32, i32) -> i32)
fd_read = @core_import("wasi_snapshot_preview1", "fd_read", (i32, i32, i32, i32) -> i32)
fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

wasi_scratch_init() -> usize, bool {
    old_pages usize = 0
    grew bool = false
    old_pages, grew = @linear_memory_grow(1)
    if @not(grew) {
        return 0, false
    }

    base usize = @mul(old_pages, 65536)
    return base, true
}

scratch_page(scratch_base usize) -> usize, bool {
    page_index usize = @shr(scratch_base, 16)
    if @not(@eq(@shl(page_index, 16), scratch_base)) {
        return 0, false
    }

    pages usize = @linear_memory_size_pages()
    if @ge(page_index, pages) {
        return 0, false
    }
    return scratch_base, true
}

wasi_arg_count(scratch_base usize) -> usize, i32 {
    base usize = 0
    scratch_ok bool = false
    base, scratch_ok = scratch_page(scratch_base)
    count usize = 0
    status i32 = 0
    if @not(scratch_ok) {
        status = 28
    }
    argc_address usize = @add(base, 0)
    buffer_size_address usize = @add(base, 4)
    if @eq(status, 0) {
        status = args_sizes_get(@as(i32, argc_address), @as(i32, buffer_size_address))
    }
    buffer_size usize = 0
    if @eq(status, 0) {
        count = @as(usize, @linear_memory_load_u32(argc_address))
        buffer_size = @as(usize, @linear_memory_load_u32(buffer_size_address))
    }
    if @and(@eq(status, 0), @not(@le(count, 64))) {
        status = 28
        count = 0
    }
    if @and(@eq(status, 0), @not(@le(buffer_size, 16384))) {
        status = 28
        count = 0
    }
    return count, status
}

wasi_arg(scratch_base usize, index usize) -> [u8], usize, i32 {
    base usize = 0
    scratch_ok bool = false
    base, scratch_ok = scratch_page(scratch_base)
    out [u8] = .{}
    length usize = 0
    status i32 = -1
    if @not(scratch_ok) {
        status = 28
    } else {
        status = 0
    }
    argc_address usize = @add(base, 0)
    buffer_size_address usize = @add(base, 4)
    if @eq(status, 0) {
        status = args_sizes_get(@as(i32, argc_address), @as(i32, buffer_size_address))
    }
    argc usize = 0
    buffer_size usize = 0
    if @eq(status, 0) {
        argc = @as(usize, @linear_memory_load_u32(argc_address))
        buffer_size = @as(usize, @linear_memory_load_u32(buffer_size_address))
    }
    if @and(@eq(status, 0), @not(@le(argc, 64))) {
        status = 28
    }
    if @and(@eq(status, 0), @not(@le(buffer_size, 16384))) {
        status = 28
    }
    if @and(@eq(status, 0), @ge(index, argc)) {
        status = 28
    }

    pointers_address usize = @add(base, 8)
    strings_address usize = @add(base, 512)
    if @eq(status, 0) {
        status = args_get(@as(i32, pointers_address), @as(i32, strings_address))
    }

    pointer_slot usize = @add(pointers_address, @mul(index, 4))
    string_address usize = 0
    strings_end usize = @add(strings_address, buffer_size)
    if @eq(status, 0) {
        string_address = @as(usize, @linear_memory_load_u32(pointer_slot))
    }
    if @and(@eq(status, 0), @not(@ge(string_address, strings_address))) {
        status = 28
    }
    if @and(@eq(status, 0), @ge(string_address, strings_end)) {
        status = 28
    }
    if @eq(status, 0) {
        loop {
            address usize = @add(string_address, length)
            if @ge(address, strings_end) {
                status = 28
                break
            }
            byte u8 = @linear_memory_load_u8(address)
            if @eq(byte, 0) break
            out = @put(out, byte)
            length = @add(length, 1)
        }
    }
    return out, length, status
}

copy_path_to_scratch(path [u8], base usize) -> usize, bool {
    length usize = @len(path)
    if @eq(length, 0) {
        return 0, false
    }
    if @ge(length, 4096) {
        return 0, false
    }

    path_address usize = @add(base, 16896)
    index usize = 0
    valid bool = true
    loop {
        if @ge(index, length) break
        byte u8 = @get(path, index)
        if @eq(byte, 0) {
            valid = false
            break
        }
        destination usize = @add(path_address, index)
        @linear_memory_store_u8(destination, byte)
        index = @add(index, 1)
    }
    if @not(valid) {
        return 0, false
    }
    nul_address usize = @add(path_address, length)
    @linear_memory_store_u8(nul_address, 0)
    return path_address, true
}

wasi_open_read(scratch_base usize, path [u8]) -> i32, i32 {
    base usize = 0
    scratch_ok bool = false
    base, scratch_ok = scratch_page(scratch_base)
    path_address usize = 0
    path_ok bool = false
    fd i32 = -1
    status i32 = 28
    if scratch_ok {
        path_address, path_ok = copy_path_to_scratch(path, base)
        if @not(path_ok) {
            status = 28
        } else {
            output_address usize = @add(base, 21000)
            status = path_open(3, 0, @as(i32, path_address), @as(i32, @len(path)), 0, 2, 0, 0, @as(i32, output_address))
            if @eq(status, 0) {
                raw_fd u32 = @linear_memory_load_u32(output_address)
                fd = @as(i32, raw_fd)
            }
        }
    }
    return fd, status
}

wasi_open_write(scratch_base usize, path [u8]) -> i32, i32 {
    base usize = 0
    scratch_ok bool = false
    base, scratch_ok = scratch_page(scratch_base)
    path_address usize = 0
    path_ok bool = false
    fd i32 = -1
    status i32 = 28
    if scratch_ok {
        path_address, path_ok = copy_path_to_scratch(path, base)
        if @not(path_ok) {
            status = 28
        } else {
            output_address usize = @add(base, 21000)
            status = path_open(3, 0, @as(i32, path_address), @as(i32, @len(path)), 9, 64, 0, 0, @as(i32, output_address))
            if @eq(status, 0) {
                raw_fd u32 = @linear_memory_load_u32(output_address)
                fd = @as(i32, raw_fd)
            }
        }
    }
    return fd, status
}

wasi_read(scratch_base usize, fd i32, capacity usize) -> [u8], usize, i32 {
    out [u8] = .{}
    count usize = 0
    if @eq(capacity, 0) {
        return out, 0, 28
    }

    status i32 = 0
    base usize = 0
    scratch_ok bool = false
    base, scratch_ok = scratch_page(scratch_base)
    if @not(scratch_ok) {
        status = 28
    }

    chunk_capacity usize = @min(capacity, 4096)
    vector_address usize = @add(base, 20992)
    count_address usize = @add(base, 21000)
    buffer_address usize = @add(base, 24576)
    if @eq(status, 0) {
        @linear_memory_store_u32(vector_address, @as(u32, buffer_address))
        @linear_memory_store_u32(@add(vector_address, 4), @as(u32, chunk_capacity))
        @linear_memory_store_u32(count_address, 0)
        status = fd_read(fd, @as(i32, vector_address), 1, @as(i32, count_address))
    }
    if @eq(status, 0) {
        count = @as(usize, @linear_memory_load_u32(count_address))
    }
    if @and(@eq(status, 0), @not(@le(count, chunk_capacity))) {
        status = 29
        count = 0
    }
    if @eq(status, 0) {
        index usize = 0
        loop {
            if @ge(index, count) break
            byte u8 = @linear_memory_load_u8(@add(buffer_address, index))
            out = @put(out, byte)
            index = @add(index, 1)
        }
    }
    return out, count, status
}

fd_write_once(fd i32, vector i32, count i32, result i32) -> i32 {
    return fd_write(fd, vector, count, result)
}

wasi_write_progress(requested usize, written usize) -> usize {
    if @not(@le(written, requested)) {
        return 0
    }
    return written
}

wasi_write_loop(scratch_base usize, fd i32, bytes [u8]) -> u64 {
    length usize = @len(bytes)
    offset usize = 0
    status i32 = 0
    base usize = 0
    scratch_ok bool = false
    if @not(@eq(length, 0)) {
        base, scratch_ok = scratch_page(scratch_base)
    }
    if @and(@not(@eq(length, 0)), @not(scratch_ok)) {
        status = 28
    }

    vector_address usize = @add(base, 20992)
    count_address usize = @add(base, 21000)
    buffer_address usize = @add(base, 24576)
    loop {
        if @or(@not(@eq(status, 0)), @ge(offset, length)) break
        remaining usize = @sub(length, offset)
        chunk_count usize = @min(remaining, 4096)
        index usize = 0
        loop {
            if @ge(index, chunk_count) break
            byte u8 = @get(bytes, @add(offset, index))
            @linear_memory_store_u8(@add(buffer_address, index), byte)
            index = @add(index, 1)
        }

        @linear_memory_store_u32(vector_address, @as(u32, buffer_address))
        @linear_memory_store_u32(@add(vector_address, 4), @as(u32, chunk_count))
        @linear_memory_store_u32(count_address, 0)
        status = fd_write_once(fd, @as(i32, vector_address), 1, @as(i32, count_address))
        written usize = 0
        if @eq(status, 0) {
            written = @as(usize, @linear_memory_load_u32(count_address))
        }
        progress usize = wasi_write_progress(chunk_count, written)
        if @and(@eq(status, 0), @eq(progress, 0)) {
            status = -1
        }
        if @and(@eq(status, 0), @not(@eq(progress, 0))) {
            offset = @add(offset, progress)
        }
    }
    status_bits u64 = @as(u64, status)
    offset_bits u64 = @as(u64, offset)
    return @add(@shl(status_bits, 32), offset_bits)
}

wasi_write(scratch_base usize, fd i32, bytes [u8]) -> usize, i32 {
    packed u64 = wasi_write_loop(scratch_base, fd, bytes)
    offset u32 = @as(u32, packed)
    status_bits u64 = @shr(packed, 32)
    return @as(usize, offset), @as(i32, status_bits)
}

wasi_close(fd i32) -> i32 {
    return fd_close(fd)
}

wasi_exit(code i32) {
    proc_exit(code)
}
