missing = @core_import("wasi_snapshot_preview1", "fd_write_unknown", (i32, i32, i32, i32) -> i32)

start() {
    status i32 = missing(1, 0, 1, 4)
}
