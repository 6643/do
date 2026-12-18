expected_token_count() -> usize {
    return 4
}

expected_expression_node_count() -> usize {
    return 5
}

expected_emitted_expression() -> [u8] {
    return "add(add(1,2),3)"
}

expected_diagnostic_code() -> i32 {
    return 7
}

expected_diagnostic_offset() -> usize {
    return 4
}

expected_diagnostic_message() -> [u8] {
    return "expected expression"
}
