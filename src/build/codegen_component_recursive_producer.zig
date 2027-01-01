const std = @import("std");
const lexer = @import("lexer.zig");
const sema_tokens = @import("sema_tokens.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const producer_payload_plan = @import("codegen_component_producer_payload_plan.zig");
const measured_node_clone = @import("codegen_component_measured_node_clone.zig");
const producer_expression = @import("codegen_component_producer_expression.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");
const recursive_producer_wat = @import("codegen_component_recursive_producer_wat.zig");

const WitFixture = struct {
    world: []const u8,
    source_member: []const u8,
    element: []const u8,
    source: []const u8,
};

const wit_fixtures = [_]WitFixture{
    .{ .world = "recursive-producer", .source_member = "make-entry", .element = "entry", .source = @embedFile("recursive_producer.wit") },
    .{ .world = "recursive-producer-scalar", .source_member = "make-value", .element = "u32", .source = @embedFile("recursive_producer_scalar.wit") },
    .{ .world = "recursive-producer-option-u32", .source_member = "make-value", .element = "option<u32>", .source = @embedFile("recursive_producer_option_u32.wit") },
    .{ .world = "recursive-producer-option-text", .source_member = "make-value", .element = "option<string>", .source = @embedFile("recursive_producer_option_text.wit") },
    .{ .world = "recursive-producer-option-list", .source_member = "make-values", .element = "option<list<u32>>", .source = @embedFile("recursive_producer_option_list.wit") },
    .{ .world = "recursive-producer-option-resource", .source_member = "make-ticket", .element = "option<own<ticket>>", .source = @embedFile("recursive_producer_option_resource.wit") },
    .{ .world = "recursive-producer-tuple-list", .source_member = "make-values", .element = "tuple<u64,list<u32>>", .source = @embedFile("recursive_producer_tuple_list.wit") },
    .{ .world = "recursive-producer-list-entry", .source_member = "make-entry", .element = "list-entry", .source = @embedFile("recursive_producer_list_entry.wit") },
    .{ .world = "recursive-producer-variant-list", .source_member = "make-event", .element = "event", .source = @embedFile("recursive_producer_variant_list.wit") },
    .{ .world = "recursive-producer-variant", .source_member = "make-event", .element = "event", .source = @embedFile("recursive_producer_variant.wit") },
};
const expected_descriptor_hash = "055f2a97788ddb59f12a4d6986748c2dc800aef054d200e02850f6f9e5d3c533";
const option_u32_locator = "do:recursive-producer-option-u32@0.1.0";
const option_list_locator = "do:recursive-producer-option-list@0.1.0";
const option_resource_locator = "do:recursive-producer-option-resource@0.1.0";
const expected_option_resource_descriptor_hash = "ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b";

pub const ProducerError = error{UnsupportedP3RecursiveProducer};

pub const RecursiveProducerPlan = struct {
    arena: *std.heap.ArenaAllocator,
    owner_allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    wit_source: []const u8,
    argument: ?u32,
    source_type: wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    value_plan: value_plan.ValuePlan,
    ownership: producer_contract.OwnershipTransferPlan,
    contract: producer_contract.ProducerContract,

    pub fn deinit(self: *RecursiveProducerPlan) void {
        self.value_plan.deinit();
        self.source_type.deinit();
        self.arena.deinit();
        self.owner_allocator.destroy(self.arena);
        self.* = undefined;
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

pub fn analyze(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    registry: p3_async_manifest.Registry,
) (ProducerError || std.mem.Allocator.Error)!RecursiveProducerPlan {
    const source = find_host_binding(tokens, .source) orelse return error.UnsupportedP3RecursiveProducer;
    const sink = find_host_binding(tokens, .sink) orelse return error.UnsupportedP3RecursiveProducer;
    const descriptor = registry.find(sink.locator, sink.member) orelse return error.UnsupportedP3RecursiveProducer;
    const shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse
        return error.UnsupportedP3RecursiveProducer) {
        .recursive_record_stream_producer => |value| value,
        else => return error.UnsupportedP3RecursiveProducer,
    };
    const wit_source = select_wit(descriptor, shape) orelse return error.UnsupportedP3RecursiveProducer;
    const recursive_payload = descriptor.canonical.recursive_payload orelse return error.UnsupportedP3RecursiveProducer;
    p3_async_manifest.validate_recursive_payload_canonical(allocator, &recursive_payload) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedP3RecursiveProducer,
    };
    if (std.mem.eql(u8, descriptor.wit.world, "recursive-producer-list-entry") and
        !list_entry_measurement_matches(recursive_payload.measured))
    {
        return error.UnsupportedP3RecursiveProducer;
    }
    if (std.mem.eql(u8, descriptor.locator, option_u32_locator) and
        !option_u32_measurement_matches(recursive_payload)) return error.UnsupportedP3RecursiveProducer;
    if (std.mem.eql(u8, descriptor.locator, option_text_locator) and
        !option_text_measurement_matches(recursive_payload)) return error.UnsupportedP3RecursiveProducer;
    if (std.mem.eql(u8, descriptor.locator, option_list_locator) and
        !option_list_measurement_matches(recursive_payload)) return error.UnsupportedP3RecursiveProducer;
    if (std.mem.eql(u8, descriptor.locator, option_resource_locator) and
        !option_resource_measurement_matches(recursive_payload)) return error.UnsupportedP3RecursiveProducer;
    const source_result = source_signature_result(tokens, source.signature_open) orelse return error.UnsupportedP3RecursiveProducer;
    if (count_host_bindings(tokens) != 2 or
        !std.mem.eql(u8, source.locator, shape.producer.source_module) or
        !std.mem.eql(u8, source.member, shape.producer.source_import_name) or
        !sink_signature_matches(tokens, sink.signature_open, source_result) or
        count_error_decls(tokens, "ProducerError") != 1 or !error_decl_is_exact(tokens) or
        !find_empty_start(tokens)) return error.UnsupportedP3RecursiveProducer;

    var used_declarations: std.ArrayList(usize) = .empty;
    defer used_declarations.deinit(allocator);
    var matcher = TypeMatcher{ .tokens = tokens, .allocator = allocator, .package = descriptor.locator, .used = &used_declarations };
    if (try matcher.match(source_result, 0, &recursive_payload.source_type) != source_result.len)
        return error.UnsupportedP3RecursiveProducer;
    if ((recursive_payload.source_type.kind() == .record or recursive_payload.source_type.kind() == .resource) and
        !name_matches(source_result[0].lexeme, shape.element, false)) return error.UnsupportedP3RecursiveProducer;

    const parsed_expression = producer_expression.parse_typed(
        tokens,
        "produce",
        "ProducerError",
        source.name,
        source_result,
    ) orelse return error.UnsupportedP3RecursiveProducer;
    const argument = switch (parsed_expression) {
        .registered_sentinel => return error.UnsupportedP3RecursiveProducer,
        .source_call => |value| value,
        .source_parameter => null,
    };

    if (count_top_level_declarations(tokens) != 5 + used_declarations.items.len or
        count_top_level_functions(tokens) != 2 or
        count_named_functions(tokens, "produce") != 1 or
        count_named_functions(tokens, "start") != 1 or
        count_token_pair(tokens, "async") != 0 or
        count_intrinsic(tokens, "async") != 0 or
        count_intrinsic(tokens, "await") != 0 or
        count_intrinsic(tokens, "cancel") != 0) return error.UnsupportedP3RecursiveProducer;

    const arena = try allocator.create(std.heap.ArenaAllocator);
    arena.* = std.heap.ArenaAllocator.init(allocator);
    errdefer allocator.destroy(arena);
    errdefer arena.deinit();
    const arena_allocator = arena.allocator();
    var source_type = recursive_payload.source_type.clone(arena_allocator) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedP3RecursiveProducer,
    };
    errdefer source_type.deinit();
    const measured = try measured_node_clone.clone_into_arena(arena_allocator, recursive_payload.measured);
    const member = try std.fmt.allocPrint(arena_allocator, "source.{s}", .{source.member});
    var source_value_plan = value_plan.build(arena_allocator, .{
        .package = descriptor.wit.package,
        .world = descriptor.wit.world,
        .member = member,
        .revision = "p3-async-wit-v1",
        .schema_hash = descriptor.wit_sha256 orelse return error.UnsupportedP3RecursiveProducer,
    }, &source_type, .lower, measured) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedP3RecursiveProducer,
    };
    errdefer source_value_plan.deinit();

    if (!source_core_signature_matches(shape.producer, source_value_plan.canonical_words))
        return error.UnsupportedP3RecursiveProducer;
    const source_type_storage = try arena_allocator.create(wit_abi_types.AbiType);
    source_type_storage.* = source_type;
    const value_plan_storage = try arena_allocator.create(value_plan.ValuePlan);
    value_plan_storage.* = source_value_plan;
    const normalized = producer_payload_plan.normalize(arena_allocator, .{
        .descriptor_identity = value_plan_storage.descriptor,
        .source_type = source_type_storage,
        .measured = measured,
        .value_plan = value_plan_storage,
        .resource_actions = recursive_payload.resource_actions,
        .allocation_limits = &.{},
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedP3RecursiveProducer,
    };
    const ownership = normalized.ownership;
    const producer = producer_contract.measured_stream_contract(
        descriptor,
        shape,
        normalized.payload,
        ownership,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedP3RecursiveProducer,
    };

    return .{
        .arena = arena,
        .owner_allocator = allocator,
        .descriptor = descriptor,
        .wit_source = wit_source,
        .argument = argument,
        .source_type = source_type,
        .measured = measured,
        .value_plan = source_value_plan,
        .ownership = ownership,
        .contract = producer,
    };
}

fn source_core_signature_matches(producer: p3_async_manifest.ProducerCanonical, words: []const wit_abi_layout.CoreWord) bool {
    if (words.len == 1) return producer.source_core_params.len == 1 and
        std.mem.eql(u8, producer.source_core_params[0], "i32") and producer.source_core_results.len == 1 and
        std.mem.eql(u8, producer.source_core_results[0], @tagName(words[0]));
    return words.len > 1 and producer.source_core_params.len == 2 and
        std.mem.eql(u8, producer.source_core_params[0], "i32") and std.mem.eql(u8, producer.source_core_params[1], "i32") and
        producer.source_core_results.len == 0;
}

pub fn emit_component_wat_for_tokens(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var plan = try analyze(allocator, tokens, registry);
    defer plan.deinit();
    return recursive_producer_wat.emit(
        allocator,
        plan.descriptor.wit.package,
        plan.descriptor.canonical.producer.?.source_import_name,
        plan.argument,
        &plan.value_plan,
        plan.measured,
        plan.ownership,
    );
}

pub fn emit_component_wit_for_tokens(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var plan = try analyze(allocator, tokens, registry);
    defer plan.deinit();
    return allocator.dupe(u8, plan.wit_source);
}

fn select_wit(
    descriptor: p3_async_manifest.Descriptor,
    shape: p3_async_manifest.RecursiveRecordStreamProducerShape,
) ?[]const u8 {
    const fixture = for (wit_fixtures) |fixture| {
        if (std.mem.eql(u8, fixture.world, descriptor.wit.world)) break fixture;
    } else return null;
    const pinned = descriptor.wit_sha256 orelse return null;
    const package = descriptor.wit.package;
    const version = std.mem.lastIndexOfScalar(u8, package, '@') orelse return null;
    if (!std.mem.startsWith(u8, package, "do:") or version < 3 or
        !std.mem.eql(u8, package[3..version], fixture.world) or !std.mem.eql(u8, package[version + 1 ..], "0.1.0") or
        !std.mem.eql(u8, fixture.source_member, shape.producer.source_import_name) or
        !std.mem.eql(u8, fixture.element, shape.element) or
        !matches_interface(shape.producer.source_module, package, version, "/source") or
        !matches_interface(descriptor.canonical.async_import_module, package, version, "/sink")) return null;
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(fixture.source, &digest, .{});
    const actual = std.fmt.bytesToHex(digest, .lower);
    return if (std.mem.eql(u8, &actual, pinned)) fixture.source else null;
}

fn option_u32_measurement_matches(payload: p3_async_manifest.RecursivePayloadCanonical) bool {
    if (payload.resource_actions.len != 0 or payload.source_type.kind() != .option) return false;
    const some_type = payload.source_type.option_value() orelse return false;
    if (some_type.kind() != .scalar or (some_type.scalar_kind() orelse return false) != .u32) return false;

    const measured = payload.measured;
    if (measured.slot_indirect != null or measured.children.len != 1) return false;
    const variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => return false,
    };
    if (variant.indirect != null or variant.tag_offset != 0 or variant.payload_offset != 4 or
        variant.byte_size != 8 or variant.alignment != 4 or variant.cases.len != 2)
    {
        return false;
    }

    const none = variant.cases[0];
    const some = variant.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required)
    {
        return false;
    }
    const some_payload = some.payload orelse return false;
    if (some_payload.offset != 4 or some_payload.byte_size != 4 or some_payload.alignment != 4 or
        some_payload.core_type != .i32)
    {
        return false;
    }

    const some_node = measured.children[0];
    if (some_node.slot_indirect != null or some_node.children.len != 0) return false;
    const scalar = switch (some_node.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return scalar.offset == 0 and scalar.byte_size == 4 and scalar.alignment == 4 and scalar.core_type == .i32;
}

fn option_text_measurement_matches(payload: p3_async_manifest.RecursivePayloadCanonical) bool {
    if (payload.resource_actions.len != 0 or payload.source_type.kind() != .option) return false;
    const some_type = payload.source_type.option_value() orelse return false;
    if (some_type.kind() != .text) return false;

    const measured = payload.measured;
    if (measured.slot_indirect != null or measured.children.len != 1) return false;
    const variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => return false,
    };
    if (variant.indirect != null or variant.tag_offset != 0 or variant.payload_offset != 4 or
        variant.byte_size != 12 or variant.alignment != 4 or variant.cases.len != 2)
    {
        return false;
    }

    const none = variant.cases[0];
    const some = variant.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required)
    {
        return false;
    }
    const some_payload = some.payload orelse return false;
    if (some_payload.offset != 4 or some_payload.byte_size != 8 or some_payload.alignment != 4 or
        some_payload.core_type != .i32)
    {
        return false;
    }

    const some_node = measured.children[0];
    if (some_node.slot_indirect != null or some_node.children.len != 0) return false;
    const text = switch (some_node.layout) {
        .text => |facts| facts,
        else => return false,
    };
    return text.pointer_offset == 0 and text.length_offset == 4 and text.byte_size == 8 and
        text.alignment == 4 and text.allocation == .cabi_realloc and text.free == .cabi_realloc;
}

