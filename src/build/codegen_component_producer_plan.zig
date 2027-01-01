const std = @import("std");
const lexer = @import("lexer.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const producer_expression = @import("codegen_component_producer_expression.zig");
const legacy_payload = @import("codegen_component_producer_legacy_payload.zig");

pub const ProducerEntryParameter = struct {
    role: p3_async_manifest.ProducerEntryRole,
    name: []const u8,
    core_type: []const u8,
};

pub const ProducerWitIdentity = struct {
    package: []const u8,
    interface: []const u8,
    operation: []const u8,
    world: []const u8,
    parameter: []const u8,
};

pub const HostImportBinding = struct {
    local_name: []const u8,
    locator: []const u8,
    member: []const u8,
    core_params: []const []const u8,
    core_results: []const []const u8,
};

pub const SourceInvocationArgument = union(enum) {
    constant: u32,
    producer_parameter: []const u8,
    generated_index: struct {
        parameter: ?[]const u8,
        maximum: u32,
    },
};

pub const SourceInvocation = union(enum) {
    none,
    descriptor_generated: []const SourceInvocationArgument,
    guest_call: []const SourceInvocationArgument,
};

pub const ProducerPlan = struct {
    arena: *std.heap.ArenaAllocator,
    owner_allocator: std.mem.Allocator,
    descriptor_id: []const u8,
    descriptor_hash: []const u8,
    wit: ProducerWitIdentity,
    source_tokens: []const lexer.Token,
    contract: producer_contract.ProducerContract,
    cancellation: p3_async_manifest.ProducerCancellation,
    canonical_markers: []const []const u8,
    mode_admission: ?p3_async_manifest.ProducerModeAdmission,
    mode_error_codes: []const p3_async_manifest.ProducerModeErrorCode,
    entry_parameters: []const ProducerEntryParameter,
    entry_function_name: []const u8,
    source_result_type: []const u8,
    sink_result_type: []const u8,
    source_invocation: SourceInvocation,
    output_construction: ?p3_async_manifest.ProducerOutputNode,
    sink_async_import_name: []const u8,
    stream: p3_async_manifest.StreamCanonical,
    source_binding: ?HostImportBinding,
    sink_binding: HostImportBinding,

    pub fn analyze(
        allocator: std.mem.Allocator,
        tokens: []const lexer.Token,
        registry: p3_async_manifest.Registry,
    ) (error{ NoRegisteredProducerDescriptor, UnsupportedGenericProducerPlan } || std.mem.Allocator.Error)!ProducerPlan {
        const arena = try allocator.create(std.heap.ArenaAllocator);
        arena.* = std.heap.ArenaAllocator.init(allocator);
        errdefer {
            arena.deinit();
            allocator.destroy(arena);
        }
        const arena_allocator = arena.allocator();

        const sink = find_unique_descriptor_sink(tokens, registry) orelse {
            if (has_registered_producer_sink(tokens, registry)) return error.UnsupportedGenericProducerPlan;
            return error.NoRegisteredProducerDescriptor;
        };
        const descriptor = sink.descriptor;
        const view = producer_contract.producer_descriptor_view(arena_allocator, descriptor) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedGenericProducerPlan,
        };
        const contract = legacy_payload.normalize(arena_allocator, descriptor, view.contract) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.UnsupportedGenericProducerPlan,
        };
        const stream = descriptor.canonical.stream orelse return error.UnsupportedGenericProducerPlan;
        if (!stream_matches_sink(stream, contract.sink)) return error.UnsupportedGenericProducerPlan;
        const owned_stream = try clone_stream_canonical(arena_allocator, stream);
        const sink_matches = sink_signature_matches(arena_allocator, tokens, sink.binding, descriptor);
        const payload_type_matches = try sink_payload_type_matches(
            arena_allocator,
            tokens,
            sink.binding,
            contract,
        );
        const cleanup_matches = cleanup_actions_match(descriptor, contract);
        if (!valid_wit_hash(view.descriptor_hash) or !sink_matches or
            !payload_type_matches or !cleanup_matches)
        {
            return error.UnsupportedGenericProducerPlan;
        }

        const entry = find_producer_entry(tokens, view.entry_params) orelse return error.UnsupportedGenericProducerPlan;
        if (!input_policy_matches_entry(view.input, view.entry_params)) return error.UnsupportedGenericProducerPlan;
        const source_binding = find_source_binding(tokens, view.source, view.source_binding_required) orelse
            return error.UnsupportedGenericProducerPlan;
        const expected_host_binding_count: usize = if (view.source_binding_required) 2 else 1;
        if (count_host_bindings(tokens) != expected_host_binding_count) {
            return error.UnsupportedGenericProducerPlan;
        }
        const source_result_type = if (source_binding.binding) |binding|
            try duplicate_token_range(arena_allocator, tokens, binding.result_start, binding.result_end)
        else
            try arena_allocator.dupe(u8, "");
        if (source_binding.binding) |binding| {
            if (!source_signature_matches(tokens, binding) or
                !source_result_matches(arena_allocator, descriptor, contract, tokens, binding, sink.binding))
            {
                return error.UnsupportedGenericProducerPlan;
            }
        }

        const source_invocation = try analyze_source_invocation(
            arena_allocator,
            tokens,
            entry,
            view.entry_params,
            source_binding.binding,
            source_result_type,
            view.input,
            contract,
        );
        const output_construction = if (descriptor.canonical.output_construction) |construction|
            try clone_output_node(arena_allocator, construction)
        else
            null;
        const mode_admission = try clone_mode_admission(arena_allocator, descriptor.canonical);
        const mode_error_codes = try clone_mode_error_codes(arena_allocator, descriptor.canonical);
        const cancellation = descriptor.canonical.producer_cancellation;

        const entry_parameters = try clone_entry_parameters(arena_allocator, view.entry_params);
        const owned_source_binding = if (source_binding.binding) |binding|
            try clone_host_binding(arena_allocator, binding, view.source)
        else
            null;
        const owned_sink_binding = try clone_host_binding(arena_allocator, sink.binding, .{
            .module = descriptor.locator,
            .import_name = descriptor.member,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        });
        const owned_invocation = source_invocation;
        const owned_descriptor_id = try arena_allocator.dupe(u8, view.descriptor_id);
        const owned_descriptor_hash = try arena_allocator.dupe(u8, view.descriptor_hash);
        const owned_wit = ProducerWitIdentity{
            .package = try arena_allocator.dupe(u8, descriptor.wit.package),
            .interface = try arena_allocator.dupe(u8, descriptor.wit.interface),
            .operation = try arena_allocator.dupe(u8, descriptor.wit.operation),
            .world = try arena_allocator.dupe(u8, descriptor.wit.world),
            .parameter = try arena_allocator.dupe(u8, descriptor.wit.parameter),
        };
        const owned_source_tokens = try clone_source_tokens(arena_allocator, tokens);
        return .{
            .arena = arena,
            .owner_allocator = allocator,
            .descriptor_id = owned_descriptor_id,
            .descriptor_hash = owned_descriptor_hash,
            .wit = owned_wit,
            .source_tokens = owned_source_tokens,
            .contract = contract,
            .cancellation = .{
                .before_write_modes = try arena_allocator.dupe(u32, cancellation.before_write_modes),
                .after_write_modes = try arena_allocator.dupe(u32, cancellation.after_write_modes),
                .result = cancellation.result,
            },
            .canonical_markers = try clone_string_slice(arena_allocator, descriptor.canonical.producer_markers),
            .mode_admission = mode_admission,
            .mode_error_codes = mode_error_codes,
            .entry_parameters = entry_parameters,
            .entry_function_name = try arena_allocator.dupe(u8, entry.name),
            .source_result_type = try arena_allocator.dupe(u8, source_result_type),
            .sink_result_type = try arena_allocator.dupe(u8, descriptor.result),
            .source_invocation = owned_invocation,
            .output_construction = output_construction,
            .sink_async_import_name = try arena_allocator.dupe(u8, descriptor.canonical.async_import_name),
            .stream = owned_stream,
            .source_binding = owned_source_binding,
            .sink_binding = owned_sink_binding,
        };
    }

    pub fn deinit(self: *ProducerPlan) void {
        self.arena.deinit();
        self.owner_allocator.destroy(self.arena);
        self.* = undefined;
    }
};

fn clone_mode_admission(
    allocator: std.mem.Allocator,
    canonical: p3_async_manifest.Canonical,
) std.mem.Allocator.Error!?p3_async_manifest.ProducerModeAdmission {
    const source = if (canonical.producer) |producer|
        producer.mode_admission
    else if (canonical.parameterized_owned_record_pair_producer) |producer|
        producer.mode_admission
    else
        null;
    const admission = source orelse return null;
    return switch (admission) {
        .reject_values => |values| .{ .reject_values = try allocator.dupe(u32, values) },
        .max_value => |value| .{ .max_value = value },
        .allow_values => |values| .{ .allow_values = try allocator.dupe(u32, values) },
    };
}

fn clone_mode_error_codes(
    allocator: std.mem.Allocator,
    canonical: p3_async_manifest.Canonical,
) std.mem.Allocator.Error![]const p3_async_manifest.ProducerModeErrorCode {
    const source = if (canonical.producer) |producer| producer.mode_error_codes else &.{};
    return try allocator.dupe(p3_async_manifest.ProducerModeErrorCode, source);
}

fn clone_source_tokens(allocator: std.mem.Allocator, tokens: []const lexer.Token) std.mem.Allocator.Error![]const lexer.Token {
    const cloned = try allocator.alloc(lexer.Token, tokens.len);
    for (tokens, cloned) |token, *target| {
        target.* = .{
            .kind = token.kind,
            .lexeme = try allocator.dupe(u8, token.lexeme),
            .line = token.line,
            .col = token.col,
        };
    }
    return cloned;
}

fn stream_matches_sink(stream: p3_async_manifest.StreamCanonical, sink: producer_contract.SinkContract) bool {
    return std.mem.eql(u8, stream.read.import_name, sink.read_import) and
        std.mem.eql(u8, stream.write.import_name, sink.write_import) and
        std.mem.eql(u8, stream.drop_writable.import_name, sink.drop_import);
}

