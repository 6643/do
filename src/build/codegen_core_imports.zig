//! Pinned Core WASI Preview 1 imports used by ordinary GC Core modules.
const std = @import("std");
const generated_text = @import("codegen_text.zig");
const imports = @import("imports.zig");
const lexer = @import("lexer.zig");
const codegen_tokens = @import("codegen_tokens.zig");

const find_matching_in_range = codegen_tokens.find_matching_in_range;
const find_line_end = codegen_tokens.find_line_end;
const is_line_start = codegen_tokens.is_line_start;
const tok_eq = codegen_tokens.tok_eq;
const string_token_body = codegen_tokens.string_token_body;
const module_tokens_equal = codegen_tokens.module_tokens_equal;

pub const CoreImport = struct {
    source: []const u8,
    tokens: []const lexer.Token,
    alias: []const u8,
    member: []const u8,
    params: []const []const u8,
    result: ?[]const u8,
    wasm_alias: []const u8,
};

const CoreImportSpec = struct {
    member: []const u8,
    params: []const []const u8,
    result: ?[]const u8,
};

const core_import_specs = [_]CoreImportSpec{
    .{ .member = "args_sizes_get", .params = &.{ "i32", "i32" }, .result = "i32" },
    .{ .member = "args_get", .params = &.{ "i32", "i32" }, .result = "i32" },
    .{ .member = "path_open", .params = &.{ "i32", "i32", "i32", "i32", "i32", "i64", "i64", "i32", "i32" }, .result = "i32" },
    .{ .member = "fd_read", .params = &.{ "i32", "i32", "i32", "i32" }, .result = "i32" },
    .{ .member = "fd_write", .params = &.{ "i32", "i32", "i32", "i32" }, .result = "i32" },
    .{ .member = "fd_close", .params = &.{"i32"}, .result = "i32" },
    .{ .member = "proc_exit", .params = &.{"i32"}, .result = null },
};

pub fn validate_import_decl(tokens: []const lexer.Token, start_idx: usize, line_end: usize) !void {
    _ = try parse_import_decl(tokens, start_idx, line_end);
}

pub fn is_import_decl_start(tokens: []const lexer.Token, start_idx: usize) bool {
    if (start_idx + 3 >= tokens.len or !is_line_start(tokens, start_idx)) return false;
    if (!tok_eq(tokens[start_idx + 1], "=")) return false;
    if (!tok_eq(tokens[start_idx + 2], "@")) return false;
    if (tokens[start_idx + 3].kind != .ident) return false;
    return std.mem.eql(u8, tokens[start_idx + 3].lexeme, "core_import");
}

pub fn collect_for_program(
    allocator: std.mem.Allocator,
    entry_tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
    reachable_module_tokens: []const []const lexer.Token,
    out: *std.ArrayList(CoreImport),
) !void {
    try collect_module_imports(allocator, "entry", entry_tokens, out);
    if (module_graph) |graph| {
        for (graph.modules) |module| {
            if (module_tokens_equal(module.tokens, entry_tokens)) continue;
            if (!module_tokens_are_reachable(module.tokens, reachable_module_tokens)) continue;
            try collect_module_imports(allocator, module.path, module.tokens, out);
        }
    }
}

fn module_tokens_are_reachable(tokens: []const lexer.Token, reachable_module_tokens: []const []const lexer.Token) bool {
    for (reachable_module_tokens) |reachable_tokens| {
        if (module_tokens_equal(tokens, reachable_tokens)) return true;
    }
    return false;
}

pub fn collect_module_imports(
    allocator: std.mem.Allocator,
    source: []const u8,
    tokens: []const lexer.Token,
    out: *std.ArrayList(CoreImport),
) !void {
    var depth_brace: usize = 0;
    var index: usize = 0;
    while (index < tokens.len) : (index += 1) {
        if (tok_eq(tokens[index], "{")) {
            depth_brace += 1;
            continue;
        }
        if (tok_eq(tokens[index], "}")) {
            if (depth_brace > 0) depth_brace -= 1;
            continue;
        }
        if (depth_brace != 0 or !is_import_decl_start(tokens, index)) continue;

        const line_end = find_line_end(tokens, index);
        const parsed = try parse_import_decl(tokens, index, line_end);
        const wasm_alias = try std.fmt.allocPrint(allocator, "__core_{s}", .{parsed.member});
        errdefer allocator.free(wasm_alias);
        try out.append(allocator, .{
            .source = source,
            .tokens = tokens,
            .alias = tokens[index].lexeme,
            .member = parsed.member,
            .params = parsed.params,
            .result = parsed.result,
            .wasm_alias = wasm_alias,
        });
        index = line_end - 1;
    }
}

pub fn free_core_imports(allocator: std.mem.Allocator, core_imports: []const CoreImport) void {
    for (core_imports) |core_import| allocator.free(core_import.wasm_alias);
}