fn option_list_measurement_matches(payload: p3_async_manifest.RecursivePayloadCanonical) bool {
    if (payload.resource_actions.len != 0 or payload.source_type.kind() != .option) return false;
    const list_type = payload.source_type.option_value() orelse return false;
    if (list_type.kind() != .list) return false;
    const element_type = list_type.list_element() orelse return false;
    if (element_type.kind() != .scalar or (element_type.scalar_kind() orelse return false) != .u32) return false;

    const measured = payload.measured;
    if (measured.slot_indirect != null or measured.children.len != 1) return false;
    const variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => return false,
    };
    if (variant.indirect != null or variant.tag_offset != 0 or variant.payload_offset != 4 or
        variant.byte_size != 12 or variant.alignment != 4 or variant.cases.len != 2)
    {
        return false;
    }

    const none = variant.cases[0];
    const some = variant.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required)
    {
        return false;
    }
    const some_payload = some.payload orelse return false;
    if (some_payload.offset != 4 or some_payload.byte_size != 8 or some_payload.alignment != 4 or
        some_payload.core_type != .i32)
    {
        return false;
    }

    const list_node = measured.children[0];
    if (list_node.slot_indirect != null or list_node.children.len != 1) return false;
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return false,
    };
    const expected_lengths = [_]u32{ 0, 1, 2, 3 };
    if (list.pointer_offset != 0 or list.length_offset != 4 or list.element_byte_size != 4 or
        list.element_stride != 4 or list.element_alignment != 4 or list.ticket_offset != 0 or
        list.capacity != 3 or !std.mem.eql(u32, list.accepted_lengths, &expected_lengths) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc)
    {
        return false;
    }

    const element_node = list_node.children[0];
    if (element_node.slot_indirect != null or element_node.children.len != 0) return false;
    const element = switch (element_node.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return element.offset == 0 and element.byte_size == 4 and element.alignment == 4 and element.core_type == .i32;
}

fn option_resource_measurement_matches(payload: p3_async_manifest.RecursivePayloadCanonical) bool {
    if (payload.source_type.kind() != .option or payload.resource_actions.len != 1) return false;
    const ticket_type = payload.source_type.option_value() orelse return false;
    if (ticket_type.kind() != .resource or
        (ticket_type.resource_mode() orelse return false) != .own or
        !std.mem.eql(u8, ticket_type.resource_name() orelse return false, "ticket")) return false;

    const action = payload.resource_actions[0];
    if (action.path.len != 1 or !std.mem.eql(u8, action.path[0], "some") or
        !std.mem.eql(u8, action.resource, "ticket") or
        !std.mem.eql(u8, action.drop_import, "[resource-drop]ticket")) return false;

    const measured = payload.measured;
    if (measured.slot_indirect != null or measured.children.len != 1) return false;
    const variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => return false,
    };
    if (variant.indirect != null or variant.tag_offset != 0 or variant.payload_offset != 4 or
        variant.byte_size != 8 or variant.alignment != 4 or variant.cases.len != 2) return false;

    const none = variant.cases[0];
    const some = variant.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required) return false;
    const some_payload = some.payload orelse return false;
    if (some_payload.offset != 4 or some_payload.byte_size != 4 or some_payload.alignment != 4 or
        some_payload.core_type != .i32) return false;

    const some_node = measured.children[0];
    if (some_node.slot_indirect != null or some_node.children.len != 0) return false;
    const handle = switch (some_node.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return handle.offset == 0 and handle.byte_size == 4 and handle.alignment == 4 and handle.core_type == .i32;
}

fn list_entry_measurement_matches(measured: marshal_types.MeasuredNode) bool {
    const record = switch (measured.layout) {
        .record => |facts| facts,
        else => return false,
    };
    if (measured.slot_indirect != null or measured.children.len != 2 or
        record.byte_size != 12 or record.alignment != 4 or record.indirect != null or record.fields.len != 2)
    {
        return false;
    }

    const values_field = record.fields[0];
    const ticket_field = record.fields[1];
    if (!std.mem.eql(u8, values_field.name, "values") or values_field.offset != 0 or
        values_field.byte_size != 8 or values_field.alignment != 4 or values_field.indirect != null or
        !std.mem.eql(u8, ticket_field.name, "ticket") or ticket_field.offset != 8 or
        ticket_field.byte_size != 4 or ticket_field.alignment != 4 or ticket_field.indirect != null)
    {
        return false;
    }

    const values_node = measured.children[0];
    const list = switch (values_node.layout) {
        .list => |facts| facts,
        else => return false,
    };
    const expected_lengths = [_]u32{ 0, 1, 2, 3 };
    if (values_node.slot_indirect != null or values_node.children.len != 1 or
        list.pointer_offset != 0 or list.length_offset != 4 or
        list.element_byte_size != 4 or list.element_alignment != 4 or list.element_stride != 4 or
        list.ticket_offset != 0 or list.capacity != 3 or
        !std.mem.eql(u32, list.accepted_lengths, &expected_lengths) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc)
    {
        return false;
    }

    const element_node = values_node.children[0];
    const element = switch (element_node.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    if (element_node.slot_indirect != null or element_node.children.len != 0 or
        element.offset != 0 or element.byte_size != 4 or element.alignment != 4 or element.core_type != .i32)
    {
        return false;
    }

    const ticket_node = measured.children[1];
    const ticket = switch (ticket_node.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return ticket_node.slot_indirect == null and ticket_node.children.len == 0 and
        ticket.offset == 0 and ticket.byte_size == 4 and ticket.alignment == 4 and ticket.core_type == .i32;
}

fn matches_interface(module: []const u8, package: []const u8, version: usize, interface: []const u8) bool {
    return module.len == package.len + interface.len and
        std.mem.startsWith(u8, module, package[0..version]) and
        std.mem.eql(u8, module[version .. version + interface.len], interface) and
        std.mem.eql(u8, module[version + interface.len ..], package[version..]);
}

fn find_host_binding(tokens: []const lexer.Token, kind: BindingKind) ?HostBinding {
    for (tokens, 0..) |token, idx| {
        if (token.kind != .ident or idx + 10 >= tokens.len or !tok_eq(tokens[idx + 1], "=") or
            !tok_eq(tokens[idx + 2], "@") or !tok_eq(tokens[idx + 3], if (kind == .source) "host_func" else "host_async_func") or
            !tok_eq(tokens[idx + 4], "(") or tokens[idx + 5].kind != .string or
            !tok_eq(tokens[idx + 6], ",") or tokens[idx + 7].kind != .string or !tok_eq(tokens[idx + 8], ",") or
            !tok_eq(tokens[idx + 9], "(")) continue;
        _ = find_matching(tokens, idx + 9, "(", ")") orelse continue;
        return .{
            .name = token.lexeme,
            .locator = string_body(tokens[idx + 5].lexeme) orelse continue,
            .member = string_body(tokens[idx + 7].lexeme) orelse continue,
            .signature_open = idx + 9,
            .kind = kind,
        };
    }
    return null;
}

fn count_host_bindings(tokens: []const lexer.Token) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (token.kind == .ident and idx + 3 < tokens.len and tok_eq(tokens[idx + 1], "=") and
            tok_eq(tokens[idx + 2], "@") and (tok_eq(tokens[idx + 3], "host_func") or tok_eq(tokens[idx + 3], "host_async_func"))) count += 1;
    }
    return count;
}

fn source_signature_result(tokens: []const lexer.Token, open: usize) ?[]const lexer.Token {
    const close = find_matching(tokens, open, "(", ")") orelse return null;
    const end = find_matching(tokens, open - 5, "(", ")") orelse return null;
    if (close != open + 2 or !tok_eq(tokens[open + 1], "u32") or end <= close + 3 or
        !tok_eq(tokens[close + 1], "-") or !tok_eq(tokens[close + 2], ">")) return null;
    return tokens[close + 3 .. end];
}

fn sink_signature_matches(tokens: []const lexer.Token, open: usize, element: []const lexer.Token) bool {
    const close = find_matching(tokens, open, "(", ")") orelse return false;
    const end = find_matching(tokens, open - 5, "(", ")") orelse return false;
    if (close != open + element.len + 4 or end != close + 9 or
        !tok_eq(tokens[open + 1], "StreamWriter") or !tok_eq(tokens[open + 2], "<") or
        !tok_eq(tokens[close - 1], ">")) return false;
    for (tokens[open + 3 .. close - 1], element) |actual, expected| {
        if (!tok_eq(actual, expected.lexeme)) return false;
    }
    const suffix = [_][]const u8{ "-", ">", "Result", "<", "nil", ",", "ProducerError", ">" };
    for (tokens[close + 1 .. end], suffix) |actual, expected| {
        if (!tok_eq(actual, expected)) return false;
    }
    return true;
}

fn name_matches(do_name: []const u8, wit_name: []const u8, field: bool) bool {
    var index: usize = 0;
    for (do_name, 0..) |character, position| {
        if (character == '_' or (std.ascii.isUpper(character) and position != 0 and !field)) {
            if (index >= wit_name.len or wit_name[index] != '-') return false;
            index += 1;
            if (character == '_') continue;
        }
        if (index >= wit_name.len or std.ascii.toLower(character) != wit_name[index]) return false;
        index += 1;
    }
    return index == wit_name.len;
}

const TypeMatcher = struct {
    tokens: []const lexer.Token,
    allocator: std.mem.Allocator,
    package: []const u8,
    used: *std.ArrayList(usize),

    fn match(self: TypeMatcher, tokens: []const lexer.Token, start: usize, expected: *const wit_abi_types.AbiType) std.mem.Allocator.Error!?usize {
        if (start >= tokens.len) return null;
        const name = tokens[start].lexeme;
        var next = start + 1;
        switch (expected.kind()) {
            .scalar => if (!std.mem.eql(u8, name, @tagName(expected.scalar_kind().?))) return null,
            .text => if (!std.mem.eql(u8, name, "text")) return null,
            .option => {
                const payload = expected.option_value() orelse return null;
                switch (payload.kind()) {
                    .scalar => if ((payload.scalar_kind() orelse return null) != .u32) return null,
                    .text => {},
                    .list => {
                        const element = payload.list_element() orelse return null;
                        if (element.kind() != .scalar or (element.scalar_kind() orelse return null) != .u32) return null;
                    },
                    .resource => {
                        if (!std.mem.eql(u8, self.package, option_resource_locator) or
                            (payload.resource_mode() orelse return null) != .own) return null;
                    },
                    else => return null,
                }
                next = (try self.match(tokens, start, payload)) orelse return null;
                if (!token_at(tokens, next, "|")) return null;
                next += 1;
                if (!token_at(tokens, next, "nil")) return null;
                next += 1;
            },
            .variant => {
                const count = expected.variant_case_count() orelse return null;
                next = start;
                for (0..count) |index| {
                    const case = expected.variant_case_at(index) orelse return null;
                    if (case.payload) |payload| {
                        next = (try self.match(tokens, next, payload)) orelse return null;
                    } else {
                        if (!token_at(tokens, next, "nil")) return null;
                        next += 1;
                    }
                    if (index + 1 == count) break;
                    if (!token_at(tokens, next, "|")) return null;
                    next += 1;
                }
            },
            .list => {
                if (!std.mem.eql(u8, name, "[")) return null;
                next = (try self.match(tokens, next, expected.list_element().?)) orelse return null;
                if (!token_at(tokens, next, "]")) return null;
                next += 1;
            },
            .tuple, .map => {
                const tuple = expected.kind() == .tuple;
                if (!std.mem.eql(u8, name, if (tuple) "Tuple" else "HashMap") or !token_at(tokens, next, "<")) return null;
                next += 1;
                const count = if (tuple) expected.tuple_element_count().? else 2;
                for (0..count) |index| {
                    const child = if (tuple) expected.tuple_element_at(index).? else if (index == 0) expected.map_key().? else expected.map_value().?;
                    next = (try self.match(tokens, next, child)) orelse return null;
                    if (!token_at(tokens, next, if (index + 1 == count) ">" else ",")) return null;
                    next += 1;
                }
            },
            .record, .resource => {
                if (tokens[start].kind != .ident) return null;
                const record = expected.kind() == .record;
                const head = self.find_declaration(name, if (record) "{" else "=") orelse return null;
                if (record) {
                    var cursor = head + 2;
                    for (0..expected.record_field_count().?) |index| {
                        const field = expected.record_field_at(index).?;
                        if (cursor >= self.tokens.len or !std.mem.startsWith(u8, self.tokens[cursor].lexeme, ".") or
                            !name_matches(self.tokens[cursor].lexeme[1..], field.name, true)) return null;
                        cursor = (try self.match(self.tokens, cursor + 1, field.value)) orelse return null;
                    }
                    if (!token_at(self.tokens, cursor, "}")) return null;
                } else {
                    if (!self.resource_matches(head, expected.resource_name().?)) return null;
                }
                if (std.mem.indexOfScalar(usize, self.used.items, head) == null) try self.used.append(self.allocator, head);
            },
            else => return null,
        }
        return next;
    }

    fn find_declaration(self: TypeMatcher, name: []const u8, symbol: []const u8) ?usize {
        var found: ?usize = null;
        for (self.tokens, 0..) |token, index| {
            if (!tok_eq(token, name) or !token_at(self.tokens, index + 1, symbol) or
                !sema_tokens.is_top_level_token(self.tokens, index)) continue;
            if (found != null) return null;
            found = index;
        }
        return found;
    }

    fn resource_matches(self: TypeMatcher, head: usize, resource: []const u8) bool {
        const tokens = self.tokens[head..];
        if (tokens.len < 12 or !tok_eq(tokens[2], "@") or !tok_eq(tokens[3], "wasi_resource") or
            !tok_eq(tokens[4], "(") or !tok_eq(tokens[6], ",") or !tok_eq(tokens[7], "{") or
            !tok_eq(tokens[8], ".id") or !tok_eq(tokens[9], "i64") or !tok_eq(tokens[10], "}") or !tok_eq(tokens[11], ")")) return false;
        const path = string_body(tokens[5].lexeme) orelse return false;
        const version = std.mem.lastIndexOfScalar(u8, self.package, '@') orelse return false;
        const prefix = self.package[0..version];
        return path.len == prefix.len + "/source/".len + resource.len and std.mem.startsWith(u8, path, prefix) and
            std.mem.startsWith(u8, path[prefix.len..], "/source/") and std.mem.endsWith(u8, path, resource);
    }
};

