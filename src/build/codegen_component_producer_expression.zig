const std = @import("std");
const lexer = @import("lexer.zig");

pub const SourceExpression = union(enum) {
    registered_sentinel,
    source_call: u32,
    source_parameter,
};

pub const InvocationArgument = union(enum) {
    constant: u32,
    producer_parameter: []const u8,
};

pub const RegisteredBody = union(enum) {
    sentinel,
    source_call: []const InvocationArgument,
};

/// Parse the producer body forms authorized by a registered descriptor.
/// A producer may return its registered sentinel, or bind exactly one result
/// from the selected host source using literal or producer-parameter args.
pub fn parse_registered_body(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    body_open: usize,
    body_close: usize,
    source_name: ?[]const u8,
    source_result_type: []const lexer.Token,
    producer_parameters: []const []const u8,
) (std.mem.Allocator.Error || error{UnsupportedProducerExpression})!RegisteredBody {
    if (body_open >= body_close or body_close >= tokens.len) return error.UnsupportedProducerExpression;
    if (is_registered_sentinel(tokens, body_open, body_close)) return .sentinel;
    const source_binding = source_name orelse return error.UnsupportedProducerExpression;

    const equals = find_token(tokens, body_open + 1, body_close, "=") orelse return error.UnsupportedProducerExpression;
    if (equals <= body_open + 2 or tokens[body_open + 1].kind != .ident) return error.UnsupportedProducerExpression;
    if (!equal_tokens(tokens[body_open + 2 .. equals], source_result_type)) {
        return error.UnsupportedProducerExpression;
    }
    const call_start = equals + 1;
    if (call_start + 1 >= body_close or !tok_eq(tokens[call_start], source_binding) or
        !tok_eq(tokens[call_start + 1], "(")) return error.UnsupportedProducerExpression;
    const call_close = find_matching(tokens, call_start + 1, "(", ")") orelse
        return error.UnsupportedProducerExpression;
    if (call_close + 5 != body_close or !tok_eq(tokens[call_close + 1], "return") or
        !tok_eq(tokens[call_close + 2], "Ok") or !tok_eq(tokens[call_close + 3], "(") or
        !tok_eq(tokens[call_close + 4], ")")) return error.UnsupportedProducerExpression;

    const arguments = try parse_invocation_arguments(allocator, tokens, call_start + 2, call_close, producer_parameters);
    return .{ .source_call = arguments };
}

fn is_registered_sentinel(tokens: []const lexer.Token, body_open: usize, body_close: usize) bool {
    return body_close == body_open + 5 and tok_eq(tokens[body_open + 1], "return") and
        tok_eq(tokens[body_open + 2], "Ok") and tok_eq(tokens[body_open + 3], "(") and
        tok_eq(tokens[body_open + 4], ")");
}

fn parse_invocation_arguments(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    start: usize,
    end: usize,
    producer_parameters: []const []const u8,
) (std.mem.Allocator.Error || error{UnsupportedProducerExpression})![]const InvocationArgument {
    var arguments: std.ArrayList(InvocationArgument) = .empty;
    errdefer arguments.deinit(allocator);
    if (start == end) return try arguments.toOwnedSlice(allocator);

    var cursor = start;
    while (cursor < end) {
        const token = tokens[cursor];
        if (token.kind == .number) {
            try arguments.append(allocator, .{ .constant = std.fmt.parseUnsigned(u32, token.lexeme, 10) catch
                return error.UnsupportedProducerExpression });
        } else if (token.kind == .ident and contains_name(producer_parameters, token.lexeme)) {
            try arguments.append(allocator, .{ .producer_parameter = token.lexeme });
        } else {
            return error.UnsupportedProducerExpression;
        }

        cursor += 1;
        if (cursor == end) break;
        if (!tok_eq(tokens[cursor], ",")) return error.UnsupportedProducerExpression;
        cursor += 1;
    }
    return try arguments.toOwnedSlice(allocator);
}

fn contains_name(names: []const []const u8, wanted: []const u8) bool {
    for (names) |name| {
        if (std.mem.eql(u8, name, wanted)) return true;
    }
    return false;
}

fn find_token(tokens: []const lexer.Token, start: usize, end: usize, wanted: []const u8) ?usize {
    for (tokens[start..end], start..) |token, index| {
        if (tok_eq(token, wanted)) return index;
    }
    return null;
}

fn equal_tokens(actual: []const lexer.Token, expected: []const lexer.Token) bool {
    if (actual.len != expected.len) return false;
    for (actual, expected) |left, right| {
        if (!tok_eq(left, right.lexeme)) return false;
    }
    return true;
}

