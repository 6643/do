//! Semantic analysis — public entry and orchestration.
const std = @import("std");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const sema_error = @import("sema_error.zig");
const sema_tokens = @import("sema_tokens.zig");
const sema_function_signatures = @import("sema_function_signatures.zig");
const sema_function_calls = @import("sema_function_calls.zig");
const sema_function_lambdas = @import("sema_function_lambdas.zig");
const sema_structures = @import("sema_structures.zig");
const sema_imports = @import("sema_imports.zig");
const sema_type_checks = @import("sema_type_checks.zig");
const sema_control_flow = @import("sema_control_flow.zig");
const sema_field_checks = @import("sema_field_checks.zig");
const sema_constraints = @import("sema_constraints.zig");
const sema_async = @import("sema_async.zig");
const sema_result = @import("sema_result.zig");
const sema_resource_ownership = @import("sema_resource_ownership.zig");

pub const ErrorSite = sema_error.ErrorSite;

pub fn take_last_error_site() ?ErrorSite {
    return sema_error.take_last_error_site();
}

pub const CheckOptions = struct {
    /// A private compiler target can own the complete async-host shape check
    /// so its route-specific diagnostic is emitted before generic registry
    /// diagnostics. All ordinary callers retain the default validation.
    defer_async_map_validation: bool = false,
};

pub fn check_program(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
) !void {
    return check_program_with_options(allocator, program, tokens, .{});
}

pub fn check_program_with_options(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    options: CheckOptions,
) !void {
    sema_error.clear_last_error_site();
    if (program.source_len == 0) return error.EmptySource;
    if (program.token_count == 0) return error.EmptyTokenStream;
    try sema_function_signatures.check_private_l_value_assign(tokens);
    try sema_function_signatures.check_func_decl_naming(tokens);
    try sema_function_signatures.check_legacy_async_declarations(tokens);
    try sema_function_signatures.check_func_return_arrow_syntax(tokens);
    try sema_function_signatures.check_async_function_return_types(tokens);
    try sema_function_signatures.check_start_decl_syntax(tokens);
    try sema_function_signatures.check_func_param_names(allocator, tokens);
    try sema_function_signatures.check_inline_func_param_types(tokens);
    try sema_function_signatures.check_synth_error_func_param_types(tokens);
    try sema_function_signatures.check_func_param_type_restrictions(tokens);
    try sema_function_signatures.check_func_signature_conflicts(allocator, tokens);
    try sema_structures.check_path_access(tokens);
    try sema_structures.check_field_segment_positions(tokens);
    try sema_imports.check_host_imports(allocator, tokens);
    if (!options.defer_async_map_validation) {
        try sema_imports.check_p3_async_host_imports(allocator, tokens);
    }
    try sema_imports.check_local_imports(tokens);
    if (program.top_level_count == 0) return sema_tokens.mark_error_at(tokens, 0, error.NoTopLevelDecl);

    try sema_type_checks.check_type_decl_naming(tokens);
    try sema_type_checks.check_type_decl_name_conflicts(allocator, tokens);
    try sema_type_checks.check_error_decl_branches(tokens);
    try sema_type_checks.check_top_value_decl_names(tokens);
    try sema_structures.check_struct_field_names(allocator, tokens);
    try sema_type_checks.check_type_refs(tokens);
    try sema_resource_ownership.check_resource_ownership(allocator, tokens);
    try sema_type_checks.check_async_container_type_refs(tokens);
    try sema_type_checks.check_result_type_refs(tokens);
    try sema_type_checks.check_parenthesized_type_args(tokens);
    try sema_type_checks.check_parenthesized_types(tokens);
    try sema_type_checks.check_generic_type_arg_arity(tokens);
    try sema_structures.check_generic_struct_ctor_type_args(tokens);
    try sema_structures.check_tuple_ctor_arity(tokens);
    try sema_structures.check_tuple_destructure_arity(tokens);
    try sema_structures.check_tuple_get_index(tokens);
    try sema_structures.check_literal_storage_bounds(tokens);
    try sema_type_checks.check_forbidden_source_type_names(tokens);
    try sema_type_checks.check_bare_nil_types(tokens);
    try sema_result.check_result_constructor_context(tokens);
    try sema_async.check_await_context(tokens);
    if (!options.defer_async_map_validation) {
        try sema_async.check_async_ownership(allocator, tokens);
    }
    try sema_async.check_implicit_future_creation(tokens);
    try sema_type_checks.check_inline_func_type_union_branches(tokens);
    try sema_type_checks.check_duplicate_union_branches(tokens);
    try sema_structures.check_struct_ctor_fields(allocator, tokens);
    try sema_structures.check_path_index_segments(tokens);
    try sema_structures.check_direct_path_source(tokens);
    try sema_constraints.check_constraint_layout(tokens);
    try sema_type_checks.check_unbound_type_param_refs(tokens);
    try sema_function_calls.check_spread_call_targets(allocator, tokens);
    try sema_function_calls.check_generic_call_inference(allocator, program, tokens);
    try sema_type_checks.check_synth_error_type_positions(tokens);
    try sema_function_calls.check_line_string_root_positions(program, tokens);
    try sema_type_checks.check_upper_value_exprs(program, tokens);
    try sema_function_calls.check_single_value_positions(allocator, program, tokens);
    try sema_function_calls.check_known_condition_bool_sites(allocator, program, tokens);
    try sema_function_calls.check_known_if_branch_types(allocator, program, tokens);
    try sema_function_calls.check_conditional_assignment_targets(program, tokens);
    try sema_function_calls.check_if_value_block_scope(allocator, program, tokens);
    try sema_function_lambdas.check_lambda_usage(allocator, program, tokens);
    try sema_function_lambdas.check_lambda_overload_calls(allocator, program, tokens);
    try sema_function_calls.check_is_type_args(tokens);
    try sema_function_calls.check_as_type_args(tokens);
    try sema_control_flow.check_loop_header(tokens);
    try sema_field_checks.check_field_reflection(allocator, tokens);
    try sema_control_flow.check_loop_labels(allocator, tokens);
    try sema_control_flow.check_defer_stmts(allocator, tokens);
    try sema_constraints.check_assignment_constraints(allocator, tokens);
}

