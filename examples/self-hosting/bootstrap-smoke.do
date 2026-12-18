proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
next_helper = @lib("./helper.do", helper)
start() {
    values [u8] = .{}
    values = @put(values, 65)
    byte u8 = @get(values, 0)
    result i32 = next_helper(41)
    if @eq(result, 42) {
        proc_exit(0)
    }
}
