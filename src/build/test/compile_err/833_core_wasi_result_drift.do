fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> nil)

start() {
    fd_write(1, 0, 1, 4)
}
