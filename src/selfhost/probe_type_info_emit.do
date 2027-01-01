emit_type_info_function_body = @lib("./codegen.do", emit_type_info_function_body)

start() {
    body usize = 0
    diagnostic i32 = 0
    offset usize = 0
    body, diagnostic, offset = emit_type_info_function_body(0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
    _ = body
    _ = diagnostic
    _ = offset
}