fn clone_stream_canonical(
    allocator: std.mem.Allocator,
    stream: p3_async_manifest.StreamCanonical,
) std.mem.Allocator.Error!p3_async_manifest.StreamCanonical {
    return .{
        .element = try allocator.dupe(u8, stream.element),
        .new = try clone_stream_operation(allocator, stream.new),
        .cancel_read = try clone_stream_operation(allocator, stream.cancel_read),
        .cancel_write = try clone_stream_operation(allocator, stream.cancel_write),
        .drop_readable = try clone_stream_operation(allocator, stream.drop_readable),
        .drop_writable = try clone_stream_operation(allocator, stream.drop_writable),
        .read = try clone_stream_operation(allocator, stream.read),
        .write = try clone_stream_operation(allocator, stream.write),
    };
}

fn clone_stream_operation(
    allocator: std.mem.Allocator,
    operation: p3_async_manifest.StreamOperation,
) std.mem.Allocator.Error!p3_async_manifest.StreamOperation {
    return .{
        .import_name = try allocator.dupe(u8, operation.import_name),
        .core_params = try clone_string_slice(allocator, operation.core_params),
        .core_results = try clone_string_slice(allocator, operation.core_results),
    };
}

fn clone_output_node(
    allocator: std.mem.Allocator,
    node: p3_async_manifest.ProducerOutputNode,
) std.mem.Allocator.Error!p3_async_manifest.ProducerOutputNode {
    return switch (node) {
        .source_call => |arguments| blk: {
            const cloned = try allocator.alloc(p3_async_manifest.ProducerOutputScalar, arguments.arguments.len);
            for (arguments.arguments, cloned) |argument, *target| target.* = try clone_output_scalar(allocator, argument);
            break :blk .{ .source_call = .{
                .result_type = try allocator.dupe(u8, arguments.result_type),
                .arguments = cloned,
            } };
        },
        .scalar => |expression| .{ .scalar = try clone_output_scalar(allocator, expression) },
        .record => |fields| blk: {
            const cloned = try allocator.alloc(p3_async_manifest.ProducerOutputField, fields.len);
            for (fields, cloned) |field, *target| {
                const child = try clone_output_node_ptr(allocator, field.value);
                target.* = .{ .name = try allocator.dupe(u8, field.name), .value = child };
            }
            break :blk .{ .record = cloned };
        },
        .tuple => |elements| blk: {
            const cloned = try allocator.alloc(*const p3_async_manifest.ProducerOutputNode, elements.len);
            for (elements, cloned) |element, *target| target.* = try clone_output_node_ptr(allocator, element);
            break :blk .{ .tuple = cloned };
        },
        .stream_sequence => |sequence| blk: {
            const writes = try allocator.alloc(*const p3_async_manifest.ProducerOutputNode, sequence.writes.len);
            for (sequence.writes, writes) |write, *target| target.* = try clone_output_node_ptr(allocator, write);
            break :blk .{ .stream_sequence = .{ .writes = writes } };
        },
        .variant => |variant| .{ .variant = .{
            .case_name = try allocator.dupe(u8, variant.case_name),
            .payload = if (variant.payload) |payload| try clone_output_node_ptr(allocator, payload) else null,
        } },
        .list => |list| .{ .list = .{
            .length = switch (list.length) {
                .fixed => |value| .{ .fixed = value },
                .parameter => |name| .{ .parameter = try allocator.dupe(u8, name) },
                .batch_length => |index| .{ .batch_length = index },
                .expression => |value| .{ .expression = try clone_output_scalar(allocator, value) },
            },
            .element = try clone_output_node_ptr(allocator, list.element),
        } },
    };
}

fn clone_output_node_ptr(
    allocator: std.mem.Allocator,
    node: *const p3_async_manifest.ProducerOutputNode,
) std.mem.Allocator.Error!*const p3_async_manifest.ProducerOutputNode {
    const cloned = try allocator.create(p3_async_manifest.ProducerOutputNode);
    cloned.* = try clone_output_node(allocator, node.*);
    return cloned;
}

fn clone_output_scalar(
    allocator: std.mem.Allocator,
    expression: p3_async_manifest.ProducerOutputScalar,
) std.mem.Allocator.Error!p3_async_manifest.ProducerOutputScalar {
    return switch (expression) {
        .literal => |literal| .{ .literal = .{
            .core_type = try allocator.dupe(u8, literal.core_type),
            .bits = literal.bits,
        } },
        .parameter => |name| .{ .parameter = try allocator.dupe(u8, name) },
        .index => .{ .index = {} },
        .add => |operation| .{ .add = .{
            .left = try clone_output_scalar_ptr(allocator, operation.left),
            .right = try clone_output_scalar_ptr(allocator, operation.right),
        } },
        .multiply => |operation| .{ .multiply = .{
            .left = try clone_output_scalar_ptr(allocator, operation.left),
            .right = try clone_output_scalar_ptr(allocator, operation.right),
        } },
        .conditional => |conditional| .{ .conditional = .{
            .parameter = try allocator.dupe(u8, conditional.parameter),
            .equals = conditional.equals,
            .when_true = try clone_output_scalar_ptr(allocator, conditional.when_true),
            .when_false = try clone_output_scalar_ptr(allocator, conditional.when_false),
        } },
    };
}

fn clone_output_scalar_ptr(
    allocator: std.mem.Allocator,
    expression: *const p3_async_manifest.ProducerOutputScalar,
) std.mem.Allocator.Error!*const p3_async_manifest.ProducerOutputScalar {
    const cloned = try allocator.create(p3_async_manifest.ProducerOutputScalar);
    cloned.* = try clone_output_scalar(allocator, expression.*);
    return cloned;
}

const ParsedHostBinding = struct {
    local_name: []const u8,
    locator: []const u8,
    member: []const u8,
    signature_open: usize,
    signature_close: usize,
    result_start: usize,
    result_end: usize,
    kind: HostBindingKind,
};

const HostBindingKind = enum { sync, async };

const SelectedDescriptorSink = struct {
    descriptor: p3_async_manifest.Descriptor,
    binding: ParsedHostBinding,
};

const SourceBindingSelection = struct {
    binding: ?ParsedHostBinding,
};

const ProducerEntrySelection = struct {
    name: []const u8,
    params_open: usize,
    params_close: usize,
    body_open: usize,
    body_close: usize,
};

fn find_unique_descriptor_sink(
    tokens: []const lexer.Token,
    registry: p3_async_manifest.Registry,
) ?SelectedDescriptorSink {
    var selected: ?SelectedDescriptorSink = null;
    for (tokens, 0..) |_, index| {
        const binding = parse_host_binding_at(tokens, index) orelse continue;
        if (binding.kind != .async) continue;
        const descriptor = registry.find(binding.locator, binding.member) orelse continue;
        if (descriptor.canonical.producer_entry_params.len == 0) continue;
        if (selected != null) return null;
        selected = .{ .descriptor = descriptor, .binding = binding };
    }
    return selected;
}

fn has_registered_producer_sink(tokens: []const lexer.Token, registry: p3_async_manifest.Registry) bool {
    for (tokens, 0..) |_, index| {
        const binding = parse_host_binding_at(tokens, index) orelse continue;
        if (binding.kind != .async) continue;
        const descriptor = registry.find(binding.locator, binding.member) orelse continue;
        if (descriptor.canonical.producer_entry_params.len != 0) return true;
    }
    return false;
}

fn find_source_binding(
    tokens: []const lexer.Token,
    source: producer_contract.SourceContract,
    required: bool,
) ?SourceBindingSelection {
    var selected: ?ParsedHostBinding = null;
    var count: usize = 0;
    for (tokens, 0..) |_, index| {
        const binding = parse_host_binding_at(tokens, index) orelse continue;
        if (!std.mem.eql(u8, binding.locator, source.module) or
            !std.mem.eql(u8, binding.member, source.import_name)) continue;
        if (binding.kind != .sync) return null;
        selected = binding;
        count += 1;
    }
    if (required and count != 1) return null;
    if (!required and count != 0) return null;
    return .{ .binding = selected };
}

fn count_host_bindings(tokens: []const lexer.Token) usize {
    var count: usize = 0;
    for (tokens, 0..) |_, index| {
        if (parse_host_binding_at(tokens, index) != null) count += 1;
    }
    return count;
}

fn parse_host_binding_at(tokens: []const lexer.Token, index: usize) ?ParsedHostBinding {
    if (index + 9 >= tokens.len or tokens[index].kind != .ident or
        !tok_eq(tokens[index + 1], "=") or !tok_eq(tokens[index + 2], "@") or
        (!tok_eq(tokens[index + 3], "host_func") and !tok_eq(tokens[index + 3], "host_async_func")) or
        !tok_eq(tokens[index + 4], "(") or tokens[index + 5].kind != .string or
        !tok_eq(tokens[index + 6], ",") or tokens[index + 7].kind != .string or
        !tok_eq(tokens[index + 8], ",") or !tok_eq(tokens[index + 9], "(")) return null;

    const signature_close = find_matching(tokens, index + 9, "(", ")") orelse return null;
    const binding_close = find_matching(tokens, index + 4, "(", ")") orelse return null;
    if (signature_close + 1 >= binding_close or !tok_eq(tokens[signature_close + 1], "-") or
        !tok_eq(tokens[signature_close + 2], ">")) return null;
    const locator = string_body(tokens[index + 5]) orelse return null;
    const member = string_body(tokens[index + 7]) orelse return null;
    return .{
        .local_name = tokens[index].lexeme,
        .locator = locator,
        .member = member,
        .signature_open = index + 9,
        .signature_close = signature_close,
        .result_start = signature_close + 3,
        .result_end = binding_close,
        .kind = if (tok_eq(tokens[index + 3], "host_async_func")) .async else .sync,
    };
}

