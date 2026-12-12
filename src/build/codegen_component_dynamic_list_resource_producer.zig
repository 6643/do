const std = @import("std");
const generated_text = @import("codegen_text.zig");
const lexer = @import("lexer.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const wit_abi_async = @import("wit_abi_async.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_ownership = @import("wit_abi_ownership.zig");
const wit_abi_types = @import("wit_abi_types.zig");

const canonical_core_wat = @embedFile("cmin_dynamic_list_resource_producer_template.wat");

pub const ProducerError = error{UnsupportedP3DynamicListResourceProducer};

pub const DynamicListResourceProducerPlan = struct {
    descriptor: p3_async_manifest.Descriptor,
    source_host_name: []const u8,
    sink_host_name: []const u8,
    ticket_type_name: []const u8,
    record_type_name: []const u8,
    error_type_name: []const u8,
    root_name: []const u8,
    count_name: []const u8,
    layout: p3_async_manifest.ListResourceLayout,
    producer: p3_async_manifest.ProducerCanonical,
    contract: producer_contract.ProducerContract,

    pub fn analyze(tokens: []const lexer.Token, registry: p3_async_manifest.Registry) ProducerError!DynamicListResourceProducerPlan {
        const descriptor = registry.find("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream") orelse
            return error.UnsupportedP3DynamicListResourceProducer;
        const shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse return error.UnsupportedP3DynamicListResourceProducer) {
            .record_resource_list_stream_dynamic_producer => |value| value,
            else => return error.UnsupportedP3DynamicListResourceProducer,
        };

        const source = find_host_binding(tokens, .source) orelse return error.UnsupportedP3DynamicListResourceProducer;
        const sink = find_host_binding(tokens, .sink) orelse return error.UnsupportedP3DynamicListResourceProducer;
        if (count_host_bindings(tokens) != 2 or
            !std.mem.eql(u8, source.locator, "do:g6-2-c-min-dynamic-producer/source@0.1.0") or
            !std.mem.eql(u8, source.member, "make-ticket") or
            !source_signature_is_exact(tokens, source.signature_open) or
            !std.mem.eql(u8, sink.locator, descriptor.locator) or
            !std.mem.eql(u8, sink.member, descriptor.member) or
            !sink_signature_is_exact(tokens, sink.signature_open)) return error.UnsupportedP3DynamicListResourceProducer;

        const ticket = find_resource_decl(tokens) orelse return error.UnsupportedP3DynamicListResourceProducer;
        if (!std.mem.eql(u8, ticket.name, "Ticket") or
            !std.mem.eql(u8, ticket.path, "do:g6-2-c-min-dynamic-producer/source/ticket")) return error.UnsupportedP3DynamicListResourceProducer;
        if (!find_record_decl(tokens, "ResourceEntry", "Ticket") or
            !find_error_decl(tokens, "ProducerError") or
            !find_producer_function(tokens, "produce", "ProducerError")) return error.UnsupportedP3DynamicListResourceProducer;
        if (count_top_level_functions(tokens) != 2 or
            count_named_functions(tokens, "produce") != 1 or
            count_named_functions(tokens, "start") != 1 or
            count_token_pair(tokens, "async") != 0 or
            count_intrinsic(tokens, "async") != 0 or
            count_intrinsic(tokens, "await") != 0 or
            count_intrinsic(tokens, "cancel") != 0) return error.UnsupportedP3DynamicListResourceProducer;

        if (!std.mem.eql(u8, shape.element, "resource-entry") or
            shape.list_layout.result_pointer_offset != 64 or
            shape.list_layout.result_length_offset != 68 or
            shape.list_layout.element_stride != 4 or
            shape.list_layout.ticket_offset != 0 or
            shape.list_layout.max_items != 3 or
            shape.producer.stream_capacity != 1 or
            !std.mem.eql(u8, shape.producer.source_module, "do:g6-2-c-min-dynamic-producer/source@0.1.0") or
            !std.mem.eql(u8, shape.producer.source_import_name, "make-ticket") or
            !std.mem.eql(u8, shape.producer.resource_drop_import, "[resource-drop]ticket") or
            shape.producer.runtime_count_param == null or
            !std.mem.eql(u8, shape.producer.runtime_count_param.?, "u32") or
            shape.producer.runtime_max == null or
            shape.producer.runtime_max.? != 3) return error.UnsupportedP3DynamicListResourceProducer;

        const contract = producer_contract.producer_contract_from_legacy_descriptor(descriptor) catch
            return error.UnsupportedP3DynamicListResourceProducer;
        return .{
            .descriptor = descriptor,
            .source_host_name = source.name,
            .sink_host_name = sink.name,
            .ticket_type_name = ticket.name,
            .record_type_name = "ResourceEntry",
            .error_type_name = "ProducerError",
            .root_name = "produce",
            .count_name = "count",
            .layout = shape.list_layout,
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

pub fn emit_component_wat(allocator: std.mem.Allocator, plan: DynamicListResourceProducerPlan) ![]u8 {
    try validate_internal_plans(allocator, plan);
    if (plan.layout.result_pointer_offset != 64 or plan.layout.result_length_offset != 68 or
        plan.layout.element_stride != 4 or plan.layout.ticket_offset != 0 or
        plan.layout.max_items != 3 or plan.producer.stream_capacity != 1) return error.UnsupportedP3DynamicListResourceProducer;

    const metadata = try generated_text.alloc_fmt_block(
        allocator,
        2,
        \\
        \\  ;; [producer-list-transfer] clear-source-slots-before-list-release
        \\  ;; [producer-child-before-parent-cleanup] ticket-slots,list,stream,future,waitable,frame
        \\  ;; [producer-plan-layout] pointer={[pointer]d} length={[length]d} stride={[stride]d} ticket-offset={[ticket_offset]d} capacity={[capacity]d}
        \\
    ,
        .{
            .pointer = plan.layout.result_pointer_offset,
            .length = plan.layout.result_length_offset,
            .stride = plan.layout.element_stride,
            .ticket_offset = plan.layout.ticket_offset,
            .capacity = plan.producer.stream_capacity,
        },
    );
    defer allocator.free(metadata);

    const core_wat = try generated_text.alloc_block(allocator, 0, canonical_core_wat);
    defer allocator.free(core_wat);
    const close = std.mem.lastIndexOf(u8, core_wat, "\n)") orelse return error.UnsupportedP3DynamicListResourceProducer;
    var output = std.ArrayList(u8).empty;
    errdefer output.deinit(allocator);
    try output.appendSlice(allocator, core_wat[0..close]);
    try output.appendSlice(allocator, metadata);
    try output.appendSlice(allocator, core_wat[close..]);
    return output.toOwnedSlice(allocator);
}

pub fn emit_component_wat_for_tokens(allocator: std.mem.Allocator, tokens: []const lexer.Token) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    const plan = try DynamicListResourceProducerPlan.analyze(tokens, registry);
    return emit_component_wat(allocator, plan);
}

pub fn emit_component_wit(allocator: std.mem.Allocator, plan: DynamicListResourceProducerPlan) ![]u8 {
    try validate_internal_plans(allocator, plan);
    if (!std.mem.eql(u8, plan.descriptor.wit.world, "dynamic-list-producer")) return error.UnsupportedP3DynamicListResourceProducer;
    return generated_text.alloc_block(
        allocator,
        0,
        \\package do:g6-2-c-min-dynamic-producer@0.1.0;
        \\
        \\interface types {
        \\  enum error-code { io, pipe, invalid-mode }
        \\  resource ticket {}
        \\  record resource-entry { ticket: own<ticket> }
        \\}
        \\
        \\interface source {
        \\  use types.{ticket};
        \\  make-ticket: func(seed: u32) -> own<ticket>;
        \\}
        \\
        \\interface sink {
        \\  use types.{error-code, resource-entry};
        \\  consume-via-stream: async func(data: stream<list<resource-entry>>) -> result<_, error-code>;
        \\}
        \\
        \\world dynamic-list-producer {
        \\  use types.{error-code};
        \\  import source;
        \\  import sink;
        \\  export produce: async func(count: u32) -> result<_, error-code>;
        \\}
        \\
        ,
    );
}

fn validate_internal_plans(allocator: std.mem.Allocator, plan: DynamicListResourceProducerPlan) ProducerError!void {
    producer_contract.validate_contract(plan.contract) catch return error.UnsupportedP3DynamicListResourceProducer;
    if (!std.mem.eql(u8, plan.contract.descriptor_id, plan.descriptor.locator) or
        plan.contract.sink.capacity != plan.producer.stream_capacity) return error.UnsupportedP3DynamicListResourceProducer;
    const contract_list = switch (plan.contract.payload) {
        .list => |value| value,
        else => return error.UnsupportedP3DynamicListResourceProducer,
    };
    if (contract_list.pointer_offset != plan.layout.result_pointer_offset or
        contract_list.length_offset != plan.layout.result_length_offset or
        contract_list.element_stride != plan.layout.element_stride or
        contract_list.max_items != plan.layout.max_items) return error.UnsupportedP3DynamicListResourceProducer;
    const accepted_lengths = [_]u32{ 0, 1, 2, 3 };
    var ticket = wit_abi_types.AbiType.resource(allocator, "ticket", .own) catch return error.UnsupportedP3DynamicListResourceProducer;
    defer ticket.deinit();
    var entry = wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "ticket", .value = &ticket },
    }) catch return error.UnsupportedP3DynamicListResourceProducer;
    defer entry.deinit();
    var list = wit_abi_types.AbiType.list(allocator, &entry) catch return error.UnsupportedP3DynamicListResourceProducer;
    defer list.deinit();

    var layout = wit_abi_layout.ListLayoutPlan.init(allocator, &list, .{
        .pointer_offset = plan.layout.result_pointer_offset,
        .length_offset = plan.layout.result_length_offset,
        .element_byte_size = 4,
        .element_stride = plan.layout.element_stride,
        .element_alignment = 4,
        .ticket_offset = plan.layout.ticket_offset,
        .capacity = plan.layout.max_items,
        .accepted_lengths = &accepted_lengths,
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    }) catch return error.UnsupportedP3DynamicListResourceProducer;
    defer layout.deinit();

    for (accepted_lengths) |length| {
        var slots = layout.owned_slot_iterator(length) catch return error.UnsupportedP3DynamicListResourceProducer;
        var slot_count: u32 = 0;
        while (slots.next() != null) slot_count += 1;
        if (slot_count != length) return error.UnsupportedP3DynamicListResourceProducer;

        var ownership = wit_abi_ownership.ListProducerOwnershipPlan.init(
            allocator,
            length,
            plan.layout.max_items,
            &accepted_lengths,
        ) catch return error.UnsupportedP3DynamicListResourceProducer;
        defer ownership.deinit();
        ownership.apply(.{ .allocate = {} }) catch return error.UnsupportedP3DynamicListResourceProducer;
        var index: u32 = 0;
        while (index < length) : (index += 1) {
            ownership.apply(.{ .create_ticket = index }) catch return error.UnsupportedP3DynamicListResourceProducer;
        }
        ownership.apply(.{ .enqueue = {} }) catch return error.UnsupportedP3DynamicListResourceProducer;
        ownership.apply(.{ .transfer = {} }) catch return error.UnsupportedP3DynamicListResourceProducer;
        index = 0;
        while (index < length) : (index += 1) {
            ownership.apply(.{ .clear_source_slot = index }) catch return error.UnsupportedP3DynamicListResourceProducer;
        }
        ownership.apply(.{ .release_list = {} }) catch return error.UnsupportedP3DynamicListResourceProducer;
        ownership.apply(.{ .terminal_finalize = {} }) catch return error.UnsupportedP3DynamicListResourceProducer;
    }

    var frame = wit_abi_async.ListProducerFramePlan.init(allocator);
    defer frame.deinit(allocator);
    frame.apply(.{ .allocate = {} }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
    frame.apply(.{ .queue = {} }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
    frame.apply(.{ .transfer = {} }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
    frame.apply(.{ .await_sink = {} }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
    frame.apply(.{ .complete = .ready }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
    frame.apply(.{ .finalize = {} }, allocator) catch return error.UnsupportedP3DynamicListResourceProducer;
}

pub fn emit_component_wit_for_tokens(allocator: std.mem.Allocator, tokens: []const lexer.Token) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    const plan = try DynamicListResourceProducerPlan.analyze(tokens, registry);
    return emit_component_wit(allocator, plan);
}

fn find_host_binding(tokens: []const lexer.Token, wanted: BindingKind) ?HostBinding {
    var found: ?HostBinding = null;
    var idx: usize = 0;
    while (idx + 10 < tokens.len) : (idx += 1) {
        if (tokens[idx].kind != .ident or !tok_eq(tokens[idx + 1], "=") or !tok_eq(tokens[idx + 2], "@") or
            !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string or !tok_eq(tokens[idx + 6], ",") or
            tokens[idx + 7].kind != .string or !tok_eq(tokens[idx + 8], ",") or !tok_eq(tokens[idx + 9], "(")) continue;
        const kind: BindingKind = if (tok_eq(tokens[idx + 3], "host_func")) .source else if (tok_eq(tokens[idx + 3], "host_async_func")) .sink else continue;
        if (kind != wanted) continue;
        const close = find_matching(tokens, idx + 9, "(", ")") orelse continue;
        if (close + 3 >= tokens.len or !tok_eq(tokens[close + 1], "-") or !tok_eq(tokens[close + 2], ">")) continue;
        if (found != null) return null;
        found = .{
            .name = tokens[idx].lexeme,
            .locator = string_body(tokens[idx + 5].lexeme) orelse continue,
            .member = string_body(tokens[idx + 7].lexeme) orelse continue,
            .signature_open = idx + 9,
            .kind = kind,
        };
    }
    return found;
}

fn count_host_bindings(tokens: []const lexer.Token) usize {
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 9 < tokens.len) : (idx += 1) {
        if (tokens[idx].kind == .ident and tok_eq(tokens[idx + 1], "=") and tok_eq(tokens[idx + 2], "@") and
            (tok_eq(tokens[idx + 3], "host_func") or tok_eq(tokens[idx + 3], "host_async_func"))) count += 1;
    }
    return count;
}

fn source_signature_is_exact(tokens: []const lexer.Token, open: usize) bool {
    const close = find_matching(tokens, open, "(", ")") orelse return false;
    return close == open + 2 and tok_eq(tokens[open + 1], "u32") and close + 2 < tokens.len and
        tok_eq(tokens[close + 1], "-") and tok_eq(tokens[close + 2], ">") and
        tok_eq(tokens[close + 3], "Ticket");
}

fn sink_signature_is_exact(tokens: []const lexer.Token, open: usize) bool {
    const close = find_matching(tokens, open, "(", ")") orelse return false;
    return close == open + 7 and tok_eq(tokens[open + 1], "StreamWriter") and tok_eq(tokens[open + 2], "<") and
        tok_eq(tokens[open + 3], "[") and tok_eq(tokens[open + 4], "ResourceEntry") and tok_eq(tokens[open + 5], "]") and
        tok_eq(tokens[open + 6], ">") and tok_eq(tokens[close + 1], "-") and tok_eq(tokens[close + 2], ">") and
        tok_eq(tokens[close + 3], "Result") and tok_eq(tokens[close + 4], "<") and tok_eq(tokens[close + 5], "nil") and
        tok_eq(tokens[close + 6], ",") and tok_eq(tokens[close + 7], "ProducerError") and tok_eq(tokens[close + 8], ">");
}

fn find_resource_decl(tokens: []const lexer.Token) ?ResourceDecl {
    var idx: usize = 0;
    while (idx + 6 < tokens.len) : (idx += 1) {
        if (tokens[idx].kind != .ident or !tok_eq(tokens[idx + 1], "=") or !tok_eq(tokens[idx + 2], "@") or
            !tok_eq(tokens[idx + 3], "wasi_resource") or !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string) continue;
        return .{ .name = tokens[idx].lexeme, .path = string_body(tokens[idx + 5].lexeme) orelse continue };
    }
    return null;
}

fn find_record_decl(tokens: []const lexer.Token, name: []const u8, field_type: []const u8) bool {
    var idx: usize = 0;
    while (idx + 5 < tokens.len) : (idx += 1) {
        if (!tok_eq(tokens[idx], name) or !tok_eq(tokens[idx + 1], "{") or !tok_eq(tokens[idx + 2], ".ticket") or
            !tok_eq(tokens[idx + 3], field_type) or !tok_eq(tokens[idx + 4], "}")) continue;
        return true;
    }
    return false;
}

fn find_error_decl(tokens: []const lexer.Token, name: []const u8) bool {
    var idx: usize = 0;
    while (idx + 3 < tokens.len) : (idx += 1) {
        if (tok_eq(tokens[idx], name) and tok_eq(tokens[idx + 1], "error") and tok_eq(tokens[idx + 2], "=")) return true;
    }
    return false;
}

fn find_producer_function(tokens: []const lexer.Token, name: []const u8, error_name: []const u8) bool {
    var idx: usize = 0;
    while (idx + 10 < tokens.len) : (idx += 1) {
        if (!tok_eq(tokens[idx], name) or !tok_eq(tokens[idx + 1], "(")) continue;
        const params_close = find_matching(tokens, idx + 1, "(", ")") orelse continue;
        if (params_close != idx + 4 or !tok_eq(tokens[idx + 2], "count") or !tok_eq(tokens[idx + 3], "u32") or
            !tok_eq(tokens[params_close + 1], "-") or !tok_eq(tokens[params_close + 2], ">") or
            !tok_eq(tokens[params_close + 3], "Result") or !tok_eq(tokens[params_close + 4], "<") or
            !tok_eq(tokens[params_close + 5], "nil") or !tok_eq(tokens[params_close + 6], ",") or
            !tok_eq(tokens[params_close + 7], error_name) or !tok_eq(tokens[params_close + 8], ">") or
            !tok_eq(tokens[params_close + 9], "{")) continue;
        const body_close = find_matching(tokens, params_close + 9, "{", "}") orelse continue;
        return body_close == params_close + 14 and tok_eq(tokens[params_close + 10], "return") and
            tok_eq(tokens[params_close + 11], "Ok") and tok_eq(tokens[params_close + 12], "(") and
            tok_eq(tokens[params_close + 13], ")");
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
    var count: usize = 0;
    var depth: usize = 0;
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

test "dynamic list producer plan rejects a missing fixed source body" {
    const source =
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry {
        \\    .ticket Ticket
        \\}
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> {}
        \\start() {}
    ;
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    try std.testing.expectError(error.UnsupportedP3DynamicListResourceProducer, DynamicListResourceProducerPlan.analyze(tokens, registry));
}

test "dynamic list producer plan accepts the exact fixed Do source" {
    const source =
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry {
        \\    .ticket Ticket
        \\}
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> {
        \\    return Ok()
        \\}
        \\start() {}
    ;
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    const plan = try DynamicListResourceProducerPlan.analyze(tokens, registry);
    try std.testing.expectEqualStrings("produce", plan.root_name);
    try std.testing.expectEqual(@as(u32, 64), plan.layout.result_pointer_offset);
    try std.testing.expectEqual(@as(u32, 68), plan.layout.result_length_offset);
    try std.testing.expectEqual(@as(u32, 4), plan.layout.element_stride);
    try std.testing.expectEqual(@as(u32, 1), plan.producer.stream_capacity);
    try std.testing.expectEqualStrings(plan.descriptor.locator, plan.contract.descriptor_id);
    try std.testing.expectEqual(@as(usize, 1), plan.contract.ownership.leaves.len);
    const input_policy = switch (plan.contract.input) {
        .runtime_count => |policy| policy,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 3), input_policy.maximum);

    const wat = try emit_component_wat(std.testing.allocator, plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-list-transfer]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-child-before-parent-cleanup]") != null);

    const wit = try emit_component_wit(std.testing.allocator, plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export produce: async func(count: u32)") != null);
}

fn expect_dynamic_plan_error(source: []const u8) !void {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    try std.testing.expectError(error.UnsupportedP3DynamicListResourceProducer, DynamicListResourceProducerPlan.analyze(tokens, registry));
}

test "dynamic list producer plan rejects an unregistered sink locator" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.1", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> { return Ok() }
        \\start() {}
    );
}

test "dynamic list producer plan rejects a drifted resource element" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[BorrowedEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\BorrowedEntry { .ticket Ticket }
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> { return Ok() }
        \\start() {}
    );
}

test "dynamic list producer plan rejects extra producer bindings" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\other = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> { return Ok() }
        \\start() {}
    );
}

test "dynamic list producer plan rejects a non-fixed producer body" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> {
        \\    selected u32 = count
        \\    _ = selected
        \\    return Ok()
        \\}
        \\start() {}
    );
}

test "dynamic list producer plan rejects a non-u32 runtime count" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count i64) -> Result<nil, ProducerError> { return Ok() }
        \\start() {}
    );
}

test "dynamic list producer plan rejects source async syntax" {
    try expect_dynamic_plan_error(
        \\make_ticket = @host_func("do:g6-2-c-min-dynamic-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
        \\consume = @host_async_func("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream", (StreamWriter<[ResourceEntry]>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:g6-2-c-min-dynamic-producer/source/ticket", { .id i64 })
        \\ResourceEntry { .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(count u32) -> Result<nil, ProducerError> { @await(count) }
        \\start() {}
    );
}
