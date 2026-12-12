const std = @import("std");
const p3_async_manifest = @import("p3_async_manifest.zig");
const contract = @import("codegen_component_producer_contract.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const producer_payload_plan = @import("codegen_component_producer_payload_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");

fn source_contract() contract.SourceContract {
    return .{
        .module = "source@0.1.0",
        .import_name = "make-ticket",
        .core_params = &.{"i32"},
        .core_results = &.{"i32"},
    };
}

fn sink_contract() contract.SinkContract {
    return .{
        .module = "sink@0.1.0",
        .member = "consume-via-stream",
        .capacity = 1,
        .read_import = "[async-lower][stream-read-0]consume-via-stream",
        .write_import = "[async-lower][stream-write-0]consume-via-stream",
        .drop_import = "[stream-drop-readable-0]consume-via-stream",
    };
}

fn terminal_contract() contract.TerminalContract {
    return .{
        .close_action = "close",
        .abort_action = "abort",
        .cancel_action = "cancel",
        .cleanup_order = &.{ .resource, .list, .stream, .future, .subtask, .waitable, .frame },
    };
}

fn record_layout(name: []const u8, fields: []const p3_async_manifest.RecordField) p3_async_manifest.RecordLayout {
    return .{
        .name = name,
        .byte_size = @intCast(fields.len * 4),
        .fields = fields,
        .source_fields = &.{},
    };
}

fn base_contract(
    payload: contract.PayloadLayout,
    leaves: []const contract.OwnershipLeaf,
    parents: []const contract.OwnershipParent,
) contract.ProducerContract {
    return .{
        .descriptor_id = "do:test-producer@0.1.0/consume-via-stream",
        .source = source_contract(),
        .sink = sink_contract(),
        .payload = payload,
        .ownership = .{
            .leaves = leaves,
            .parents = parents,
            .complete_write_required = true,
            .pre_transfer_reverse_order = true,
        },
        .terminal = terminal_contract(),
        .input = .{ .none = {} },
    };
}

fn registry() !p3_async_manifest.Registry {
    return p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
}

fn descriptor_identity_for_payload(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
) !value_plan.DescriptorIdentity {
    const producer = descriptor.canonical.producer orelse return error.UnsupportedProducerContract;
    return .{
        .package = descriptor.wit.package,
        .world = descriptor.wit.world,
        .member = try std.fmt.allocPrint(allocator, "source.{s}", .{producer.source_import_name}),
        .revision = "p3-async-wit-v1",
        .schema_hash = descriptor.wit_sha256 orelse descriptor.locator,
    };
}

fn input_for_recursive_payload(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    payload: *const p3_async_manifest.RecursivePayloadCanonical,
) !producer_payload_plan.Input {
    const identity = try descriptor_identity_for_payload(allocator, descriptor);
    const payload_value_plan = try allocator.create(value_plan.ValuePlan);
    payload_value_plan.* = try value_plan.build(
        allocator,
        identity,
        &payload.source_type,
        .lower,
        payload.measured,
    );
    return .{
        .descriptor_identity = identity,
        .source_type = &payload.source_type,
        .measured = payload.measured,
        .value_plan = payload_value_plan,
        .resource_actions = payload.resource_actions,
        .allocation_limits = &.{},
    };
}

fn normalize_descriptor_payload(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    payload: *const p3_async_manifest.RecursivePayloadCanonical,
) !producer_payload_plan.NormalizedPayload {
    const input = try input_for_recursive_payload(allocator, descriptor, payload);
    return producer_payload_plan.normalize(allocator, input);
}

fn expect_normalized_descriptor_payload(
    allocator: std.mem.Allocator,
    loaded: p3_async_manifest.Registry,
    locator: []const u8,
    member: []const u8,
    root_kind: wit_abi_types.AbiTypeKind,
    allocations: usize,
    resources: usize,
) !void {
    const descriptor = loaded.find(locator, member) orelse return error.TestUnexpectedResult;
    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const normalized = try normalize_descriptor_payload(allocator, descriptor, &payload);
    try std.testing.expectEqual(root_kind, normalized.payload.source_type.kind());
    try std.testing.expectEqual(allocations, normalized.payload.list_allocations.len);
    try std.testing.expectEqual(resources, normalized.ownership.leaves.len);
}

fn converted(
    value: p3_async_manifest.Registry,
    locator: []const u8,
) anyerror!contract.ProducerContract {
    const descriptor = value.find(locator, "consume-via-stream") orelse return error.UnsupportedProducerContract;
    const shape = p3_async_manifest.lowering_shape(descriptor) orelse return error.UnsupportedProducerContract;
    return contract.producer_contract_from_shape(descriptor, shape);
}

const option_resource_variant_cases = [_]wit_abi_layout.VariantCaseMeasurement{
    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
    .{
        .name = "some",
        .tag = 1,
        .payload_required = true,
        .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 },
    },
};
const option_resource_variant_children = [_]marshal_types.MeasuredNode{
    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
};
const option_resource_measured = marshal_types.MeasuredNode{
    .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .cases = &option_resource_variant_cases,
    } },
    .children = &option_resource_variant_children,
};

fn scalar_resource_node() marshal_types.MeasuredNode {
    return .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } };
}

fn measured_variant(
    cases: []const wit_abi_layout.VariantCaseMeasurement,
    children: []const marshal_types.MeasuredNode,
    byte_size: u32,
) marshal_types.MeasuredNode {
    return .{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = byte_size,
            .alignment = 4,
            .cases = cases,
        } },
        .children = children,
    };
}

fn validate_measured_ownership_contract(
    source: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    leaves: []const contract.OwnershipLeaf,
) anyerror!void {
    var plan = try value_plan.build(std.testing.allocator, .{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "consume-via-stream",
        .revision = "variant-ownership-guard-test",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, source, .lower, measured);
    defer plan.deinit();

    const producer = base_contract(.{ .measured = .{
        .source_type = source,
        .measured = measured,
        .value_plan = &plan,
        .list_allocations = &.{},
    } }, leaves, &.{});
    try contract.validate_contract(producer);
}

test "producer contract accepts direct owned record" {
    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "ticket", .core_type = "i32", .offset = 0 },
    };
    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const parents = [_]contract.OwnershipParent{};
    const value = base_contract(.{ .record = record_layout("resource-entry", &fields) }, &leaves, &parents);
    try contract.validate_contract(value);
}

test "producer contract rejects a record field that exceeds measured payload bounds" {
    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "value", .core_type = "i64", .offset = 0 },
    };
    const value = base_contract(.{ .record = .{
        .name = "undersized-record",
        .byte_size = 4,
        .alignment = 4,
        .fields = &fields,
        .source_fields = &.{},
    } }, &.{}, &.{});

    try std.testing.expectError(error.InvalidPayloadLayout, contract.validate_contract(value));
}

test "producer contract rejects an ownership path absent from the measured record" {
    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "ticket", .core_type = "i32", .offset = 0 },
    };
    const wrong_path = [_][]const u8{"missing"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &wrong_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const value = base_contract(.{ .record = record_layout("resource-entry", &fields) }, &leaves, &.{});

    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(value));
}

test "producer contract preserves pair and triple reverse ownership order" {
    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "left", .core_type = "i32", .offset = 0 },
        .{ .name = "middle", .core_type = "i32", .offset = 4 },
        .{ .name = "right", .core_type = "i32", .offset = 8 },
    };
    const left_path = [_][]const u8{"left"};
    const middle_path = [_][]const u8{"middle"};
    const right_path = [_][]const u8{"right"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &left_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
        .{ .path = &middle_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1 },
        .{ .path = &right_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 2 },
    };
    const parents = [_]contract.OwnershipParent{};
    const value = base_contract(.{ .record = record_layout("resource-triple", &fields) }, &leaves, &parents);
    try contract.validate_contract(value);
}

test "producer contract retains nested source path and canonical offset" {
    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "ticket", .core_type = "i32", .offset = 0 },
    };
    const path = [_][]const u8{ "inner", "ticket" };
    const parent_path = [_][]const u8{"inner"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const parents = [_]contract.OwnershipParent{
        .{ .path = &parent_path, .bit = 1 },
    };
    const value = base_contract(.{ .record = record_layout("outer", &fields) }, &leaves, &parents);
    try contract.validate_contract(value);
}