fn sink_signature_matches(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    binding: ParsedHostBinding,
    descriptor: p3_async_manifest.Descriptor,
) bool {
    if (descriptor.params.len != 1 or !valid_core_signature(descriptor.canonical.core_params) or
        !valid_core_signature(descriptor.canonical.core_results)) return false;
    const open = binding.signature_open;
    const close = binding.signature_close;
    if (close <= open + 4 or !tok_eq(tokens[open + 1], "StreamWriter") or
        !tok_eq(tokens[open + 2], "<") or !tok_eq(tokens[close - 1], ">")) return false;

    if (p3_async_manifest.recursive_producer_variant_wit(descriptor.locator) == null) {
        const expected_payload = do_type_for_stream_parameter(allocator, descriptor.params[0]) catch return false;
        defer allocator.free(expected_payload);
        const expected_tokens = lexer.tokenize(allocator, expected_payload) catch return false;
        defer allocator.free(expected_tokens);
        if (!equal_token_ranges(tokens[open + 3 .. close - 1], expected_tokens)) return false;
    }

    const expected_result = [_][]const u8{ "Result", "<", "nil", ",", "ProducerError", ">" };
    const result_start = close + 3;
    return result_start <= binding.result_end and
        equal_token_lexemes(tokens[result_start..binding.result_end], &expected_result);
}

const DoTypeRange = struct {
    start: usize,
    end: usize,
};

const DoRecordRange = struct {
    open: usize,
    close: usize,
};

const DoRecordField = struct {
    name: []const u8,
    type_range: DoTypeRange,
};

fn sink_payload_type_matches(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    binding: ParsedHostBinding,
    contract: producer_contract.ProducerContract,
) std.mem.Allocator.Error!bool {
    const source_type = switch (contract.payload) {
        .measured => |payload| payload.source_type,
        else => return false,
    };
    if (binding.signature_close <= binding.signature_open + 4) return false;

    return try do_type_matches_abi_type(
        allocator,
        tokens,
        source_type,
        .{ .start = binding.signature_open + 3, .end = binding.signature_close - 1 },
        0,
    );
}

fn do_type_matches_abi_type(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    source_type: anytype,
    actual: DoTypeRange,
    depth: usize,
) std.mem.Allocator.Error!bool {
    if (depth >= 64) return false;
    switch (source_type.kind()) {
        .unit => return do_type_is_nil(tokens, actual),
        .scalar => {
            const scalar = source_type.scalar_kind() orelse return false;
            const actual_name = simple_type_name(tokens, actual) orelse return false;
            return std.mem.eql(u8, actual_name, do_type_for_scalar_kind(scalar));
        },
        .text => {
            const actual_name = simple_type_name(tokens, actual) orelse return false;
            return std.mem.eql(u8, actual_name, "text");
        },
        .resource => return do_resource_type_matches(allocator, tokens, source_type, actual),
        .record => {
            const name = simple_type_name(tokens, actual) orelse return false;
            const declaration = find_do_record_range(tokens, name) orelse return false;
            const count = source_type.record_field_count() orelse return false;
            var index: usize = 0;
            while (index < count) : (index += 1) {
                const expected_field = source_type.record_field_at(index) orelse return false;
                const actual_field = do_record_field_at(tokens, declaration, index) orelse return false;
                if (!std.mem.eql(u8, expected_field.name, actual_field.name)) return false;
                if (!try do_type_matches_abi_type(
                    allocator,
                    tokens,
                    expected_field.value,
                    actual_field.type_range,
                    depth + 1,
                )) return false;
            }
            return do_record_field_at(tokens, declaration, count) == null;
        },
        .list => {
            const element = source_type.list_element() orelse return false;
            const child = do_single_type_argument(tokens, actual, &.{ "List", "list" }) orelse
                do_array_type_argument(tokens, actual) orelse return false;
            return try do_type_matches_abi_type(allocator, tokens, element, child, depth + 1);
        },
        .option => {
            const child = do_single_type_argument(tokens, actual, &.{ "Option", "option" }) orelse
                do_option_type_argument(tokens, actual) orelse return false;
            return try do_type_matches_abi_type(
                allocator,
                tokens,
                source_type.option_value() orelse return false,
                child,
                depth + 1,
            );
        },
        .tuple => {
            const count = source_type.tuple_element_count() orelse return false;
            if (!do_generic_type_has_arity(tokens, actual, &.{ "Tuple", "tuple" }, count)) return false;
            for (0..count) |index| {
                const element = source_type.tuple_element_at(index) orelse return false;
                const child = do_generic_argument_at(tokens, actual, &.{ "Tuple", "tuple" }, index) orelse return false;
                if (!try do_type_matches_abi_type(allocator, tokens, element, child, depth + 1)) return false;
            }
            return true;
        },
        .result => {
            const ok_type = source_type.result_ok();
            const err_type = source_type.result_err();
            if (!do_generic_type_has_arity(tokens, actual, &.{ "Result", "result" }, 2)) return false;
            var argument_index: usize = 0;
            if (ok_type) |ok| {
                const child = do_generic_argument_at(tokens, actual, &.{ "Result", "result" }, argument_index) orelse return false;
                if (!try do_type_matches_abi_type(allocator, tokens, ok, child, depth + 1)) return false;
            } else {
                const child = do_generic_argument_at(tokens, actual, &.{ "Result", "result" }, argument_index) orelse return false;
                if (!do_type_is_nil(tokens, child)) return false;
            }
            argument_index += 1;
            if (err_type) |err| {
                const child = do_generic_argument_at(tokens, actual, &.{ "Result", "result" }, argument_index) orelse return false;
                if (!try do_type_matches_abi_type(allocator, tokens, err, child, depth + 1)) return false;
            } else {
                const child = do_generic_argument_at(tokens, actual, &.{ "Result", "result" }, argument_index) orelse return false;
                if (!do_type_is_nil(tokens, child)) return false;
            }
            return true;
        },
        .map => {
            const key = source_type.map_key() orelse return false;
            const value = source_type.map_value() orelse return false;
            if (!do_generic_type_has_arity(tokens, actual, &.{ "Map", "map", "HashMap" }, 2)) return false;
            const key_type = do_generic_argument_at(tokens, actual, &.{ "Map", "map", "HashMap" }, 0) orelse return false;
            if (!try do_type_matches_abi_type(allocator, tokens, key, key_type, depth + 1)) return false;
            const value_type = do_generic_argument_at(tokens, actual, &.{ "Map", "map", "HashMap" }, 1) orelse return false;
            return try do_type_matches_abi_type(allocator, tokens, value, value_type, depth + 1);
        },
        .variant => {
            const count = source_type.variant_case_count() orelse return false;
            if (count == 0 or !do_type_range_is_valid(tokens, actual)) return false;
            var start = actual.start;
            for (0..count) |index| {
                const case = source_type.variant_case_at(index) orelse return false;
                const end = top_level_union_case_end(tokens, .{ .start = start, .end = actual.end }) orelse return false;
                const child = DoTypeRange{ .start = start, .end = end };
                if (case.payload) |payload| {
                    if (!try do_type_matches_abi_type(allocator, tokens, payload, child, depth + 1)) return false;
                } else if (!do_type_is_nil(tokens, child)) return false;
                if (index + 1 == count) return end == actual.end;
                if (end == actual.end) return false;
                start = end + 1;
            }
            unreachable;
        },
    }
}

fn do_type_for_scalar_kind(kind: anytype) []const u8 {
    return switch (kind) {
        .bool => "bool",
        .u8 => "u8",
        .u16 => "u16",
        .u32 => "u32",
        .u64 => "u64",
        .i8 => "s8",
        .i16 => "s16",
        .i32 => "s32",
        .i64 => "s64",
        .f32 => "f32",
        .f64 => "f64",
    };
}

fn do_type_is_nil(tokens: []const lexer.Token, actual: DoTypeRange) bool {
    const actual_name = simple_type_name(tokens, actual) orelse return false;
    return std.mem.eql(u8, actual_name, "nil");
}

fn do_resource_type_matches(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    source_type: anytype,
    actual: DoTypeRange,
) std.mem.Allocator.Error!bool {
    const expected_mode = source_type.resource_mode() orelse return false;
    var actual_mode = expected_mode;
    var resource_type = actual;
    if (do_type_constructor(tokens, actual, &.{ "own", "borrow" })) |constructor| {
        actual_mode = if (std.mem.eql(u8, constructor, "borrow")) .borrow else .own;
        resource_type = do_generic_argument_at(tokens, actual, &.{ "own", "borrow" }, 0) orelse return false;
        if (!do_generic_type_has_arity(tokens, actual, &.{ "own", "borrow" }, 1)) return false;
    }
    if (expected_mode != actual_mode) return false;
    const expected_name = try do_type_for_resource_name(
        allocator,
        source_type.resource_name() orelse return false,
    );
    defer allocator.free(expected_name);
    return if (simple_type_name(tokens, resource_type)) |actual_name|
        std.mem.eql(u8, actual_name, expected_name)
    else
        false;
}

fn do_single_type_argument(
    tokens: []const lexer.Token,
    actual: DoTypeRange,
    constructors: []const []const u8,
) ?DoTypeRange {
    if (!do_generic_type_has_arity(tokens, actual, constructors, 1)) return null;
    return do_generic_argument_at(tokens, actual, constructors, 0);
}

fn do_array_type_argument(tokens: []const lexer.Token, actual: DoTypeRange) ?DoTypeRange {
    if (!do_type_range_is_valid(tokens, actual) or actual.end <= actual.start + 2 or
        !tok_eq(tokens[actual.start], "[") or !tok_eq(tokens[actual.end - 1], "]")) return null;
    return .{ .start = actual.start + 1, .end = actual.end - 1 };
}

fn do_option_type_argument(tokens: []const lexer.Token, actual: DoTypeRange) ?DoTypeRange {
    const separator = top_level_union_case_end(tokens, actual) orelse return null;
    if (separator == actual.start or separator + 2 != actual.end or
        !tok_eq(tokens[separator + 1], "nil")) return null;
    return .{ .start = actual.start, .end = separator };
}

