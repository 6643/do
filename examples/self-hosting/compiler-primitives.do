expected_token_count = @lib("./compiler_primitives_expected.do", expected_token_count)
expected_expression_node_count = @lib("./compiler_primitives_expected.do", expected_expression_node_count)
expected_diagnostic_code = @lib("./compiler_primitives_expected.do", expected_diagnostic_code)
expected_diagnostic_offset = @lib("./compiler_primitives_expected.do", expected_diagnostic_offset)
expected_emitted_expression = @lib("./compiler_primitives_text_expected.do", expected_emitted_expression)
expected_diagnostic_message = @lib("./compiler_primitives_text_expected.do", expected_diagnostic_message)

Token {
    kind i32
    source_start usize
    source_len usize
}

ExprNode {
    kind i32
    token_index usize
    left usize
    right usize
}

CompileIssue {
    code i32
    source_offset usize
    expected_kind i32
}

append_bytes(output [u8], bytes [u8]) -> [u8] {
    next [u8] = output
    loop byte, _ = bytes {
        next = @put(next, byte)
    }
    return next
}

append_source_span(output [u8], source [u8], source_start usize, source_len usize) -> [u8] {
    next [u8] = output
    index usize = 0
    loop {
        if @ge(index, source_len) break
        byte u8 = @get(source, @add(source_start, index))
        next = @put(next, byte)
        index = @add(index, 1)
    }
    return next
}

emit_expression(
    source [u8],
    token_starts [usize],
    token_lengths [usize],
    node_kinds [i32],
    node_left [usize],
    node_right [usize],
    node_tokens [usize],
    root_index usize,
) -> [u8] {
    event_kinds [i32] = .{}
    event_nodes [usize] = .{}
    event_links [usize] = .{}
    output [u8] = .{}
    top usize = 0

    event_kinds = @put(event_kinds, 1)
    event_nodes = @put(event_nodes, root_index)
    event_links = @put(event_links, top)
    top = @len(event_kinds)

    loop {
        if @eq(top, 0) break
        slot usize = @sub(top, 1)
        event_kind i32 = @get(event_kinds, slot)
        node_index usize = @get(event_nodes, slot)
        top = @get(event_links, slot)

        if @eq(event_kind, 2) {
            output = @put(output, 44)
        } else if @eq(event_kind, 3) {
            output = @put(output, 41)
        } else {
            node_kind i32 = @get(node_kinds, node_index)
            if @eq(node_kind, 1) {
                token_index usize = @get(node_tokens, node_index)
                token_start usize = @get(token_starts, token_index)
                token_length usize = @get(token_lengths, token_index)
                output = append_source_span(output, source, token_start, token_length)
            } else if @eq(node_kind, 2) {
                output = append_bytes(output, "add(")

                event_kinds = @put(event_kinds, 3)
                event_nodes = @put(event_nodes, node_index)
                event_links = @put(event_links, top)
                top = @len(event_kinds)

                event_kinds = @put(event_kinds, 1)
                event_nodes = @put(event_nodes, @get(node_right, node_index))
                event_links = @put(event_links, top)
                top = @len(event_kinds)

                event_kinds = @put(event_kinds, 2)
                event_nodes = @put(event_nodes, node_index)
                event_links = @put(event_links, top)
                top = @len(event_kinds)

                event_kinds = @put(event_kinds, 1)
                event_nodes = @put(event_nodes, @get(node_left, node_index))
                event_links = @put(event_links, top)
                top = @len(event_kinds)
            } else {
                return .{}
            }
        }
    }

    return output
}

parse_nested_tokens(encoded i32, remaining i32, depth i32, consumed usize) -> usize {
    if @eq(remaining, 0) return @add(@mul(depth, 10), consumed)

    token_kind i32 = @rem(encoded, 4)
    rest i32 = @div(encoded, 4)
    depth_delta i32 = @sub(2, token_kind)
    next_depth i32 = @add(depth, depth_delta)
    next_remaining i32 = @sub(remaining, 1)
    next_consumed usize = @add(consumed, 1)
    return parse_nested_tokens(rest, next_remaining, next_depth, next_consumed)
}

test "token records grow through parallel source span arrays" {
    token_kinds [i32] = .{}
    token_starts [usize] = .{}
    token_lengths [usize] = .{}
    token_kinds = @put(token_kinds, 1)
    token_starts = @put(token_starts, 0)
    token_lengths = @put(token_lengths, 1)
    token_kinds = @put(token_kinds, 2)
    token_starts = @put(token_starts, 2)
    token_lengths = @put(token_lengths, 1)
    token_kinds = @put(token_kinds, 1)
    token_starts = @put(token_starts, 4)
    token_lengths = @put(token_lengths, 1)
    token_kinds = @put(token_kinds, 3)
    token_starts = @put(token_starts, 5)
    token_lengths = @put(token_lengths, 0)

    token Token = Token{kind = @get(token_kinds, 2), source_start = @get(token_starts, 2), source_len = @get(token_lengths, 2)}
    ok bool = @eq(@len(token_kinds), expected_token_count())
    ok = @and(ok, @eq(@get(token, .kind), 1))
    ok = @and(ok, @eq(@get(token, .source_start), 4))
    ok = @and(ok, @eq(@get(token, .source_len), 1))
    if ok return
}

test "nested expression nodes emit deterministic text iteratively" {
    source [u8] = "1 + 2 + 3"
    token_kinds [i32] = .{1, 2, 1, 2, 1}
    token_starts [usize] = .{0, 2, 4, 6, 8}
    token_lengths [usize] = .{1, 1, 1, 1, 1}
    node_kinds [i32] = .{1, 1, 2, 1, 2}
    node_tokens [usize] = .{0, 2, 0, 4, 0}
    node_left [usize] = .{0, 0, 0, 0, 2}
    node_right [usize] = .{0, 0, 1, 0, 3}
    emitted [u8] = emit_expression(source, token_starts, token_lengths, node_kinds, node_left, node_right, node_tokens, 4)
    ok bool = @eq(@len(node_kinds), expected_expression_node_count())
    ok = @and(ok, @eq(@get(node_kinds, 2), 2))
    ok = @and(ok, @eq(@get(node_kinds, 4), 2))
    ok = @and(ok, @eq(@get(token_kinds, 1), 2))
    ok = @and(ok, @eq(emitted, expected_emitted_expression()))
    if ok return
}

test "tail-recursive parser consumes and balances nested delimiters" {
    // Token kinds: open=1, leaf=2, close=3, packed low digit first in base 4.
    parsed_state usize = parse_nested_tokens(997, 5, 0, 0)
    if @eq(parsed_state, 5) return
}

test "diagnostic retains code span and expected token" {
    issue CompileIssue = CompileIssue{code = 7, source_offset = 4, expected_kind = 1}
    message [u8] = "expected expression"
    ok bool = @eq(@get(issue, .code), expected_diagnostic_code())
    ok = @and(ok, @eq(@get(issue, .source_offset), expected_diagnostic_offset()))
    ok = @and(ok, @eq(message, expected_diagnostic_message()))
    ok = @and(ok, @eq(@get(issue, .expected_kind), 1))
    if ok return
}