test "producer contract preserves measured list layout" {
    const value = base_contract(.{ .list = .{
        .pointer_offset = 64,
        .length_offset = 68,
        .element_stride = 4,
        .max_items = 3,
    } }, &.{}, &.{});
    try contract.validate_contract(value);
}

test "producer contract validates a recursively measured record tuple list and map value" {
    var u32_type = wit_abi_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_type.deinit();
    var list_type = try wit_abi_types.AbiType.list(std.testing.allocator, &u32_type);
    defer list_type.deinit();
    var tuple_type = try wit_abi_types.AbiType.tuple(std.testing.allocator, &.{ &u32_type, &list_type });
    defer tuple_type.deinit();
    var map_value_type = try wit_abi_types.AbiType.list(std.testing.allocator, &u32_type);
    defer map_value_type.deinit();
    var map_type = try wit_abi_types.AbiType.map(std.testing.allocator, &u32_type, &map_value_type);
    defer map_type.deinit();
    var source = try wit_abi_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "pair", .value = &tuple_type },
        .{ .name = "lookup", .value = &map_type },
    });
    defer source.deinit();

    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .name = "pair", .offset = 0, .byte_size = 16, .alignment = 8, .indirect = null },
                .{ .name = "lookup", .offset = 16, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{
                .layout = .{ .tuple = .{
                    .byte_size = 16,
                    .alignment = 8,
                    .fields = &.{
                        .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                        .{ .offset = 8, .byte_size = 8, .alignment = 4 },
                    },
                } },
                .children = &.{
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    .{
                        .layout = .{ .list = .{
                            .pointer_offset = 0,
                            .length_offset = 4,
                            .element_byte_size = 4,
                            .element_stride = 4,
                            .element_alignment = 4,
                            .ticket_offset = 0,
                            .capacity = 2,
                            .accepted_lengths = &.{ 0, 2 },
                            .allocation = .cabi_realloc,
                            .free = .cabi_realloc,
                        } },
                        .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
                    },
                },
            },
            .{
                .layout = .{ .map = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = 12,
                    .element_stride = 12,
                    .element_alignment = 4,
                    .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                    .value = .{ .offset = 4, .byte_size = 8, .alignment = 4 },
                    .capacity = 2,
                    .accepted_lengths = &.{ 0, 2 },
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = &.{
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    .{
                        .layout = .{ .list = .{
                            .pointer_offset = 0,
                            .length_offset = 4,
                            .element_byte_size = 4,
                            .element_stride = 4,
                            .element_alignment = 4,
                            .ticket_offset = 0,
                            .capacity = 2,
                            .accepted_lengths = &.{ 0, 2 },
                            .allocation = .cabi_realloc,
                            .free = .cabi_realloc,
                        } },
                        .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
                    },
                },
            },
        },
    };
    var measured_plan = try value_plan.build(std.testing.allocator, .{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "source",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &source, .lower, measured);
    defer measured_plan.deinit();

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const normalized = try producer_payload_plan.normalize(arena.allocator(), .{
        .descriptor_identity = measured_plan.descriptor,
        .source_type = &source,
        .measured = measured,
        .value_plan = &measured_plan,
        .resource_actions = &.{},
        .allocation_limits = &.{},
    });
    const producer = base_contract(.{ .measured = normalized.payload }, &.{}, &.{});

    try contract.validate_contract(producer);
    try std.testing.expectEqual(@as(usize, 9), measured_plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 3), measured_plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 3), normalized.payload.list_allocations.len);

    var mismatched_source = producer;
    mismatched_source.payload.measured.source_type = &u32_type;
    try std.testing.expectError(error.InvalidPayloadLayout, contract.validate_contract(mismatched_source));

    const malformed = producer;
    measured_plan.nodes[0].alignment = 3;
    try std.testing.expectError(error.InvalidPayloadLayout, contract.validate_contract(malformed));
}

test "producer contract ties measured owned resources to explicit source paths" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.record(std.testing.allocator, &.{.{ .name = "ticket", .value = &ticket }});
    defer source.deinit();

    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "ticket", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null }},
        } },
        .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
    };
    var measured_plan = try value_plan.build(std.testing.allocator, .{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "source",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &source, .lower, measured);
    defer measured_plan.deinit();

    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const producer = base_contract(.{ .measured = .{
        .source_type = &source,
        .measured = measured,
        .value_plan = &measured_plan,
        .list_allocations = &.{},
    } }, &leaves, &.{});
    try contract.validate_contract(producer);

    var missing_resource_leaf = producer;
    missing_resource_leaf.ownership.leaves = &.{};
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(missing_resource_leaf));

    const missing_path = [_][]const u8{"missing"};
    const invalid_leaves = [_]contract.OwnershipLeaf{
        .{ .path = &missing_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const invalid_producer = base_contract(.{ .measured = producer.payload.measured }, &invalid_leaves, &.{});
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(invalid_producer));

    var wrong_offset_leaves = leaves;
    wrong_offset_leaves[0].handle_offset = 4;
    var wrong_offset_producer = producer;
    wrong_offset_producer.ownership.leaves = &wrong_offset_leaves;
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(wrong_offset_producer));

    var wrong_drop_leaves = leaves;
    wrong_drop_leaves[0].drop_import = "[resource-drop]other";
    var wrong_drop_producer = producer;
    wrong_drop_producer.ownership.leaves = &wrong_drop_leaves;
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(wrong_drop_producer));
}

test "variant ownership guard rejects a resource leaf without a source guard" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.option(std.testing.allocator, &ticket);
    defer source.deinit();

    const path = [_][]const u8{"some"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    try std.testing.expectError(
        error.InvalidOwnershipPath,
        validate_measured_ownership_contract(&source, option_resource_measured, &leaves),
    );
}

test "variant ownership guard requires a measured source contract" {
    const path = [_][]const u8{"ticket"};
    const guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const leaves = [_]contract.OwnershipLeaf{
        .{
            .path = &path,
            .resource = "ticket",
            .handle_offset = 0,
            .drop_import = "[resource-drop]ticket",
            .bit = 0,
            .variant_guards = &guards,
        },
    };
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &leaves, &.{});
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(value));
}

test "variant ownership guard validates the root option case" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.option(std.testing.allocator, &ticket);
    defer source.deinit();

    const path = [_][]const u8{"some"};
    const guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const leaves = [_]contract.OwnershipLeaf{
        .{
            .path = &path,
            .resource = "ticket",
            .handle_offset = 4,
            .drop_import = "[resource-drop]ticket",
            .bit = 0,
            .variant_guards = &guards,
        },
    };
    try validate_measured_ownership_contract(&source, option_resource_measured, &leaves);
}

test "variant ownership guard validates result ok and err cases" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.result(std.testing.allocator, &ticket, &ticket);
    defer source.deinit();

    const cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const children = [_]marshal_types.MeasuredNode{ scalar_resource_node(), scalar_resource_node() };
    const measured = measured_variant(&cases, &children, 8);
    const ok_path = [_][]const u8{"ok"};
    const err_path = [_][]const u8{"err"};
    const ok_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "ok", .tag = 0 },
    };
    const err_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "err", .tag = 1 },
    };
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &ok_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0, .variant_guards = &ok_guards },
        .{ .path = &err_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1, .variant_guards = &err_guards },
    };
    try validate_measured_ownership_contract(&source, measured, &leaves);
}

test "variant ownership guard validates nested root-to-leaf order" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var result = try wit_abi_types.AbiType.result(std.testing.allocator, &ticket, &ticket);
    defer result.deinit();
    var source = try wit_abi_types.AbiType.option(std.testing.allocator, &result);
    defer source.deinit();

    const result_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const result_children = [_]marshal_types.MeasuredNode{ scalar_resource_node(), scalar_resource_node() };
    const result_measured = measured_variant(&result_cases, &result_children, 8);
    const option_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
    };
    const option_children = [_]marshal_types.MeasuredNode{result_measured};
    const measured = measured_variant(&option_cases, &option_children, 12);
    const ok_path = [_][]const u8{ "some", "ok" };
    const err_path = [_][]const u8{ "some", "err" };
    const ok_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
        .{ .variant_path = &.{"some"}, .case_name = "ok", .tag = 0 },
    };
    const err_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
        .{ .variant_path = &.{"some"}, .case_name = "err", .tag = 1 },
    };
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &ok_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 0, .variant_guards = &ok_guards },
        .{ .path = &err_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 1, .variant_guards = &err_guards },
    };
    try validate_measured_ownership_contract(&source, measured, &leaves);
}