fn top_level_union_case_end(tokens: []const lexer.Token, actual: DoTypeRange) ?usize {
    if (!do_type_range_is_valid(tokens, actual)) return null;
    var angle_depth: usize = 0;
    var bracket_depth: usize = 0;
    var paren_depth: usize = 0;
    for (tokens[actual.start..actual.end], actual.start..) |token, index| {
        if (tok_eq(token, "<")) angle_depth += 1;
        if (tok_eq(token, ">")) {
            if (angle_depth == 0) return null;
            angle_depth -= 1;
        }
        if (tok_eq(token, "[")) bracket_depth += 1;
        if (tok_eq(token, "]")) {
            if (bracket_depth == 0) return null;
            bracket_depth -= 1;
        }
        if (tok_eq(token, "(")) paren_depth += 1;
        if (tok_eq(token, ")")) {
            if (paren_depth == 0) return null;
            paren_depth -= 1;
        }
        if (tok_eq(token, "|") and angle_depth == 0 and bracket_depth == 0 and paren_depth == 0) return index;
    }
    if (angle_depth != 0 or bracket_depth != 0 or paren_depth != 0) return null;
    return actual.end;
}

fn do_generic_type_has_arity(
    tokens: []const lexer.Token,
    actual: DoTypeRange,
    constructors: []const []const u8,
    arity: usize,
) bool {
    if (do_type_constructor(tokens, actual, constructors) == null) return false;
    for (0..arity) |index| {
        if (do_generic_argument_at(tokens, actual, constructors, index) == null) return false;
    }
    return do_generic_argument_at(tokens, actual, constructors, arity) == null;
}

fn do_type_constructor(
    tokens: []const lexer.Token,
    actual: DoTypeRange,
    constructors: []const []const u8,
) ?[]const u8 {
    if (!do_type_range_is_valid(tokens, actual) or actual.end <= actual.start + 2 or
        !tok_eq(tokens[actual.start + 1], "<") or
        !tok_eq(tokens[actual.end - 1], ">")) return null;
    for (constructors) |constructor| {
        if (tok_eq(tokens[actual.start], constructor)) return constructor;
    }
    return null;
}

fn do_generic_argument_at(
    tokens: []const lexer.Token,
    actual: DoTypeRange,
    constructors: []const []const u8,
    wanted_index: usize,
) ?DoTypeRange {
    if (do_type_constructor(tokens, actual, constructors) == null) return null;
    const inner_start = actual.start + 2;
    const inner_end = actual.end - 1;
    var segment_start = inner_start;
    var segment_index: usize = 0;
    var angle_depth: usize = 0;
    var bracket_depth: usize = 0;
    var paren_depth: usize = 0;
    var selected: ?DoTypeRange = null;
    for (tokens[inner_start..inner_end], inner_start..) |token, index| {
        if (tok_eq(token, "<")) angle_depth += 1;
        if (tok_eq(token, ">")) {
            if (angle_depth == 0) return null;
            angle_depth -= 1;
        }
        if (tok_eq(token, "[")) bracket_depth += 1;
        if (tok_eq(token, "]")) {
            if (bracket_depth == 0) return null;
            bracket_depth -= 1;
        }
        if (tok_eq(token, "(")) paren_depth += 1;
        if (tok_eq(token, ")")) {
            if (paren_depth == 0) return null;
            paren_depth -= 1;
        }
        if (tok_eq(token, ",") and angle_depth == 0 and bracket_depth == 0 and paren_depth == 0) {
            if (segment_start == index) return null;
            if (segment_index == wanted_index) selected = .{ .start = segment_start, .end = index };
            segment_index += 1;
            segment_start = index + 1;
        }
    }
    if (angle_depth != 0 or bracket_depth != 0 or paren_depth != 0 or segment_start >= inner_end) return null;
    if (segment_index == wanted_index) selected = .{ .start = segment_start, .end = inner_end };
    return selected;
}

fn simple_type_name(tokens: []const lexer.Token, actual: DoTypeRange) ?[]const u8 {
    if (!do_type_range_is_valid(tokens, actual) or actual.end != actual.start + 1 or
        tokens[actual.start].kind != .ident) return null;
    return tokens[actual.start].lexeme;
}

fn do_type_range_is_valid(tokens: []const lexer.Token, actual: DoTypeRange) bool {
    return actual.start < actual.end and actual.end <= tokens.len;
}

fn find_do_record_range(tokens: []const lexer.Token, name: []const u8) ?DoRecordRange {
    for (tokens, 0..) |token, index| {
        if (token.kind != .ident or token.col != 1 or index + 1 >= tokens.len or
            !std.mem.eql(u8, token.lexeme, name) or !tok_eq(tokens[index + 1], "{")) continue;
        const close = find_matching(tokens, index + 1, "{", "}") orelse return null;
        return .{ .open = index + 1, .close = close };
    }
    return null;
}

fn do_record_field_at(
    tokens: []const lexer.Token,
    declaration: DoRecordRange,
    wanted_index: usize,
) ?DoRecordField {
    var cursor = declaration.open + 1;
    var field_index: usize = 0;
    while (cursor < declaration.close) {
        const field_token = tokens[cursor];
        if (field_token.kind != .ident or field_token.lexeme.len < 2 or field_token.lexeme[0] != '.') {
            cursor += 1;
            continue;
        }
        const type_start = cursor + 1;
        var type_end = type_start;
        while (type_end < declaration.close) : (type_end += 1) {
            const next = tokens[type_end];
            if (next.kind == .ident and next.lexeme.len >= 2 and next.lexeme[0] == '.') break;
        }
        if (type_start == type_end) return null;
        if (field_index == wanted_index) return .{
            .name = field_token.lexeme[1..],
            .type_range = .{ .start = type_start, .end = type_end },
        };
        field_index += 1;
        cursor = type_end;
    }
    return null;
}

fn find_producer_entry(
    tokens: []const lexer.Token,
    expected_params: []const p3_async_manifest.ProducerEntryParam,
) ?ProducerEntrySelection {
    var selected: ?ProducerEntrySelection = null;
    for (tokens, 0..) |token, index| {
        if (token.kind != .ident or !tok_eq(token, "produce") or index + 1 >= tokens.len or
            !tok_eq(tokens[index + 1], "(")) continue;
        const params_close = find_matching(tokens, index + 1, "(", ")") orelse return null;
        if (params_close + 3 >= tokens.len or !tok_eq(tokens[params_close + 1], "-") or
            !tok_eq(tokens[params_close + 2], ">")) continue;
        const body_open = find_next_token(tokens, params_close + 3, "{") orelse return null;
        const body_close = find_matching(tokens, body_open, "{", "}") orelse return null;
        if (selected != null or !entry_parameters_match(tokens, index + 1, params_close, expected_params) or
            !entry_result_matches(tokens, params_close + 3, body_open)) return null;
        selected = .{
            .name = token.lexeme,
            .params_open = index + 1,
            .params_close = params_close,
            .body_open = body_open,
            .body_close = body_close,
        };
    }
    const entry = selected orelse return null;
    return if (has_empty_start_function(tokens)) entry else null;
}

fn entry_parameters_match(
    tokens: []const lexer.Token,
    open: usize,
    close: usize,
    expected: []const p3_async_manifest.ProducerEntryParam,
) bool {
    var cursor = open + 1;
    for (expected, 0..) |parameter, index| {
        if (cursor + 1 >= close or tokens[cursor].kind != .ident or
            !std.mem.eql(u8, tokens[cursor].lexeme, parameter.name)) return false;
        const expected_type = do_type_for_core(parameter.core_type) orelse return false;
        if (!tok_eq(tokens[cursor + 1], expected_type)) return false;
        cursor += 2;
        if (index + 1 < expected.len) {
            if (cursor >= close or !tok_eq(tokens[cursor], ",")) return false;
            cursor += 1;
        }
    }
    return cursor == close;
}

fn entry_result_matches(tokens: []const lexer.Token, result_start: usize, body_open: usize) bool {
    const expected = [_][]const u8{ "Result", "<", "nil", ",", "ProducerError", ">" };
    return equal_token_lexemes(tokens[result_start..body_open], &expected);
}

fn has_empty_start_function(tokens: []const lexer.Token) bool {
    var found = false;
    for (tokens, 0..) |token, index| {
        if (token.kind != .ident or !tok_eq(token, "start") or index + 2 >= tokens.len or
            !tok_eq(tokens[index + 1], "(") or !tok_eq(tokens[index + 2], ")")) continue;
        const body_open = find_next_token(tokens, index + 3, "{") orelse return false;
        const body_close = find_matching(tokens, body_open, "{", "}") orelse return false;
        if (found or body_close != body_open + 1) return false;
        found = true;
    }
    return found;
}

fn analyze_source_invocation(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    entry: ProducerEntrySelection,
    entry_params: []const p3_async_manifest.ProducerEntryParam,
    source_binding: ?ParsedHostBinding,
    source_result_type: []const u8,
    input: producer_contract.ProducerInputPolicy,
    contract: producer_contract.ProducerContract,
) (error{UnsupportedGenericProducerPlan} || std.mem.Allocator.Error)!SourceInvocation {
    const parameter_names = try producer_parameter_names(allocator, tokens, entry.params_open, entry.params_close);
    defer allocator.free(parameter_names);
    const source_result_tokens = if (source_binding) |binding|
        tokens[binding.result_start..binding.result_end]
    else
        &.{};
    const parsed = producer_expression.parse_registered_body(
        allocator,
        tokens,
        entry.body_open,
        entry.body_close,
        if (source_binding) |binding| binding.local_name else null,
        source_result_tokens,
        parameter_names,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.UnsupportedProducerExpression => return error.UnsupportedGenericProducerPlan,
    };
    return switch (parsed) {
        .sentinel => if (source_binding != null)
            .{ .descriptor_generated = try generated_source_arguments(allocator, input, entry_params, source_result_type.len != 0, contract) }
        else
            .none,
        .source_call => |arguments| .{ .guest_call = try clone_expression_arguments(allocator, arguments) },
    };
}

fn source_signature_matches(tokens: []const lexer.Token, binding: ParsedHostBinding) bool {
    const open = binding.signature_open;
    const close = binding.signature_close;
    return binding.kind == .sync and close == open + 2 and tok_eq(tokens[open + 1], "u32") and
        binding.result_start < binding.result_end;
}

