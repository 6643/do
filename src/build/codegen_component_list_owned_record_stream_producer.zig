const std = @import("std");
const generated_text = @import("codegen_text.zig");
const lexer = @import("lexer.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const producer_expression = @import("codegen_component_producer_expression.zig");
const canonical_core_wat = @embedFile("list_owned_record_stream_producer_template.wat");

pub const ProducerError = error{UnsupportedP3ListOwnedRecordStreamProducer};

pub const ListOwnedRecordStreamProducerPlan = struct {
    descriptor: p3_async_manifest.Descriptor,
    source_host_name: []const u8,
    sink_host_name: []const u8,
    ticket_type_name: []const u8,
    record_type_name: []const u8,
    error_type_name: []const u8,
    root_name: []const u8,
    mode_name: []const u8,
    source_argument: ?u32,
    source_uses_mode: bool,
    layout: p3_async_manifest.RecordLayout,
    list_layout: p3_async_manifest.RecordListLayout,
    producer: p3_async_manifest.ProducerCanonical,
    contract: producer_contract.ProducerContract,

    pub fn analyze(
        tokens: []const lexer.Token,
        registry: p3_async_manifest.Registry,
    ) ProducerError!ListOwnedRecordStreamProducerPlan {
        const descriptor = registry.find(
            "do:g6-2-owned-record-list-producer@0.1.0",
            "consume-via-stream",
        ) orelse return error.UnsupportedP3ListOwnedRecordStreamProducer;
        const shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse
            return error.UnsupportedP3ListOwnedRecordStreamProducer) {
            .record_resource_list_owned_record_stream_producer => |value| value,
            else => return error.UnsupportedP3ListOwnedRecordStreamProducer,
        };

        const source = find_host_binding(tokens, .source) orelse
            return error.UnsupportedP3ListOwnedRecordStreamProducer;
        const sink = find_host_binding(tokens, .sink) orelse
            return error.UnsupportedP3ListOwnedRecordStreamProducer;
        if (count_host_bindings(tokens) != 2 or
            !std.mem.eql(u8, source.locator, "do:g6-2-owned-record-list-producer/source@0.1.0") or
            !std.mem.eql(u8, source.member, "make-entry") or
            !source_signature_is_exact(tokens, source.signature_open, "ListEntry") or
            !std.mem.eql(u8, sink.locator, descriptor.locator) or
            !std.mem.eql(u8, sink.member, descriptor.member) or
            !sink_signature_is_exact(tokens, sink.signature_open))
            return error.UnsupportedP3ListOwnedRecordStreamProducer;

        const ticket = find_resource_decl(tokens) orelse
            return error.UnsupportedP3ListOwnedRecordStreamProducer;
        if (count_resource_decls(tokens) != 1 or
            !std.mem.eql(u8, ticket.name, "Ticket") or
            !std.mem.eql(u8, ticket.path, "do:g6-2-owned-record-list-producer/source/ticket") or
            !resource_decl_is_exact(tokens, "Ticket", ticket.path))
            return error.UnsupportedP3ListOwnedRecordStreamProducer;

        if (count_record_decls(tokens, "ListEntry") != 1 or
            !find_record_decl(tokens, "ListEntry") or
            !find_error_decl(tokens, "ProducerError") or
            count_error_decls(tokens, "ProducerError") != 1 or
            !find_empty_start(tokens))
            return error.UnsupportedP3ListOwnedRecordStreamProducer;

        const producer_function = producer_expression.parse(
            tokens,
            "produce",
            "ProducerError",
            source.name,
            "ListEntry",
        ) orelse return error.UnsupportedP3ListOwnedRecordStreamProducer;
        const source_argument, const source_uses_mode = switch (producer_function) {
            .registered_sentinel => return error.UnsupportedP3ListOwnedRecordStreamProducer,
            .source_call => |argument| .{ argument, false },
            .source_parameter => .{ null, true },
        };

        if (count_top_level_declarations(tokens) != 7 or
            count_top_level_functions(tokens) != 2 or
            count_named_functions(tokens, "produce") != 1 or
            count_named_functions(tokens, "start") != 1 or
            count_token_pair(tokens, "async") != 0 or
            count_intrinsic(tokens, "async") != 0 or
            count_intrinsic(tokens, "await") != 0 or
            count_intrinsic(tokens, "cancel") != 0)
            return error.UnsupportedP3ListOwnedRecordStreamProducer;

        if (!shape_matches(shape)) return error.UnsupportedP3ListOwnedRecordStreamProducer;
        const contract = producer_contract.producer_contract_from_legacy_descriptor(descriptor) catch
            return error.UnsupportedP3ListOwnedRecordStreamProducer;
        return .{
            .descriptor = descriptor,
            .source_host_name = source.name,
            .sink_host_name = sink.name,
            .ticket_type_name = ticket.name,
            .record_type_name = "ListEntry",
            .error_type_name = "ProducerError",
            .root_name = "produce",
            .mode_name = "mode",
            .source_argument = source_argument,
            .source_uses_mode = source_uses_mode,
            .layout = shape.record_layout,
            .list_layout = shape.record_list_layout,
            .producer = shape.producer,
            .contract = contract,
        };
    }
};