test "variant ownership guard validates named cases around payloadless cases" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var source = try wit_abi_types.AbiType.variant(std.testing.allocator, &.{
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
    const children = [_]marshal_types.MeasuredNode{ scalar_resource_node(), scalar_resource_node() };
    const measured = measured_variant(&cases, &children, 8);
    const first_path = [_][]const u8{"first"};
    const second_path = [_][]const u8{"second"};
    const first_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "first", .tag = 2 },
    };
    const second_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "second", .tag = 7 },
    };
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &first_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0, .variant_guards = &first_guards },
        .{ .path = &second_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1, .variant_guards = &second_guards },
    };
    try validate_measured_ownership_contract(&source, measured, &leaves);
}

test "variant ownership guard rejects malformed chains and payloadless paths" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var option = try wit_abi_types.AbiType.option(std.testing.allocator, &ticket);
    defer option.deinit();
    const option_path = [_][]const u8{"some"};

    const extra_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const wrong_name_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "none", .tag = 0 },
    };
    const wrong_tag_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 0 },
    };
    const invalid_guards = [_][]const contract.VariantOwnershipGuard{
        &extra_guards,
        &wrong_name_guards,
        &wrong_tag_guards,
    };
    for (invalid_guards, 0..) |guards, bit| {
        const leaves = [_]contract.OwnershipLeaf{
            .{
                .path = &option_path,
                .resource = "ticket",
                .handle_offset = 4,
                .drop_import = "[resource-drop]ticket",
                .bit = @intCast(bit),
                .variant_guards = guards,
            },
        };
        try std.testing.expectError(
            error.InvalidOwnershipPath,
            validate_measured_ownership_contract(&option, option_resource_measured, &leaves),
        );
    }

    var no_payload = try wit_abi_types.AbiType.variant(std.testing.allocator, &.{
        .{ .tag = 0, .name = "empty", .payload = null },
        .{ .tag = 1, .name = "some", .payload = &ticket },
    });
    defer no_payload.deinit();
    const cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const children = [_]marshal_types.MeasuredNode{scalar_resource_node()};
    const measured = measured_variant(&cases, &children, 8);
    const empty_path = [_][]const u8{"empty"};
    const empty_guard = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "empty", .tag = 0 },
    };
    const no_payload_leaf = [_]contract.OwnershipLeaf{
        .{ .path = &empty_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0, .variant_guards = &empty_guard },
    };
    try std.testing.expectError(
        error.InvalidOwnershipPath,
        validate_measured_ownership_contract(&no_payload, measured, &no_payload_leaf),
    );

    var result = try wit_abi_types.AbiType.result(std.testing.allocator, &ticket, &ticket);
    defer result.deinit();
    var nested_source = try wit_abi_types.AbiType.option(std.testing.allocator, &result);
    defer nested_source.deinit();
    const result_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const result_children = [_]marshal_types.MeasuredNode{ scalar_resource_node(), scalar_resource_node() };
    const result_measured = measured_variant(&result_cases, &result_children, 8);
    const option_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
    };
    const option_children = [_]marshal_types.MeasuredNode{result_measured};
    const nested_measured = measured_variant(&option_cases, &option_children, 12);
    const nested_path = [_][]const u8{ "some", "ok" };
    const nested_err_path = [_][]const u8{ "some", "err" };
    const valid_err_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
        .{ .variant_path = &.{"some"}, .case_name = "err", .tag = 1 },
    };
    const reversed_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{"some"}, .case_name = "ok", .tag = 0 },
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const duplicate_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const nested_candidates = [_][]const contract.VariantOwnershipGuard{ &reversed_guards, &duplicate_guards };
    for (nested_candidates, 0..) |guards, bit| {
        const leaves = [_]contract.OwnershipLeaf{
            .{ .path = &nested_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = @intCast(bit), .variant_guards = guards },
            .{ .path = &nested_err_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 2, .variant_guards = &valid_err_guards },
        };
        try std.testing.expectError(
            error.InvalidOwnershipPath,
            validate_measured_ownership_contract(&nested_source, nested_measured, &leaves),
        );
    }
}

test "producer contract requires ownership parents to name measured aggregate paths" {
    var ticket = try wit_abi_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer ticket.deinit();
    var inner = try wit_abi_types.AbiType.record(std.testing.allocator, &.{.{ .name = "ticket", .value = &ticket }});
    defer inner.deinit();
    var source = try wit_abi_types.AbiType.record(std.testing.allocator, &.{.{ .name = "inner", .value = &inner }});
    defer source.deinit();

    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "inner", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null }},
        } },
        .children = &.{.{
            .layout = .{ .record = .{
                .byte_size = 4,
                .alignment = 4,
                .fields = &.{.{ .name = "ticket", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null }},
            } },
            .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
        }},
    };
    var measured_plan = try value_plan.build(std.testing.allocator, .{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "source",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &source, .lower, measured);
    defer measured_plan.deinit();

    const leaf_path = [_][]const u8{ "inner", "ticket" };
    const parent_path = [_][]const u8{"inner"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &leaf_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const parents = [_]contract.OwnershipParent{.{ .path = &parent_path, .bit = 1 }};
    const producer = base_contract(.{ .measured = .{
        .source_type = &source,
        .measured = measured,
        .value_plan = &measured_plan,
        .list_allocations = &.{},
    } }, &leaves, &parents);
    try contract.validate_contract(producer);

    const missing_parent_path = [_][]const u8{"missing"};
    const invalid_parents = [_]contract.OwnershipParent{.{ .path = &missing_parent_path, .bit = 1 }};
    var invalid = producer;
    invalid.ownership.parents = &invalid_parents;
    try std.testing.expectError(error.InvalidOwnershipParent, contract.validate_contract(invalid));
}

test "producer contract rejects duplicate ownership bits" {
    const path_a = [_][]const u8{"left"};
    const path_b = [_][]const u8{"right"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path_a, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
        .{ .path = &path_b, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &leaves, &.{});
    try std.testing.expectError(error.DuplicateOwnershipBit, contract.validate_contract(value));
}

test "producer contract rejects duplicate ownership paths" {
    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
        .{ .path = &path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1 },
    };
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 8, .alignment = 4 } }, &leaves, &.{});
    try std.testing.expectError(error.DuplicateOwnershipPath, contract.validate_contract(value));
}

test "producer contract rejects zero absence sentinel" {
    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0, .absence_sentinel = 0 },
    };
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &leaves, &.{});
    try std.testing.expectError(error.ZeroHandleAbsenceSentinel, contract.validate_contract(value));
}

test "producer contract rejects missing drop import" {
    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "", .bit = 0 },
    };
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &leaves, &.{});
    try std.testing.expectError(error.MissingDropImport, contract.validate_contract(value));
}

test "producer contract rejects transfer before complete write" {
    const value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &.{}, &.{});
    var invalid = value;
    invalid.ownership.complete_write_required = false;
    try std.testing.expectError(error.TransferBeforeCompleteWrite, contract.validate_contract(invalid));
}

test "producer contract rejects parent cleanup before child" {
    var value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &.{}, &.{});
    value.terminal.cleanup_order = &.{ .frame, .waitable, .stream, .future, .subtask, .list, .resource };
    try std.testing.expectError(error.ParentCleanupBeforeChild, contract.validate_contract(value));
}