fn source_result_matches(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    contract: producer_contract.ProducerContract,
    tokens: []const lexer.Token,
    source: ParsedHostBinding,
    sink: ParsedHostBinding,
) bool {
    const actual = tokens[source.result_start..source.result_end];
    if (p3_async_manifest.recursive_producer_variant_wit(descriptor.locator) != null) {
        return equal_token_ranges(actual, tokens[sink.signature_open + 3 .. sink.signature_close - 1]);
    }
    const expected = if (descriptor.canonical.recursive_payload != null or contract.source.core_results.len == 0)
        do_type_for_stream_parameter(allocator, descriptor.params[0]) catch return false
    else if (contract.ownership.leaves.len != 0)
        do_type_for_resource_name(allocator, contract.ownership.leaves[0].resource) catch return false
    else
        return false;
    defer allocator.free(expected);
    const expected_tokens = lexer.tokenize(allocator, expected) catch return false;
    defer allocator.free(expected_tokens);
    return equal_token_ranges(actual, expected_tokens);
}

fn cleanup_actions_match(
    descriptor: p3_async_manifest.Descriptor,
    contract: producer_contract.ProducerContract,
) bool {
    const drop_import = if (descriptor.canonical.producer) |producer|
        producer.resource_drop_import
    else if (descriptor.canonical.parameterized_owned_record_pair_producer) |producer|
        producer.resource_drop_import
    else
        null;
    if (drop_import) |expected| {
        if (expected.len == 0) {
            if (contract.ownership.leaves.len != 0) return false;
            if (descriptor.canonical.recursive_payload) |payload| return payload.resource_actions.len == 0;
            return false;
        }
        for (contract.ownership.leaves) |leaf| {
            if (!std.mem.eql(u8, leaf.drop_import, expected)) return false;
        }
        if (contract.ownership.leaves.len != 0) return true;
        if (descriptor.canonical.recursive_payload) |payload| return payload.resource_actions.len == 0;
        return false;
    }
    return contract.ownership.leaves.len == 0;
}

fn payload_generation_limit(contract: producer_contract.ProducerContract) u32 {
    return switch (contract.payload) {
        .scalar, .record => 1,
        .list => |layout| layout.max_items,
        .measured => |payload| if (payload.list_allocations.len == 0)
            1
        else
            payload.list_allocations[0].max_items,
    };
}

fn input_policy_matches_entry(
    input: producer_contract.ProducerInputPolicy,
    entry_params: []const p3_async_manifest.ProducerEntryParam,
) bool {
    return switch (input) {
        .none => true,
        .runtime_count => |policy| role_core_type_matches(entry_params, .count, policy.parameter),
        .runtime_mode => |policy| role_core_type_matches(entry_params, .mode, policy.parameter),
        .batch => |policy| role_core_type_matches(entry_params, .mode, policy.mode_parameter),
        .parameterized_pair => |policy| role_core_type_matches(entry_params, .mode, policy.mode_parameter) and
            role_core_type_matches(entry_params, .left_seed, policy.left_seed_parameter) and
            role_core_type_matches(entry_params, .right_seed, policy.right_seed_parameter),
    };
}

fn role_core_type_matches(
    entry_params: []const p3_async_manifest.ProducerEntryParam,
    role: p3_async_manifest.ProducerEntryRole,
    expected_do_type: []const u8,
) bool {
    for (entry_params) |parameter| {
        if (parameter.role != role) continue;
        return std.mem.eql(u8, do_type_for_core(parameter.core_type) orelse return false, expected_do_type);
    }
    return false;
}

fn role_parameter_name(
    entry_params: []const p3_async_manifest.ProducerEntryParam,
    role: p3_async_manifest.ProducerEntryRole,
) ?[]const u8 {
    for (entry_params) |parameter| {
        if (parameter.role == role) return parameter.name;
    }
    return null;
}

fn generated_source_arguments(
    allocator: std.mem.Allocator,
    input: producer_contract.ProducerInputPolicy,
    entry_params: []const p3_async_manifest.ProducerEntryParam,
    source_exists: bool,
    contract: producer_contract.ProducerContract,
) std.mem.Allocator.Error![]const SourceInvocationArgument {
    if (!source_exists) return try allocator.alloc(SourceInvocationArgument, 0);
    var arguments: std.ArrayList(SourceInvocationArgument) = .empty;
    errdefer arguments.deinit(allocator);
    switch (input) {
        .none => try arguments.append(allocator, .{ .generated_index = .{
            .parameter = null,
            .maximum = payload_generation_limit(contract),
        } }),
        .runtime_count => |policy| try arguments.append(allocator, .{ .generated_index = .{
            .parameter = try allocator.dupe(u8, role_parameter_name(entry_params, .count).?),
            .maximum = policy.maximum,
        } }),
        .runtime_mode => try arguments.append(allocator, .{ .producer_parameter = try allocator.dupe(u8, role_parameter_name(entry_params, .mode).?) }),
        .batch => try arguments.append(allocator, .{ .producer_parameter = try allocator.dupe(u8, role_parameter_name(entry_params, .mode).?) }),
        .parameterized_pair => |policy| {
            _ = policy;
            try arguments.append(allocator, .{ .producer_parameter = try allocator.dupe(u8, role_parameter_name(entry_params, .left_seed).?) });
            try arguments.append(allocator, .{ .producer_parameter = try allocator.dupe(u8, role_parameter_name(entry_params, .right_seed).?) });
        },
    }
    return try arguments.toOwnedSlice(allocator);
}

fn clone_expression_arguments(
    allocator: std.mem.Allocator,
    source: []const producer_expression.InvocationArgument,
) std.mem.Allocator.Error![]const SourceInvocationArgument {
    const arguments = try allocator.alloc(SourceInvocationArgument, source.len);
    for (source, 0..) |argument, index| {
        arguments[index] = switch (argument) {
            .constant => |value| .{ .constant = value },
            .producer_parameter => |name| .{ .producer_parameter = try allocator.dupe(u8, name) },
        };
    }
    return arguments;
}

fn clone_entry_parameters(
    allocator: std.mem.Allocator,
    source: []const p3_async_manifest.ProducerEntryParam,
) std.mem.Allocator.Error![]const ProducerEntryParameter {
    const parameters = try allocator.alloc(ProducerEntryParameter, source.len);
    for (source, 0..) |parameter, index| {
        parameters[index] = .{
            .role = parameter.role,
            .name = try allocator.dupe(u8, parameter.name),
            .core_type = try allocator.dupe(u8, parameter.core_type),
        };
    }
    return parameters;
}

fn clone_host_binding(
    allocator: std.mem.Allocator,
    binding: ParsedHostBinding,
    contract: producer_contract.SourceContract,
) std.mem.Allocator.Error!HostImportBinding {
    return .{
        .local_name = try allocator.dupe(u8, binding.local_name),
        .locator = try allocator.dupe(u8, contract.module),
        .member = try allocator.dupe(u8, contract.import_name),
        .core_params = try clone_string_slice(allocator, contract.core_params),
        .core_results = try clone_string_slice(allocator, contract.core_results),
    };
}

fn clone_string_slice(allocator: std.mem.Allocator, source: []const []const u8) std.mem.Allocator.Error![]const []const u8 {
    const values = try allocator.alloc([]const u8, source.len);
    for (source, 0..) |value, index| values[index] = try allocator.dupe(u8, value);
    return values;
}

fn producer_parameter_names(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    open: usize,
    close: usize,
) std.mem.Allocator.Error![]const []const u8 {
    var names: std.ArrayList([]const u8) = .empty;
    errdefer names.deinit(allocator);
    var cursor = open + 1;
    while (cursor < close) {
        if (tokens[cursor].kind != .ident) return error.OutOfMemory;
        try names.append(allocator, tokens[cursor].lexeme);
        cursor += 2;
        if (cursor < close) cursor += 1;
    }
    return try names.toOwnedSlice(allocator);
}

fn duplicate_token_range(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    start: usize,
    end: usize,
) std.mem.Allocator.Error![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    errdefer text.deinit(allocator);
    for (tokens[start..end]) |token| try text.appendSlice(allocator, token.lexeme);
    return try text.toOwnedSlice(allocator);
}

fn valid_wit_hash(hash: []const u8) bool {
    if (hash.len != 64) return false;
    for (hash) |character| {
        if (!std.ascii.isHex(character) or std.ascii.isUpper(character)) return false;
    }
    return true;
}

fn valid_core_signature(types: []const []const u8) bool {
    for (types) |core_type| {
        if (!std.mem.eql(u8, core_type, "i32") and !std.mem.eql(u8, core_type, "i64") and
            !std.mem.eql(u8, core_type, "f32") and !std.mem.eql(u8, core_type, "f64")) return false;
    }
    return true;
}

fn do_type_for_core(core_type: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, core_type, "i32")) return "u32";
    if (std.mem.eql(u8, core_type, "i64")) return "u64";
    if (std.mem.eql(u8, core_type, "f32")) return "f32";
    if (std.mem.eql(u8, core_type, "f64")) return "f64";
    return null;
}

pub fn do_type_for_resource_name(allocator: std.mem.Allocator, name: []const u8) std.mem.Allocator.Error![]u8 {
    return pascal_case(allocator, name);
}

fn do_type_for_stream_parameter(allocator: std.mem.Allocator, parameter: []const u8) ![]u8 {
    if (!std.mem.startsWith(u8, parameter, "stream<") or !std.mem.endsWith(u8, parameter, ">"))
        return error.InvalidProducerStreamParameter;
    return format_wit_type(allocator, parameter[7 .. parameter.len - 1]);
}