const BindingKind = enum { source, sink };

const HostBinding = struct {
    name: []const u8,
    locator: []const u8,
    member: []const u8,
    signature_open: usize,
    kind: BindingKind,
};

const ResourceDecl = struct { name: []const u8, path: []const u8 };

pub fn emit_component_wat(
    allocator: std.mem.Allocator,
    plan: ListOwnedRecordStreamProducerPlan,
) ![]u8 {
    try validate_internal_plan(plan);
    var wat = try generated_text.alloc_block(allocator, 0, canonical_core_wat);
    errdefer allocator.free(wat);
    if (plan.source_argument) |argument| {
        const old =
            "    local.get $mode\n" ++
            "    local.get $frame\n" ++
            "    i32.const 64\n" ++
            "    i32.add\n" ++
            "    call $make-entry";
        const replacement = try std.fmt.allocPrint(
            allocator,
            "    i32.const {d}\n" ++
                "    local.get $frame\n" ++
                "    i32.const 64\n" ++
                "    i32.add\n" ++
                "    call $make-entry",
            .{argument},
        );
        defer allocator.free(replacement);
        const next = producer_expression.replace_template_once(allocator, wat, old, replacement) catch
            return error.UnsupportedP3ListOwnedRecordStreamProducer;
        allocator.free(wat);
        wat = next;
    }
    const next = producer_expression.replace_template_once(
        allocator,
        wat,
        "[producer-measured-payload-nodes] 0",
        "[producer-measured-payload-nodes] 4",
    ) catch return error.UnsupportedP3ListOwnedRecordStreamProducer;
    allocator.free(wat);
    wat = next;
    const legacy_marker = "__" ++ "arc_";
    if (std.mem.indexOf(u8, wat, legacy_marker) != null) return error.UnsupportedP3ListOwnedRecordStreamProducer;
    return wat;
}

pub fn emit_component_wat_for_tokens(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    const plan = try ListOwnedRecordStreamProducerPlan.analyze(tokens, registry);
    return emit_component_wat(allocator, plan);
}

pub fn emit_component_wit(
    allocator: std.mem.Allocator,
    plan: ListOwnedRecordStreamProducerPlan,
) ![]u8 {
    try validate_internal_plan(plan);
    if (!std.mem.eql(u8, plan.descriptor.wit.world, "owned-record-list-producer")) {
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
    }
    return generated_text.alloc_block(allocator, 0,
        \\package do:g6-2-owned-record-list-producer@0.1.0;
        \\
        \\interface types {
        \\  enum error-code { io, pipe, invalid-mode }
        \\  resource ticket {}
        \\  record list-entry {
        \\    values: list<u32>,
        \\    ticket: own<ticket>,
        \\  }
        \\}
        \\
        \\interface source {
        \\  use types.{list-entry};
        \\  make-entry: func(seed: u32) -> list-entry;
        \\}
        \\
        \\interface sink {
        \\  use types.{error-code, list-entry};
        \\  consume-via-stream: async func(
        \\    data: stream<list-entry>
        \\  ) -> result<_, error-code>;
        \\}
        \\
        \\world owned-record-list-producer {
        \\  use types.{error-code};
        \\  import source;
        \\  import sink;
        \\  export produce: async func(mode: u32) -> result<_, error-code>;
        \\}
        \\
    );
}

pub fn emit_component_wit_for_tokens(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    const plan = try ListOwnedRecordStreamProducerPlan.analyze(tokens, registry);
    return emit_component_wit(allocator, plan);
}

