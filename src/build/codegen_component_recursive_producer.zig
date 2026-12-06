const std = @import("std");
const lexer = @import("lexer.zig");
const sema_tokens = @import("sema_tokens.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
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
    .{ .world = "recursive-producer-tuple-list", .source_member = "make-values", .element = "tuple<u64,list<u32>>", .source = @embedFile("recursive_producer_tuple_list.wit") },
    .{ .world = "recursive-producer-variant", .source_member = "make-event", .element = "event", .source = @embedFile("recursive_producer_variant.wit") },
    .{ .world = "recursive-producer-variant-list", .source_member = "make-event", .element = "event", .source = @embedFile("recursive_producer_variant_list.wit") },
};
const expected_descriptor_hash = "055f2a97788ddb59f12a4d6986748c2dc800aef054d200e02850f6f9e5d3c533";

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
    if (is_fixed_recursive_variant_descriptor(descriptor.locator) and
        (!matches_fixed_recursive_variant_source_type(descriptor.locator, &recursive_payload.source_type) or
            !matches_fixed_recursive_variant_layout(descriptor.locator, recursive_payload.measured)))
        return error.UnsupportedP3RecursiveProducer;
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
    const measured = try clone_measured_node(arena_allocator, recursive_payload.measured);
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
    const ownership = try build_ownership(arena_allocator, &source_type, &source_value_plan, recursive_payload.resource_actions);
    _ = producer_contract.measured_stream_contract(
        descriptor,
        shape,
        .{ .source_type = &source_type, .value_plan = &source_value_plan },
        ownership,
    ) catch return error.UnsupportedP3RecursiveProducer;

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
    };
}

fn build_ownership(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    plan: *const value_plan.ValuePlan,
    actions: []const p3_async_manifest.RecursivePayloadResourceAction,
) (ProducerError || std.mem.Allocator.Error)!producer_contract.OwnershipTransferPlan {
    if (actions.len != plan.resources.len or actions.len > 256) return error.UnsupportedP3RecursiveProducer;
    const leaves = try allocator.alloc(producer_contract.OwnershipLeaf, plan.resources.len);
    for (plan.resources, leaves, 0..) |resource, *leaf, index| {
        if (resource.mode != .own) return error.UnsupportedP3RecursiveProducer;
        var current = source;
        const path = try allocator.alloc([]const u8, resource.path.len);
        for (resource.path, path) |step, *name| {
            switch (current.kind()) {
                .record => {
                    const field = current.record_field_at(step) orelse return error.UnsupportedP3RecursiveProducer;
                    name.* = field.name;
                    current = field.value;
                },
                .tuple => {
                    name.* = try std.fmt.allocPrint(allocator, "{d}", .{step});
                    current = current.tuple_element_at(step) orelse return error.UnsupportedP3RecursiveProducer;
                },
                .list => {
                    name.* = "element";
                    current = current.list_element() orelse return error.UnsupportedP3RecursiveProducer;
                },
                .map => {
                    name.* = if (step == 0) "key" else "value";
                    current = (if (step == 0) current.map_key() else current.map_value()) orelse return error.UnsupportedP3RecursiveProducer;
                },
                .variant => {
                    const variant_case = current.variant_case_at(step) orelse return error.UnsupportedP3RecursiveProducer;
                    name.* = variant_case.name;
                    current = variant_case.payload orelse return error.UnsupportedP3RecursiveProducer;
                },
                else => return error.UnsupportedP3RecursiveProducer,
            }
        }
        const drop = try std.fmt.allocPrint(allocator, "[resource-drop]{s}", .{resource.type_name});
        for (actions) |action| {
            if (std.mem.eql(u8, resource.type_name, action.resource) and std.mem.eql(u8, drop, action.drop_import) and
                string_path_eql(path, action.path)) break;
        } else return error.UnsupportedP3RecursiveProducer;
        leaf.* = .{ .path = path, .resource = resource.type_name, .handle_offset = plan.nodes[resource.node_index].offset, .drop_import = drop, .bit = @intCast(index) };
    }
    return .{ .leaves = leaves, .parents = &.{} };
}

fn string_path_eql(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| if (!std.mem.eql(u8, a, b)) return false;
    return true;
}