fn format_wit_type(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    if (std.mem.indexOfScalar(u8, source, '<')) |open| {
        if (!std.mem.endsWith(u8, source, ">")) return error.InvalidProducerStreamParameter;
        const name = source[0..open];
        const inside = source[open + 1 .. source.len - 1];
        if (std.mem.eql(u8, name, "own") or std.mem.eql(u8, name, "borrow")) {
            return format_wit_type(allocator, inside);
        }
        const parts = try split_wit_type_arguments(allocator, inside);
        defer allocator.free(parts);
        if (std.mem.eql(u8, name, "list")) {
            if (parts.len != 1) return error.InvalidProducerStreamParameter;
            const element = try format_wit_type(allocator, parts[0]);
            defer allocator.free(element);
            return std.fmt.allocPrint(allocator, "[{s}]", .{element});
        }
        if (std.mem.eql(u8, name, "option")) {
            if (parts.len != 1) return error.InvalidProducerStreamParameter;
            const payload = try format_wit_type(allocator, parts[0]);
            defer allocator.free(payload);
            return std.fmt.allocPrint(allocator, "{s}|nil", .{payload});
        }
        if (std.mem.eql(u8, name, "tuple")) {
            var output: std.ArrayList(u8) = .empty;
            errdefer output.deinit(allocator);
            try output.appendSlice(allocator, "Tuple<");
            for (parts, 0..) |part, index| {
                if (index != 0) try output.appendSlice(allocator, ",");
                const formatted = try format_wit_type(allocator, part);
                defer allocator.free(formatted);
                try output.appendSlice(allocator, formatted);
            }
            try output.append(allocator, '>');
            return try output.toOwnedSlice(allocator);
        }
        return error.InvalidProducerStreamParameter;
    }
    if (std.mem.eql(u8, source, "string")) return try allocator.dupe(u8, "text");
    if (std.mem.eql(u8, source, "bool") or std.mem.eql(u8, source, "u8") or
        std.mem.eql(u8, source, "u16") or std.mem.eql(u8, source, "u32") or
        std.mem.eql(u8, source, "u64") or std.mem.eql(u8, source, "s8") or
        std.mem.eql(u8, source, "s16") or std.mem.eql(u8, source, "s32") or
        std.mem.eql(u8, source, "s64") or std.mem.eql(u8, source, "f32") or
        std.mem.eql(u8, source, "f64")) return try allocator.dupe(u8, source);
    return pascal_case(allocator, source);
}

fn split_wit_type_arguments(allocator: std.mem.Allocator, source: []const u8) ![][]const u8 {
    var parts: std.ArrayList([]const u8) = .empty;
    errdefer parts.deinit(allocator);
    var depth: usize = 0;
    var start: usize = 0;
    for (source, 0..) |character, index| {
        if (character == '<') depth += 1;
        if (character == '>') {
            if (depth == 0) return error.InvalidProducerStreamParameter;
            depth -= 1;
        }
        if (character == ',' and depth == 0) {
            try parts.append(allocator, source[start..index]);
            start = index + 1;
        }
    }
    if (depth != 0 or start >= source.len) return error.InvalidProducerStreamParameter;
    try parts.append(allocator, source[start..]);
    return try parts.toOwnedSlice(allocator);
}

fn pascal_case(allocator: std.mem.Allocator, source: []const u8) std.mem.Allocator.Error![]u8 {
    var result: std.ArrayList(u8) = .empty;
    errdefer result.deinit(allocator);
    var capitalize = true;
    for (source) |character| {
        if (character == '-' or character == '_') {
            capitalize = true;
            continue;
        }
        try result.append(allocator, if (capitalize) std.ascii.toUpper(character) else character);
        capitalize = false;
    }
    return try result.toOwnedSlice(allocator);
}

fn equal_token_ranges(actual: []const lexer.Token, expected: []const lexer.Token) bool {
    if (actual.len != expected.len) return false;
    for (actual, expected) |left, right| {
        if (!tok_eq(left, right.lexeme)) return false;
    }
    return true;
}

fn equal_token_lexemes(actual: []const lexer.Token, expected: []const []const u8) bool {
    if (actual.len != expected.len) return false;
    for (actual, expected) |left, right| {
        if (!tok_eq(left, right)) return false;
    }
    return true;
}

fn find_next_token(tokens: []const lexer.Token, start: usize, wanted: []const u8) ?usize {
    for (tokens[start..], start..) |token, index| {
        if (tok_eq(token, wanted)) return index;
    }
    return null;
}

fn find_matching(tokens: []const lexer.Token, open_idx: usize, open: []const u8, close: []const u8) ?usize {
    if (open_idx >= tokens.len or !tok_eq(tokens[open_idx], open)) return null;
    var depth: usize = 0;
    for (tokens[open_idx..], open_idx..) |token, index| {
        if (tok_eq(token, open)) depth += 1;
        if (tok_eq(token, close)) {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) return index;
        }
    }
    return null;
}

fn string_body(token: lexer.Token) ?[]const u8 {
    if (token.kind != .string or token.lexeme.len < 2 or token.lexeme[0] != '"' or
        token.lexeme[token.lexeme.len - 1] != '"') return null;
    return token.lexeme[1 .. token.lexeme.len - 1];
}

fn tok_eq(token: lexer.Token, expected: []const u8) bool {
    return std.mem.eql(u8, token.lexeme, expected);
}

const ProducerFixture = struct {
    source_path: []const u8,
    descriptor_id: []const u8,
    input_policy: []const u8,
    entry_roles: []const []const u8,
    source_result_type: []const u8,
    cancel_before_write_modes: []const u32 = &.{},
    cancel_after_write_modes: []const u32 = &.{},
};

const producer_fixtures = [_]ProducerFixture{
    .{ .source_path = "src/build/test/check/805_recursive_producer_variant.do", .descriptor_id = "do:recursive-producer-variant@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket|nil|u32", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/806_recursive_producer_variant_list.do", .descriptor_id = "do:recursive-producer-variant-list@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket|nil|[u32]|u32", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-producer.do", .descriptor_id = "do:g6-2-owned-record-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-mixed-producer.do", .descriptor_id = "do:g6-2-owned-record-mixed-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-pair-producer.do", .descriptor_id = "do:g6-2-owned-record-pair-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-triple-producer.do", .descriptor_id = "do:g6-2-owned-record-triple-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{ "mode", "left_seed", "middle_seed", "right_seed" }, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-nested-producer.do", .descriptor_id = "do:g6-2-owned-record-nested-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-pair-parameterized-producer.do", .descriptor_id = "do:g6-2-owned-record-pair-parameterized-producer@0.1.0", .input_policy = "parameterized_pair", .entry_roles = &.{ "mode", "left_seed", "right_seed" }, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 4, 6 }, .cancel_after_write_modes = &.{ 5, 7 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-list-producer.do", .descriptor_id = "do:g6-2-owned-record-list-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "ListEntry", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "examples/p3-runtime/g6-2-owned-record-two-list-producer.do", .descriptor_id = "do:g6-2-owned-record-two-list-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "examples/p3-runtime/g6-2-c-min-list-resource-producer.do", .descriptor_id = "do:g6-2-c-min-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket" },
    .{ .source_path = "examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do", .descriptor_id = "do:g6-2-c-min-dynamic-producer@0.1.0", .input_policy = "runtime_count", .entry_roles = &.{"count"}, .source_result_type = "Ticket" },
    .{ .source_path = "examples/p3-runtime/g6-2-batched-list-resource-producer.do", .descriptor_id = "do:g6-2-batched-list-producer@0.1.0", .input_policy = "batch", .entry_roles = &.{"mode"}, .source_result_type = "Ticket", .cancel_before_write_modes = &.{4}, .cancel_after_write_modes = &.{5} },
    .{ .source_path = "examples/p3-runtime/g6-2-scalar-list-producer.do", .descriptor_id = "do:g6-2-scalar-list-producer@0.1.0", .input_policy = "runtime_count", .entry_roles = &.{"count"}, .source_result_type = "", .cancel_before_write_modes = &.{13} },
    .{ .source_path = "src/build/test/check/797_recursive_producer.do", .descriptor_id = "do:recursive-producer@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Entry", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/800_recursive_producer_list_entry.do", .descriptor_id = "do:recursive-producer-list-entry@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "ListEntry", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/798_recursive_producer_scalar.do", .descriptor_id = "do:recursive-producer-scalar@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "u32" },
    .{ .source_path = "src/build/test/check/801_recursive_producer_option_u32.do", .descriptor_id = "do:recursive-producer-option-u32@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "u32|nil", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/802_recursive_producer_option_text.do", .descriptor_id = "do:recursive-producer-option-text@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "text|nil", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/803_recursive_producer_option_list.do", .descriptor_id = "do:recursive-producer-option-list@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "[u32]|nil", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/804_recursive_producer_option_resource.do", .descriptor_id = "do:recursive-producer-option-resource@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Ticket|nil", .cancel_before_write_modes = &.{ 3, 5 }, .cancel_after_write_modes = &.{ 4, 6 } },
    .{ .source_path = "src/build/test/check/799_recursive_producer_tuple_list.do", .descriptor_id = "do:recursive-producer-tuple-list@0.1.0", .input_policy = "runtime_mode", .entry_roles = &.{"mode"}, .source_result_type = "Tuple<u64,[u32]>" },
};

test "generic producer analyzer admits every registered producer descriptor" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    for (producer_fixtures) |fixture| {
        const source = try read_source(fixture.source_path);
        defer std.testing.allocator.free(source);
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);

        var plan = try ProducerPlan.analyze(std.testing.allocator, tokens, registry);
        defer plan.deinit();

        const descriptor = registry.find(fixture.descriptor_id, "consume-via-stream") orelse
            return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings(fixture.descriptor_id, plan.descriptor_id);
        try std.testing.expectEqualStrings(descriptor.wit_sha256 orelse return error.TestUnexpectedResult, plan.descriptor_hash);
        try std.testing.expectEqualStrings(descriptor.wit.package, plan.wit.package);
        try std.testing.expectEqualStrings(descriptor.wit.interface, plan.wit.interface);
        try std.testing.expectEqualStrings(descriptor.wit.operation, plan.wit.operation);
        try std.testing.expectEqualStrings(descriptor.wit.world, plan.wit.world);
        try std.testing.expectEqualStrings(descriptor.wit.parameter, plan.wit.parameter);
        try std.testing.expectEqualStrings(fixture.input_policy, @tagName(plan.contract.input));
        try producer_contract.validate_contract(plan.contract);
        try std.testing.expectEqual(@as(usize, fixture.entry_roles.len), plan.entry_parameters.len);
        try std.testing.expectEqualSlices(u32, fixture.cancel_before_write_modes, plan.cancellation.before_write_modes);
        try std.testing.expectEqualSlices(u32, fixture.cancel_after_write_modes, plan.cancellation.after_write_modes);
        for (fixture.entry_roles, plan.entry_parameters) |expected, actual| {
            try std.testing.expectEqualStrings(expected, actual.name);
        }
        try std.testing.expectEqualStrings(fixture.source_result_type, plan.source_result_type);
        try std.testing.expect(plan.contract.payload == .measured);
        try expect_source_invocation(plan);
        for (descriptor.canonical.producer_entry_params, plan.entry_parameters) |expected, actual| {
            try std.testing.expectEqual(expected.role, actual.role);
            try std.testing.expectEqualStrings(expected.core_type, actual.core_type);
        }
        const source_canonical = descriptor.canonical.producer;
        if (source_canonical) |producer| {
            const binding = plan.source_binding orelse return error.TestUnexpectedResult;
            try std.testing.expectEqualStrings(producer.source_module, binding.locator);
            try std.testing.expectEqualStrings(producer.source_import_name, binding.member);
            try expect_string_slices(producer.source_core_params, binding.core_params);
            try expect_string_slices(producer.source_core_results, binding.core_results);
        } else if (descriptor.canonical.parameterized_owned_record_pair_producer) |producer| {
            const binding = plan.source_binding orelse return error.TestUnexpectedResult;
            try std.testing.expectEqualStrings(producer.source_module, binding.locator);
            try std.testing.expectEqualStrings(producer.source_import_name, binding.member);
            try expect_string_slices(producer.source_core_params, binding.core_params);
            try expect_string_slices(producer.source_core_results, binding.core_results);
        } else {
            try std.testing.expect(plan.source_binding == null);
        }
        try std.testing.expectEqualStrings(descriptor.locator, plan.sink_binding.locator);
        try std.testing.expectEqualStrings(descriptor.member, plan.sink_binding.member);
    }
}