fn token_at(tokens: []const lexer.Token, index: usize, expected: []const u8) bool {
    return index < tokens.len and tok_eq(tokens[index], expected);
}

fn count_error_decls(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    for (tokens, 0..) |token, idx| {
        if (idx + 2 < tokens.len and tok_eq(token, name) and tok_eq(tokens[idx + 1], "error") and tok_eq(tokens[idx + 2], "=")) count += 1;
    }
    return count;
}

fn error_decl_is_exact(tokens: []const lexer.Token) bool {
    const expected = [_][]const u8{ "ProducerError", "error", "=", "Io", "|", "Pipe", "|", "InvalidMode" };
    for (tokens, 0..) |token, idx| {
        if (!tok_eq(token, expected[0]) or idx + expected.len > tokens.len) continue;
        for (expected, 0..) |part, offset| {
            if (!tok_eq(tokens[idx + offset], part)) break;
            if (offset + 1 == expected.len) return true;
        }
    }
    return false;
}

fn find_empty_start(tokens: []const lexer.Token) bool {
    for (tokens, 0..) |token, idx| {
        if (idx + 4 < tokens.len and tok_eq(token, "start") and tok_eq(tokens[idx + 1], "(") and tok_eq(tokens[idx + 2], ")") and
            tok_eq(tokens[idx + 3], "{") and tok_eq(tokens[idx + 4], "}")) return true;
    }
    return false;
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
            (tok_eq(tokens[idx + 1], "=") and !previous_is_at and !(tok_eq(tokens[idx], "error") and previous_is_ident)) or
            (tok_eq(tokens[idx + 1], "{") and !previous_is_at) or
            (tok_eq(tokens[idx + 1], "(") and !previous_is_at) or tok_eq(tokens[idx + 1], "error");
        if (is_declaration_head) count += 1;
    }
    return count;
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
        if (depth == 0 and tokens[idx].kind == .ident and tok_eq(tokens[idx + 1], "(") and (idx == 0 or !tok_eq(tokens[idx - 1], "@"))) count += 1;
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
    for (tokens) |token| if (tok_eq(token, name)) {
        count += 1;
    };
    return count;
}

fn count_intrinsic(tokens: []const lexer.Token, name: []const u8) usize {
    var count: usize = 0;
    var idx: usize = 0;
    while (idx + 1 < tokens.len) : (idx += 1) if (tok_eq(tokens[idx], "@") and tok_eq(tokens[idx + 1], name)) {
        count += 1;
    };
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

test "recursive producer admission builds the hash-pinned measured payload" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/797_recursive_producer.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(@as(?u32, null), plan.argument);
    try std.testing.expectEqual(@as(usize, 9), plan.value_plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 2), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.resources.len);
    try std.testing.expectEqual(@as(u32, 8), plan.value_plan.nodes[1].byte_size);
    try std.testing.expectEqual(@as(u32, 8), plan.value_plan.nodes[plan.value_plan.resources[0].node_index].offset);
    try std.testing.expectEqualStrings(expected_descriptor_hash, plan.descriptor.wit_sha256.?);
}

test "recursive producer plan uses its descriptor measured tree" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/797_recursive_producer.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    var descriptor = registry.descriptors[descriptor_index];
    var payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const expected_lengths = [_]u32{ 0, 1, 2 };
    try std.testing.expect(replace_first_list_lengths(&payload.measured, &expected_lengths));
    descriptor.canonical.recursive_payload = payload;
    registry.descriptors[descriptor_index] = descriptor;

    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();
    const measured = plan.measured.children[0].children[0].children[1].children[1];
    try std.testing.expect(measured.layout == .list);
    try std.testing.expectEqualSlices(u32, expected_lengths[0..], measured.layout.list.accepted_lengths);
}

fn replace_first_list_lengths(node: *marshal_types.MeasuredNode, lengths: []const u32) bool {
    switch (node.layout) {
        .list => |*layout| {
            if (layout.accepted_lengths.len != lengths.len) return false;
            @memcpy(@constCast(layout.accepted_lengths), lengths);
            return true;
        },
        else => {},
    }
    for (@constCast(node.children)) |*child| {
        if (replace_first_list_lengths(child, lengths)) return true;
    }
    return false;
}

test "recursive producer plan keeps arena allocator contexts stable after return" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/797_recursive_producer.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const arena_address = @intFromPtr(plan.arena);
    try std.testing.expectEqual(arena_address, @intFromPtr(plan.source_type.allocator.ptr));
    try std.testing.expectEqual(arena_address, @intFromPtr(plan.value_plan.allocator.ptr));
}

test "recursive producer admission accepts a literal source seed" {
    const source = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        @embedFile("test/check/797_recursive_producer.do"),
        "make_entry(mode)",
        "make_entry(17)",
    ) catch unreachable;
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();
    try std.testing.expectEqual(@as(?u32, 17), plan.argument);
}

test "recursive producer admission rejects expression transformations and branches" {
    const sources = [_][]const u8{
        \\make_entry = @host_func("do:recursive-producer/source@0.1.0", "make-entry", (u32) -> Entry)
        \\consume = @host_async_func("do:recursive-producer@0.1.0", "consume-via-stream", (StreamWriter<Entry>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:recursive-producer/source/ticket", { .id i64 })
        \\Details { .pairs HashMap<u32, Tuple<u32, [u32]>> }
        \\Entry { .data Details .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(mode u32) -> Result<nil, ProducerError> { entry Entry = make_entry(mode) changed Entry = entry return Ok() }
        \\start() {}
        ,
        \\make_entry = @host_func("do:recursive-producer/source@0.1.0", "make-entry", (u32) -> Entry)
        \\consume = @host_async_func("do:recursive-producer@0.1.0", "consume-via-stream", (StreamWriter<Entry>) -> Result<nil, ProducerError>)
        \\Ticket = @wasi_resource("do:recursive-producer/source/ticket", { .id i64 })
        \\Details { .pairs HashMap<u32, Tuple<u32, [u32]>> }
        \\Entry { .data Details .ticket Ticket }
        \\ProducerError error = Io | Pipe | InvalidMode
        \\produce(mode u32) -> Result<nil, ProducerError> { if true { return Ok() } return Ok() }
        \\start() {}
    };
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    for (sources) |source| {
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);
        try std.testing.expectError(error.UnsupportedP3RecursiveProducer, analyze(std.testing.allocator, tokens, registry));
    }
}

test "recursive producer admission rejects a changed recursive source type" {
    const source = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        @embedFile("test/check/797_recursive_producer.do"),
        "HashMap<u32, Tuple<u32, [u32]>>",
        "HashMap<u32, Tuple<u64, [u32]>>",
    ) catch unreachable;
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    try std.testing.expectError(error.UnsupportedP3RecursiveProducer, analyze(std.testing.allocator, tokens, registry));
}

test "recursive producer rejects source descriptor and ownership drift" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original = registry.descriptors[descriptor_index];
    const source = @embedFile("test/check/797_recursive_producer.do");

    var hash_drift = original;
    hash_drift.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    registry.descriptors[descriptor_index] = hash_drift;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;

    const mismatch = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "do:recursive-producer/source@0.1.0",
        "do:unknown/source@0.1.0",
    );
    defer std.testing.allocator.free(mismatch);
    try expect_rejected_producer_source(mismatch, registry);

    const unknown_call = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "make_entry(mode)",
        "unknown_entry(mode)",
    );
    defer std.testing.allocator.free(unknown_call);
    try expect_rejected_producer_source(unknown_call, registry);

    var missing_ownership = original;
    var canonical = missing_ownership.canonical;
    var recursive_payload = canonical.recursive_payload.?;
    recursive_payload.resource_actions = &.{};
    canonical.recursive_payload = recursive_payload;
    missing_ownership.canonical = canonical;
    registry.descriptors[descriptor_index] = missing_ownership;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;
}

fn expect_rejected_producer_source(source: []const u8, registry: p3_async_manifest.Registry) !void {
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    try std.testing.expectError(
        error.UnsupportedP3RecursiveProducer,
        analyze(std.testing.allocator, tokens, registry),
    );
}

test "recursive producer admits distinct measured scalar and aggregate descriptors" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const cases = .{
        .{ @embedFile("test/check/797_recursive_producer.do"), .record, 9, 2, 1 },
        .{ @embedFile("test/check/798_recursive_producer_scalar.do"), .scalar, 1, 0, 0 },
        .{ @embedFile("test/check/799_recursive_producer_tuple_list.do"), .tuple, 4, 1, 0 },
    };
    inline for (cases) |case| {
        const tokens = try lexer.tokenize(std.testing.allocator, case[0]);
        defer std.testing.allocator.free(tokens);
        var plan = try analyze(std.testing.allocator, tokens, registry);
        defer plan.deinit();
        try std.testing.expectEqual(@as(wit_abi_types.AbiTypeKind, case[1]), plan.source_type.kind());
        try std.testing.expectEqual(@as(usize, case[2]), plan.value_plan.nodes.len);
        try std.testing.expectEqual(@as(usize, case[3]), plan.value_plan.linear_assets.len);
        try std.testing.expectEqual(@as(usize, case[4]), plan.value_plan.resources.len);
    }
}

test "recursive producer admits the registered ListEntry shape" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/800_recursive_producer_list_entry.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.record, plan.source_type.kind());
    try std.testing.expectEqual(@as(?usize, 2), plan.source_type.record_field_count());
    const values = plan.source_type.record_field_at(0) orelse return error.TestUnexpectedResult;
    const ticket = plan.source_type.record_field_at(1) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("values", values.name);
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.list, values.value.kind());
    try std.testing.expectEqualStrings("ticket", ticket.name);
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.resource, ticket.value.kind());
    try std.testing.expectEqual(wit_abi_types.ResourceMode.own, ticket.value.resource_mode().?);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, plan.value_plan.linear_assets[0].kind);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.resources.len);
    try std.testing.expectEqual(wit_abi_types.ResourceMode.own, plan.value_plan.resources[0].mode);
    try std.testing.expectEqualStrings("ticket", plan.value_plan.resources[0].type_name);

    try std.testing.expect(plan.measured.layout == .record);
    const record = plan.measured.layout.record;
    try std.testing.expectEqual(@as(u32, 12), record.byte_size);
    try std.testing.expectEqual(@as(u32, 4), record.alignment);
    try std.testing.expectEqual(@as(usize, 2), record.fields.len);
    try std.testing.expectEqual(@as(u32, 0), record.fields[0].offset);
    try std.testing.expectEqual(@as(u32, 8), record.fields[1].offset);

    try std.testing.expect(plan.measured.children[0].layout == .list);
    const list = plan.measured.children[0].layout.list;
    const expected_lengths = [_]u32{ 0, 1, 2, 3 };
    try std.testing.expectEqual(@as(u32, 0), list.pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), list.length_offset);
    try std.testing.expectEqual(@as(u32, 4), list.element_byte_size);
    try std.testing.expectEqual(@as(u32, 4), list.element_alignment);
    try std.testing.expectEqual(@as(u32, 4), list.element_stride);
    try std.testing.expectEqual(@as(u32, 3), list.capacity);
    try std.testing.expectEqualSlices(u32, expected_lengths[0..], list.accepted_lengths);
    try std.testing.expectEqual(@as(u32, 1), plan.descriptor.canonical.producer.?.stream_capacity);
    try std.testing.expectEqual(@as(usize, 1), plan.ownership.leaves.len);
    try std.testing.expectEqual(@as(u32, 8), plan.ownership.leaves[0].handle_offset);
    try std.testing.expectEqualStrings("[resource-drop]ticket", plan.ownership.leaves[0].drop_import);
    try std.testing.expectEqualStrings("aeb5ad95b570f8e46d40221d575282b7dc36f93832d086b12ad0326009dee2ba", plan.descriptor.wit_sha256.?);
}

test "recursive producer rejects ListEntry descriptor and source drift" {
    const source = @embedFile("test/check/800_recursive_producer_list_entry.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-list-entry@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original = registry.descriptors[descriptor_index];

    {
        var wrong_hash = original;
        wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
        registry.descriptors[descriptor_index] = wrong_hash;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var wrong_record = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        var measured = payload.measured;
        var record = measured.layout.record;
        var record_fields = [_]wit_abi_layout.FieldMeasurement{
            record.fields[0],
            record.fields[1],
        };
        record.byte_size = 16;
        record_fields[0].offset = 4;
        record_fields[1].offset = 12;
        record.fields = &record_fields;
        measured.layout = .{ .record = record };
        payload.measured = measured;
        canonical.recursive_payload = payload;
        wrong_record.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_record;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var wrong_list = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        var measured_children = [_]marshal_types.MeasuredNode{
            payload.measured.children[0],
            payload.measured.children[1],
        };
        var list = measured_children[0].layout.list;
        list.element_stride = 8;
        measured_children[0].layout = .{ .list = list };
        payload.measured.children = &measured_children;
        canonical.recursive_payload = payload;
        wrong_list.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_list;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var wrong_list_offsets = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        var measured_children = [_]marshal_types.MeasuredNode{
            payload.measured.children[0],
            payload.measured.children[1],
        };
        var list = measured_children[0].layout.list;
        list.pointer_offset = 4;
        list.length_offset = 0;
        measured_children[0].layout = .{ .list = list };
        payload.measured.children = &measured_children;
        canonical.recursive_payload = payload;
        wrong_list_offsets.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_list_offsets;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var wrong_list_capacity = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        var measured_children = [_]marshal_types.MeasuredNode{
            payload.measured.children[0],
            payload.measured.children[1],
        };
        var list = measured_children[0].layout.list;
        list.capacity = 4;
        measured_children[0].layout = .{ .list = list };
        payload.measured.children = &measured_children;
        canonical.recursive_payload = payload;
        wrong_list_capacity.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_list_capacity;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var wrong_list_lengths = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        var measured_children = [_]marshal_types.MeasuredNode{
            payload.measured.children[0],
            payload.measured.children[1],
        };
        const wrong_lengths = [_]u32{ 0, 1, 3 };
        var list = measured_children[0].layout.list;
        list.accepted_lengths = &wrong_lengths;
        measured_children[0].layout = .{ .list = list };
        payload.measured.children = &measured_children;
        canonical.recursive_payload = payload;
        wrong_list_lengths.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_list_lengths;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var missing_ownership = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        payload.resource_actions = &.{};
        canonical.recursive_payload = payload;
        missing_ownership.canonical = canonical;
        registry.descriptors[descriptor_index] = missing_ownership;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    {
        var borrowed_resource = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .borrow);
        defer borrowed_resource.deinit();
        const original_payload = original.canonical.recursive_payload.?;
        const values_field = original_payload.source_type.record_field_at(0) orelse return error.TestUnexpectedResult;
        const borrowed_fields = [_]wit_abi_types.FieldSpec{
            .{ .name = values_field.name, .value = values_field.value },
            .{ .name = "ticket", .value = &borrowed_resource },
        };
        var borrowed_source_type = try wit_abi_types.AbiType.record(std.testing.allocator, &borrowed_fields);
        defer borrowed_source_type.deinit();
        var borrowed_descriptor = original;
        var canonical = original.canonical;
        var payload = canonical.recursive_payload.?;
        payload.source_type = borrowed_source_type;
        canonical.recursive_payload = payload;
        borrowed_descriptor.canonical = canonical;
        registry.descriptors[descriptor_index] = borrowed_descriptor;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const wrong_source_type = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "-> ListEntry",
        "-> [u32]",
    );
    defer std.testing.allocator.free(wrong_source_type);
    try expect_rejected_producer_source(wrong_source_type, registry);
}

const expected_option_u32_descriptor_hash = "07df4ce4cc38e5f0e575336852df2e2d20095ff5278faf5a9fc4f1770918c883";

fn option_u32_descriptor_index(registry: p3_async_manifest.Registry) ?usize {
    for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, option_u32_locator) and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) return index;
    }
    return null;
}

