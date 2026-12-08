const std = @import("std");
const p3_async_manifest = @import("p3_async_manifest.zig");
const contract = @import("codegen_component_producer_contract.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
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
    };
}

fn registry() !p3_async_manifest.Registry {
    return p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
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

    var producer = base_contract(.measured, leaves, &.{});
    producer.measured_payload = .{ .source_type = source, .value_plan = &plan };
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

    var producer = base_contract(.{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } }, &.{}, &.{});
    producer.measured_payload = .{ .source_type = &source, .value_plan = &measured_plan };

    try contract.validate_contract(producer);
    try std.testing.expectEqual(@as(usize, 9), measured_plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 3), measured_plan.linear_assets.len);

    var mismatched_source = producer;
    mismatched_source.measured_payload.?.source_type = &u32_type;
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

    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "ticket", .core_type = "i32", .offset = 0 },
    };
    const path = [_][]const u8{"ticket"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    var producer = base_contract(.{ .record = record_layout("resource-entry", &fields) }, &leaves, &.{});
    producer.measured_payload = .{ .source_type = &source, .value_plan = &measured_plan };
    try contract.validate_contract(producer);

    const missing_path = [_][]const u8{"missing"};
    const invalid_leaves = [_]contract.OwnershipLeaf{
        .{ .path = &missing_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const invalid = base_contract(.{ .record = record_layout("resource-entry", &fields) }, &invalid_leaves, &.{});
    var invalid_producer = invalid;
    invalid_producer.measured_payload = producer.measured_payload;
    try std.testing.expectError(error.InvalidOwnershipPath, contract.validate_contract(invalid_producer));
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

    const fields = [_]p3_async_manifest.RecordField{
        .{ .name = "ticket", .core_type = "i32", .offset = 0 },
    };
    const leaf_path = [_][]const u8{ "inner", "ticket" };
    const parent_path = [_][]const u8{"inner"};
    const leaves = [_]contract.OwnershipLeaf{
        .{ .path = &leaf_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    };
    const parents = [_]contract.OwnershipParent{.{ .path = &parent_path, .bit = 1 }};
    var producer = base_contract(.{ .record = record_layout("resource-entry", &fields) }, &leaves, &parents);
    producer.measured_payload = .{ .source_type = &source, .value_plan = &measured_plan };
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
    try std.testing.expectEqualStrings("u32", dynamic.runtime_count_param.?);
    try std.testing.expectEqual(@as(u32, 3), dynamic.runtime_max.?);

    const batched = try converted(loaded, "do:g6-2-batched-list-producer@0.1.0");
    try std.testing.expectEqual(@as(u32, 2), batched.batch_count.?);
    try std.testing.expectEqualSlices(u32, &.{ 2, 1 }, batched.batch_lengths);

    const scalar = try converted(loaded, "do:g6-2-scalar-list-producer@0.1.0");
    try std.testing.expectEqualStrings("u32", scalar.runtime_count_param.?);
    try std.testing.expectEqual(@as(usize, 0), scalar.ownership.leaves.len);

    const parameterized = try converted(loaded, "do:g6-2-owned-record-pair-parameterized-producer@0.1.0");
    try std.testing.expectEqualStrings("u32", parameterized.runtime_mode_param.?);
    try std.testing.expectEqualStrings("u32", parameterized.left_seed_param.?);
    try std.testing.expectEqualStrings("u32", parameterized.right_seed_param.?);
    try std.testing.expectEqual(@as(usize, 3), parameterized.producer_core_params.len);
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