test "producer contract conversion admits every registered producer shape" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const locators = [_][]const u8{
        "do:g6-2-owned-record-producer@0.1.0",
        "do:g6-2-owned-record-list-producer@0.1.0",
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "do:g6-2-owned-record-pair-producer@0.1.0",
        "do:g6-2-owned-record-triple-producer@0.1.0",
        "do:g6-2-owned-record-nested-producer@0.1.0",
        "do:g6-2-owned-record-pair-parameterized-producer@0.1.0",
        "do:g6-2-c-min-producer@0.1.0",
        "do:g6-2-c-min-dynamic-producer@0.1.0",
        "do:g6-2-batched-list-producer@0.1.0",
        "do:g6-2-scalar-list-producer@0.1.0",
    };
    for (locators) |locator| {
        const descriptor = loaded.find(locator, "consume-via-stream") orelse return error.TestUnexpectedResult;
        const shape = p3_async_manifest.lowering_shape(descriptor) orelse return error.TestUnexpectedResult;
        const value = try contract.producer_contract_from_shape(descriptor, shape);
        try contract.validate_contract(value);
        try std.testing.expectEqualStrings(locator, value.descriptor_id);
        try std.testing.expectEqualStrings(descriptor.wit_sha256.?, value.descriptor_hash.?);
        try std.testing.expectEqual(@as(u32, 1), value.sink.capacity);
        try std.testing.expectEqualStrings(descriptor.canonical.async_import_module, value.sink.module);
        try std.testing.expectEqualStrings(descriptor.member, value.sink.member);
    }
}

fn expect_runtime_count(
    input: contract.ProducerInputPolicy,
    expected_parameter: []const u8,
    expected_maximum: u32,
) !void {
    switch (input) {
        .runtime_count => |policy| {
            try std.testing.expectEqualStrings(expected_parameter, policy.parameter);
            try std.testing.expectEqual(expected_maximum, policy.maximum);
        },
        else => return error.TestUnexpectedResult,
    }
}

fn expect_runtime_mode(input: contract.ProducerInputPolicy, expected_parameter: []const u8) !void {
    switch (input) {
        .runtime_mode => |policy| try std.testing.expectEqualStrings(expected_parameter, policy.parameter),
        else => return error.TestUnexpectedResult,
    }
}

test "producer input policy normalizes every registered producer route" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const route_locators = [_][]const u8{
        "do:g6-2-c-min-producer@0.1.0",
        "do:g6-2-c-min-dynamic-producer@0.1.0",
        "do:g6-2-batched-list-producer@0.1.0",
        "do:g6-2-owned-record-list-producer@0.1.0",
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "do:g6-2-owned-record-producer@0.1.0",
        "do:g6-2-owned-record-mixed-producer@0.1.0",
        "do:g6-2-owned-record-pair-producer@0.1.0",
        "do:g6-2-owned-record-triple-producer@0.1.0",
        "do:g6-2-owned-record-nested-producer@0.1.0",
        "do:g6-2-owned-record-pair-parameterized-producer@0.1.0",
        "do:g6-2-scalar-list-producer@0.1.0",
    };
    try std.testing.expectEqual(@as(usize, 12), route_locators.len);
    for (route_locators) |locator| {
        _ = try converted(loaded, locator);
    }

    const list_mode = try converted(loaded, "do:g6-2-c-min-producer@0.1.0");
    try expect_runtime_mode(list_mode.input, "u32");

    const dynamic = try converted(loaded, "do:g6-2-c-min-dynamic-producer@0.1.0");
    try expect_runtime_count(dynamic.input, "u32", 3);

    const scalar = try converted(loaded, "do:g6-2-scalar-list-producer@0.1.0");
    try expect_runtime_count(scalar.input, "u32", 3);
    switch (scalar.input) {
        .runtime_count => |policy| try std.testing.expectEqualSlices(u32, &.{ 10, 11, 12, 13, 14 }, policy.control_modes),
        else => return error.TestUnexpectedResult,
    }

    const batched = try converted(loaded, "do:g6-2-batched-list-producer@0.1.0");
    switch (batched.input) {
        .batch => |policy| {
            try std.testing.expectEqualStrings("u32", policy.mode_parameter);
            try std.testing.expectEqualSlices(u32, &.{ 2, 1 }, policy.lengths);
        },
        else => return error.TestUnexpectedResult,
    }

    const mode_locators = [_][]const u8{
        "do:g6-2-c-min-producer@0.1.0",
        "do:g6-2-owned-record-list-producer@0.1.0",
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "do:g6-2-owned-record-producer@0.1.0",
        "do:g6-2-owned-record-mixed-producer@0.1.0",
        "do:g6-2-owned-record-pair-producer@0.1.0",
        "do:g6-2-owned-record-triple-producer@0.1.0",
        "do:g6-2-owned-record-nested-producer@0.1.0",
    };
    for (mode_locators) |locator| {
        const value = try converted(loaded, locator);
        try expect_runtime_mode(value.input, "u32");
    }

    const parameterized = try converted(loaded, "do:g6-2-owned-record-pair-parameterized-producer@0.1.0");
    switch (parameterized.input) {
        .parameterized_pair => |policy| {
            try std.testing.expectEqualStrings("u32", policy.mode_parameter);
            try std.testing.expectEqualStrings("u32", policy.left_seed_parameter);
            try std.testing.expectEqualStrings("u32", policy.right_seed_parameter);
            try std.testing.expectEqual(@as(usize, 3), policy.producer_core_params.len);
            try std.testing.expectEqualStrings("i32", policy.producer_core_params[0]);
            try std.testing.expectEqualStrings("i32", policy.producer_core_params[1]);
            try std.testing.expectEqualStrings("i32", policy.producer_core_params[2]);
            try std.testing.expectEqual(@as(usize, 1), policy.producer_core_results.len);
            try std.testing.expectEqualStrings("i32", policy.producer_core_results[0]);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "producer input policy rejects malformed count batch and parameterized inputs" {
    var value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &.{}, &.{});

    value.input = .{ .runtime_count = .{ .parameter = "u32", .maximum = 0 } };
    try std.testing.expectError(error.InvalidProducerInputPolicy, contract.validate_contract(value));

    value.input = .{ .runtime_count = .{
        .parameter = "u32",
        .maximum = 3,
        .control_modes = &.{ 10, 9 },
    } };
    try std.testing.expectError(error.InvalidProducerInputPolicy, contract.validate_contract(value));

    value.input = .{ .batch = .{ .mode_parameter = "u32", .lengths = &.{} } };
    try std.testing.expectError(error.InvalidProducerInputPolicy, contract.validate_contract(value));

    value.input = .{ .parameterized_pair = .{
        .mode_parameter = "u32",
        .left_seed_parameter = "u32",
        .right_seed_parameter = "u32",
        .producer_core_params = &.{"i32"},
        .producer_core_results = &.{},
    } };
    try std.testing.expectError(error.InvalidProducerInputPolicy, contract.validate_contract(value));
}

test "two-list owned-record producer normalizes independent list allocations" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const value = try converted(loaded, "do:g6-2-owned-record-two-list-producer@0.1.0");
    const record = switch (value.payload) {
        .record => |layout| layout,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("two-list-entry", record.name);
    try std.testing.expectEqual(@as(u32, 20), record.byte_size);
    try std.testing.expectEqual(@as(u32, 4), record.alignment);
    try std.testing.expectEqual(@as(usize, 3), record.fields.len);
    try std.testing.expectEqualStrings("first", record.fields[0].name);
    try std.testing.expectEqual(@as(u32, 0), record.fields[0].offset);
    try std.testing.expectEqualStrings("second", record.fields[1].name);
    try std.testing.expectEqual(@as(u32, 8), record.fields[1].offset);
    try std.testing.expectEqualStrings("ticket", record.fields[2].name);
    try std.testing.expectEqual(@as(u32, 16), record.fields[2].offset);
    try std.testing.expectEqual(@as(usize, 1), value.ownership.leaves.len);
    try std.testing.expectEqualStrings("ticket", value.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 16), value.ownership.leaves[0].handle_offset);
    try std.testing.expectEqual(@as(usize, 2), value.list_allocations.len);
    try std.testing.expectEqualStrings("first", value.list_allocations[0].path[0]);
    try std.testing.expectEqual(@as(u32, 0), value.list_allocations[0].pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), value.list_allocations[0].length_offset);
    try std.testing.expectEqualStrings("second", value.list_allocations[1].path[0]);
    try std.testing.expectEqual(@as(u32, 8), value.list_allocations[1].pointer_offset);
    try std.testing.expectEqual(@as(u32, 12), value.list_allocations[1].length_offset);
}