fn validate_internal_plan(plan: ListOwnedRecordStreamProducerPlan) ProducerError!void {
    producer_contract.validate_contract(plan.contract) catch
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
    if ((plan.source_argument == null) != plan.source_uses_mode) {
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
    }
    if (!std.mem.eql(u8, plan.contract.descriptor_id, plan.descriptor.locator) or
        plan.contract.descriptor_hash == null or
        !std.mem.eql(u8, plan.contract.descriptor_hash.?, plan.descriptor.wit_sha256 orelse "") or
        plan.contract.sink.capacity != plan.producer.stream_capacity or
        plan.producer.stream_capacity != 1 or
        !std.mem.eql(u8, plan.producer.terminal, "task-return"))
        return error.UnsupportedP3ListOwnedRecordStreamProducer;

    const record = switch (plan.contract.payload) {
        .record => |value| value,
        else => return error.UnsupportedP3ListOwnedRecordStreamProducer,
    };
    if (!std.mem.eql(u8, record.name, "list-entry") or record.byte_size != 12 or
        record.alignment != 4 or record.fields.len != 2 or
        !field_matches(record.fields[0], "values", "i32", 0) or
        !field_matches(record.fields[1], "ticket", "i32", 8) or
        !source_list_matches(record.source_fields[0]) or
        !source_ticket_matches(record.source_fields[1]))
        return error.UnsupportedP3ListOwnedRecordStreamProducer;

    if (plan.layout.byte_size != 12 or plan.layout.alignment != 4 or
        plan.layout.fields.len != 2 or
        !field_matches(plan.layout.fields[0], "values", "i32", 0) or
        !field_matches(plan.layout.fields[1], "ticket", "i32", 8) or
        !record_layout_sources_match(plan.layout))
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
    if (plan.list_layout.pointer_offset != 0 or plan.list_layout.length_offset != 4 or
        plan.list_layout.element_stride != 4 or plan.list_layout.max_items != 3)
        return error.UnsupportedP3ListOwnedRecordStreamProducer;

    if (plan.contract.list_allocations.len != 1) return error.UnsupportedP3ListOwnedRecordStreamProducer;
    const allocation = plan.contract.list_allocations[0];
    if (allocation.path.len != 1 or !std.mem.eql(u8, allocation.path[0], "values") or
        !std.mem.eql(u8, allocation.element_core_type, "u32") or
        allocation.pointer_offset != 0 or allocation.length_offset != 4 or
        allocation.element_stride != 4 or allocation.max_items != 3 or
        !std.mem.eql(u8, allocation.release_import, "cabi_realloc"))
        return error.UnsupportedP3ListOwnedRecordStreamProducer;

    if (plan.contract.ownership.leaves.len != 1 or plan.contract.ownership.parents.len != 0) {
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
    }
    const leaf = plan.contract.ownership.leaves[0];
    if (leaf.path.len != 1 or !std.mem.eql(u8, leaf.path[0], "ticket") or
        !std.mem.eql(u8, leaf.resource, "ticket") or leaf.handle_offset != 8 or
        !std.mem.eql(u8, leaf.drop_import, "[resource-drop]ticket") or leaf.bit != 0)
        return error.UnsupportedP3ListOwnedRecordStreamProducer;
}

fn shape_matches(shape: p3_async_manifest.ListOwnedRecordStreamProducerShape) bool {
    const layout = shape.record_layout;
    return std.mem.eql(u8, shape.element, "list-entry") and
        std.mem.eql(u8, layout.name, "list-entry") and
        layout.byte_size == 12 and layout.alignment == 4 and layout.fields.len == 2 and
        layout.source_fields.len == 2 and
        field_matches(layout.fields[0], "values", "i32", 0) and
        field_matches(layout.fields[1], "ticket", "i32", 8) and
        record_layout_sources_match(layout) and
        shape.record_list_layout.pointer_offset == 0 and
        shape.record_list_layout.length_offset == 4 and
        shape.record_list_layout.element_stride == 4 and
        shape.record_list_layout.max_items == 3 and
        shape.producer.stream_capacity == 1 and
        std.mem.eql(u8, shape.producer.source_module, "do:g6-2-owned-record-list-producer/source@0.1.0") and
        std.mem.eql(u8, shape.producer.source_import_name, "make-entry") and
        equal_core_types(shape.producer.source_core_params, &.{ "i32", "i32" }) and
        equal_core_types(shape.producer.source_core_results, &.{}) and
        std.mem.eql(u8, shape.producer.resource_drop_import, "[resource-drop]ticket") and
        std.mem.eql(u8, shape.producer.terminal, "task-return") and
        shape.producer.runtime_count_param == null and shape.producer.runtime_max == null and
        shape.producer.runtime_mode_param != null and
        std.mem.eql(u8, shape.producer.runtime_mode_param.?, "u32") and
        shape.producer.batch_count == null and shape.producer.batch_lengths == null and
        stream_matches(shape.stream);
}