pub fn find_core_import_for_tokens(
    core_imports: []const CoreImport,
    tokens: []const lexer.Token,
    alias: []const u8,
) ?CoreImport {
    for (core_imports) |core_import| {
        if (!module_tokens_equal(core_import.tokens, tokens)) continue;
        if (std.mem.eql(u8, core_import.alias, alias)) return core_import;
    }
    return null;
}

pub fn emit_imports(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    core_imports: []const CoreImport,
) !void {
    for (core_imports, 0..) |core_import, index| {
        if (contains_same_import(core_imports[0..index], core_import)) continue;

        try generated_text.append_fmt(allocator, out, "  (import \"wasi_snapshot_preview1\" \"{[member]s}\" (func ${[alias]s}", .{
            .member = core_import.member,
            .alias = core_import.wasm_alias,
        });
        if (core_import.params.len != 0) {
            try out.appendSlice(allocator, " (param");
            for (core_import.params) |param| try generated_text.append_fmt(allocator, out, " {[param]s}", .{ .param = param });
            try out.appendSlice(allocator, ")");
        }
        if (core_import.result) |result| try generated_text.append_fmt(allocator, out, " (result {[result]s})", .{ .result = result });
        try out.appendSlice(allocator, "))\n");
    }
}

fn contains_same_import(core_imports: []const CoreImport, target: CoreImport) bool {
    for (core_imports) |core_import| {
        if (!std.mem.eql(u8, core_import.member, target.member)) continue;
        if (!optional_types_equal(core_import.result, target.result)) continue;
        if (core_import.params.len != target.params.len) continue;
        var params_equal = true;
        for (core_import.params, target.params) |left, right| {
            if (!std.mem.eql(u8, left, right)) {
                params_equal = false;
                break;
            }
        }
        if (params_equal) return true;
    }
    return false;
}

fn optional_types_equal(left: ?[]const u8, right: ?[]const u8) bool {
    if (left == null or right == null) return left == null and right == null;
    return std.mem.eql(u8, left.?, right.?);
}

const ParsedCoreImport = struct {
    member: []const u8,
    params: []const []const u8,
    result: ?[]const u8,
};

fn parse_import_decl(tokens: []const lexer.Token, start_idx: usize, line_end: usize) !ParsedCoreImport {
    if (start_idx + 9 >= line_end or !is_import_decl_start(tokens, start_idx)) return error.InvalidCoreImportDecl;
    if (tokens[start_idx].kind != .ident) return error.InvalidCoreImportDecl;
    if (!tok_eq(tokens[start_idx + 4], "(")) return error.InvalidCoreImportDecl;
    if (tokens[start_idx + 5].kind != .string or !tok_eq(tokens[start_idx + 6], ",")) return error.InvalidCoreImportDecl;
    if (tokens[start_idx + 7].kind != .string or !tok_eq(tokens[start_idx + 8], ",")) return error.InvalidCoreImportDecl;

    const namespace = string_token_body(tokens[start_idx + 5].lexeme) orelse return error.InvalidCoreImportDecl;
    const member = string_token_body(tokens[start_idx + 7].lexeme) orelse return error.InvalidCoreImportDecl;
    if (!std.mem.eql(u8, namespace, "wasi_snapshot_preview1")) return error.InvalidCoreImportDecl;

    const spec = find_import_spec(member) orelse return error.InvalidCoreImportDecl;
    const params_open = start_idx + 9;
    if (!tok_eq(tokens[params_open], "(")) return error.InvalidCoreImportDecl;
    const params_close = find_matching_in_range(tokens, params_open, "(", ")", line_end) catch return error.InvalidCoreImportDecl;
    if (params_close + 5 != line_end or !tok_eq(tokens[params_close + 1], "-") or
        !tok_eq(tokens[params_close + 2], ">") or !tok_eq(tokens[params_close + 4], ")"))
    {
        return error.InvalidCoreImportDecl;
    }
    if (tokens[params_close + 3].kind != .ident) return error.InvalidCoreImportDecl;
    if (!signature_params_equal(tokens, params_open + 1, params_close, spec.params)) return error.InvalidCoreImportDecl;

    const result_name = tokens[params_close + 3].lexeme;
    if (spec.result) |expected| {
        if (!std.mem.eql(u8, result_name, expected)) return error.InvalidCoreImportDecl;
    } else if (!std.mem.eql(u8, result_name, "nil")) {
        return error.InvalidCoreImportDecl;
    }

    return .{
        .member = spec.member,
        .params = spec.params,
        .result = spec.result,
    };
}

fn signature_params_equal(
    tokens: []const lexer.Token,
    start_idx: usize,
    end_idx: usize,
    expected: []const []const u8,
) bool {
    var token_idx = start_idx;
    for (expected, 0..) |expected_type, param_idx| {
        if (token_idx >= end_idx or tokens[token_idx].kind != .ident or
            !std.mem.eql(u8, tokens[token_idx].lexeme, expected_type)) return false;
        token_idx += 1;
        if (param_idx + 1 < expected.len) {
            if (token_idx >= end_idx or !tok_eq(tokens[token_idx], ",")) return false;
            token_idx += 1;
        }
    }
    return token_idx == end_idx;
}