pub fn replace_template_once(
    allocator: std.mem.Allocator,
    template: []const u8,
    old: []const u8,
    replacement: []const u8,
) ![]u8 {
    const offset = std.mem.indexOf(u8, template, old) orelse return error.UnsupportedProducerExpression;
    if (std.mem.indexOf(u8, template[offset + old.len ..], old) != null) {
        return error.UnsupportedProducerExpression;
    }
    return std.mem.replaceOwned(u8, allocator, template, old, replacement);
}

pub fn parse(
    tokens: []const lexer.Token,
    function_name: []const u8,
    error_name: []const u8,
    source_name: []const u8,
    result_type: []const u8,
) ?SourceExpression {
    return parse_result_type(tokens, function_name, error_name, source_name, result_type);
}

pub fn parse_typed(
    tokens: []const lexer.Token,
    function_name: []const u8,
    error_name: []const u8,
    source_name: []const u8,
    result_type: []const lexer.Token,
) ?SourceExpression {
    return parse_result_type(tokens, function_name, error_name, source_name, result_type);
}

fn parse_result_type(
    tokens: []const lexer.Token,
    function_name: []const u8,
    error_name: []const u8,
    source_name: []const u8,
    result_type: anytype,
) ?SourceExpression {
    const type_len = if (@TypeOf(result_type) == []const u8) 1 else result_type.len;
    if (type_len == 0) return null;
    var depth: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "{")) {
            depth += 1;
            continue;
        }
        if (tok_eq(tokens[idx], "}")) {
            if (depth != 0) depth -= 1;
            continue;
        }
        if (depth != 0 or !tok_eq(tokens[idx], function_name) or !tok_eq(tokens[idx + 1], "(")) continue;

        const params_close = find_matching(tokens, idx + 1, "(", ")") orelse return null;
        if (params_close + 9 >= tokens.len or params_close != idx + 4 or
            !tok_eq(tokens[idx + 2], "mode") or !tok_eq(tokens[idx + 3], "u32") or
            !tok_eq(tokens[params_close + 1], "-") or !tok_eq(tokens[params_close + 2], ">") or
            !tok_eq(tokens[params_close + 3], "Result") or !tok_eq(tokens[params_close + 4], "<") or
            !tok_eq(tokens[params_close + 5], "nil") or !tok_eq(tokens[params_close + 6], ",") or
            !tok_eq(tokens[params_close + 7], error_name) or !tok_eq(tokens[params_close + 8], ">") or
            !tok_eq(tokens[params_close + 9], "{")) return null;

        const body_open = params_close + 9;
        const body_close = find_matching(tokens, body_open, "{", "}") orelse return null;
        if (body_close == body_open + 5 and tok_eq(tokens[body_open + 1], "return") and
            tok_eq(tokens[body_open + 2], "Ok") and tok_eq(tokens[body_open + 3], "(") and
            tok_eq(tokens[body_open + 4], ")"))
        {
            return .registered_sentinel;
        }

        const assign = body_open + 2 + type_len;
        if (body_close != assign + 9 or tokens[body_open + 1].kind != .ident or
            !tok_eq(tokens[assign], "=") or !tok_eq(tokens[assign + 1], source_name) or
            !tok_eq(tokens[assign + 2], "(") or !tok_eq(tokens[assign + 4], ")") or
            !tok_eq(tokens[assign + 5], "return") or !tok_eq(tokens[assign + 6], "Ok") or
            !tok_eq(tokens[assign + 7], "(") or !tok_eq(tokens[assign + 8], ")")) return null;
        if (@TypeOf(result_type) == []const u8) {
            if (!tok_eq(tokens[body_open + 2], result_type)) return null;
        } else {
            for (tokens[body_open + 2 .. assign], result_type) |actual, expected| {
                if (!tok_eq(actual, expected.lexeme)) return null;
            }
        }
        const argument = tokens[assign + 3];
        if (argument.kind == .number) {
            return .{ .source_call = std.fmt.parseInt(u32, argument.lexeme, 10) catch return null };
        }
        if (tok_eq(argument, "mode")) return .source_parameter;
        return null;
    }
    return null;
}

fn find_matching(tokens: []const lexer.Token, open_idx: usize, open: []const u8, close: []const u8) ?usize {
    if (open_idx >= tokens.len or !tok_eq(tokens[open_idx], open)) return null;
    var depth: usize = 0;
    for (tokens[open_idx..], 0..) |token, offset| {
        if (tok_eq(token, open)) depth += 1;
        if (tok_eq(token, close)) {
            depth -= 1;
            if (depth == 0) return open_idx + offset;
        }
    }
    return null;
}

fn tok_eq(token: lexer.Token, expected: []const u8) bool {
    return std.mem.eql(u8, token.lexeme, expected);
}