test "program accepts a nested CLI stdin stream host declaration" {
    const source =
        \\stdin_read = @host_func("wasi:cli/stdin@0.3.0-rc-2025-09-16", "read-via-stream", () -> Tuple<Stream<u8>, Future<Result<nil, StdinError>>>)
        \\StdinError error = Io | IllegalByteSequence | Pipe
        \\
        \\run() -> nil {
        \\    handles Tuple<Stream<u8>, Future<Result<nil, StdinError>>> = stdin_read()
        \\    reader Stream<u8> = @get(handles, 0)
        \\    completion Future<Result<nil, StdinError>> = @get(handles, 1)
        \\    pending Future<Result<u8, nil>> = @next(reader)
        \\    item Result<u8, nil> = @await(pending)
        \\    _ = item
        \\    @cancel(completion)
        \\}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    try check_program(std.testing.allocator, program, tokens);
}

test "private async map build option defers route-owned validation" {
    const source =
        \\submit = @host_async_func("demo:map-async-probe/api@0.1.0", "submit", (u64) -> u32)
        \\
        \\run() -> u32 {
        \\    return 0
        \\}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    try std.testing.expectError(
        error.P3AsyncHostSignatureMismatch,
        check_program(std.testing.allocator, program, tokens),
    );
    try check_program_with_options(std.testing.allocator, program, tokens, .{
        .defer_async_map_validation = true,
    });
}

test "diagnostic C16-A complete program check" {
    const source = @embedFile("test/compile_ok/564_gc_wit_managed_record_host_boundary.do");
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);
    try check_program(std.testing.allocator, program, tokens);
}

test "program accepts an HTTP body stream completion tuple" {
    const source =
        \\consume_body = @host_func("wasi:http/types@0.3.0-rc-2025-09-16", "response.consume-body", (HttpResponse) -> Tuple<Stream<u8>, Future<Result<option<trailers>, HttpError>>>)
        \\HttpResponse = @wasi_resource("http/types/response", { .id i64 })
        \\HttpError error = HttpFailure
        \\
        \\run(response HttpResponse) -> nil {
        \\    handles Tuple<Stream<u8>, Future<Result<option<trailers>, HttpError>>> = consume_body(response)
        \\    reader Stream<u8> = @get(handles, 0)
        \\    completion Future<Result<option<trailers>, HttpError>> = @get(handles, 1)
        \\    pending Future<Result<u8, nil>> = @next(reader)
        \\    item Result<u8, nil> = @await(pending)
        \\    _ = item
        \\    @cancel(completion)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);
    try check_program(std.testing.allocator, program, tokens);
}