test "producer contract conversion preserves direct pair and triple ownership facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const pair = try converted(loaded, "do:g6-2-owned-record-pair-producer@0.1.0");
    try std.testing.expectEqual(@as(usize, 2), pair.ownership.leaves.len);
    try std.testing.expectEqualStrings("left", pair.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 0), pair.ownership.leaves[0].handle_offset);
    try std.testing.expectEqual(@as(u8, 0), pair.ownership.leaves[0].bit);
    try std.testing.expectEqualStrings("right", pair.ownership.leaves[1].path[0]);
    try std.testing.expectEqual(@as(u32, 4), pair.ownership.leaves[1].handle_offset);
    try std.testing.expectEqual(@as(u8, 1), pair.ownership.leaves[1].bit);

    const triple = try converted(loaded, "do:g6-2-owned-record-triple-producer@0.1.0");
    try std.testing.expectEqual(@as(usize, 3), triple.ownership.leaves.len);
    try std.testing.expectEqualStrings("left", triple.ownership.leaves[0].path[0]);
    try std.testing.expectEqualStrings("middle", triple.ownership.leaves[1].path[0]);
    try std.testing.expectEqualStrings("right", triple.ownership.leaves[2].path[0]);
    try std.testing.expectEqual(@as(u32, 8), triple.ownership.leaves[2].handle_offset);
}

test "producer contract conversion preserves nested and list facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const nested = try converted(loaded, "do:g6-2-owned-record-nested-producer@0.1.0");
    try std.testing.expectEqual(@as(usize, 1), nested.ownership.leaves.len);
    try std.testing.expectEqual(@as(usize, 2), nested.ownership.leaves[0].path.len);
    try std.testing.expectEqualStrings("inner", nested.ownership.leaves[0].path[0]);
    try std.testing.expectEqualStrings("ticket", nested.ownership.leaves[0].path[1]);
    try std.testing.expectEqual(@as(usize, 1), nested.ownership.parents.len);
    try std.testing.expectEqualStrings("inner", nested.ownership.parents[0].path[0]);
    try std.testing.expectEqual(@as(u32, 0), nested.ownership.leaves[0].handle_offset);

    const list = try converted(loaded, "do:g6-2-c-min-producer@0.1.0");
    switch (list.payload) {
        .list => |layout| {
            try std.testing.expectEqual(@as(u32, 64), layout.pointer_offset);
            try std.testing.expectEqual(@as(u32, 68), layout.length_offset);
            try std.testing.expectEqual(@as(u32, 4), layout.element_stride);
            try std.testing.expectEqual(@as(u32, 3), layout.max_items);
        },
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(@as(usize, 1), list.ownership.leaves.len);
    try std.testing.expectEqual(@as(usize, 1), list.ownership.parents.len);
}

test "producer contract conversion preserves list-owned-record allocation facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const list_owned = try converted(loaded, "do:g6-2-owned-record-list-producer@0.1.0");
    switch (list_owned.payload) {
        .record => |layout| {
            try std.testing.expectEqualStrings("list-entry", layout.name);
            try std.testing.expectEqual(@as(u32, 12), layout.byte_size);
            try std.testing.expectEqual(@as(u32, 8), layout.fields[1].offset);
        },
        else => return error.TestUnexpectedResult,
    }
    try std.testing.expectEqual(@as(usize, 1), list_owned.ownership.leaves.len);
    try std.testing.expectEqualStrings("ticket", list_owned.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 8), list_owned.ownership.leaves[0].handle_offset);
    try std.testing.expectEqual(@as(u8, 0), list_owned.ownership.leaves[0].bit);
    try std.testing.expectEqual(@as(usize, 1), list_owned.list_allocations.len);
    const allocation = list_owned.list_allocations[0];
    try std.testing.expectEqualStrings("values", allocation.path[0]);
    try std.testing.expectEqualStrings("u32", allocation.element_core_type);
    try std.testing.expectEqual(@as(u32, 0), allocation.pointer_offset);
    try std.testing.expectEqual(@as(u32, 4), allocation.length_offset);
    try std.testing.expectEqual(@as(u32, 4), allocation.element_stride);
    try std.testing.expectEqual(@as(u32, 3), allocation.max_items);
    try std.testing.expectEqualStrings("cabi_realloc", allocation.release_import);
    try std.testing.expectEqual(@as(usize, 0), list_owned.ownership.parents.len);
}