fn source_core_signature_matches(producer: p3_async_manifest.ProducerCanonical, words: []const wit_abi_layout.CoreWord) bool {
    if (words.len == 1) return producer.source_core_params.len == 1 and
        std.mem.eql(u8, producer.source_core_params[0], "i32") and producer.source_core_results.len == 1 and
        std.mem.eql(u8, producer.source_core_results[0], @tagName(words[0]));
    return words.len > 1 and producer.source_core_params.len == 2 and
        std.mem.eql(u8, producer.source_core_params[0], "i32") and std.mem.eql(u8, producer.source_core_params[1], "i32") and
        producer.source_core_results.len == 0;
}

fn is_fixed_recursive_variant_descriptor(locator: []const u8) bool {
    return std.mem.eql(u8, locator, "do:recursive-producer-variant@0.1.0") or
        std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0");
}

fn matches_fixed_recursive_variant_source_type(
    locator: []const u8,
    source_type: *const wit_abi_types.AbiType,
) bool {
    if (source_type.kind() != .variant) return false;
    const case_count = source_type.variant_case_count() orelse return false;

    const ticket = fixed_recursive_variant_case(source_type, 0, "ticket", 0) orelse return false;
    const ticket_type = ticket.payload orelse return false;
    if (ticket_type.kind() != .resource or ticket_type.resource_mode() != .own or
        !std.mem.eql(u8, ticket_type.resource_name() orelse return false, "ticket")) return false;

    const idle = fixed_recursive_variant_case(source_type, 1, "idle", 1) orelse return false;
    if (idle.payload != null) return false;

    if (std.mem.eql(u8, locator, "do:recursive-producer-variant@0.1.0")) {
        if (case_count != 3) return false;
        const value = fixed_recursive_variant_case(source_type, 2, "value", 2) orelse return false;
        const value_type = value.payload orelse return false;
        return value_type.scalar_kind() == .u32;
    }
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0")) {
        if (case_count != 4) return false;
        const values = fixed_recursive_variant_case(source_type, 2, "values", 2) orelse return false;
        const list_type = values.payload orelse return false;
        const element_type = list_type.list_element() orelse return false;
        if (list_type.kind() != .list or element_type.scalar_kind() != .u32) return false;

        const value = fixed_recursive_variant_case(source_type, 3, "value", 3) orelse return false;
        const value_type = value.payload orelse return false;
        return value_type.scalar_kind() == .u32;
    }
    return false;
}

fn fixed_recursive_variant_case(
    source_type: *const wit_abi_types.AbiType,
    index: usize,
    name: []const u8,
    tag: u32,
) ?wit_abi_types.VariantCaseRef {
    const case = source_type.variant_case_at(index) orelse return null;
    if (case.tag != tag or !std.mem.eql(u8, case.name, name)) return null;
    return case;
}

fn matches_fixed_recursive_variant_layout(locator: []const u8, measured: marshal_types.MeasuredNode) bool {
    const facts = switch (measured.layout) {
        .variant => |value| value,
        else => return false,
    };
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0")) {
        return facts.tag_offset == 0 and facts.payload_offset == 4 and
            facts.byte_size == 12 and facts.alignment == 4 and
            matches_fixed_recursive_variant_list_layout(measured, facts);
    }
    return facts.tag_offset == 0 and facts.payload_offset == 4 and
        facts.byte_size == 8 and facts.alignment == 4;
}