test "recursive producer option-u32 registry pins its WIT and measured layout" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_u32_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const descriptor = registry.descriptors[descriptor_index];
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    const stream = descriptor.canonical.stream orelse return error.TestUnexpectedResult;

    try std.testing.expectEqualStrings(expected_option_u32_descriptor_hash, descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
    try std.testing.expectEqual(@as(usize, 1), descriptor.params.len);
    try std.testing.expectEqualStrings("stream<option<u32>>", descriptor.params[0]);
    try std.testing.expectEqualStrings("do:recursive-producer-option-u32/source@0.1.0", producer.source_module);
    try std.testing.expectEqualStrings("make-value", producer.source_import_name);
    try std.testing.expectEqual(@as(usize, 2), producer.source_core_params.len);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[0]);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[1]);
    try std.testing.expectEqual(@as(usize, 0), producer.source_core_results.len);
    try std.testing.expectEqual(@as(u32, 1), producer.stream_capacity);
    try std.testing.expectEqualStrings("option<u32>", stream.element);

    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, payload.source_type.kind());
    const option_value = payload.source_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.scalar, option_value.kind());
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, option_value.scalar_kind().?);
    try std.testing.expectEqual(@as(usize, 0), payload.resource_actions.len);

    const variant = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(u32, 8), variant.byte_size);
    try std.testing.expectEqual(@as(u32, 4), variant.alignment);
    try std.testing.expect(variant.indirect == null);
    try std.testing.expectEqual(@as(usize, 2), variant.cases.len);
    try std.testing.expectEqualStrings("none", variant.cases[0].name);
    try std.testing.expectEqual(@as(u32, 0), variant.cases[0].tag);
    try std.testing.expect(!variant.cases[0].payload_required);
    try std.testing.expect(variant.cases[0].payload == null);
    try std.testing.expectEqualStrings("some", variant.cases[1].name);
    try std.testing.expectEqual(@as(u32, 1), variant.cases[1].tag);
    try std.testing.expect(variant.cases[1].payload_required);
    const some_payload = variant.cases[1].payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 4), some_payload.offset);
    try std.testing.expectEqual(@as(u32, 4), some_payload.byte_size);
    try std.testing.expectEqual(@as(u32, 4), some_payload.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, some_payload.core_type);
    try std.testing.expectEqual(@as(usize, 1), payload.measured.children.len);
    try std.testing.expect(payload.measured.slot_indirect == null);
    const some_scalar = switch (payload.measured.children[0].layout) {
        .scalar => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), some_scalar.offset);
    try std.testing.expectEqual(@as(u32, 4), some_scalar.byte_size);
    try std.testing.expectEqual(@as(u32, 4), some_scalar.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, some_scalar.core_type);
}

test "recursive producer option-u32 analysis admits only the measured source shape" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/801_recursive_producer_option_u32.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, plan.source_type.kind());
    const option_value = plan.source_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.scalar, option_value.kind());
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, option_value.scalar_kind().?);
    try std.testing.expectEqual(@as(?u32, null), plan.argument);
    const expected_words = [_]wit_abi_layout.CoreWord{ .i32, .i32 };
    try std.testing.expectEqualSlices(wit_abi_layout.CoreWord, &expected_words, plan.value_plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 0), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 0), plan.value_plan.resources.len);
    try std.testing.expectEqualStrings(expected_option_u32_descriptor_hash, plan.descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
}

test "recursive producer option-u32 rejects WIT hash and source signature drift" {
    const source = @embedFile("test/check/801_recursive_producer_option_u32.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_u32_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const original = registry.descriptors[descriptor_index];

    {
        var wrong_hash = original;
        wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
        registry.descriptors[descriptor_index] = wrong_hash;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const source_mutations = [_]struct { from: []const u8, to: []const u8 }{
        .{ .from = "-> u32 | nil", .to = "-> nil | u32" },
        .{ .from = "-> u32 | nil", .to = "-> u32" },
        .{ .from = "-> u32 | nil", .to = "-> text" },
    };
    for (source_mutations) |mutation| {
        const wrong_source = try std.mem.replaceOwned(u8, std.testing.allocator, source, mutation.from, mutation.to);
        defer std.testing.allocator.free(wrong_source);
        try expect_rejected_producer_source(wrong_source, registry);
    }

    const wrong_sink = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "StreamWriter<u32 | nil>",
        "StreamWriter<u32>",
    );
    defer std.testing.allocator.free(wrong_sink);
    try expect_rejected_producer_source(wrong_sink, registry);
}

const OptionU32MeasurementDrift = enum {
    case_name,
    case_order,
    tag,
    payload_presence,
    payload_offset,
    payload_size,
    payload_alignment,
    payload_core_word,
    tag_offset,
    byte_size,
    alignment,
    direct_indirect,
    slot_indirect,
};

fn mutate_option_u32_measurement(
    measured: *marshal_types.MeasuredNode,
    case_storage: *[2]wit_abi_layout.VariantCaseMeasurement,
    drift: OptionU32MeasurementDrift,
) void {
    var variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => unreachable,
    };
    case_storage.* = .{ variant.cases[0], variant.cases[1] };
    switch (drift) {
        .case_name => case_storage[0].name = "empty",
        .case_order => std.mem.swap(wit_abi_layout.VariantCaseMeasurement, &case_storage[0], &case_storage[1]),
        .tag => case_storage[1].tag = 2,
        .payload_presence => case_storage[1].payload_required = false,
        .payload_offset => {
            var payload = case_storage[1].payload.?;
            payload.offset = 0;
            case_storage[1].payload = payload;
        },
        .payload_size => {
            var payload = case_storage[1].payload.?;
            payload.byte_size = 8;
            case_storage[1].payload = payload;
        },
        .payload_alignment => {
            var payload = case_storage[1].payload.?;
            payload.alignment = 2;
            case_storage[1].payload = payload;
        },
        .payload_core_word => {
            var payload = case_storage[1].payload.?;
            payload.core_type = .i64;
            case_storage[1].payload = payload;
        },
        .tag_offset => variant.tag_offset = 4,
        .byte_size => variant.byte_size = 12,
        .alignment => variant.alignment = 8,
        .direct_indirect => variant.indirect = .{
            .core_words = &.{ .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .slot_indirect => measured.slot_indirect = .{
            .core_words = &.{ .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
    }
    variant.cases = case_storage;
    measured.layout = .{ .variant = variant };
}

fn expect_rejected_option_measurement(
    source: []const u8,
    registry: p3_async_manifest.Registry,
    descriptor_index: usize,
    original: p3_async_manifest.Descriptor,
    measured: marshal_types.MeasuredNode,
) !void {
    var changed = original;
    var canonical = changed.canonical;
    var payload = canonical.recursive_payload orelse return error.TestUnexpectedResult;
    payload.measured = measured;
    canonical.recursive_payload = payload;
    changed.canonical = canonical;
    registry.descriptors[descriptor_index] = changed;
    defer registry.descriptors[descriptor_index] = original;
    try expect_rejected_producer_source(source, registry);
}

test "recursive producer option-u32 rejects variant measurement drift" {
    const source = @embedFile("test/check/801_recursive_producer_option_u32.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_u32_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const original = registry.descriptors[descriptor_index];
    const original_payload = original.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const drifts = [_]OptionU32MeasurementDrift{
        .case_name,
        .case_order,
        .tag,
        .payload_presence,
        .payload_offset,
        .payload_size,
        .payload_alignment,
        .payload_core_word,
        .tag_offset,
        .byte_size,
        .alignment,
        .direct_indirect,
        .slot_indirect,
    };

    for (drifts) |drift| {
        var measured = original_payload.measured;
        var case_storage: [2]wit_abi_layout.VariantCaseMeasurement = undefined;
        mutate_option_u32_measurement(&measured, &case_storage, drift);
        try expect_rejected_option_measurement(source, registry, descriptor_index, original, measured);
    }
}

test "recursive producer option-u32 WAT validates tags before writing" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/801_recursive_producer_option_u32.do"));
    defer std.testing.allocator.free(tokens);
    const wat = try emit_component_wat_for_tokens(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $make-entry (func (param i32 i32)))") != null);

    const visitor_start = std.mem.indexOf(u8, wat, "(func $payload-visit-0") orelse return error.TestUnexpectedResult;
    const visitor_tail = wat[visitor_start..];
    const visitor_end = std.mem.indexOf(u8, visitor_tail, "\n  (func ") orelse return error.TestUnexpectedResult;
    const visitor = visitor_tail[0..visitor_end];
    const tag_load = std.mem.indexOf(u8, visitor, "local.set $tag (i32.load8_u offset=0 (local.get $base))") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOf(u8, visitor, "i32.load offset=0 (local.get $base)") == null);
    const none_guard = std.mem.indexOf(u8, visitor, "i32.eq (local.get $tag) (i32.const 0)") orelse return error.TestUnexpectedResult;
    const some_guard = std.mem.indexOf(u8, visitor, "i32.eq (local.get $tag) (i32.const 1)") orelse return error.TestUnexpectedResult;
    const payload_load = std.mem.indexOf(u8, visitor, "i32.load offset=4 (local.get $base)") orelse return error.TestUnexpectedResult;
    const invalid_tag_trap = std.mem.indexOf(u8, visitor, "unreachable") orelse return error.TestUnexpectedResult;

    try std.testing.expect(tag_load < none_guard);
    try std.testing.expect(none_guard < some_guard);
    try std.testing.expect(std.mem.indexOf(u8, visitor[none_guard..some_guard], "i32.load offset=4") == null);
    try std.testing.expect(some_guard < payload_load);
    try std.testing.expect(payload_load < invalid_tag_trap);
    const next_payload_load = payload_load + "i32.load offset=4".len;
    try std.testing.expect(std.mem.indexOf(u8, visitor[next_payload_load..], "i32.load offset=4") == null);

    const stream_write = std.mem.indexOf(u8, wat, "call $stream-write") orelse return error.TestUnexpectedResult;
    try std.testing.expect(visitor_start + invalid_tag_trap < stream_write);
}

const option_text_locator = "do:recursive-producer-option-text@0.1.0";
const expected_option_text_descriptor_hash = "82e41074741efde86f1ac9b185e53e5ecd0c5a1729921efa34ca6f1a0faac728";

fn option_text_descriptor_index(registry: p3_async_manifest.Registry) ?usize {
    for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, option_text_locator) and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) return index;
    }
    return null;
}

test "recursive producer option-text registry pins its WIT and measured layout" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_text_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const descriptor = registry.descriptors[descriptor_index];
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    const stream = descriptor.canonical.stream orelse return error.TestUnexpectedResult;

    try std.testing.expectEqualStrings(expected_option_text_descriptor_hash, descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
    try std.testing.expectEqualStrings("stream<option<string>>", descriptor.params[0]);
    try std.testing.expectEqualStrings("do:recursive-producer-option-text/source@0.1.0", producer.source_module);
    try std.testing.expectEqualStrings("make-value", producer.source_import_name);
    try std.testing.expectEqual(@as(usize, 2), producer.source_core_params.len);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[0]);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[1]);
    try std.testing.expectEqual(@as(usize, 0), producer.source_core_results.len);
    try std.testing.expectEqual(@as(u32, 1), producer.stream_capacity);
    try std.testing.expectEqualStrings("option<string>", stream.element);

    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, payload.source_type.kind());
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.text, payload.source_type.option_value().?.kind());
    try std.testing.expectEqual(@as(usize, 0), payload.resource_actions.len);

    const variant = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(u32, 12), variant.byte_size);
    try std.testing.expectEqual(@as(u32, 4), variant.alignment);
    try std.testing.expect(variant.indirect == null);
    try std.testing.expectEqual(@as(usize, 2), variant.cases.len);
    try std.testing.expectEqualStrings("none", variant.cases[0].name);
    try std.testing.expectEqual(@as(u32, 0), variant.cases[0].tag);
    try std.testing.expect(!variant.cases[0].payload_required);
    try std.testing.expect(variant.cases[0].payload == null);
    try std.testing.expectEqualStrings("some", variant.cases[1].name);
    try std.testing.expectEqual(@as(u32, 1), variant.cases[1].tag);
    try std.testing.expect(variant.cases[1].payload_required);
    const some_payload = variant.cases[1].payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 4), some_payload.offset);
    try std.testing.expectEqual(@as(u32, 8), some_payload.byte_size);
    try std.testing.expectEqual(@as(u32, 4), some_payload.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, some_payload.core_type);
    try std.testing.expectEqual(@as(usize, 1), payload.measured.children.len);
    const text = switch (payload.measured.children[0].layout) {
        .text => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), text.pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), text.length_offset);
    try std.testing.expectEqual(@as(u32, 8), text.byte_size);
    try std.testing.expectEqual(@as(u32, 4), text.alignment);
    try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, text.allocation);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, text.free);
}