test "producer contract rejects invalid list allocation facts" {
    const allocation_path = [_][]const u8{"values"};
    const ticket_path = [_][]const u8{"ticket"};
    const valid = contract.ListAllocation{
        .path = &allocation_path,
        .element_core_type = "u32",
        .pointer_offset = 0,
        .length_offset = 4,
        .element_stride = 4,
        .max_items = 3,
        .release_import = "cabi_realloc",
    };
    const ticket_leaf = [_]contract.OwnershipLeaf{
        .{ .path = &ticket_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    var value = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &ticket_leaf, &.{});
    value.list_allocations = &.{valid};
    try contract.validate_contract(value);

    var empty_path = valid;
    empty_path.path = &.{};
    value.list_allocations = &.{empty_path};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    var empty_type = valid;
    empty_type.element_core_type = "";
    value.list_allocations = &.{empty_type};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    var empty_release = valid;
    empty_release.release_import = "";
    value.list_allocations = &.{empty_release};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    var colliding_offsets = valid;
    colliding_offsets.length_offset = 0;
    value.list_allocations = &.{colliding_offsets};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    var zero_stride = valid;
    zero_stride.element_stride = 0;
    value.list_allocations = &.{zero_stride};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    var zero_capacity = valid;
    zero_capacity.max_items = 0;
    value.list_allocations = &.{zero_capacity};
    try std.testing.expectError(error.InvalidListAllocation, contract.validate_contract(value));

    const duplicate = [_]contract.ListAllocation{ valid, valid };
    value.list_allocations = &duplicate;
    try std.testing.expectError(error.DuplicateListAllocationPath, contract.validate_contract(value));

    var leaf_path = valid;
    leaf_path.path = &ticket_path;
    value.list_allocations = &.{leaf_path};
    try std.testing.expectError(error.ListAllocationOwnershipOverlap, contract.validate_contract(value));
}

test "producer contract conversion preserves dynamic, batched, scalar-list, and parameterized facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const dynamic = try converted(loaded, "do:g6-2-c-min-dynamic-producer@0.1.0");
    try expect_runtime_count(dynamic.input, "u32", 3);

    const batched = try converted(loaded, "do:g6-2-batched-list-producer@0.1.0");
    const batch = switch (batched.input) {
        .batch => |policy| policy,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualSlices(u32, &.{ 2, 1 }, batch.lengths);

    const scalar = try converted(loaded, "do:g6-2-scalar-list-producer@0.1.0");
    try expect_runtime_count(scalar.input, "u32", 3);
    try std.testing.expectEqual(@as(usize, 0), scalar.ownership.leaves.len);

    const parameterized = try converted(loaded, "do:g6-2-owned-record-pair-parameterized-producer@0.1.0");
    switch (parameterized.input) {
        .parameterized_pair => |policy| {
            try std.testing.expectEqualStrings("u32", policy.mode_parameter);
            try std.testing.expectEqualStrings("u32", policy.left_seed_parameter);
            try std.testing.expectEqualStrings("u32", policy.right_seed_parameter);
            try std.testing.expectEqual(@as(usize, 3), policy.producer_core_params.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "producer contract conversion rejects variant and non-producer shapes" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const variant_descriptor = loaded.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse
        return error.TestUnexpectedResult;
    const variant_shape = p3_async_manifest.lowering_shape(variant_descriptor) orelse return error.TestUnexpectedResult;
    try std.testing.expectError(
        error.UnsupportedProducerContract,
        contract.producer_contract_from_shape(variant_descriptor, variant_shape),
    );

    const non_producer = loaded.find("do:record-stream-probe@0.1.0", "read-via-stream") orelse
        return error.TestUnexpectedResult;
    const non_producer_shape = p3_async_manifest.lowering_shape(non_producer) orelse return error.TestUnexpectedResult;
    try std.testing.expectError(
        error.UnsupportedProducerContract,
        contract.producer_contract_from_shape(non_producer, non_producer_shape),
    );
}

test "producer contract conversion rejects borrowed and malformed nested facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const descriptor = loaded.find("do:g6-2-owned-record-producer@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    var borrowed_field = descriptor.canonical.record_layout.?.source_fields[0];
    borrowed_field.ownership = .borrow;
    var borrowed_sources = [_]p3_async_manifest.RecordSourceField{borrowed_field};
    var borrowed_layout = descriptor.canonical.record_layout.?;
    borrowed_layout.source_fields = &borrowed_sources;
    const borrowed_shape = p3_async_manifest.OwnedRecordStreamProducerShape{
        .element = "resource-entry",
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = descriptor.canonical.stream.?,
        .record_layout = borrowed_layout,
        .producer = descriptor.canonical.producer.?,
    };
    try std.testing.expectError(
        error.UnsupportedProducerContract,
        contract.producer_contract_from_shape(descriptor, .{ .owned_record_stream_producer = borrowed_shape }),
    );

    const nested_descriptor = loaded.find("do:g6-2-owned-record-nested-producer@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    var nested_shape = switch (p3_async_manifest.lowering_shape(nested_descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_nested_stream_producer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    var nested_source = nested_shape.record_layout.source_fields[0];
    var nested_leaf = nested_source.nested_fields[0];
    nested_leaf.name = "wrong";
    var nested_leaves = [_]p3_async_manifest.RecordNestedField{nested_leaf};
    nested_source.nested_fields = &nested_leaves;
    var nested_sources = [_]p3_async_manifest.RecordSourceField{nested_source};
    nested_shape.record_layout.source_fields = &nested_sources;
    try std.testing.expectError(
        error.UnsupportedProducerContract,
        contract.producer_contract_from_shape(
            nested_descriptor,
            .{ .record_resource_nested_stream_producer = nested_shape },
        ),
    );
}

test "producer contract conversion rejects a seventh nested level" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const descriptor = loaded.find("do:g6-2-owned-record-nested-producer@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    var shape = switch (p3_async_manifest.lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_nested_stream_producer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const leaf = shape.record_layout.source_fields[0].nested_fields[0];
    var level_6 = [_]p3_async_manifest.RecordNestedField{leaf};
    var level_5 = [_]p3_async_manifest.RecordNestedField{.{ .name = "ticket", .source_type = "inner", .storage = &.{}, .nested_fields = &level_6 }};
    var level_4 = [_]p3_async_manifest.RecordNestedField{.{ .name = "ticket", .source_type = "inner", .storage = &.{}, .nested_fields = &level_5 }};
    var level_3 = [_]p3_async_manifest.RecordNestedField{.{ .name = "ticket", .source_type = "inner", .storage = &.{}, .nested_fields = &level_4 }};
    var level_2 = [_]p3_async_manifest.RecordNestedField{.{ .name = "ticket", .source_type = "inner", .storage = &.{}, .nested_fields = &level_3 }};
    var level_1 = [_]p3_async_manifest.RecordNestedField{.{ .name = "ticket", .source_type = "inner", .storage = &.{}, .nested_fields = &level_2 }};
    var outer = shape.record_layout.source_fields[0];
    outer.nested_fields = &level_1;
    var sources = [_]p3_async_manifest.RecordSourceField{outer};
    shape.record_layout.source_fields = &sources;

    try std.testing.expectError(
        error.UnsupportedProducerContract,
        contract.producer_contract_from_shape(
            descriptor,
            .{ .record_resource_nested_stream_producer = shape },
        ),
    );
}

test "producer payload normalizer aligns ABI type measured tree and ValuePlan" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    const cases = [_]struct {
        locator: []const u8,
        root_kind: wit_abi_types.AbiTypeKind,
        allocations: usize,
        resources: usize,
    }{
        .{ .locator = "do:recursive-producer@0.1.0", .root_kind = .record, .allocations = 2, .resources = 1 },
        .{ .locator = "do:recursive-producer-list-entry@0.1.0", .root_kind = .record, .allocations = 1, .resources = 1 },
        .{ .locator = "do:recursive-producer-scalar@0.1.0", .root_kind = .scalar, .allocations = 0, .resources = 0 },
        .{ .locator = "do:recursive-producer-option-u32@0.1.0", .root_kind = .option, .allocations = 0, .resources = 0 },
        .{ .locator = "do:recursive-producer-option-text@0.1.0", .root_kind = .option, .allocations = 0, .resources = 0 },
        .{ .locator = "do:recursive-producer-option-list@0.1.0", .root_kind = .option, .allocations = 1, .resources = 0 },
        .{ .locator = "do:recursive-producer-option-resource@0.1.0", .root_kind = .option, .allocations = 0, .resources = 1 },
        .{ .locator = "do:recursive-producer-tuple-list@0.1.0", .root_kind = .tuple, .allocations = 1, .resources = 0 },
    };

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    for (cases) |case| {
        try expect_normalized_descriptor_payload(
            allocator,
            loaded,
            case.locator,
            "consume-via-stream",
            case.root_kind,
            case.allocations,
            case.resources,
        );
    }
}

test "producer payload normalizer derives active variant guards and list cleanup" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const option_descriptor = loaded.find("do:recursive-producer-option-resource@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const option_payload = option_descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const option = try normalize_descriptor_payload(allocator, option_descriptor, &option_payload);
    const option_variant = switch (option.payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(usize, 2), option_variant.cases.len);
    try std.testing.expect(!option_variant.cases[0].payload_required);
    try std.testing.expect(option_variant.cases[0].payload == null);
    try std.testing.expectEqual(@as(usize, 1), option.ownership.leaves.len);
    try std.testing.expectEqualStrings("some", option.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(usize, 1), option.ownership.leaves[0].variant_guards.len);
    try std.testing.expectEqual(@as(u32, 1), option.ownership.leaves[0].variant_guards[0].tag);
    try std.testing.expectEqualStrings("some", option.ownership.leaves[0].variant_guards[0].case_name);

    const list_descriptor = loaded.find("do:recursive-producer-option-list@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const list_payload = list_descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const list = try normalize_descriptor_payload(allocator, list_descriptor, &list_payload);
    try std.testing.expectEqual(@as(usize, 1), list.payload.list_allocations.len);
    const list_allocation = list.payload.list_allocations[0];
    try std.testing.expectEqualStrings("list", @tagName(list_allocation.kind));
    try std.testing.expectEqual(@as(usize, 1), list_allocation.path.len);
    try std.testing.expectEqualStrings("some", list_allocation.path[0]);
    try std.testing.expectEqual(@as(u32, 3), list_allocation.max_items);
    try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, list_allocation.free);

    const map_descriptor = loaded.find("do:recursive-producer@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const map_payload = map_descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const map = try normalize_descriptor_payload(allocator, map_descriptor, &map_payload);
    try std.testing.expectEqual(@as(usize, 2), map.payload.list_allocations.len);
    var saw_map = false;
    var saw_nested_list = false;
    for (map.payload.list_allocations) |allocation| {
        if (std.mem.eql(u8, @tagName(allocation.kind), "map")) {
            saw_map = true;
            try std.testing.expectEqual(@as(usize, 2), allocation.path.len);
            try std.testing.expectEqualStrings("data", allocation.path[0]);
            try std.testing.expectEqualStrings("pairs", allocation.path[1]);
        }
        if (std.mem.eql(u8, @tagName(allocation.kind), "list")) {
            saw_nested_list = true;
            try std.testing.expectEqual(@as(usize, 4), allocation.path.len);
            try std.testing.expectEqualStrings("data", allocation.path[0]);
            try std.testing.expectEqualStrings("pairs", allocation.path[1]);
            try std.testing.expectEqualStrings("value", allocation.path[2]);
            try std.testing.expectEqualStrings("1", allocation.path[3]);
        }
    }
    try std.testing.expect(saw_map);
    try std.testing.expect(saw_nested_list);

    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    var named_variant = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "empty", .payload = null },
        .{ .tag = 2, .name = "first", .payload = &ticket },
        .{ .tag = 4, .name = "spacer", .payload = null },
        .{ .tag = 7, .name = "second", .payload = &ticket },
    });
    const named_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "first", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "spacer", .tag = 4, .payload_required = false, .payload = null },
        .{ .name = "second", .tag = 7, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const handle = scalar_resource_node();
    const named_children = [_]marshal_types.MeasuredNode{ handle, handle };
    const named_measured = measured_variant(&named_cases, &named_children, 8);
    const identity = value_plan.DescriptorIdentity{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "make-event",
        .revision = "producer-payload-normalizer-test",
        .schema_hash = "sha256:test-producer-payload-v1",
    };
    var named_plan = try value_plan.build(allocator, identity, &named_variant, .lower, named_measured);
    const first_path = [_][]const u8{"first"};
    const second_path = [_][]const u8{"second"};
    const actions = [_]p3_async_manifest.RecursivePayloadResourceAction{
        .{ .path = &first_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
        .{ .path = &second_path, .resource = "ticket", .drop_import = "[resource-drop]ticket" },
    };
    const normalized = try producer_payload_plan.normalize(allocator, .{
        .descriptor_identity = identity,
        .source_type = &named_variant,
        .measured = named_measured,
        .value_plan = &named_plan,
        .resource_actions = &actions,
        .allocation_limits = &.{},
    });
    try std.testing.expectEqual(@as(usize, 2), normalized.ownership.leaves.len);
    try std.testing.expectEqualStrings("ticket", normalized.ownership.leaves[0].resource);
    try std.testing.expectEqualStrings("ticket", normalized.ownership.leaves[1].resource);
    try std.testing.expectEqualStrings("first", normalized.ownership.leaves[0].path[0]);
    try std.testing.expectEqualStrings("second", normalized.ownership.leaves[1].path[0]);
    try std.testing.expectEqual(@as(u8, 0), normalized.ownership.leaves[0].bit);
    try std.testing.expectEqual(@as(u8, 1), normalized.ownership.leaves[1].bit);
    try std.testing.expectEqual(@as(u32, 2), normalized.ownership.leaves[0].variant_guards[0].tag);
    try std.testing.expectEqual(@as(u32, 7), normalized.ownership.leaves[1].variant_guards[0].tag);
    try std.testing.expectEqual(@as(usize, 2), named_plan.cleanup_ledger.entries.len);
    try std.testing.expect(named_plan.cleanup_ledger.entries[0].index != named_plan.cleanup_ledger.entries[1].index);
    try std.testing.expect(named_plan.cleanup_ledger.entries[0].node_index > named_plan.cleanup_ledger.entries[1].node_index);

    var result_ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    var result_type = try wit_abi_types.AbiType.result(allocator, null, &result_ticket);
    const result_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "ok", .tag = 0, .payload_required = false, .payload = null },
        .{
            .name = "err",
            .tag = 1,
            .payload_required = true,
            .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 },
        },
    };
    const result_children = [_]marshal_types.MeasuredNode{scalar_resource_node()};
    const result_measured = measured_variant(&result_cases, &result_children, 8);
    const result_plan = try allocator.create(value_plan.ValuePlan);
    result_plan.* = try value_plan.build(allocator, identity, &result_type, .lower, result_measured);
    const result_path = [_][]const u8{"err"};
    const result_actions = [_]p3_async_manifest.RecursivePayloadResourceAction{.{
        .path = &result_path,
        .resource = "ticket",
        .drop_import = "[resource-drop]ticket",
    }};
    const result_normalized = try producer_payload_plan.normalize(allocator, .{
        .descriptor_identity = identity,
        .source_type = &result_type,
        .measured = result_measured,
        .value_plan = result_plan,
        .resource_actions = &result_actions,
        .allocation_limits = &.{},
    });
    try std.testing.expectEqual(@as(usize, 1), result_normalized.ownership.leaves.len);
    try std.testing.expectEqualStrings("err", result_normalized.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 1), result_normalized.ownership.leaves[0].variant_guards[0].tag);
}