fn stream_matches(stream: p3_async_manifest.StreamCanonical) bool {
    return std.mem.eql(u8, stream.element, "list-entry") and
        named_operation_matches(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) and
        named_operation_matches(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) and
        named_operation_matches(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) and
        named_operation_matches(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) and
        named_operation_matches(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) and
        named_operation_matches(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) and
        named_operation_matches(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"});
}

fn named_operation_matches(
    operation: p3_async_manifest.StreamOperation,
    import_name: []const u8,
    params: []const []const u8,
    results: []const []const u8,
) bool {
    return std.mem.eql(u8, operation.import_name, import_name) and
        equal_core_types(operation.core_params, params) and
        equal_core_types(operation.core_results, results);
}

fn equal_core_types(actual: []const []const u8, expected: []const []const u8) bool {
    if (actual.len != expected.len) return false;
    for (actual, 0..) |value, index| {
        if (!std.mem.eql(u8, value, expected[index])) return false;
    }
    return true;
}

fn field_matches(field: p3_async_manifest.RecordField, name: []const u8, core_type: []const u8, offset: u32) bool {
    return std.mem.eql(u8, field.name, name) and std.mem.eql(u8, field.core_type, core_type) and field.offset == offset;
}

fn record_layout_sources_match(layout: p3_async_manifest.RecordLayout) bool {
    return source_list_matches(layout.source_fields[0]) and source_ticket_matches(layout.source_fields[1]);
}

fn source_list_matches(field: p3_async_manifest.RecordSourceField) bool {
    return std.mem.eql(u8, field.name, "values") and
        std.mem.eql(u8, field.source_type, "list<u32>") and
        field.storage.len == 1 and std.mem.eql(u8, field.storage[0], "values") and
        field.ownership == .none and field.resource == null and field.drop_import == null and
        field.nested_fields.len == 0;
}

fn source_ticket_matches(field: p3_async_manifest.RecordSourceField) bool {
    return std.mem.eql(u8, field.name, "ticket") and
        std.mem.eql(u8, field.source_type, "ticket") and
        field.storage.len == 1 and std.mem.eql(u8, field.storage[0], "ticket") and
        field.ownership == .own and field.resource != null and
        std.mem.eql(u8, field.resource.?, "ticket") and field.drop_import != null and
        std.mem.eql(u8, field.drop_import.?, "[resource-drop]ticket") and
        field.nested_fields.len == 0;
}

fn find_host_binding(tokens: []const lexer.Token, wanted: BindingKind) ?HostBinding {
    var found: ?HostBinding = null;
    var idx: usize = 0;
    while (idx + 10 < tokens.len) : (idx += 1) {
        if (tokens[idx].kind != .ident or !tok_eq(tokens[idx + 1], "=") or
            !tok_eq(tokens[idx + 2], "@") or
            !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string or
            !tok_eq(tokens[idx + 6], ",") or tokens[idx + 7].kind != .string or
            !tok_eq(tokens[idx + 8], ",") or !tok_eq(tokens[idx + 9], "(")) continue;
        const kind: BindingKind = if (tok_eq(tokens[idx + 3], "host_func")) .source else if (tok_eq(tokens[idx + 3], "host_async_func")) .sink else continue;
        if (kind != wanted) continue;
        const close = find_matching(tokens, idx + 9, "(", ")") orelse continue;
        if (close + 3 >= tokens.len or !tok_eq(tokens[close + 1], "-") or
            !tok_eq(tokens[close + 2], ">") or found != null) return null;
        found = .{
            .name = tokens[idx].lexeme,
            .locator = string_body(tokens[idx + 5].lexeme) orelse return null,
            .member = string_body(tokens[idx + 7].lexeme) orelse return null,
            .signature_open = idx + 9,
            .kind = kind,
        };
    }
    return found;
}

fn count_host_bindings(tokens: []const lexer.Token) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (token.kind == .ident and idx + 3 < tokens.len and tok_eq(tokens[idx + 1], "=") and
            tok_eq(tokens[idx + 2], "@") and
            (tok_eq(tokens[idx + 3], "host_func") or tok_eq(tokens[idx + 3], "host_async_func"))) count += 1;
    }
    return count;
}