test "recursive producer option-text analysis admits only the measured source shape" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/802_recursive_producer_option_text.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, plan.source_type.kind());
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.text, plan.source_type.option_value().?.kind());
    try std.testing.expectEqual(@as(?u32, null), plan.argument);
    const expected_words = [_]wit_abi_layout.CoreWord{ .i32, .i32, .i32 };
    try std.testing.expectEqualSlices(wit_abi_layout.CoreWord, &expected_words, plan.value_plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 0), plan.value_plan.resources.len);
    const text_asset = plan.value_plan.linear_assets[0];
    try std.testing.expectEqual(value_plan.LinearAssetKind.text, text_asset.kind);
    try std.testing.expectEqual(@as(?u32, 0), text_asset.pointer_offset);
    try std.testing.expectEqual(@as(?u32, 4), text_asset.length_offset);
    try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, text_asset.allocation);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, text_asset.free);
    try std.testing.expectEqualStrings(expected_option_text_descriptor_hash, plan.descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
}

const OptionTextMeasurementDrift = enum {
    case_name,
    case_order,
    tag,
    payload_presence,
    payload_offset,
    payload_size,
    payload_alignment,
    payload_core_word,
    tag_offset,
    payload_root_offset,
    byte_size,
    alignment,
    direct_indirect,
    slot_indirect,
    text_pointer_offset,
    text_length_offset,
    text_allocation,
    text_free,
};

fn mutate_option_text_measurement(
    measured: *marshal_types.MeasuredNode,
    case_storage: *[2]wit_abi_layout.VariantCaseMeasurement,
    child_storage: *[1]marshal_types.MeasuredNode,
    drift: OptionTextMeasurementDrift,
) void {
    var variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => unreachable,
    };
    case_storage.* = .{ variant.cases[0], variant.cases[1] };
    child_storage[0] = measured.children[0];
    switch (drift) {
        .case_name => case_storage[0].name = "empty",
        .case_order => std.mem.swap(wit_abi_layout.VariantCaseMeasurement, &case_storage[0], &case_storage[1]),
        .tag => case_storage[1].tag = 2,
        .payload_presence => case_storage[1].payload_required = false,
        .payload_offset => {
            var payload = case_storage[1].payload.?;
            payload.offset = 0;
            case_storage[1].payload = payload;
        },
        .payload_size => {
            var payload = case_storage[1].payload.?;
            payload.byte_size = 4;
            case_storage[1].payload = payload;
        },
        .payload_alignment => {
            var payload = case_storage[1].payload.?;
            payload.alignment = 2;
            case_storage[1].payload = payload;
        },
        .payload_core_word => {
            var payload = case_storage[1].payload.?;
            payload.core_type = .i64;
            case_storage[1].payload = payload;
        },
        .tag_offset => variant.tag_offset = 4,
        .payload_root_offset => variant.payload_offset = 8,
        .byte_size => variant.byte_size = 8,
        .alignment => variant.alignment = 8,
        .direct_indirect => variant.indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .slot_indirect => measured.slot_indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .text_pointer_offset, .text_length_offset, .text_allocation, .text_free => {
            var text = switch (child_storage[0].layout) {
                .text => |facts| facts,
                else => unreachable,
            };
            switch (drift) {
                .text_pointer_offset => text.pointer_offset = 4,
                .text_length_offset => text.length_offset = 0,
                .text_allocation => text.allocation = .none,
                .text_free => text.free = .none,
                else => unreachable,
            }
            child_storage[0].layout = .{ .text = text };
        },
    }
    variant.cases = case_storage;
    measured.layout = .{ .variant = variant };
    measured.children = child_storage;
}

test "recursive producer option-text rejects WIT, source and measurement drift" {
    const source = @embedFile("test/check/802_recursive_producer_option_text.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_text_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const original = registry.descriptors[descriptor_index];

    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var accepted = try analyze(std.testing.allocator, tokens, registry);
    accepted.deinit();

    {
        var wrong_hash = original;
        wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
        registry.descriptors[descriptor_index] = wrong_hash;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const source_mutations = [_]struct { from: []const u8, to: []const u8 }{
        .{ .from = "-> text | nil", .to = "-> nil | text" },
        .{ .from = "-> text | nil", .to = "-> text" },
    };
    for (source_mutations) |mutation| {
        const wrong_source = try std.mem.replaceOwned(u8, std.testing.allocator, source, mutation.from, mutation.to);
        defer std.testing.allocator.free(wrong_source);
        try expect_rejected_producer_source(wrong_source, registry);
    }

    {
        var wrong_abi = original;
        var canonical = wrong_abi.canonical;
        var producer = canonical.producer.?;
        producer.source_core_params = &.{"i32"};
        canonical.producer = producer;
        wrong_abi.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_abi;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const wrong_sink = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "StreamWriter<text | nil>",
        "StreamWriter<text>",
    );
    defer std.testing.allocator.free(wrong_sink);
    try expect_rejected_producer_source(wrong_sink, registry);

    const payload = original.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const drifts = [_]OptionTextMeasurementDrift{
        .case_name,
        .case_order,
        .tag,
        .payload_presence,
        .payload_offset,
        .payload_size,
        .payload_alignment,
        .payload_core_word,
        .tag_offset,
        .payload_root_offset,
        .byte_size,
        .alignment,
        .direct_indirect,
        .slot_indirect,
        .text_pointer_offset,
        .text_length_offset,
        .text_allocation,
        .text_free,
    };
    for (drifts) |drift| {
        var measured = payload.measured;
        var case_storage: [2]wit_abi_layout.VariantCaseMeasurement = undefined;
        var child_storage: [1]marshal_types.MeasuredNode = undefined;
        mutate_option_text_measurement(&measured, &case_storage, &child_storage, drift);
        try expect_rejected_option_measurement(source, registry, descriptor_index, original, measured);
    }
}

test "recursive producer option-text WAT validates only the active text payload before writing" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/802_recursive_producer_option_text.do"));
    defer std.testing.allocator.free(tokens);
    const wat = try emit_component_wat_for_tokens(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wat);

    const root_start = std.mem.indexOf(u8, wat, "(func $payload-visit-0") orelse return error.TestUnexpectedResult;
    const root_tail = wat[root_start..];
    const root_end = std.mem.indexOf(u8, root_tail, "\n  (func ") orelse return error.TestUnexpectedResult;
    const root_visitor = root_tail[0..root_end];
    const tag_load = std.mem.indexOf(u8, root_visitor, "local.set $tag (i32.load8_u offset=0 (local.get $base))") orelse return error.TestUnexpectedResult;
    const none_guard = std.mem.indexOf(u8, root_visitor, "i32.eq (local.get $tag) (i32.const 0)") orelse return error.TestUnexpectedResult;
    const some_guard = std.mem.indexOf(u8, root_visitor, "i32.eq (local.get $tag) (i32.const 1)") orelse return error.TestUnexpectedResult;
    const child_call = std.mem.indexOf(u8, root_visitor, "call $payload-visit-1 (i32.add (local.get $base) (i32.const 4)) (local.get $op)") orelse return error.TestUnexpectedResult;
    const invalid_tag_trap = std.mem.indexOf(u8, root_visitor, "unreachable") orelse return error.TestUnexpectedResult;

    try std.testing.expect(tag_load < none_guard);
    try std.testing.expect(none_guard < some_guard);
    try std.testing.expect(std.mem.indexOf(u8, root_visitor[none_guard..some_guard], "$payload-visit-1") == null);
    try std.testing.expect(some_guard < child_call);
    try std.testing.expect(child_call < invalid_tag_trap);

    const child_start = std.mem.indexOf(u8, wat, "(func $payload-visit-1") orelse return error.TestUnexpectedResult;
    const child_tail = wat[child_start..];
    const child_end = std.mem.indexOf(u8, child_tail, "\n  (func ") orelse return error.TestUnexpectedResult;
    const child_visitor = child_tail[0..child_end];
    try std.testing.expect(std.mem.indexOf(u8, child_visitor, "call $payload-span-valid (local.get $ptr) (local.get $length) (i32.const 1) (i32.const 1)") != null);
    try std.testing.expect(std.mem.indexOf(u8, child_visitor, "call $cabi-realloc (local.get $ptr)") != null);

    const stream_write = std.mem.indexOf(u8, wat, "call $stream-write") orelse return error.TestUnexpectedResult;
    try std.testing.expect(root_start + invalid_tag_trap < stream_write);
}

const expected_option_list_descriptor_hash = "657c9f5866047abd3bec77ff60237064c3b97877d6f157a7a16cede9fa7cea1a";

fn option_list_descriptor_index(registry: p3_async_manifest.Registry) ?usize {
    for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, option_list_locator) and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) return index;
    }
    return null;
}

test "recursive producer option-list registry pins its WIT and measured layout" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_list_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const descriptor = registry.descriptors[descriptor_index];
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    const stream = descriptor.canonical.stream orelse return error.TestUnexpectedResult;

    try std.testing.expectEqualStrings(expected_option_list_descriptor_hash, descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
    try std.testing.expectEqual(@as(usize, 1), descriptor.params.len);
    try std.testing.expectEqualStrings("stream<option<list<u32>>>", descriptor.params[0]);
    try std.testing.expectEqualStrings("do:recursive-producer-option-list/source@0.1.0", producer.source_module);
    try std.testing.expectEqualStrings("make-values", producer.source_import_name);
    try std.testing.expectEqual(@as(usize, 2), producer.source_core_params.len);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[0]);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[1]);
    try std.testing.expectEqual(@as(usize, 0), producer.source_core_results.len);
    try std.testing.expectEqual(@as(u32, 1), producer.stream_capacity);
    try std.testing.expectEqualStrings("option<list<u32>>", stream.element);

    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, payload.source_type.kind());
    const list_type = payload.source_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.list, list_type.kind());
    const element_type = list_type.list_element() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.scalar, element_type.kind());
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, element_type.scalar_kind().?);
    try std.testing.expectEqual(@as(usize, 0), payload.resource_actions.len);

    const variant = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(u32, 12), variant.byte_size);
    try std.testing.expectEqual(@as(u32, 4), variant.alignment);
    try std.testing.expect(variant.indirect == null);
    try std.testing.expect(payload.measured.slot_indirect == null);
    try std.testing.expectEqual(@as(usize, 2), variant.cases.len);
    try std.testing.expectEqualStrings("none", variant.cases[0].name);
    try std.testing.expectEqual(@as(u32, 0), variant.cases[0].tag);
    try std.testing.expect(!variant.cases[0].payload_required);
    try std.testing.expect(variant.cases[0].payload == null);
    try std.testing.expectEqualStrings("some", variant.cases[1].name);
    try std.testing.expectEqual(@as(u32, 1), variant.cases[1].tag);
    try std.testing.expect(variant.cases[1].payload_required);

    const some_payload = variant.cases[1].payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 4), some_payload.offset);
    try std.testing.expectEqual(@as(u32, 8), some_payload.byte_size);
    try std.testing.expectEqual(@as(u32, 4), some_payload.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, some_payload.core_type);
    try std.testing.expectEqual(@as(usize, 1), payload.measured.children.len);

    const list_node = payload.measured.children[0];
    try std.testing.expect(list_node.slot_indirect == null);
    try std.testing.expectEqual(@as(usize, 1), list_node.children.len);
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    const expected_lengths = [_]u32{ 0, 1, 2, 3 };
    try std.testing.expectEqual(@as(u32, 0), list.pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), list.length_offset);
    try std.testing.expectEqual(@as(u32, 4), list.element_byte_size);
    try std.testing.expectEqual(@as(u32, 4), list.element_stride);
    try std.testing.expectEqual(@as(u32, 4), list.element_alignment);
    try std.testing.expectEqual(@as(u32, 0), list.ticket_offset);
    try std.testing.expectEqual(@as(u32, 3), list.capacity);
    try std.testing.expectEqualSlices(u32, &expected_lengths, list.accepted_lengths);
    try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, list.allocation);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, list.free);

    const element = switch (list_node.children[0].layout) {
        .scalar => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), element.offset);
    try std.testing.expectEqual(@as(u32, 4), element.byte_size);
    try std.testing.expectEqual(@as(u32, 4), element.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, element.core_type);
}

test "recursive producer option-list analysis admits only the measured source shape" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/803_recursive_producer_option_list.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, plan.source_type.kind());
    const list_type = plan.source_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.list, list_type.kind());
    const element_type = list_type.list_element() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.scalar, element_type.kind());
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, element_type.scalar_kind().?);
    try std.testing.expectEqual(@as(?u32, null), plan.argument);
    const expected_words = [_]wit_abi_layout.CoreWord{ .i32, .i32, .i32 };
    try std.testing.expectEqualSlices(wit_abi_layout.CoreWord, &expected_words, plan.value_plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 0), plan.value_plan.resources.len);
    const list_asset = plan.value_plan.linear_assets[0];
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, list_asset.kind);
    try std.testing.expectEqual(@as(?u32, 0), list_asset.pointer_offset);
    try std.testing.expectEqual(@as(?u32, 4), list_asset.length_offset);
    try std.testing.expectEqual(@as(?u32, 4), list_asset.element_byte_size);
    try std.testing.expectEqual(@as(?u32, 4), list_asset.element_stride);
    try std.testing.expectEqual(@as(?u32, 4), list_asset.element_alignment);
    try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, list_asset.allocation);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, list_asset.free);
    try std.testing.expectEqualStrings(expected_option_list_descriptor_hash, plan.descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
}

test "recursive producer plan retains its normalized payload contract" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/803_recursive_producer_option_list.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    if (comptime @hasField(RecursiveProducerPlan, "contract")) {
        const producer = @field(plan, "contract");
        const payload = switch (producer.payload) {
            .measured => |value| value,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, payload.source_type.kind());
        try std.testing.expectEqual(@as(usize, 1), payload.list_allocations.len);
        try std.testing.expectEqualStrings("some", payload.list_allocations[0].path[0]);
        try std.testing.expectEqual(@as(u32, 3), payload.list_allocations[0].max_items);
        try std.testing.expectEqual(@as(usize, 0), producer.ownership.leaves.len);
        try std.testing.expectEqual(
            @intFromPtr(plan.value_plan.nodes.ptr),
            @intFromPtr(payload.value_plan.nodes.ptr),
        );
    } else {
        try std.testing.expect(false);
    }
}