fn find_import_spec(member: []const u8) ?CoreImportSpec {
    for (core_import_specs) |spec| if (std.mem.eql(u8, member, spec.member)) return spec;
    return null;
}

test "Core WASI imports accept and lower the pinned fd_write declaration" {
    const source =
        \\fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
        \\start() {
        \\    status i32 = fd_write(1, 0, 1, 4)
        \\}
    ;
    const tokens = try @import("lexer.zig").tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    var core_imports = std.ArrayList(CoreImport).empty;
    defer {
        free_core_imports(std.testing.allocator, core_imports.items);
        core_imports.deinit(std.testing.allocator);
    }
    try collect_module_imports(std.testing.allocator, "entry", tokens, &core_imports);
    try std.testing.expectEqual(@as(usize, 1), core_imports.items.len);
    try std.testing.expectEqualStrings("fd_write", core_imports.items[0].member);
    try std.testing.expectEqualStrings("__core_fd_write", core_imports.items[0].wasm_alias);
}

test "Core WASI imports pin every Preview 1 function signature" {
    const source =
        \\args_sizes_get = @core_import("wasi_snapshot_preview1", "args_sizes_get", (i32, i32) -> i32)
        \\args_get = @core_import("wasi_snapshot_preview1", "args_get", (i32, i32) -> i32)
        \\path_open = @core_import("wasi_snapshot_preview1", "path_open", (i32, i32, i32, i32, i32, i64, i64, i32, i32) -> i32)
        \\fd_read = @core_import("wasi_snapshot_preview1", "fd_read", (i32, i32, i32, i32) -> i32)
        \\fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
        \\fd_close = @core_import("wasi_snapshot_preview1", "fd_close", (i32) -> i32)
        \\proc_exit = @core_import("wasi_snapshot_preview1", "proc_exit", (i32) -> nil)
    ;
    const tokens = try @import("lexer.zig").tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    var core_imports = std.ArrayList(CoreImport).empty;
    defer {
        free_core_imports(std.testing.allocator, core_imports.items);
        core_imports.deinit(std.testing.allocator);
    }
    try collect_module_imports(std.testing.allocator, "entry", tokens, &core_imports);
    try std.testing.expectEqual(core_import_specs.len, core_imports.items.len);

    var wat = std.ArrayList(u8).empty;
    defer wat.deinit(std.testing.allocator);
    try emit_imports(std.testing.allocator, &wat, core_imports.items);
    const expected_proc_exit = "(import \"wasi_snapshot_preview1\" \"proc_exit\" (func $__core_proc_exit (param i32)))";
    try std.testing.expect(std.mem.indexOf(u8, wat.items, expected_proc_exit) != null);
}

test "Core WASI imports reject unknown namespaces and signature drift" {
    const sources = [_][]const u8{
        \\fd_write = @core_import("env", "fd_write", (i32, i32, i32, i32) -> i32)
        ,
        \\fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32) -> i32)
        ,
    };
    for (sources) |source| {
        const tokens = try @import("lexer.zig").tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);
        try std.testing.expectError(error.InvalidCoreImportDecl, validate_import_decl(tokens, 0, tokens.len));
    }
}

test "Core WASI imports are not collected from unreachable modules" {
    const entry_source =
        \\start() {
        \\    return
        \\}
    ;
    const unused_source =
        \\fd_write = @core_import("wasi_snapshot_preview1", "fd_write", (i32, i32, i32, i32) -> i32)
        \\write_unused() -> i32 {
        \\    return fd_write(1, 0, 1, 4)
        \\}
    ;
    const entry_tokens = try @import("lexer.zig").tokenize(std.testing.allocator, entry_source);
    defer std.testing.allocator.free(entry_tokens);
    const unused_tokens = try @import("lexer.zig").tokenize(std.testing.allocator, unused_source);
    defer std.testing.allocator.free(unused_tokens);

    var modules = [_]imports.ModuleRecord{
        .{
            .path = "lib/unused_core_wasi.do",
            .source = unused_source,
            .owns_source = false,
            .tokens = unused_tokens,
            .owns_tokens = false,
        },
    };
    const graph = imports.ModuleGraph{
        .allocator = std.testing.allocator,
        .dep_root = "deps",
        .modules = &modules,
    };

    var core_imports = std.ArrayList(CoreImport).empty;
    defer {
        free_core_imports(std.testing.allocator, core_imports.items);
        core_imports.deinit(std.testing.allocator);
    }
    try collect_for_program(std.testing.allocator, entry_tokens, &graph, &.{}, &core_imports);
    try std.testing.expectEqual(@as(usize, 0), core_imports.items.len);
}