test "producer payload normalizer handles a root resource leaf" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const identity = value_plan.DescriptorIdentity{
        .package = "do:test-producer@0.1.0",
        .world = "producer",
        .member = "source",
        .revision = "producer-payload-normalizer-test",
        .schema_hash = "sha256:test-producer-payload-v1",
    };
    var plan = try value_plan.build(allocator, identity, &ticket, .lower, measured);
    const action = [_]p3_async_manifest.RecursivePayloadResourceAction{.{
        .path = &.{},
        .resource = "ticket",
        .drop_import = "[resource-drop]ticket",
    }};

    const normalized = try producer_payload_plan.normalize(allocator, .{
        .descriptor_identity = identity,
        .source_type = &ticket,
        .measured = measured,
        .value_plan = &plan,
        .resource_actions = &action,
        .allocation_limits = &.{},
    });
    try std.testing.expectEqual(@as(usize, 1), normalized.ownership.leaves.len);
    try std.testing.expectEqual(@as(usize, 0), normalized.ownership.leaves[0].path.len);
    try std.testing.expectEqual(@as(u32, 0), normalized.ownership.leaves[0].handle_offset);
    try std.testing.expectEqual(@as(usize, 0), normalized.ownership.parents.len);
}

test "producer contract rejects drifted measured list allocation facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const descriptor = loaded.find("do:recursive-producer-option-list@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const recursive_payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const input = try input_for_recursive_payload(allocator, descriptor, &recursive_payload);
    const normalized = try producer_payload_plan.normalize(allocator, input);
    const valid = base_contract(.{ .measured = normalized.payload }, &.{}, &.{});
    try contract.validate_contract(valid);

    var missing_allocation = normalized.payload;
    missing_allocation.list_allocations = &.{};
    try std.testing.expectError(
        error.InvalidListAllocation,
        contract.validate_contract(base_contract(.{ .measured = missing_allocation }, &.{}, &.{})),
    );

    var over_capacity_allocation = normalized.payload.list_allocations[0];
    over_capacity_allocation.max_items += 1;
    const over_capacity_allocations = [_]contract.PayloadListAllocation{over_capacity_allocation};
    var over_capacity = normalized.payload;
    over_capacity.list_allocations = &over_capacity_allocations;
    try std.testing.expectError(
        error.InvalidListAllocation,
        contract.validate_contract(base_contract(.{ .measured = over_capacity }, &.{}, &.{})),
    );

    var wrong_pointer_allocation = normalized.payload.list_allocations[0];
    wrong_pointer_allocation.pointer_offset += 16;
    const wrong_pointer_allocations = [_]contract.PayloadListAllocation{wrong_pointer_allocation};
    var wrong_pointer = normalized.payload;
    wrong_pointer.list_allocations = &wrong_pointer_allocations;
    try std.testing.expectError(
        error.InvalidListAllocation,
        contract.validate_contract(base_contract(.{ .measured = wrong_pointer }, &.{}, &.{})),
    );

    var wrong_element_words = [_]wit_abi_layout.CoreWord{.i64};
    var wrong_word_allocation = normalized.payload.list_allocations[0];
    wrong_word_allocation.element_core_words = &wrong_element_words;
    const wrong_word_allocations = [_]contract.PayloadListAllocation{wrong_word_allocation};
    var wrong_words = normalized.payload;
    wrong_words.list_allocations = &wrong_word_allocations;
    try std.testing.expectError(
        error.InvalidListAllocation,
        contract.validate_contract(base_contract(.{ .measured = wrong_words }, &.{}, &.{})),
    );
}

test "producer contract ties measured payload to its descriptor hash" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const descriptor = loaded.find("do:recursive-producer-option-list@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const recursive_payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const input = try input_for_recursive_payload(allocator, descriptor, &recursive_payload);
    const normalized = try producer_payload_plan.normalize(allocator, input);
    var producer = base_contract(.{ .measured = normalized.payload }, &.{}, &.{});
    producer.descriptor_hash = descriptor.wit_sha256;
    try contract.validate_contract(producer);

    producer.descriptor_hash = "sha256:wrong";
    try std.testing.expectError(error.InvalidContract, contract.validate_contract(producer));
}