const OptionListMeasurementDrift = enum {
    case_name,
    case_order,
    tag,
    payload_presence,
    payload_offset,
    payload_size,
    payload_alignment,
    payload_core_word,
    tag_offset,
    root_payload_offset,
    byte_size,
    alignment,
    direct_indirect,
    slot_indirect,
    list_pointer_offset,
    list_length_offset,
    list_element_size,
    list_element_stride,
    list_element_alignment,
    list_ticket_offset,
    list_capacity,
    list_accepted_lengths,
    list_allocation,
    list_free,
    element_offset,
    element_size,
    element_alignment,
    element_core_type,
};

fn mutate_option_list_measurement(
    measured: *marshal_types.MeasuredNode,
    case_storage: *[2]wit_abi_layout.VariantCaseMeasurement,
    list_storage: *[1]marshal_types.MeasuredNode,
    element_storage: *[1]marshal_types.MeasuredNode,
    drift: OptionListMeasurementDrift,
) void {
    var variant = switch (measured.layout) {
        .variant => |facts| facts,
        else => unreachable,
    };
    case_storage.* = .{ variant.cases[0], variant.cases[1] };
    list_storage[0] = measured.children[0];
    element_storage[0] = list_storage[0].children[0];

    switch (drift) {
        .case_name => case_storage[0].name = "empty",
        .case_order => std.mem.swap(wit_abi_layout.VariantCaseMeasurement, &case_storage[0], &case_storage[1]),
        .tag => case_storage[1].tag = 2,
        .payload_presence => case_storage[1].payload_required = false,
        .payload_offset => {
            var payload = case_storage[1].payload.?;
            payload.offset = 0;
            case_storage[1].payload = payload;
        },
        .payload_size => {
            var payload = case_storage[1].payload.?;
            payload.byte_size = 4;
            case_storage[1].payload = payload;
        },
        .payload_alignment => {
            var payload = case_storage[1].payload.?;
            payload.alignment = 2;
            case_storage[1].payload = payload;
        },
        .payload_core_word => {
            var payload = case_storage[1].payload.?;
            payload.core_type = .i64;
            case_storage[1].payload = payload;
        },
        .tag_offset => variant.tag_offset = 4,
        .root_payload_offset => variant.payload_offset = 8,
        .byte_size => variant.byte_size = 8,
        .alignment => variant.alignment = 8,
        .direct_indirect => variant.indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .slot_indirect => measured.slot_indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .list_pointer_offset,
        .list_length_offset,
        .list_element_size,
        .list_element_stride,
        .list_element_alignment,
        .list_ticket_offset,
        .list_capacity,
        .list_accepted_lengths,
        .list_allocation,
        .list_free,
        => {
            var list = switch (list_storage[0].layout) {
                .list => |facts| facts,
                else => unreachable,
            };
            switch (drift) {
                .list_pointer_offset => list.pointer_offset = 4,
                .list_length_offset => list.length_offset = 0,
                .list_element_size => list.element_byte_size = 8,
                .list_element_stride => list.element_stride = 8,
                .list_element_alignment => list.element_alignment = 8,
                .list_ticket_offset => list.ticket_offset = 4,
                .list_capacity => list.capacity = 4,
                .list_accepted_lengths => list.accepted_lengths = &.{ 0, 1, 2 },
                .list_allocation => list.allocation = .none,
                .list_free => list.free = .none,
                else => unreachable,
            }
            list_storage[0].layout = .{ .list = list };
        },
        .element_offset, .element_size, .element_alignment, .element_core_type => {
            var element = switch (element_storage[0].layout) {
                .scalar => |facts| facts,
                else => unreachable,
            };
            switch (drift) {
                .element_offset => element.offset = 4,
                .element_size => element.byte_size = 8,
                .element_alignment => element.alignment = 8,
                .element_core_type => element.core_type = .i64,
                else => unreachable,
            }
            element_storage[0].layout = .{ .scalar = element };
            list_storage[0].children = element_storage;
        },
    }

    variant.cases = case_storage;
    measured.layout = .{ .variant = variant };
    measured.children = list_storage;
}

test "recursive producer option-list rejects WIT, source and measurement drift" {
    const source = @embedFile("test/check/803_recursive_producer_option_list.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = option_list_descriptor_index(registry) orelse return error.UnsupportedP3RecursiveProducer;
    const original = registry.descriptors[descriptor_index];

    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var accepted = try analyze(std.testing.allocator, tokens, registry);
    accepted.deinit();

    {
        var wrong_hash = original;
        wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
        registry.descriptors[descriptor_index] = wrong_hash;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const source_mutations = [_]struct { from: []const u8, to: []const u8 }{
        .{ .from = "-> [u32] | nil", .to = "-> nil | [u32]" },
        .{ .from = "-> [u32] | nil", .to = "-> [u32]" },
        .{ .from = "-> [u32] | nil", .to = "-> [u64] | nil" },
    };
    for (source_mutations) |mutation| {
        const wrong_source = try std.mem.replaceOwned(u8, std.testing.allocator, source, mutation.from, mutation.to);
        defer std.testing.allocator.free(wrong_source);
        try expect_rejected_producer_source(wrong_source, registry);
    }

    const repeated_source_call = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "value [u32] | nil = make_values(mode)",
        "value [u32] | nil = make_values(mode)\n    second [u32] | nil = make_values(mode)",
    );
    defer std.testing.allocator.free(repeated_source_call);
    try expect_rejected_producer_source(repeated_source_call, registry);

    {
        var wrong_abi = original;
        var canonical = wrong_abi.canonical;
        var producer = canonical.producer.?;
        producer.source_core_params = &.{"i32"};
        canonical.producer = producer;
        wrong_abi.canonical = canonical;
        registry.descriptors[descriptor_index] = wrong_abi;
        defer registry.descriptors[descriptor_index] = original;
        try expect_rejected_producer_source(source, registry);
    }

    const wrong_sink = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "StreamWriter<[u32] | nil>",
        "StreamWriter<[u32]>",
    );
    defer std.testing.allocator.free(wrong_sink);
    try expect_rejected_producer_source(wrong_sink, registry);

    const payload = original.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const drifts = [_]OptionListMeasurementDrift{
        .case_name,
        .case_order,
        .tag,
        .payload_presence,
        .payload_offset,
        .payload_size,
        .payload_alignment,
        .payload_core_word,
        .tag_offset,
        .root_payload_offset,
        .byte_size,
        .alignment,
        .direct_indirect,
        .slot_indirect,
        .list_pointer_offset,
        .list_length_offset,
        .list_element_size,
        .list_element_stride,
        .list_element_alignment,
        .list_ticket_offset,
        .list_capacity,
        .list_accepted_lengths,
        .list_allocation,
        .list_free,
        .element_offset,
        .element_size,
        .element_alignment,
        .element_core_type,
    };
    for (drifts) |drift| {
        var measured = payload.measured;
        var case_storage: [2]wit_abi_layout.VariantCaseMeasurement = undefined;
        var list_storage: [1]marshal_types.MeasuredNode = undefined;
        var element_storage: [1]marshal_types.MeasuredNode = undefined;
        mutate_option_list_measurement(&measured, &case_storage, &list_storage, &element_storage, drift);
        try expect_rejected_option_measurement(source, registry, descriptor_index, original, measured);
    }
}

test "recursive producer option-list WAT validates only the active list payload" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/803_recursive_producer_option_list.do"));
    defer std.testing.allocator.free(tokens);
    const wat = try emit_component_wat_for_tokens(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wat);

    const root_start = std.mem.indexOf(u8, wat, "(func $payload-visit-0") orelse return error.TestUnexpectedResult;
    const root_tail = wat[root_start..];
    const root_end = std.mem.indexOf(u8, root_tail, "\n  (func ") orelse return error.TestUnexpectedResult;
    const root_visitor = root_tail[0..root_end];
    const tag_load = std.mem.indexOf(u8, root_visitor, "local.set $tag (i32.load8_u offset=0 (local.get $base))") orelse return error.TestUnexpectedResult;
    const none_guard = std.mem.indexOf(u8, root_visitor, "i32.eq (local.get $tag) (i32.const 0)") orelse return error.TestUnexpectedResult;
    const some_guard = std.mem.indexOf(u8, root_visitor, "i32.eq (local.get $tag) (i32.const 1)") orelse return error.TestUnexpectedResult;
    const child_call = std.mem.indexOf(u8, root_visitor, "call $payload-visit-1 (i32.add (local.get $base) (i32.const 4)) (local.get $op)") orelse return error.TestUnexpectedResult;
    const invalid_tag_trap = std.mem.indexOf(u8, root_visitor, "unreachable") orelse return error.TestUnexpectedResult;

    try std.testing.expect(tag_load < none_guard);
    try std.testing.expect(none_guard < some_guard);
    try std.testing.expect(std.mem.indexOf(u8, root_visitor[none_guard..some_guard], "$payload-visit-1") == null);
    try std.testing.expect(some_guard < child_call);
    try std.testing.expect(child_call < invalid_tag_trap);

    const child_start = std.mem.indexOf(u8, wat, "(func $payload-visit-1") orelse return error.TestUnexpectedResult;
    const child_tail = wat[child_start..];
    const child_end = std.mem.indexOf(u8, child_tail, "\n  (func ") orelse return error.TestUnexpectedResult;
    const child_visitor = child_tail[0..child_end];
    const length_load = std.mem.indexOf(u8, child_visitor, "local.set $length (i32.load offset=4 (local.get $base))") orelse return error.TestUnexpectedResult;
    const empty_guard = std.mem.indexOf(u8, child_visitor, "i32.eqz (local.get $length)") orelse return error.TestUnexpectedResult;
    const capacity_guard = std.mem.indexOf(u8, child_visitor, "i32.gt_u (local.get $length) (i32.const 3)") orelse return error.TestUnexpectedResult;
    const pointer_load = std.mem.indexOf(u8, child_visitor, "local.set $ptr (i32.load offset=0 (local.get $base))") orelse return error.TestUnexpectedResult;
    const physical_span_guard = std.mem.indexOf(u8, child_visitor, "call $payload-span-valid (local.get $ptr) (local.get $length) (i32.const 4) (i32.const 4)") orelse return error.TestUnexpectedResult;
    const cleanup_call = std.mem.indexOf(u8, child_visitor, "call $cabi-realloc (local.get $ptr)") orelse return error.TestUnexpectedResult;

    try std.testing.expect(length_load < capacity_guard);
    try std.testing.expect(length_load < empty_guard);
    try std.testing.expect(empty_guard < pointer_load);
    try std.testing.expect(capacity_guard < pointer_load);
    try std.testing.expect(pointer_load < physical_span_guard);
    try std.testing.expect(physical_span_guard < cleanup_call);
    try std.testing.expect(std.mem.indexOf(u8, child_visitor, "local.set $element") == null);

    const stream_write = std.mem.indexOf(u8, wat, "call $stream-write") orelse return error.TestUnexpectedResult;
    try std.testing.expect(root_start + invalid_tag_trap < stream_write);
}

test "recursive producer option-resource registry pins its WIT and measured layout" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find(option_resource_locator, "consume-via-stream") orelse return error.TestUnexpectedResult;
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    const stream = descriptor.canonical.stream orelse return error.TestUnexpectedResult;

    try std.testing.expectEqualStrings(option_resource_locator, descriptor.locator);
    try std.testing.expectEqualStrings("consume-via-stream", descriptor.member);
    try std.testing.expectEqualStrings(expected_option_resource_descriptor_hash, descriptor.wit_sha256 orelse return error.TestUnexpectedResult);
    try std.testing.expectEqual(@as(usize, 1), descriptor.params.len);
    try std.testing.expectEqualStrings("stream<option<own<ticket>>>", descriptor.params[0]);
    try std.testing.expectEqualStrings("do:recursive-producer-option-resource/source@0.1.0", producer.source_module);
    try std.testing.expectEqualStrings("make-ticket", producer.source_import_name);
    try std.testing.expectEqual(@as(usize, 2), producer.source_core_params.len);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[0]);
    try std.testing.expectEqualStrings("i32", producer.source_core_params[1]);
    try std.testing.expectEqual(@as(usize, 0), producer.source_core_results.len);
    try std.testing.expectEqualStrings("[resource-drop]ticket", producer.resource_drop_import);
    try std.testing.expectEqual(@as(u32, 1), producer.stream_capacity);
    try std.testing.expectEqualStrings("option<own<ticket>>", stream.element);

    try std.testing.expectEqualStrings("do:recursive-producer-option-resource@0.1.0", descriptor.wit.package);
    try std.testing.expectEqualStrings("sink", descriptor.wit.interface);
    try std.testing.expectEqualStrings("consume-via-stream", descriptor.wit.operation);
    try std.testing.expectEqualStrings("recursive-producer-option-resource", descriptor.wit.world);
    try std.testing.expectEqualStrings("data", descriptor.wit.parameter);

    const shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .recursive_record_stream_producer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings(@embedFile("recursive_producer_option_resource.wit"), select_wit(descriptor, shape) orelse return error.TestUnexpectedResult);

    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, payload.source_type.kind());
    const ticket_type = payload.source_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.resource, ticket_type.kind());
    try std.testing.expectEqualStrings("ticket", ticket_type.resource_name() orelse return error.TestUnexpectedResult);
    try std.testing.expectEqual(wit_abi_types.ResourceMode.own, ticket_type.resource_mode().?);
    try std.testing.expectEqual(@as(usize, 1), payload.resource_actions.len);
    try std.testing.expectEqual(@as(usize, 1), payload.resource_actions[0].path.len);
    try std.testing.expectEqualStrings("some", payload.resource_actions[0].path[0]);
    try std.testing.expectEqualStrings("ticket", payload.resource_actions[0].resource);
    try std.testing.expectEqualStrings("[resource-drop]ticket", payload.resource_actions[0].drop_import);

    const variant = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(u32, 8), variant.byte_size);
    try std.testing.expectEqual(@as(u32, 4), variant.alignment);
    try std.testing.expect(variant.indirect == null);
    try std.testing.expect(payload.measured.slot_indirect == null);
    try std.testing.expectEqual(@as(usize, 2), variant.cases.len);
    try std.testing.expectEqualStrings("none", variant.cases[0].name);
    try std.testing.expectEqual(@as(u32, 0), variant.cases[0].tag);
    try std.testing.expect(!variant.cases[0].payload_required);
    try std.testing.expect(variant.cases[0].payload == null);
    try std.testing.expectEqualStrings("some", variant.cases[1].name);
    try std.testing.expectEqual(@as(u32, 1), variant.cases[1].tag);
    try std.testing.expect(variant.cases[1].payload_required);
    const some_payload = variant.cases[1].payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 4), some_payload.offset);
    try std.testing.expectEqual(@as(u32, 4), some_payload.byte_size);
    try std.testing.expectEqual(@as(u32, 4), some_payload.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, some_payload.core_type);
    try std.testing.expectEqual(@as(usize, 1), payload.measured.children.len);
    const scalar = switch (payload.measured.children[0].layout) {
        .scalar => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), scalar.offset);
    try std.testing.expectEqual(@as(u32, 4), scalar.byte_size);
    try std.testing.expectEqual(@as(u32, 4), scalar.alignment);
    try std.testing.expectEqual(wit_abi_layout.CoreWord.i32, scalar.core_type);
}

