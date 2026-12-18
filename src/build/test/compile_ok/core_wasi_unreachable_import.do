fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)

write_unused() -> i32 {
    return fd_write(1, 0, 1, 4)
}

start() {
    return
}