test "producer payload normalizer rejects incomplete or mismatched facts" {
    var loaded = try registry();
    defer loaded.deinit(std.testing.allocator);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const descriptor = loaded.find("do:recursive-producer-option-resource@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    const original = try input_for_recursive_payload(allocator, descriptor, &payload);

    var identity_drift = original;
    identity_drift.descriptor_identity.member = "other.member";
    try std.testing.expectError(error.DescriptorIdentityMismatch, producer_payload_plan.normalize(allocator, identity_drift));

    const mutable_plan = @constCast(original.value_plan);
    mutable_plan.resources[0].path[0] = 0;
    try std.testing.expectError(error.ValuePlanMismatch, producer_payload_plan.normalize(allocator, original));

    const fresh_plan_input = try input_for_recursive_payload(allocator, descriptor, &payload);
    var child_count_drift = fresh_plan_input;
    child_count_drift.measured.children = &.{};
    try std.testing.expectError(error.SourceMeasuredMismatch, producer_payload_plan.normalize(allocator, child_count_drift));

    var tag_drift = fresh_plan_input;
    var variant = switch (tag_drift.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    var tag_cases = [_]wit_abi_layout.VariantCaseMeasurement{ variant.cases[0], variant.cases[1] };
    tag_cases[1].tag = 2;
    variant.cases = &tag_cases;
    tag_drift.measured.layout = .{ .variant = variant };
    try std.testing.expectError(error.SourceMeasuredMismatch, producer_payload_plan.normalize(allocator, tag_drift));

    var case_name_drift = fresh_plan_input;
    var named_variant = switch (case_name_drift.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    var named_cases = [_]wit_abi_layout.VariantCaseMeasurement{ named_variant.cases[0], named_variant.cases[1] };
    named_cases[1].name = "other";
    named_variant.cases = &named_cases;
    case_name_drift.measured.layout = .{ .variant = named_variant };
    try std.testing.expectError(error.SourceMeasuredMismatch, producer_payload_plan.normalize(allocator, case_name_drift));

    var offset_drift = fresh_plan_input;
    var offset_variant = switch (offset_drift.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    var offset_cases = [_]wit_abi_layout.VariantCaseMeasurement{ offset_variant.cases[0], offset_variant.cases[1] };
    var payload_measurement = offset_cases[1].payload.?;
    payload_measurement.offset = 8;
    offset_cases[1].payload = payload_measurement;
    offset_variant.cases = &offset_cases;
    offset_drift.measured.layout = .{ .variant = offset_variant };
    try std.testing.expectError(error.SourceMeasuredMismatch, producer_payload_plan.normalize(allocator, offset_drift));

    var alignment_drift = fresh_plan_input;
    var alignment_variant = switch (alignment_drift.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    alignment_variant.alignment = 8;
    alignment_drift.measured.layout = .{ .variant = alignment_variant };
    try std.testing.expectError(error.ValuePlanMismatch, producer_payload_plan.normalize(allocator, alignment_drift));

    var core_drift = fresh_plan_input;
    var changed_child = core_drift.measured.children[0];
    var scalar = switch (changed_child.layout) {
        .scalar => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    scalar.core_type = .i64;
    changed_child.layout = .{ .scalar = scalar };
    const core_children = [_]marshal_types.MeasuredNode{changed_child};
    core_drift.measured.children = &core_children;
    try std.testing.expectError(error.SourceMeasuredMismatch, producer_payload_plan.normalize(allocator, core_drift));

    const wrong_path = [_][]const u8{"missing"};
    const wrong_action = [_]p3_async_manifest.RecursivePayloadResourceAction{.{
        .path = &wrong_path,
        .resource = "ticket",
        .drop_import = "[resource-drop]ticket",
    }};
    var unknown_action = fresh_plan_input;
    unknown_action.resource_actions = &wrong_action;
    try std.testing.expectError(error.UnknownResourceAction, producer_payload_plan.normalize(allocator, unknown_action));

    const duplicate_action = [_]p3_async_manifest.RecursivePayloadResourceAction{ fresh_plan_input.resource_actions[0], fresh_plan_input.resource_actions[0] };
    var duplicate_path = fresh_plan_input;
    duplicate_path.resource_actions = &duplicate_action;
    try std.testing.expectError(error.DuplicateOwnershipPath, producer_payload_plan.normalize(allocator, duplicate_path));

    const incomplete_ledger = @constCast(fresh_plan_input.value_plan);
    incomplete_ledger.cleanup_ledger.entries = &.{};
    try std.testing.expectError(error.IncompleteCleanupLedger, producer_payload_plan.normalize(allocator, fresh_plan_input));

    const list_descriptor = loaded.find("do:recursive-producer-option-list@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    const list_payload = list_descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    var list_input = try input_for_recursive_payload(allocator, list_descriptor, &list_payload);
    const list_path = [_][]const u8{"some"};
    const invalid_limit = [_]producer_payload_plan.AllocationLimit{.{ .path = &list_path, .maximum = 0 }};
    list_input.allocation_limits = &invalid_limit;
    try std.testing.expectError(error.InvalidAllocationLimit, producer_payload_plan.normalize(allocator, list_input));

    var borrowed_resource = try wit_abi_types.AbiType.resource(allocator, "ticket", .borrow);
    var borrowed_option = try wit_abi_types.AbiType.option(allocator, &borrowed_resource);
    const borrowed_identity = try descriptor_identity_for_payload(allocator, descriptor);
    const borrowed_plan = try allocator.create(value_plan.ValuePlan);
    borrowed_plan.* = try value_plan.build(allocator, borrowed_identity, &borrowed_option, .lower, payload.measured);
    var borrowed_input = fresh_plan_input;
    borrowed_input.source_type = &borrowed_option;
    borrowed_input.value_plan = borrowed_plan;
    try std.testing.expectError(error.BorrowedResource, producer_payload_plan.normalize(allocator, borrowed_input));

    var indirect_measured = payload.measured;
    var indirect_variant = switch (indirect_measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    const indirect_words = [_]wit_abi_layout.CoreWord{.i64};
    indirect_variant.indirect = .{ .core_words = &indirect_words, .allocation = .cabi_realloc, .free = .cabi_realloc };
    indirect_measured.layout = .{ .variant = indirect_variant };
    const indirect_plan = try allocator.create(value_plan.ValuePlan);
    indirect_plan.* = try value_plan.build(
        allocator,
        fresh_plan_input.descriptor_identity,
        &payload.source_type,
        .lower,
        indirect_measured,
    );
    var unsupported_indirect = fresh_plan_input;
    unsupported_indirect.measured = indirect_measured;
    unsupported_indirect.value_plan = indirect_plan;
    try std.testing.expectError(error.UnsupportedIndirectFacts, producer_payload_plan.normalize(allocator, unsupported_indirect));

    const resource_path = [_][]const u8{"some"};
    const resource_guards = [_]contract.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
    };
    const resource_leaves = [_]contract.OwnershipLeaf{.{
        .path = &resource_path,
        .resource = "ticket",
        .handle_offset = indirect_plan.nodes[indirect_plan.resources[0].node_index].offset,
        .drop_import = "[resource-drop]ticket",
        .bit = 0,
        .variant_guards = &resource_guards,
    }};
    const indirect_payload = contract.PayloadPlan{
        .source_type = &payload.source_type,
        .measured = indirect_measured,
        .value_plan = indirect_plan,
        .list_allocations = &.{},
    };
    try std.testing.expectError(
        error.InvalidPayloadLayout,
        contract.validate_contract(base_contract(.{ .measured = indirect_payload }, &resource_leaves, &.{})),
    );
}

test "generic producer conformance matrix covers every registered producer descriptor" {
    var producer_registry = try p3_async_manifest.Registry.load(
        std.testing.allocator,
        @embedFile("p3_async_registry.json"),
    );
    defer producer_registry.deinit(std.testing.allocator);

    var producer_count: usize = 0;
    for (producer_registry.descriptors) |descriptor| {
        if (descriptor.canonical.producer_entry_params.len == 0) continue;
        producer_count += 1;
        try std.testing.expect(descriptor.canonical.output_construction != null);
        try std.testing.expect(descriptor.canonical.stream != null);
    }
    try std.testing.expectEqual(@as(usize, 20), producer_count);
}