test "recursive producer option-resource source matcher accepts only the fixed type shape" {
    const source = @embedFile("test/check/804_recursive_producer_option_resource.do");
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    const source_binding = find_host_binding(tokens, .source) orelse return error.TestUnexpectedResult;
    const source_result = source_signature_result(tokens, source_binding.signature_open) orelse return error.TestUnexpectedResult;
    const sink_binding = find_host_binding(tokens, .sink) orelse return error.TestUnexpectedResult;

    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var option = try wit_abi_types.AbiType.option(std.testing.allocator, &ticket);
    defer option.deinit();
    var used: std.ArrayList(usize) = .empty;
    defer used.deinit(std.testing.allocator);
    var matcher = TypeMatcher{
        .tokens = tokens,
        .allocator = std.testing.allocator,
        .package = option_resource_locator,
        .used = &used,
    };

    try std.testing.expectEqual(@as(?usize, source_result.len), try matcher.match(source_result, 0, &option));
    try std.testing.expectEqual(@as(usize, 2), count_host_bindings(tokens));
    try std.testing.expect(sink_signature_matches(tokens, sink_binding.signature_open, source_result));
    try std.testing.expectEqual(@as(usize, 1), used.items.len);

    const wrong_resource_source = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "/source/ticket",
        "/source/other",
    );
    defer std.testing.allocator.free(wrong_resource_source);
    const wrong_tokens = try lexer.tokenize(std.testing.allocator, wrong_resource_source);
    defer std.testing.allocator.free(wrong_tokens);
    const wrong_binding = find_host_binding(wrong_tokens, .source) orelse return error.TestUnexpectedResult;
    const wrong_result = source_signature_result(wrong_tokens, wrong_binding.signature_open) orelse return error.TestUnexpectedResult;
    var wrong_used: std.ArrayList(usize) = .empty;
    defer wrong_used.deinit(std.testing.allocator);
    matcher.tokens = wrong_tokens;
    matcher.used = &wrong_used;
    try std.testing.expect((try matcher.match(wrong_result, 0, &option)) == null);
}

const OptionResourceMeasurementDrift = enum {
    case_name,
    case_order,
    tag,
    payload_presence,
    payload_offset,
    payload_size,
    payload_alignment,
    payload_core_word,
    tag_offset,
    root_payload_offset,
    byte_size,
    alignment,
    direct_indirect,
    slot_indirect,
    resource_action_path,
    resource_action_name,
    drop_import,
    missing_resource_action,
    extra_resource_action,
};

fn mutate_option_resource_measurement(
    payload: *p3_async_manifest.RecursivePayloadCanonical,
    case_storage: *[2]wit_abi_layout.VariantCaseMeasurement,
    child_storage: *[1]marshal_types.MeasuredNode,
    action_storage: *[2]p3_async_manifest.RecursivePayloadResourceAction,
    drift: OptionResourceMeasurementDrift,
) void {
    var variant = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => unreachable,
    };
    case_storage.* = .{ variant.cases[0], variant.cases[1] };
    child_storage[0] = payload.measured.children[0];
    action_storage[0] = payload.resource_actions[0];
    action_storage[1] = action_storage[0];

    switch (drift) {
        .case_name => case_storage[0].name = "empty",
        .case_order => std.mem.swap(wit_abi_layout.VariantCaseMeasurement, &case_storage[0], &case_storage[1]),
        .tag => case_storage[1].tag = 2,
        .payload_presence => {
            case_storage[1].payload_required = false;
            case_storage[1].payload = null;
        },
        .payload_offset => {
            var measured_payload = case_storage[1].payload.?;
            measured_payload.offset = 0;
            case_storage[1].payload = measured_payload;
        },
        .payload_size => {
            var measured_payload = case_storage[1].payload.?;
            measured_payload.byte_size = 8;
            case_storage[1].payload = measured_payload;
        },
        .payload_alignment => {
            var measured_payload = case_storage[1].payload.?;
            measured_payload.alignment = 2;
            case_storage[1].payload = measured_payload;
        },
        .payload_core_word => {
            var measured_payload = case_storage[1].payload.?;
            measured_payload.core_type = .i64;
            case_storage[1].payload = measured_payload;
        },
        .tag_offset => variant.tag_offset = 4,
        .root_payload_offset => variant.payload_offset = 8,
        .byte_size => variant.byte_size = 12,
        .alignment => variant.alignment = 8,
        .direct_indirect => variant.indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .slot_indirect => payload.measured.slot_indirect = .{
            .core_words = &.{ .i32, .i32, .i32 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        },
        .resource_action_path => action_storage[0].path = &.{"none"},
        .resource_action_name => action_storage[0].resource = "other",
        .drop_import => action_storage[0].drop_import = "[resource-drop]other",
        .missing_resource_action => payload.resource_actions = &.{},
        .extra_resource_action => payload.resource_actions = action_storage,
    }
    variant.cases = case_storage;
    payload.measured.layout = .{ .variant = variant };
    payload.measured.children = child_storage;
    if (drift != .missing_resource_action and drift != .extra_resource_action) {
        payload.resource_actions = action_storage[0..1];
    }
}

test "recursive producer option-resource rejects WIT, source and measurement drift" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find(option_resource_locator, "consume-via-stream") orelse return error.TestUnexpectedResult;
    const original_payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    const expected_words = [_]wit_abi_layout.CoreWord{ .i32, .i32 };

    try std.testing.expect(source_core_signature_matches(producer, &expected_words));
    var wrong_signature = producer;
    wrong_signature.source_core_params = &.{ "i32", "i64" };
    try std.testing.expect(!source_core_signature_matches(wrong_signature, &expected_words));

    const shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .recursive_record_stream_producer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(select_wit(wrong_hash, shape) == null);

    try std.testing.expect(option_resource_measurement_matches(original_payload));
    const drifts = [_]OptionResourceMeasurementDrift{
        .case_name,
        .case_order,
        .tag,
        .payload_presence,
        .payload_offset,
        .payload_size,
        .payload_alignment,
        .payload_core_word,
        .tag_offset,
        .root_payload_offset,
        .byte_size,
        .alignment,
        .direct_indirect,
        .slot_indirect,
        .resource_action_path,
        .resource_action_name,
        .drop_import,
        .missing_resource_action,
        .extra_resource_action,
    };
    for (drifts) |drift| {
        var candidate = original_payload;
        var case_storage: [2]wit_abi_layout.VariantCaseMeasurement = undefined;
        var child_storage: [1]marshal_types.MeasuredNode = undefined;
        var action_storage: [2]p3_async_manifest.RecursivePayloadResourceAction = undefined;
        mutate_option_resource_measurement(&candidate, &case_storage, &child_storage, &action_storage, drift);
        try std.testing.expect(!option_resource_measurement_matches(candidate));
    }

    var borrowed_ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .borrow);
    defer borrowed_ticket.deinit();
    var borrowed_option = try wit_abi_types.AbiType.option(std.testing.allocator, &borrowed_ticket);
    defer borrowed_option.deinit();
    var borrowed_payload = original_payload;
    borrowed_payload.source_type = borrowed_option;
    try std.testing.expect(!option_resource_measurement_matches(borrowed_payload));
}

test "recursive producer option-resource ownership guard maps source and measured paths" {
    const tokens = try lexer.tokenize(std.testing.allocator, @embedFile("test/check/804_recursive_producer_option_resource.do"));
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, plan.source_type.kind());
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.resources.len);
    try std.testing.expectEqualSlices(u32, &.{1}, plan.value_plan.resources[0].path);
    try std.testing.expectEqual(@as(usize, 1), plan.ownership.leaves.len);

    const leaf = plan.ownership.leaves[0];
    try std.testing.expectEqual(@as(usize, 1), leaf.path.len);
    try std.testing.expectEqualStrings("some", leaf.path[0]);
    try std.testing.expectEqualStrings("ticket", leaf.resource);
    try std.testing.expectEqual(@as(u32, 4), leaf.handle_offset);
    try std.testing.expectEqualStrings("[resource-drop]ticket", leaf.drop_import);
    try std.testing.expectEqual(@as(u8, 0), leaf.bit);
    try std.testing.expectEqual(@as(usize, 1), leaf.variant_guards.len);
    try std.testing.expectEqual(@as(usize, 0), leaf.variant_guards[0].variant_path.len);
    try std.testing.expectEqualStrings("some", leaf.variant_guards[0].case_name);
    try std.testing.expectEqual(@as(u32, 1), leaf.variant_guards[0].tag);
}

fn build_ownership_test_plan(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
) !value_plan.ValuePlan {
    return value_plan.build(allocator, .{
        .package = "do:test-variant-producer@0.1.0",
        .world = "producer",
        .member = "source.make-value",
        .revision = "variant-ownership-test",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, source, .lower, measured);
}

fn normalize_ownership_test_payload(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    plan: *const value_plan.ValuePlan,
    resource_actions: []const p3_async_manifest.RecursivePayloadResourceAction,
) !producer_payload_plan.NormalizedPayload {
    return producer_payload_plan.normalize(allocator, .{
        .descriptor_identity = plan.descriptor,
        .source_type = source,
        .measured = measured,
        .value_plan = plan,
        .resource_actions = resource_actions,
        .allocation_limits = &.{},
    });
}

fn resource_handle_measurement() marshal_types.MeasuredNode {
    return .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } };
}

fn variant_measurement_node(
    cases: []const wit_abi_layout.VariantCaseMeasurement,
    children: []const marshal_types.MeasuredNode,
    byte_size: u32,
    alignment: u32,
    payload_offset: u32,
) marshal_types.MeasuredNode {
    return .{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = payload_offset,
            .byte_size = byte_size,
            .alignment = alignment,
            .cases = cases,
        } },
        .children = children,
    };
}

test "recursive producer ownership derives result and named variant guards" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();

    var result = try wit_abi_types.AbiType.result(allocator, &ticket, &ticket);
    defer result.deinit();
    const result_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const result_children = [_]marshal_types.MeasuredNode{ resource_handle_measurement(), resource_handle_measurement() };
    const result_measured = variant_measurement_node(&result_cases, &result_children, 8, 4, 4);
    var result_plan = try build_ownership_test_plan(allocator, &result, result_measured);
    defer result_plan.deinit();
    const result_ok_path = [_][]const u8{"ok"};
    const result_err_path = [_][]const u8{"err"};
    const result_actions = [_]p3_async_manifest.RecursivePayloadResourceAction{
        .{ .path = &result_ok_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
        .{ .path = &result_err_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
    };
    const result_normalized = try normalize_ownership_test_payload(
        allocator,
        &result,
        result_measured,
        &result_plan,
        &result_actions,
    );
    const result_ownership = result_normalized.ownership;

    try std.testing.expectEqual(@as(usize, 2), result_ownership.leaves.len);
    try std.testing.expectEqualStrings("ok", result_ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 0), result_ownership.leaves[0].variant_guards[0].tag);
    try std.testing.expectEqualStrings("ok", result_ownership.leaves[0].variant_guards[0].case_name);
    try std.testing.expectEqualStrings("err", result_ownership.leaves[1].path[0]);
    try std.testing.expectEqual(@as(u32, 1), result_ownership.leaves[1].variant_guards[0].tag);
    try std.testing.expectEqualStrings("err", result_ownership.leaves[1].variant_guards[0].case_name);

    var named_variant = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "empty", .payload = null },
        .{ .tag = 2, .name = "first", .payload = &ticket },
        .{ .tag = 4, .name = "spacer", .payload = null },
        .{ .tag = 7, .name = "second", .payload = &ticket },
    });
    defer named_variant.deinit();
    const named_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "first", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "spacer", .tag = 4, .payload_required = false, .payload = null },
        .{ .name = "second", .tag = 7, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const named_children = [_]marshal_types.MeasuredNode{ resource_handle_measurement(), resource_handle_measurement() };
    const named_measured = variant_measurement_node(&named_cases, &named_children, 8, 4, 4);
    var named_plan = try build_ownership_test_plan(allocator, &named_variant, named_measured);
    defer named_plan.deinit();
    const first_path = [_][]const u8{"first"};
    const second_path = [_][]const u8{"second"};
    const named_actions = [_]p3_async_manifest.RecursivePayloadResourceAction{
        .{ .path = &first_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
        .{ .path = &second_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
    };
    const named_normalized = try normalize_ownership_test_payload(
        allocator,
        &named_variant,
        named_measured,
        &named_plan,
        &named_actions,
    );
    const named_ownership = named_normalized.ownership;

    try std.testing.expectEqual(@as(usize, 2), named_ownership.leaves.len);
    try std.testing.expectEqual(@as(u32, 1), named_plan.resources[0].path[0]);
    try std.testing.expectEqual(@as(u32, 3), named_plan.resources[1].path[0]);
    try std.testing.expectEqualStrings("first", named_ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 2), named_ownership.leaves[0].variant_guards[0].tag);
    try std.testing.expectEqualStrings("second", named_ownership.leaves[1].path[0]);
    try std.testing.expectEqual(@as(u32, 7), named_ownership.leaves[1].variant_guards[0].tag);
}

test "recursive producer variant payload deduplicates resource imports before sink writes" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "empty", .payload = null },
        .{ .tag = 2, .name = "first", .payload = &ticket },
        .{ .tag = 4, .name = "spacer", .payload = null },
        .{ .tag = 7, .name = "second", .payload = &ticket },
    });
    defer source.deinit();

    const cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "first", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "spacer", .tag = 4, .payload_required = false, .payload = null },
        .{ .name = "second", .tag = 7, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const handle = resource_handle_measurement();
    const children = [_]marshal_types.MeasuredNode{ handle, handle };
    const measured = variant_measurement_node(&cases, &children, 8, 4, 4);
    var plan = try build_ownership_test_plan(allocator, &source, measured);
    defer plan.deinit();

    const first_path = [_][]const u8{"first"};
    const second_path = [_][]const u8{"second"};
    const resource_actions = [_]p3_async_manifest.RecursivePayloadResourceAction{
        .{ .path = &first_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
        .{ .path = &second_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
    };
    const normalized = try normalize_ownership_test_payload(
        allocator,
        &source,
        measured,
        &plan,
        &resource_actions,
    );
    const ownership = normalized.ownership;

    try std.testing.expectEqual(@as(usize, 2), plan.resources.len);
    try std.testing.expectEqual(@as(usize, 2), ownership.leaves.len);
    try std.testing.expectEqual(@as(u8, 0), ownership.leaves[0].bit);
    try std.testing.expectEqual(@as(u8, 1), ownership.leaves[1].bit);

    const wat = try recursive_producer_wat.emit(
        allocator,
        plan.descriptor.package,
        "make-value",
        0,
        &plan,
        measured,
        ownership,
    );
    defer allocator.free(wat);

    const drop_import = "(import \"do:test-variant-producer/types@0.1.0\" \"[resource-drop]ticket\"";
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, wat, drop_import));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "call $ticket-drop"));
    const validate_position = std.mem.indexOf(u8, wat, "call $validate-payload") orelse return error.TestUnexpectedResult;
    const sink_write_position = std.mem.indexOf(u8, wat, "call $stream-write") orelse return error.TestUnexpectedResult;
    try std.testing.expect(validate_position < sink_write_position);
}