test "generic producer analyzer retains canonical stream operation facts" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqualStrings("list<u32>", plan.stream.element);
    try std.testing.expectEqualStrings("[async-lower]consume-via-stream", plan.sink_async_import_name);
    try std.testing.expectEqualStrings("[stream-new-0]consume-via-stream", plan.stream.new.import_name);
    try expect_string_slices(&.{}, plan.stream.new.core_params);
    try expect_string_slices(&.{"i64"}, plan.stream.new.core_results);
    try std.testing.expectEqualStrings("[stream-cancel-read-0]consume-via-stream", plan.stream.cancel_read.import_name);
    try expect_string_slices(&.{"i32"}, plan.stream.cancel_read.core_params);
    try expect_string_slices(&.{"i32"}, plan.stream.cancel_read.core_results);
    try std.testing.expectEqualStrings("[stream-cancel-write-0]consume-via-stream", plan.stream.cancel_write.import_name);
    try expect_string_slices(&.{"i32"}, plan.stream.cancel_write.core_params);
    try expect_string_slices(&.{"i32"}, plan.stream.cancel_write.core_results);
    try std.testing.expectEqualStrings("[stream-drop-readable-0]consume-via-stream", plan.stream.drop_readable.import_name);
    try expect_string_slices(&.{"i32"}, plan.stream.drop_readable.core_params);
    try expect_string_slices(&.{}, plan.stream.drop_readable.core_results);
    try std.testing.expectEqualStrings("[stream-drop-writable-0]consume-via-stream", plan.stream.drop_writable.import_name);
    try expect_string_slices(&.{"i32"}, plan.stream.drop_writable.core_params);
    try expect_string_slices(&.{}, plan.stream.drop_writable.core_results);
    try std.testing.expectEqualStrings("[async-lower][stream-read-0]consume-via-stream", plan.stream.read.import_name);
    try expect_string_slices(&.{ "i32", "i32", "i32" }, plan.stream.read.core_params);
    try expect_string_slices(&.{"i32"}, plan.stream.read.core_results);
    try std.testing.expectEqualStrings("[async-lower][stream-write-0]consume-via-stream", plan.stream.write.import_name);
    try expect_string_slices(&.{ "i32", "i32", "i32" }, plan.stream.write.core_params);
    try expect_string_slices(&.{"i32"}, plan.stream.write.core_results);
}

test "generic producer analyzer accepts host aliases and rejects producer-entry role reordering" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const pair_source = try read_source("examples/p3-runtime/g6-2-owned-record-pair-producer.do");
    defer std.testing.allocator.free(pair_source);
    const pair_aliases = try replace_all(std.testing.allocator, pair_source, &.{
        .{ .old = "make_ticket = @host_func", .new = "source_alias = @host_func" },
        .{ .old = "consume = @host_async_func", .new = "sink_alias = @host_async_func" },
    });
    defer std.testing.allocator.free(pair_aliases);
    const pair_tokens = try lexer.tokenize(std.testing.allocator, pair_aliases);
    defer std.testing.allocator.free(pair_tokens);
    var pair_plan = try ProducerPlan.analyze(std.testing.allocator, pair_tokens, registry);
    defer pair_plan.deinit();
    try std.testing.expectEqualStrings("source_alias", pair_plan.source_binding.?.local_name);
    try std.testing.expectEqualStrings("sink_alias", pair_plan.sink_binding.local_name);

    const triple_source = try read_source("examples/p3-runtime/g6-2-owned-record-triple-producer.do");
    defer std.testing.allocator.free(triple_source);
    const triple_aliases = try replace_all(std.testing.allocator, triple_source, &.{
        .{ .old = "make_ticket = @host_func", .new = "triple_source_alias = @host_func" },
        .{ .old = "consume = @host_async_func", .new = "triple_sink_alias = @host_async_func" },
    });
    defer std.testing.allocator.free(triple_aliases);
    const triple_alias_tokens = try lexer.tokenize(std.testing.allocator, triple_aliases);
    defer std.testing.allocator.free(triple_alias_tokens);
    var triple_alias_plan = try ProducerPlan.analyze(std.testing.allocator, triple_alias_tokens, registry);
    defer triple_alias_plan.deinit();
    try std.testing.expectEqualStrings("triple_source_alias", triple_alias_plan.source_binding.?.local_name);
    try std.testing.expectEqualStrings("triple_sink_alias", triple_alias_plan.sink_binding.local_name);

    const nested_source = try read_source("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer std.testing.allocator.free(nested_source);
    const nested_aliases = try replace_all(std.testing.allocator, nested_source, &.{
        .{ .old = "make_ticket = @host_func", .new = "nested_source_alias = @host_func" },
        .{ .old = "consume = @host_async_func", .new = "nested_sink_alias = @host_async_func" },
    });
    defer std.testing.allocator.free(nested_aliases);
    const nested_alias_tokens = try lexer.tokenize(std.testing.allocator, nested_aliases);
    defer std.testing.allocator.free(nested_alias_tokens);
    var nested_alias_plan = try ProducerPlan.analyze(std.testing.allocator, nested_alias_tokens, registry);
    defer nested_alias_plan.deinit();
    try std.testing.expectEqualStrings("nested_source_alias", nested_alias_plan.source_binding.?.local_name);
    try std.testing.expectEqualStrings("nested_sink_alias", nested_alias_plan.sink_binding.local_name);
    try std.testing.expectEqualStrings(
        "do:g6-2-owned-record-nested-producer@0.1.0",
        nested_alias_plan.descriptor_id,
    );

    const reordered = try std.mem.replaceOwned(u8, std.testing.allocator, triple_source, "mode u32, left_seed u32, middle_seed u32, right_seed u32", "mode u32, right_seed u32, middle_seed u32, left_seed u32");
    defer std.testing.allocator.free(reordered);
    const triple_tokens = try lexer.tokenize(std.testing.allocator, reordered);
    defer std.testing.allocator.free(triple_tokens);
    try std.testing.expectError(error.UnsupportedGenericProducerPlan, ProducerPlan.analyze(std.testing.allocator, triple_tokens, registry));
}