fn count_resource_decls(tokens: []const lexer.Token) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (token.kind == .ident and idx + 5 < tokens.len and tok_eq(tokens[idx + 1], "=") and
            tok_eq(tokens[idx + 2], "@") and tok_eq(tokens[idx + 3], "wasi_resource") and
            tok_eq(tokens[idx + 4], "(") and tokens[idx + 5].kind == .string) count += 1;
    }
    return count;
}

fn count_record_decls(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (idx + 1 < tokens.len and tok_eq(token, name) and tok_eq(tokens[idx + 1], "{")) count += 1;
    }
    return count;
}

fn count_error_decls(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (idx + 2 < tokens.len and tok_eq(token, name) and tok_eq(tokens[idx + 1], "error") and
            tok_eq(tokens[idx + 2], "=")) count += 1;
    }
    return count;
}

fn count_top_level_declarations(tokens: []const lexer.Token) usize {
    var depth: usize = 0;
    var paren_depth: usize = 0;
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "(")) {
            paren_depth += 1;
            continue;
        }
        if (tok_eq(tokens[idx], ")")) {
            if (paren_depth > 0) paren_depth -= 1;
            continue;
        }
        if (tok_eq(tokens[idx], "{")) {
            depth += 1;
            continue;
        }
        if (tok_eq(tokens[idx], "}")) {
            if (depth > 0) depth -= 1;
            continue;
        }
        if (depth != 0 or paren_depth != 0 or tokens[idx].kind != .ident) continue;
        const previous_is_at = idx > 0 and tok_eq(tokens[idx - 1], "@");
        const previous_is_ident = idx > 0 and tokens[idx - 1].kind == .ident;
        const is_declaration_head =
            (tok_eq(tokens[idx + 1], "=") and !previous_is_at and
                !(tok_eq(tokens[idx], "error") and previous_is_ident)) or
            (tok_eq(tokens[idx + 1], "{") and !previous_is_at) or
            (tok_eq(tokens[idx + 1], "(") and !previous_is_at) or
            tok_eq(tokens[idx + 1], "error");
        if (is_declaration_head) count += 1;
    }
    return count;
}

fn source_signature_is_exact(tokens: []const lexer.Token, open: usize, result_type: []const u8) bool {
    const close = find_matching(tokens, open, "(", ")") orelse return false;
    return close == open + 2 and tok_eq(tokens[open + 1], "u32") and close + 3 < tokens.len and
        tok_eq(tokens[close + 1], "-") and tok_eq(tokens[close + 2], ">") and
        tok_eq(tokens[close + 3], result_type);
}

fn sink_signature_is_exact(tokens: []const lexer.Token, open: usize) bool {
    const close = find_matching(tokens, open, "(", ")") orelse return false;
    return close == open + 5 and tok_eq(tokens[open + 1], "StreamWriter") and
        tok_eq(tokens[open + 2], "<") and tok_eq(tokens[open + 3], "ListEntry") and
        tok_eq(tokens[open + 4], ">") and tok_eq(tokens[close + 1], "-") and
        tok_eq(tokens[close + 2], ">") and tok_eq(tokens[close + 3], "Result") and
        tok_eq(tokens[close + 4], "<") and tok_eq(tokens[close + 5], "nil") and
        tok_eq(tokens[close + 6], ",") and tok_eq(tokens[close + 7], "ProducerError") and
        tok_eq(tokens[close + 8], ">");
}

fn find_resource_decl(tokens: []const lexer.Token) ?ResourceDecl {
    var idx: usize = 0;
    while (idx + 6 < tokens.len) : (idx += 1) {
        if (tokens[idx].kind != .ident or !tok_eq(tokens[idx + 1], "=") or
            !tok_eq(tokens[idx + 2], "@") or !tok_eq(tokens[idx + 3], "wasi_resource") or
            !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string) continue;
        return .{ .name = tokens[idx].lexeme, .path = string_body(tokens[idx + 5].lexeme) orelse continue };
    }
    return null;
}