test "toolchain recursive producer admits the exact three-case variant source" {
    const source = @embedFile("test/check/805_recursive_producer_variant.do");
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.variant, plan.source_type.kind());
    try std.testing.expectEqual(@as(usize, 3), plan.value_plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 2), plan.measured.children.len);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.resources.len);
    try std.testing.expectEqual(@as(usize, 1), plan.ownership.leaves.len);
    try std.testing.expectEqualSlices(u8, @embedFile("recursive_producer_variant.wit"), plan.wit_source);
}

test "toolchain recursive producer admits the exact variant-list source" {
    const source = @embedFile("test/check/806_recursive_producer_variant_list.do");
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    var plan = try analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.variant, plan.source_type.kind());
    try std.testing.expectEqual(@as(usize, 4), plan.source_type.variant_case_count().?);
    try std.testing.expectEqual(@as(usize, 5), plan.value_plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 3), plan.measured.children.len);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 1), plan.value_plan.resources.len);
    try std.testing.expectEqual(@as(usize, 1), plan.ownership.leaves.len);
    try std.testing.expectEqualStrings(
        "2bcd2da670fc41c47b46b0e80447601e808cea5d18924659675e1c02aed33da6",
        plan.descriptor.wit_sha256.?,
    );
    try std.testing.expectEqualSlices(u8, @embedFile("recursive_producer_variant_list.wit"), plan.wit_source);

    const expected_root_words = [_]wit_abi_layout.CoreWord{ .i32, .i32, .i32 };
    try std.testing.expectEqualSlices(wit_abi_layout.CoreWord, &expected_root_words, plan.value_plan.canonical_words);
    const variant = switch (plan.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(u32, 12), variant.byte_size);
    try std.testing.expectEqual(@as(u32, 4), variant.alignment);
    try std.testing.expectEqualStrings("ticket", variant.cases[0].name);
    try std.testing.expectEqual(@as(u32, 0), variant.cases[0].tag);
    try std.testing.expectEqualStrings("idle", variant.cases[1].name);
    try std.testing.expectEqual(@as(u32, 1), variant.cases[1].tag);
    try std.testing.expectEqualStrings("values", variant.cases[2].name);
    try std.testing.expectEqual(@as(u32, 2), variant.cases[2].tag);
    try std.testing.expectEqual(@as(u32, 8), variant.cases[2].payload.?.byte_size);
    try std.testing.expectEqualStrings("value", variant.cases[3].name);
    try std.testing.expectEqual(@as(u32, 3), variant.cases[3].tag);

    const list_node = plan.measured.children[1];
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), list.pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), list.length_offset);
    try std.testing.expectEqual(@as(u32, 4), list.element_byte_size);
    try std.testing.expectEqual(@as(u32, 4), list.element_stride);
    try std.testing.expectEqual(@as(u32, 4), list.element_alignment);
    try std.testing.expectEqual(@as(u32, 3), list.capacity);
    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 3 }, list.accepted_lengths);
    try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, list.allocation);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, list.free);

    const expected_list_words = [_]wit_abi_layout.CoreWord{ .i32, .i32 };
    try std.testing.expectEqualSlices(wit_abi_layout.CoreWord, &expected_list_words, plan.value_plan.nodes[2].canonical_words);
}

fn make_variant_source_type(
    allocator: std.mem.Allocator,
    include_list_case: bool,
    scalar_kind: wit_abi_types.ScalarKind,
) !wit_abi_types.AbiType {
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();
    var scalar = wit_abi_types.AbiType.scalar(allocator, scalar_kind);

    if (include_list_case) {
        var values = try wit_abi_types.AbiType.list(allocator, &scalar);
        defer values.deinit();
        const cases = [_]wit_abi_types.VariantSpec{
            .{ .tag = 0, .name = "ticket", .payload = &ticket },
            .{ .tag = 1, .name = "idle", .payload = null },
            .{ .tag = 2, .name = "values", .payload = &values },
            .{ .tag = 3, .name = "value", .payload = &scalar },
        };
        return wit_abi_types.AbiType.variant(allocator, &cases);
    }

    const cases = [_]wit_abi_types.VariantSpec{
        .{ .tag = 0, .name = "ticket", .payload = &ticket },
        .{ .tag = 1, .name = "idle", .payload = null },
        .{ .tag = 2, .name = "value", .payload = &scalar },
    };
    return wit_abi_types.AbiType.variant(allocator, &cases);
}

fn expect_rejected_variant_source_type_drift(
    source: []const u8,
    registry: *p3_async_manifest.Registry,
    descriptor_index: usize,
    original: p3_async_manifest.Descriptor,
    include_list_case: bool,
) !void {
    var signed_type = try make_variant_source_type(std.testing.allocator, include_list_case, .i32);
    var changed = original;
    var canonical = changed.canonical;
    var payload = canonical.recursive_payload.?;
    payload.source_type = signed_type;
    canonical.recursive_payload = payload;
    changed.canonical = canonical;
    registry.descriptors[descriptor_index] = changed;
    errdefer {
        registry.descriptors[descriptor_index] = original;
        signed_type.deinit();
    }

    try expect_rejected_producer_source(source, registry.*);

    registry.descriptors[descriptor_index] = original;
    signed_type.deinit();
}

test "toolchain recursive producer rejects high-level variant type drift from pinned WIT" {
    const variant_list_source = @embedFile("test/check/806_recursive_producer_variant_list.do");
    const signed_variant_list_source = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        variant_list_source,
        "Ticket | nil | [u32] | u32",
        "Ticket | nil | [i32] | i32",
    );
    defer std.testing.allocator.free(signed_variant_list_source);

    const variant_source = @embedFile("test/check/805_recursive_producer_variant.do");
    const signed_variant_source = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        variant_source,
        "Ticket | nil | u32",
        "Ticket | nil | i32",
    );
    defer std.testing.allocator.free(signed_variant_source);

    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const variant_list_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-variant-list@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original_variant_list = registry.descriptors[variant_list_index];
    try expect_rejected_variant_source_type_drift(
        signed_variant_list_source,
        &registry,
        variant_list_index,
        original_variant_list,
        true,
    );

    const variant_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-variant@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original_variant = registry.descriptors[variant_index];
    try expect_rejected_variant_source_type_drift(
        signed_variant_source,
        &registry,
        variant_index,
        original_variant,
        false,
    );
}

test "toolchain recursive producer variant-list rejects measured ownership and source drift" {
    const source = @embedFile("test/check/806_recursive_producer_variant_list.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-variant-list@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original = registry.descriptors[descriptor_index];

    var hash_drift = original;
    hash_drift.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    registry.descriptors[descriptor_index] = hash_drift;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;

    const RootDrift = enum { tag_offset, payload_offset, byte_size, alignment };
    for ([_]RootDrift{ .tag_offset, .payload_offset, .byte_size, .alignment }) |field| {
        var changed = original;
        var canonical = changed.canonical;
        var payload = canonical.recursive_payload.?;
        var measured = payload.measured;
        var variant = switch (measured.layout) {
            .variant => |facts| facts,
            else => return error.TestUnexpectedResult,
        };
        switch (field) {
            .tag_offset => variant.tag_offset = 4,
            .payload_offset => variant.payload_offset = 8,
            .byte_size => variant.byte_size = 16,
            .alignment => variant.alignment = 8,
        }
        measured.layout = .{ .variant = variant };
        payload.measured = measured;
        canonical.recursive_payload = payload;
        changed.canonical = canonical;
        registry.descriptors[descriptor_index] = changed;
        try expect_rejected_producer_source(source, registry);
        registry.descriptors[descriptor_index] = original;
    }

    var missing_ticket_drop = original;
    var canonical = missing_ticket_drop.canonical;
    var payload = canonical.recursive_payload.?;
    payload.resource_actions = &.{};
    canonical.recursive_payload = payload;
    missing_ticket_drop.canonical = canonical;
    registry.descriptors[descriptor_index] = missing_ticket_drop;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;

    const original_payload = original.canonical.recursive_payload.?;
    const original_list_node = original_payload.measured.children[1];
    const ListDrift = enum {
        pointer_length_offsets,
        element_byte_size,
        element_alignment,
        stride,
        capacity,
        accepted_lengths,
        allocation,
        free,
    };
    for ([_]ListDrift{
        .pointer_length_offsets,
        .element_byte_size,
        .element_alignment,
        .stride,
        .capacity,
        .accepted_lengths,
        .allocation,
        .free,
    }) |field| {
        var changed = original;
        var changed_canonical = changed.canonical;
        var changed_payload = changed_canonical.recursive_payload.?;
        const changed_measured = changed_payload.measured;
        const variant_children = @constCast(changed_measured.children);
        var list_node = variant_children[1];
        var list = switch (list_node.layout) {
            .list => |facts| facts,
            else => return error.TestUnexpectedResult,
        };
        switch (field) {
            .pointer_length_offsets => {
                list.pointer_offset = 4;
                list.length_offset = 0;
            },
            .element_byte_size => {
                list.element_byte_size = 8;
                list.element_stride = 8;
            },
            .element_alignment => {
                list.element_byte_size = 8;
                list.element_alignment = 8;
                list.element_stride = 8;
            },
            .stride => list.element_stride = 8,
            .capacity => list.capacity = 4,
            .accepted_lengths => list.accepted_lengths = &.{ 0, 1, 2 },
            .allocation => list.allocation = .none,
            .free => list.free = .none,
        }
        list_node.layout = .{ .list = list };
        variant_children[1] = list_node;
        changed_payload.measured = changed_measured;
        changed_canonical.recursive_payload = changed_payload;
        changed.canonical = changed_canonical;
        registry.descriptors[descriptor_index] = changed;
        try expect_rejected_producer_source(source, registry);
        registry.descriptors[descriptor_index] = original;
        @constCast(original_payload.measured.children)[1] = original_list_node;
    }

    const reordered = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "Ticket | nil | [u32] | u32",
        "u32 | nil | Ticket | [u32]",
    );
    defer std.testing.allocator.free(reordered);
    try expect_rejected_producer_source(reordered, registry);

    const changed_body = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "make_event(mode)",
        "unknown_event(mode)",
    );
    defer std.testing.allocator.free(changed_body);
    try expect_rejected_producer_source(changed_body, registry);
}

test "toolchain recursive producer variant rejects descriptor and source drift" {
    const source = @embedFile("test/check/805_recursive_producer_variant.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-variant@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original = registry.descriptors[descriptor_index];

    var hash_drift = original;
    hash_drift.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    registry.descriptors[descriptor_index] = hash_drift;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;

    var missing_action = original;
    var canonical = missing_action.canonical;
    var payload = canonical.recursive_payload.?;
    payload.resource_actions = &.{};
    canonical.recursive_payload = payload;
    missing_action.canonical = canonical;
    registry.descriptors[descriptor_index] = missing_action;
    try expect_rejected_producer_source(source, registry);
    registry.descriptors[descriptor_index] = original;

    try std.testing.expectEqual(@as(usize, 3), std.mem.count(u8, source, "Ticket | nil | u32"));
    const reordered = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "Ticket | nil | u32",
        "u32 | nil | Ticket",
    );
    defer std.testing.allocator.free(reordered);
    try expect_rejected_producer_source(reordered, registry);

    const non_source_call = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        source,
        "make_event(mode)",
        "event",
    );
    defer std.testing.allocator.free(non_source_call);
    try expect_rejected_producer_source(non_source_call, registry);
}

test "toolchain recursive producer rejects measured variant layout drift" {
    const source = @embedFile("test/check/805_recursive_producer_variant.do");
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.locator, "do:recursive-producer-variant@0.1.0") and
            std.mem.eql(u8, descriptor.member, "consume-via-stream")) break index;
    } else return error.TestUnexpectedResult;
    const original = registry.descriptors[descriptor_index];

    const DriftedField = enum { tag_offset, payload_offset, byte_size, alignment };
    const drifted_fields = [_]DriftedField{ .tag_offset, .payload_offset, .byte_size, .alignment };
    for (drifted_fields) |field| {
        var changed = original;
        var canonical = changed.canonical;
        var payload = canonical.recursive_payload.?;
        var measured = payload.measured;
        var variant = switch (measured.layout) {
            .variant => |facts| facts,
            else => return error.TestUnexpectedResult,
        };
        switch (field) {
            .tag_offset => variant.tag_offset = 4,
            .payload_offset => variant.payload_offset = 8,
            .byte_size => variant.byte_size = 12,
            .alignment => variant.alignment = 8,
        }
        measured.layout = .{ .variant = variant };
        payload.measured = measured;
        canonical.recursive_payload = payload;
        changed.canonical = canonical;
        registry.descriptors[descriptor_index] = changed;
        try expect_rejected_producer_source(source, registry);
        registry.descriptors[descriptor_index] = original;
    }
}

test "recursive producer emits the registered variant resource drop import" {
    const source = @embedFile("test/check/805_recursive_producer_variant.do");
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    const wat = try emit_component_wat_for_tokens(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(
        u8,
        wat,
        "(import \"do:recursive-producer-variant/types@0.1.0\" \"[resource-drop]ticket\"",
    ) != null);
}
