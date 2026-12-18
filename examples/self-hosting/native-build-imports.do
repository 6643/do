emitted_text = @lib("./compiler_primitives_text_expected.do", expected_emitted_expression)
diagnostic_message = @lib("./compiler_primitives_text_expected.do", expected_diagnostic_message)

start() {
    ok bool = @eq(emitted_text(), "add(add(1,2),3)")
    ok = @and(ok, @eq(diagnostic_message(), "expected expression"))
    if @not(ok) {
        bad [i32] = .{}
        _ = @get(bad, 0)
        return
    }
}