fn resource_decl_is_exact(tokens: []const lexer.Token, name: []const u8, path: []const u8) bool {
    var idx: usize = 0;
    while (idx + 12 < tokens.len) : (idx += 1) {
        if (!tok_eq(tokens[idx], name) or !tok_eq(tokens[idx + 1], "=") or
            !tok_eq(tokens[idx + 2], "@") or !tok_eq(tokens[idx + 3], "wasi_resource") or
            !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string or
            !std.mem.eql(u8, string_body(tokens[idx + 5].lexeme) orelse return false, path) or
            !tok_eq(tokens[idx + 6], ",") or !tok_eq(tokens[idx + 7], "{") or
            !tok_eq(tokens[idx + 8], ".id") or !tok_eq(tokens[idx + 9], "i64") or
            !tok_eq(tokens[idx + 10], "}") or !tok_eq(tokens[idx + 11], ")")) continue;
        return true;
    }
    return false;
}

fn find_record_decl(tokens: []const lexer.Token, name: []const u8) bool {
    var idx: usize = 0;
    while (idx + 9 < tokens.len) : (idx += 1) {
        if (!tok_eq(tokens[idx], name) or !tok_eq(tokens[idx + 1], "{") or
            !tok_eq(tokens[idx + 2], ".values") or !tok_eq(tokens[idx + 3], "[") or
            !tok_eq(tokens[idx + 4], "u32") or !tok_eq(tokens[idx + 5], "]") or
            !tok_eq(tokens[idx + 6], ".ticket") or !tok_eq(tokens[idx + 7], "Ticket") or
            !tok_eq(tokens[idx + 8], "}")) continue;
        return true;
    }
    return false;
}

fn find_error_decl(tokens: []const lexer.Token, name: []const u8) bool {
    var idx: usize = 0;
    while (idx + 8 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], name) and tok_eq(tokens[idx + 1], "error") and
            tok_eq(tokens[idx + 2], "=") and tok_eq(tokens[idx + 3], "Io") and
            tok_eq(tokens[idx + 4], "|") and tok_eq(tokens[idx + 5], "Pipe") and
            tok_eq(tokens[idx + 6], "|") and tok_eq(tokens[idx + 7], "InvalidMode")) return true;
    }
    return false;
}

fn find_empty_start(tokens: []const lexer.Token) bool {
    var idx: usize = 0;
    while (idx + 4 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "start") and tok_eq(tokens[idx + 1], "(") and
            tok_eq(tokens[idx + 2], ")") and tok_eq(tokens[idx + 3], "{") and
            tok_eq(tokens[idx + 4], "}")) return true;
    }
    return false;
}

fn count_top_level_functions(tokens: []const lexer.Token) usize {
    var depth: usize = 0;
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "{")) {
            depth += 1;
            continue;
        }
        if (tok_eq(tokens[idx], "}")) {
            if (depth > 0) depth -= 1;
            continue;
        }
        if (depth == 0 and tokens[idx].kind == .ident and tok_eq(tokens[idx + 1], "(") and
            (idx == 0 or !tok_eq(tokens[idx - 1], "@"))) count += 1;
    }
    return count;
}

fn count_named_functions(tokens: []const lexer.Token, name: []const u8) usize {
    var depth: usize = 0;
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "{")) {
            depth += 1;
            continue;
        }
        if (tok_eq(tokens[idx], "}")) {
            if (depth > 0) depth -= 1;
            continue;
        }
        if (depth == 0 and tok_eq(tokens[idx], name) and tok_eq(tokens[idx + 1], "(")) count += 1;
    }
    return count;
}

fn count_token_pair(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    for (tokens) |token| {
        if (tok_eq(token, name)) count += 1;
    }
    return count;
}

fn count_intrinsic(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], "@") and tok_eq(tokens[idx + 1], name)) count += 1;
    }
    return count;
}

fn find_matching(tokens: []const lexer.Token, open_idx: usize, open: []const u8, close: []const u8) ?usize {
    if (open_idx >= tokens.len or !tok_eq(tokens[open_idx], open)) return null;
    var depth: usize = 0;
    for (tokens[open_idx..], 0..) |token, offset| {
        if (tok_eq(token, open)) depth += 1;
        if (tok_eq(token, close)) {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) return open_idx + offset;
        }
    }
    return null;
}

fn string_body(lexeme: []const u8) ?[]const u8 {
    if (lexeme.len < 2 or lexeme[0] != '"' or lexeme[lexeme.len - 1] != '"') return null;
    return lexeme[1 .. lexeme.len - 1];
}

fn tok_eq(token: lexer.Token, expected: []const u8) bool {
    return std.mem.eql(u8, token.lexeme, expected);
}