test "generic producer analyzer rejects descriptor, source, and cleanup drift" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const direct_source = try read_source("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer std.testing.allocator.free(direct_source);
    const descriptor_id = "do:g6-2-owned-record-producer@0.1.0";
    const member = "consume-via-stream";

    const valid_tokens = try lexer.tokenize(std.testing.allocator, direct_source);
    defer std.testing.allocator.free(valid_tokens);
    var valid_plan = try ProducerPlan.analyze(std.testing.allocator, valid_tokens, registry);
    defer valid_plan.deinit();

    try expect_rejected_source(registry, direct_source, descriptor_id, member, "do:g6-2-owned-record-producer@0.1.0\", \"consume-via-stream", "do:g6-2-owned-record-producer@0.1.1\", \"consume-via-stream");
    try expect_rejected_source(registry, direct_source, descriptor_id, member, "\"consume-via-stream\"", "\"consume-other\"");
    try expect_rejected_source(registry, direct_source, descriptor_id, member, "(u32) -> Ticket", "(i64) -> Ticket");
    try expect_rejected_source(registry, direct_source, descriptor_id, member, "(u32) -> Ticket", "(u32) -> u32");
    try expect_rejected_source(registry, direct_source, descriptor_id, member, "StreamWriter<ResourceEntry>", "StreamWriter<borrow<ResourceEntry>>");
    try expect_rejected_source(registry, direct_source, descriptor_id, member, "return Ok()", "return Err(Io)");

    const missing_source = try replace_once(std.testing.allocator, direct_source, "make_ticket = @host_func", "");
    defer std.testing.allocator.free(missing_source);
    try expect_rejected_source(registry, missing_source, descriptor_id, member, "", "");

    const sink_binding = "consume = @host_async_func(\"do:g6-2-owned-record-producer@0.1.0\", \"consume-via-stream\", (StreamWriter<ResourceEntry>) -> Result<nil, ProducerError>)";
    const duplicate_sink = try replace_once(std.testing.allocator, direct_source, sink_binding, "" ++ sink_binding ++ "\n" ++ sink_binding);
    defer std.testing.allocator.free(duplicate_sink);
    try expect_rejected_source(registry, duplicate_sink, descriptor_id, member, "", "");

    const source_call = try replace_once(std.testing.allocator, direct_source, "    return Ok()", "    ticket Ticket = make_ticket(223)\n    return Ok()");
    defer std.testing.allocator.free(source_call);
    const source_call_tokens = try lexer.tokenize(std.testing.allocator, source_call);
    defer std.testing.allocator.free(source_call_tokens);
    var source_call_plan = try ProducerPlan.analyze(std.testing.allocator, source_call_tokens, registry);
    defer source_call_plan.deinit();
    switch (source_call_plan.source_invocation) {
        .guest_call => |arguments| {
            try std.testing.expectEqual(@as(usize, 1), arguments.len);
            try std.testing.expectEqual(@as(u32, 223), arguments[0].constant);
        },
        else => return error.TestUnexpectedResult,
    }
    const repeated_call = try replace_once(std.testing.allocator, source_call, "    return Ok()", "    extra Ticket = make_ticket(224)\n    return Ok()");
    defer std.testing.allocator.free(repeated_call);
    try expect_rejected_source(registry, repeated_call, descriptor_id, member, "", "");

    const wrong_source_locator = try replace_once(std.testing.allocator, direct_source, "do:g6-2-owned-record-producer/source@0.1.0", "do:other/source@0.1.0");
    defer std.testing.allocator.free(wrong_source_locator);
    try expect_rejected_source(registry, wrong_source_locator, descriptor_id, member, "", "");

    const descriptor = registry.find(descriptor_id, member) orelse return error.TestUnexpectedResult;
    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try expect_rejected_descriptor(registry, wrong_hash, direct_source);

    var wrong_cleanup = descriptor;
    var cleanup_canonical = wrong_cleanup.canonical;
    var cleanup_producer = cleanup_canonical.producer orelse return error.TestUnexpectedResult;
    cleanup_producer.resource_drop_import = "[resource-drop]unknown";
    cleanup_canonical.producer = cleanup_producer;
    wrong_cleanup.canonical = cleanup_canonical;
    try expect_rejected_descriptor(registry, wrong_cleanup, direct_source);

    const dynamic_descriptor = registry.find("do:g6-2-c-min-dynamic-producer@0.1.0", member) orelse
        return error.TestUnexpectedResult;
    var malformed_policy = dynamic_descriptor;
    var policy_canonical = malformed_policy.canonical;
    var policy_producer = policy_canonical.producer orelse return error.TestUnexpectedResult;
    policy_producer.runtime_max = 0;
    policy_canonical.producer = policy_producer;
    malformed_policy.canonical = policy_canonical;
    const dynamic_source = try read_source("examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do");
    defer std.testing.allocator.free(dynamic_source);
    try expect_rejected_descriptor(registry, malformed_policy, dynamic_source);
}

test "generic producer analyzer rejects host bindings outside its descriptor" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const source = try read_source("src/build/test/compile_err/741_g6_2_nested_extra_host_binding.do");
    defer std.testing.allocator.free(source);
    try expect_rejected_source(
        registry,
        source,
        "do:g6-2-owned-record-nested-producer@0.1.0",
        "consume-via-stream",
        "",
        "",
    );
}

test "generic producer analyzer rejects nested payload field type drift" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const source = try read_source("src/build/test/compile_err/786_g6_2_two_list_owned_record_producer_wrong_first_type.do");
    defer std.testing.allocator.free(source);
    try expect_rejected_source(
        registry,
        source,
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "consume-via-stream",
        "",
        "",
    );
}

test "generic producer analyzer rejects borrowed resources in recursive sink payload paths" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const direct_source = try read_source("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer std.testing.allocator.free(direct_source);
    try expect_rejected_source(
        registry,
        direct_source,
        "do:g6-2-owned-record-producer@0.1.0",
        "consume-via-stream",
        ".ticket Ticket",
        ".ticket borrow<Ticket>",
    );

    const nested_source = try read_source("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer std.testing.allocator.free(nested_source);
    try expect_rejected_source(
        registry,
        nested_source,
        "do:g6-2-owned-record-nested-producer@0.1.0",
        "consume-via-stream",
        ".ticket Ticket",
        ".ticket borrow<Ticket>",
    );

    const list_source = try read_source("examples/p3-runtime/g6-2-c-min-list-resource-producer.do");
    defer std.testing.allocator.free(list_source);
    try expect_rejected_source(
        registry,
        list_source,
        "do:g6-2-c-min-producer@0.1.0",
        "consume-via-stream",
        ".ticket Ticket",
        ".ticket borrow<Ticket>",
    );
}

fn read_source(path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(1024 * 1024));
}

fn expect_rejected_source(
    registry: p3_async_manifest.Registry,
    source: []const u8,
    descriptor_id: []const u8,
    member: []const u8,
    old: []const u8,
    replacement: []const u8,
) !void {
    const changed = if (old.len == 0)
        try std.testing.allocator.dupe(u8, source)
    else
        try replace_once(std.testing.allocator, source, old, replacement);
    defer std.testing.allocator.free(changed);
    const tokens = try lexer.tokenize(std.testing.allocator, changed);
    defer std.testing.allocator.free(tokens);
    try std.testing.expect(registry.find(descriptor_id, member) != null);
    if (ProducerPlan.analyze(std.testing.allocator, tokens, registry)) |plan_value| {
        var plan = plan_value;
        defer plan.deinit();
        return error.TestUnexpectedResult;
    } else |err| switch (err) {
        error.UnsupportedGenericProducerPlan, error.NoRegisteredProducerDescriptor => {},
        else => return err,
    }
}

fn expect_rejected_descriptor(
    registry: p3_async_manifest.Registry,
    changed: p3_async_manifest.Descriptor,
    source: []const u8,
) !void {
    const descriptors = try std.testing.allocator.dupe(p3_async_manifest.Descriptor, registry.descriptors);
    defer std.testing.allocator.free(descriptors);
    var found = false;
    for (descriptors) |*descriptor| {
        if (std.mem.eql(u8, descriptor.locator, changed.locator) and
            std.mem.eql(u8, descriptor.member, changed.member))
        {
            descriptor.* = changed;
            found = true;
            break;
        }
    }
    if (!found) return error.TestUnexpectedResult;
    const changed_registry = p3_async_manifest.Registry{ .descriptors = descriptors };
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    try std.testing.expectError(error.UnsupportedGenericProducerPlan, ProducerPlan.analyze(std.testing.allocator, tokens, changed_registry));
}

fn replace_all(allocator: std.mem.Allocator, source: []const u8, replacements: []const struct { old: []const u8, new: []const u8 }) ![]u8 {
    var current = try allocator.dupe(u8, source);
    errdefer allocator.free(current);
    for (replacements) |replacement| {
        const next = try std.mem.replaceOwned(u8, allocator, current, replacement.old, replacement.new);
        allocator.free(current);
        current = next;
    }
    return current;
}

fn expect_string_slices(expected: []const []const u8, actual: []const []const u8) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, actual) |left, right| try std.testing.expectEqualStrings(left, right);
}

fn expect_source_invocation(plan: ProducerPlan) !void {
    switch (plan.contract.input) {
        .none => {
            if (plan.source_binding == null) {
                try std.testing.expect(plan.source_invocation == .none);
                return;
            }
            switch (plan.source_invocation) {
                .descriptor_generated => |arguments| {
                    try std.testing.expectEqual(@as(usize, 1), arguments.len);
                    try std.testing.expect(arguments[0] == .generated_index);
                    try std.testing.expect(arguments[0].generated_index.parameter == null);
                    try std.testing.expectEqual(@as(u32, 3), arguments[0].generated_index.maximum);
                },
                else => return error.TestUnexpectedResult,
            }
        },
        .runtime_count => |policy| {
            if (plan.source_binding == null) {
                try std.testing.expect(plan.source_invocation == .none);
                return;
            }
            switch (plan.source_invocation) {
                .descriptor_generated => |arguments| {
                    try std.testing.expectEqual(@as(usize, 1), arguments.len);
                    try std.testing.expect(arguments[0] == .generated_index);
                    try std.testing.expectEqualStrings(plan_role_name(plan, .count).?, arguments[0].generated_index.parameter.?);
                    try std.testing.expectEqual(policy.maximum, arguments[0].generated_index.maximum);
                },
                else => return error.TestUnexpectedResult,
            }
        },
        .runtime_mode => switch (plan.source_invocation) {
            .descriptor_generated => |arguments| {
                try std.testing.expectEqual(@as(usize, 1), arguments.len);
                try std.testing.expectEqualStrings(plan_role_name(plan, .mode).?, arguments[0].producer_parameter);
            },
            .guest_call => |arguments| {
                try std.testing.expectEqual(@as(usize, 1), arguments.len);
                try std.testing.expectEqualStrings(plan_role_name(plan, .mode).?, arguments[0].producer_parameter);
            },
            else => return error.TestUnexpectedResult,
        },
        .batch => switch (plan.source_invocation) {
            .descriptor_generated => |arguments| {
                try std.testing.expectEqual(@as(usize, 1), arguments.len);
                try std.testing.expectEqualStrings(plan_role_name(plan, .mode).?, arguments[0].producer_parameter);
            },
            else => return error.TestUnexpectedResult,
        },
        .parameterized_pair => switch (plan.source_invocation) {
            .descriptor_generated => |arguments| {
                try std.testing.expectEqual(@as(usize, 2), arguments.len);
                try std.testing.expectEqualStrings(plan_role_name(plan, .left_seed).?, arguments[0].producer_parameter);
                try std.testing.expectEqualStrings(plan_role_name(plan, .right_seed).?, arguments[1].producer_parameter);
            },
            else => return error.TestUnexpectedResult,
        },
    }
}

fn plan_role_name(plan: ProducerPlan, role: p3_async_manifest.ProducerEntryRole) ?[]const u8 {
    for (plan.entry_parameters) |parameter| {
        if (parameter.role == role) return parameter.name;
    }
    return null;
}

fn replace_once(allocator: std.mem.Allocator, source: []const u8, old: []const u8, replacement: []const u8) ![]u8 {
    if (std.mem.indexOf(u8, source, old) == null) return error.TestUnexpectedResult;
    return std.mem.replaceOwned(u8, allocator, source, old, replacement);
}