fn matches_fixed_recursive_variant_list_layout(
    measured: marshal_types.MeasuredNode,
    variant: wit_abi_layout.VariantMeasurement,
) bool {
    if (measured.slot_indirect != null or variant.indirect != null or
        measured.children.len != 3 or variant.cases.len != 4) return false;

    const ExpectedCase = struct {
        name: []const u8,
        tag: u32,
        payload: ?wit_abi_layout.PayloadMeasurement,
    };
    const expected_cases = [_]ExpectedCase{
        .{ .name = "ticket", .tag = 0, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "idle", .tag = 1, .payload = null },
        .{ .name = "values", .tag = 2, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
        .{ .name = "value", .tag = 3, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    for (variant.cases, expected_cases) |actual, expected| {
        if (!std.mem.eql(u8, actual.name, expected.name) or
            actual.tag != expected.tag or
            actual.payload_required != (expected.payload != null) or
            !std.meta.eql(actual.payload, expected.payload)) return false;
    }

    if (!matches_fixed_recursive_variant_scalar_node(measured.children[0]) or
        !matches_fixed_recursive_variant_scalar_node(measured.children[2])) return false;

    const list_node = measured.children[1];
    if (list_node.slot_indirect != null or list_node.children.len != 1) return false;
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return false,
    };
    if (list.pointer_offset != 0 or list.length_offset != 4 or
        list.element_byte_size != 4 or list.element_stride != 4 or list.element_alignment != 4 or
        list.ticket_offset != 0 or list.capacity != 3 or
        !std.mem.eql(u32, list.accepted_lengths, &.{ 0, 1, 3 }) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc) return false;

    const element = list_node.children[0];
    if (element.slot_indirect != null or element.children.len != 0) return false;
    const scalar = switch (element.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return scalar.offset == 0 and scalar.byte_size == 4 and
        scalar.alignment == 4 and scalar.core_type == .i32;
}

fn matches_fixed_recursive_variant_scalar_node(measured: marshal_types.MeasuredNode) bool {
    if (measured.slot_indirect != null or measured.children.len != 0) return false;
    const scalar = switch (measured.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return scalar.offset == 0 and scalar.byte_size == 4 and
        scalar.alignment == 4 and scalar.core_type == .i32;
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

fn matches_interface(module: []const u8, package: []const u8, version: usize, interface: []const u8) bool {
    return module.len == package.len + interface.len and
        std.mem.startsWith(u8, module, package[0..version]) and
        std.mem.eql(u8, module[version .. version + interface.len], interface) and
        std.mem.eql(u8, module[version + interface.len ..], package[version..]);
}

fn clone_measured_node(allocator: std.mem.Allocator, source: marshal_types.MeasuredNode) !marshal_types.MeasuredNode {
    const children = try allocator.alloc(marshal_types.MeasuredNode, source.children.len);
    for (source.children, children) |child, *target| target.* = try clone_measured_node(allocator, child);
    return .{
        .layout = try clone_measured_layout(allocator, source.layout),
        .children = children,
        .slot_indirect = try clone_indirect(allocator, source.slot_indirect),
    };
}

fn clone_measured_layout(allocator: std.mem.Allocator, source: marshal_types.MeasuredLayout) !marshal_types.MeasuredLayout {
    return switch (source) {
        .scalar => |measurement| .{ .scalar = measurement },
        .text => |measurement| .{ .text = measurement },
        .list => |measurement| .{ .list = .{
            .pointer_offset = measurement.pointer_offset,
            .length_offset = measurement.length_offset,
            .element_byte_size = measurement.element_byte_size,
            .element_stride = measurement.element_stride,
            .element_alignment = measurement.element_alignment,
            .ticket_offset = measurement.ticket_offset,
            .capacity = measurement.capacity,
            .accepted_lengths = try allocator.dupe(u32, measurement.accepted_lengths),
            .allocation = measurement.allocation,
            .free = measurement.free,
        } },
        .byte_list => |measurement| .{ .byte_list = .{
            .pointer_offset = measurement.pointer_offset,
            .length_offset = measurement.length_offset,
            .element_byte_size = measurement.element_byte_size,
            .element_stride = measurement.element_stride,
            .element_alignment = measurement.element_alignment,
            .capacity = measurement.capacity,
            .accepted_lengths = try allocator.dupe(u32, measurement.accepted_lengths),
            .allocation = measurement.allocation,
            .free = measurement.free,
        } },
        .map => |measurement| .{ .map = .{
            .pointer_offset = measurement.pointer_offset,
            .length_offset = measurement.length_offset,
            .element_byte_size = measurement.element_byte_size,
            .element_stride = measurement.element_stride,
            .element_alignment = measurement.element_alignment,
            .key = .{
                .offset = measurement.key.offset,
                .byte_size = measurement.key.byte_size,
                .alignment = measurement.key.alignment,
                .indirect = try clone_indirect(allocator, measurement.key.indirect),
            },
            .value = .{
                .offset = measurement.value.offset,
                .byte_size = measurement.value.byte_size,
                .alignment = measurement.value.alignment,
                .indirect = try clone_indirect(allocator, measurement.value.indirect),
            },
            .capacity = measurement.capacity,
            .accepted_lengths = try allocator.dupe(u32, measurement.accepted_lengths),
            .allocation = measurement.allocation,
            .free = measurement.free,
        } },
        .record => |measurement| blk: {
            const fields = try allocator.alloc(wit_abi_layout.FieldMeasurement, measurement.fields.len);
            for (measurement.fields, fields) |field, *target| target.* = .{
                .name = try allocator.dupe(u8, field.name),
                .offset = field.offset,
                .byte_size = field.byte_size,
                .alignment = field.alignment,
                .indirect = try clone_indirect(allocator, field.indirect),
            };
            break :blk .{ .record = .{
                .byte_size = measurement.byte_size,
                .alignment = measurement.alignment,
                .fields = fields,
                .indirect = try clone_indirect(allocator, measurement.indirect),
            } };
        },
        .tuple => |measurement| blk: {
            const fields = try allocator.alloc(wit_abi_layout.TupleFieldMeasurement, measurement.fields.len);
            for (measurement.fields, fields) |field, *target| target.* = .{
                .offset = field.offset,
                .byte_size = field.byte_size,
                .alignment = field.alignment,
                .indirect = try clone_indirect(allocator, field.indirect),
            };
            break :blk .{ .tuple = .{
                .byte_size = measurement.byte_size,
                .alignment = measurement.alignment,
                .fields = fields,
                .indirect = try clone_indirect(allocator, measurement.indirect),
            } };
        },
        .variant => |measurement| blk: {
            const cases = try allocator.alloc(wit_abi_layout.VariantCaseMeasurement, measurement.cases.len);
            for (measurement.cases, cases) |case, *target| target.* = .{
                .name = try allocator.dupe(u8, case.name),
                .tag = case.tag,
                .payload_required = case.payload_required,
                .payload = case.payload,
            };
            break :blk .{ .variant = .{
                .tag_offset = measurement.tag_offset,
                .payload_offset = measurement.payload_offset,
                .byte_size = measurement.byte_size,
                .alignment = measurement.alignment,
                .indirect = try clone_indirect(allocator, measurement.indirect),
                .cases = cases,
            } };
        },
    };
}

fn clone_indirect(
    allocator: std.mem.Allocator,
    source: ?wit_abi_layout.IndirectMeasurement,
) !?wit_abi_layout.IndirectMeasurement {
    const measurement = source orelse return null;
    return .{
        .core_words = try allocator.dupe(wit_abi_layout.CoreWord, measurement.core_words),
        .allocation = measurement.allocation,
        .free = measurement.free,
    };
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
            .variant => {
                const case_count = expected.variant_case_count() orelse return null;
                var cursor = start;
                for (0..case_count) |case_index| {
                    const variant_case = expected.variant_case_at(case_index) orelse return null;
                    if (variant_case.payload) |payload| {
                        cursor = (try self.match(tokens, cursor, payload)) orelse return null;
                    } else {
                        if (!token_at(tokens, cursor, "nil")) return null;
                        cursor += 1;
                    }
                    if (case_index + 1 < case_count) {
                        if (!token_at(tokens, cursor, "|")) return null;
                        cursor += 1;
                    }
                }
                next = cursor;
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
    var plan = analyze(std.testing.allocator, tokens, registry) catch |err| {
        if (err == error.UnsupportedP3RecursiveProducer) return;
        return err;
    };
    defer plan.deinit();
    return error.TestExpectedError;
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

test "toolchain recursive producer admits the exact three-case variant source" {
    const source = @embedFile("test/check/800_recursive_producer_variant.do");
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
    const source = @embedFile("test/check/801_recursive_producer_variant_list.do");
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
    const variant_list_source = @embedFile("test/check/801_recursive_producer_variant_list.do");
    const signed_variant_list_source = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        variant_list_source,
        "Ticket | nil | [u32] | u32",
        "Ticket | nil | [i32] | i32",
    );
    defer std.testing.allocator.free(signed_variant_list_source);

    const variant_source = @embedFile("test/check/800_recursive_producer_variant.do");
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
    const source = @embedFile("test/check/801_recursive_producer_variant_list.do");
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
    const source = @embedFile("test/check/800_recursive_producer_variant.do");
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
    const source = @embedFile("test/check/800_recursive_producer_variant.do");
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
    const source = @embedFile("test/check/800_recursive_producer_variant.do");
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
