fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
writer = @lib("./core_wasi_imported_helper.do", write)

start() {
    status i32 = writer()
}
