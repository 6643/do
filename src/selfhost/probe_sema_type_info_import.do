analyze_module_graph = @lib("./sema.do", analyze_module_graph)

start() {
    count usize = 0
    diagnostic i32 = 0
    offset usize = 0
    count, diagnostic, offset = analyze_module_graph(0, 0, 0, 0, 0, 0, 0)
    _ = count
    _ = diagnostic
    _ = offset
}
