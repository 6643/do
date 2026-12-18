write_core = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)

write() -> i32 {
    return write_core(1, 0, 1, 4)
}

start() {
    return
}
