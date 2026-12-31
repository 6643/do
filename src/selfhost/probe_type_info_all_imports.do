load_module_graph = @lib("./module_graph.do", load_module_graph)
analyze_module_graph = @lib("./sema.do", analyze_module_graph)
emit_module_wasm = @lib("./codegen.do", emit_module_wasm)
wasi_scratch_init = @lib("wasi_p1_core.do", wasi_scratch_init)
proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)

start() {
    base usize = 0
    ok bool = false
    base, ok = wasi_scratch_init()
    count usize = 0
    diagnostic i32 = 0
    offset usize = 0
    count, diagnostic, offset = analyze_module_graph(base, base, 0, base, 0, base, 0)
    output_length usize = 0
    output_length, diagnostic, offset = emit_module_wasm(base, base, 0, base, 0, base, 0, base, 0)
    _ = load_module_graph
    _ = proc_exit
    _ = count
    _ = diagnostic
    _ = offset
    _ = ok
}
