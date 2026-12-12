const std = @import("std");
const facts = @import("codegen_component_producer_facts.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const lifecycle_state = @import("codegen_component_producer_lifecycle.zig");
const state_ir = @import("codegen_component_producer_state_ir.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");

const path = [_][]const u8{"ticket"};
const fields = [_]facts.FrameFact{
    .{ .name = "tag", .offset = 0, .width = 4, .alignment = 4, .role = .result_tag },
    .{ .name = "state", .offset = 4, .width = 4, .alignment = 4, .role = .ownership_state },
};
const ownership = [_]facts.OwnershipFact{.{ .name = "ticket", .encoding = .scalar, .state_offset = 4, .guest_value = 1, .transferred_value = 2, .released_value = 3 }};
const bindings = [_]facts.CanonicalBinding{.{ .name = "payload", .canonical_offset = 0, .payload_size = 4, .frame_offset = 0, .width = 4 }};
const lifecycle = [_]facts.LifecycleAnchor{.{ .name = "life", .required_text = &.{ "acquire", "transfer" }, .ordered_anchors = &.{ "acquire", "transfer" } }};
const markers = [_]facts.MarkerBinding{.{ .name = "descriptor", .expected_value = "test-descriptor" }};
const list_values_path = [_][]const u8{"values"};
const list_fields = [_]facts.FrameFact{
    .{ .name = "tag", .offset = 0, .width = 4, .alignment = 4, .role = .result_tag },
    .{ .name = "state", .offset = 4, .width = 4, .alignment = 4, .role = .ownership_state },
    .{ .name = "list-pointer", .offset = 8, .width = 4, .alignment = 4, .role = .list_pointer },
    .{ .name = "list-length", .offset = 12, .width = 4, .alignment = 4, .role = .list_length },
    .{ .name = "list-element-area", .offset = 16, .width = 4, .alignment = 4, .role = .list_element_area },
};
const list_bindings = [_]facts.CanonicalBinding{
    .{ .name = "list-pointer", .canonical_offset = 0, .payload_size = 8, .frame_offset = 8, .width = 4 },
    .{ .name = "list-length", .canonical_offset = 4, .payload_size = 8, .frame_offset = 12, .width = 4 },
};
const record_fields = [_]p3_async_manifest.RecordField{.{ .name = "ticket", .core_type = "i32", .offset = 0 }};
const record_source_fields = [_]p3_async_manifest.RecordSourceField{.{
    .name = "ticket",
    .source_type = "ticket",
    .storage = &.{"ticket"},
    .ownership = .own,
    .resource = "ticket",
    .drop_import = "drop",
}};
const record_frame_fields = [_]facts.FrameFact{
    .{ .name = "tag", .offset = 0, .width = 4, .alignment = 4, .role = .result_tag },
    .{ .name = "state", .offset = 4, .width = 4, .alignment = 4, .role = .ownership_state },
    .{ .name = "ticket", .offset = 8, .width = 4, .alignment = 4, .role = .resource_handle },
};
const record_bindings = [_]facts.CanonicalBinding{.{ .name = "ticket", .canonical_offset = 0, .payload_size = 4, .frame_offset = 8, .width = 4 }};
const option_resource_cases = [_]wit_abi_layout.VariantCaseMeasurement{
    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
    .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
};
const option_resource_children = [_]marshal_types.MeasuredNode{
    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
};
const option_resource_measured = marshal_types.MeasuredNode{
    .layout = .{ .variant = .{ .tag_offset = 0, .payload_offset = 4, .byte_size = 8, .alignment = 4, .cases = &option_resource_cases } },
    .children = &option_resource_children,
};
const option_resource_path = [_][]const u8{"some"};
const option_resource_guards = [_]producer_contract.VariantOwnershipGuard{
    .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
};
const option_resource_leaves = [_]producer_contract.OwnershipLeaf{
    .{ .path = &option_resource_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0, .variant_guards = &option_resource_guards },
};

const OptionResourceFixture = struct {
    source: wit_abi_types.AbiType,
    plan: value_plan.ValuePlan,

    fn init(allocator: std.mem.Allocator) !OptionResourceFixture {
        var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
        defer ticket.deinit();
        var source = try wit_abi_types.AbiType.option(allocator, &ticket);
        errdefer source.deinit();
        var plan = try value_plan.build(allocator, .{
            .package = "do:test-producer@0.1.0",
            .world = "producer",
            .member = "consume-via-stream",
            .revision = "variant-ownership-guard-test",
            .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        }, &source, .lower, option_resource_measured);
        errdefer plan.deinit();
        return .{ .source = source, .plan = plan };
    }

    fn with_contract(self: *const OptionResourceFixture, base: producer_contract.ProducerContract) producer_contract.ProducerContract {
        var guarded = base;
        guarded.payload = .{ .measured = .{
            .source_type = &self.source,
            .measured = option_resource_measured,
            .value_plan = &self.plan,
            .list_allocations = &.{},
        } };
        guarded.ownership.leaves = &option_resource_leaves;
        guarded.ownership.parents = &.{};
        return guarded;
    }

    fn deinit(self: *OptionResourceFixture) void {
        self.plan.deinit();
        self.source.deinit();
    }
};

fn contract() producer_contract.ProducerContract {
    return .{
        .descriptor_id = "test-descriptor",
        .source = .{ .module = "source", .import_name = "read", .core_params = &.{}, .core_results = &.{} },
        .sink = .{ .module = "sink", .member = "write", .capacity = 1, .read_import = "read", .write_import = "write", .drop_import = "drop" },
        .payload = .{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } },
        .ownership = .{ .leaves = &.{.{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "drop", .bit = 0 }}, .parents = &.{} },
        .terminal = .{ .close_action = "close", .abort_action = null, .cancel_action = "cancel", .cleanup_order = &.{.resource} },
        .input = .{ .none = {} },
    };
}

fn input() state_ir.FrameMapInput {
    return .{ .route_id = "test-route", .descriptor_id = "test-descriptor", .contract = contract(), .frame_facts = .{ .route_id = "test-route", .descriptor_id = "test-descriptor", .frame_size = 128, .frames = &fields, .ownership = &ownership, .bindings = &bindings, .lifecycle = &lifecycle, .markers = &markers } };
}

fn record_input() state_ir.FrameMapInput {
    var value = input();
    value.route_id = "owned-record-direct";
    value.descriptor_id = facts.direct_descriptor_id;
    value.contract.descriptor_id = facts.direct_descriptor_id;
    value.frame_facts.route_id = "owned-record-direct";
    value.frame_facts.descriptor_id = facts.direct_descriptor_id;
    value.contract.payload = .{ .record = .{
        .name = "resource-entry",
        .byte_size = 4,
        .fields = &record_fields,
        .source_fields = &record_source_fields,
    } };
    value.frame_facts.frames = &record_frame_fields;
    value.frame_facts.bindings = &record_bindings;
    return value;
}

fn lifecycle_map() state_ir.CanonicalFrameMap {
    return state_ir.build_frame_map(input()) catch unreachable;
}

fn list_contract() producer_contract.ProducerContract {
    return .{
        .descriptor_id = "test-descriptor",
        .source = .{ .module = "source", .import_name = "read", .core_params = &.{}, .core_results = &.{} },
        .sink = .{ .module = "sink", .member = "write", .capacity = 1, .read_import = "read", .write_import = "write", .drop_import = "drop" },
        .payload = .{ .list = .{ .pointer_offset = 8, .length_offset = 12, .element_stride = 4, .max_items = 2 } },
        .ownership = contract().ownership,
        .terminal = .{ .close_action = "close", .abort_action = null, .cancel_action = "cancel", .cleanup_order = &.{ .resource, .list } },
        .input = .{ .none = {} },
        .list_allocations = &.{.{ .path = &list_values_path, .element_core_type = "i32", .pointer_offset = 8, .length_offset = 12, .element_stride = 4, .max_items = 2, .release_import = "release" }},
    };
}

fn list_map() state_ir.CanonicalFrameMap {
    return state_ir.build_frame_map(list_input()) catch unreachable;
}

fn list_input() state_ir.FrameMapInput {
    var value = input();
    value.contract = list_contract();
    value.frame_facts.frames = &list_fields;
    value.frame_facts.bindings = &list_bindings;
    return value;
}

fn build_ir(value: producer_contract.ProducerContract, map: state_ir.CanonicalFrameMap) state_ir.LifecycleStateIR {
    return state_ir.build_lifecycle_ir(value, map) catch unreachable;
}

test "producer canonical frame map accepts a valid direct route" {
    const map = try state_ir.build_frame_map(input());
    try std.testing.expectEqualStrings("test-route", map.route_id);
    try std.testing.expectEqualStrings("test-descriptor", map.descriptor_id);
    try std.testing.expectEqual(@as(u32, 128), map.frame_size);
    try std.testing.expectEqual(@as(u32, 0), map.bindings[0].canonical_offset);
}

test "generic producer frame facts derive lifecycle assets from the contract" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const value = contract();
    const route = try facts.route_facts_from_contract(arena.allocator(), value);
    try std.testing.expectEqualStrings("producer:test-descriptor", route.route_id);
    try std.testing.expectEqualStrings(value.descriptor_id, route.descriptor_id);
    try std.testing.expectEqual(@as(usize, 1), route.ownership.len);
    try std.testing.expectEqual(@as(usize, 1), route.bindings.len);

    const map = try state_ir.build_frame_map(.{
        .route_id = route.route_id,
        .descriptor_id = route.descriptor_id,
        .contract = value,
        .frame_facts = route,
    });
    const ir = try state_ir.build_lifecycle_ir(value, map);
    try std.testing.expectEqual(@as(u32, 1), ir.asset_count);
    try std.testing.expectEqual(@as(u32, 0), ir.complete_write_barrier[0]);
    try std.testing.expectEqual(ir.acquire_order[0], ir.reverse_release[0]);
}

test "generic producer lifecycle supports payloads without owned assets" {
    var value = contract();
    value.ownership.leaves = &.{};
    value.ownership.parents = &.{};
    value.terminal.cleanup_order = &.{.stream};

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const route = try facts.route_facts_from_contract(arena.allocator(), value);
    const map = try state_ir.build_frame_map(.{
        .route_id = route.route_id,
        .descriptor_id = route.descriptor_id,
        .contract = value,
        .frame_facts = route,
    });
    const ir = try state_ir.build_lifecycle_ir(value, map);

    try std.testing.expectEqual(@as(u32, 1), ir.group_count);
    try std.testing.expectEqual(@as(u32, 0), ir.asset_count);
    try std.testing.expectEqual(@as(u32, 1), ir.transfer_count);
    try std.testing.expectEqual(@as(u32, 1), ir.barrier_count);
    try std.testing.expectEqual(@as(u32, 0), ir.reverse_release_count);
}

test "generic producer frame retains active variant guards in lifecycle assets" {
    var fixture = try OptionResourceFixture.init(std.testing.allocator);
    defer fixture.deinit();
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const guarded = fixture.with_contract(contract());
    const route = try facts.route_facts_from_contract(arena.allocator(), guarded);
    const map = try state_ir.build_frame_map(.{
        .route_id = route.route_id,
        .descriptor_id = route.descriptor_id,
        .contract = guarded,
        .frame_facts = route,
    });
    const ir = try state_ir.build_lifecycle_ir(guarded, map);
    try std.testing.expectEqual(@as(usize, 1), ir.assets[0].variant_guards.len);
    try std.testing.expectEqualStrings("some", ir.assets[0].variant_guards[0].case_name);
    try std.testing.expectEqual(@as(u32, 1), ir.assets[0].variant_guards[0].tag);
}

test "producer canonical frame map rejects empty identity" {
    var value = input();
    value.route_id = "";
    try std.testing.expectError(error.InvalidIdentity, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects descriptor mismatch" {
    var value = input();
    value.descriptor_id = "other";
    try std.testing.expectError(error.InvalidIdentity, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects ownership fact without ownership-state frame role" {
    var value = input();
    var changed = fields;
    changed[1].role = .result_payload;
    value.frame_facts.frames = &changed;
    try std.testing.expectError(error.OwnershipStateRoleMismatch, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects record binding topology drift" {
    var value = record_input();
    try producer_contract.validate_contract(value.contract);
    var changed = record_bindings;
    changed[0].name = "other";
    value.frame_facts.bindings = &changed;
    try std.testing.expectError(error.BindingTopologyMismatch, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects record ownership topology drift" {
    var value = record_input();
    value.contract.ownership.leaves = &.{};
    try std.testing.expectError(error.OwnershipTopologyMismatch, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects list binding topology drift" {
    var value = list_input();
    var changed = list_bindings;
    changed[0].name = "payload";
    value.frame_facts.bindings = &changed;
    try std.testing.expectError(error.BindingTopologyMismatch, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects frame overlap" {
    var value = input();
    var changed = fields;
    changed[1].offset = 0;
    value.frame_facts.frames = &changed;
    try std.testing.expectError(error.InvalidFrame, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects binding overlap" {
    var value = input();
    const changed = [_]facts.CanonicalBinding{
        .{ .name = "one", .canonical_offset = 0, .payload_size = 8, .frame_offset = 8, .width = 4 },
        .{ .name = "two", .canonical_offset = 2, .payload_size = 8, .frame_offset = 12, .width = 4 },
    };
    value.frame_facts.bindings = &changed;
    try std.testing.expectError(error.BindingOverlap, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects duplicate ownership state" {
    var value = input();
    const changed = [_]facts.OwnershipFact{ ownership[0], .{ .name = "other", .encoding = .scalar, .state_offset = 4, .guest_value = 4, .transferred_value = 5, .released_value = 6 } };
    value.frame_facts.ownership = &changed;
    try std.testing.expectError(error.OwnershipStateOverlap, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects marker value mismatch" {
    var value = input();
    const changed = [_]facts.MarkerBinding{.{ .name = "descriptor", .expected_value = "" }};
    value.frame_facts.markers = &changed;
    try std.testing.expectError(error.InvalidMarker, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects lifecycle anchor drift" {
    var value = input();
    const changed = [_]facts.LifecycleAnchor{.{ .name = "life", .required_text = &.{"acquire"}, .ordered_anchors = &.{"transfer"} }};
    value.frame_facts.lifecycle = &changed;
    try std.testing.expectError(error.InvalidLifecycle, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects an omitted lifecycle anchor" {
    var value = input();
    const changed = [_]facts.LifecycleAnchor{.{
        .name = "life",
        .required_text = &.{ "acquire", "transfer" },
        .ordered_anchors = &.{"acquire"},
    }};
    value.frame_facts.lifecycle = &changed;
    try std.testing.expectError(error.InvalidLifecycle, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects batched pointer alias" {
    var value = input();
    const changed = [_]facts.FrameFact{
        .{ .name = "pointer", .offset = 8, .width = 4, .alignment = 4, .role = .list_pointer },
        .{ .name = "length", .offset = 8, .width = 4, .alignment = 4, .role = .list_length },
    };
    value.frame_facts.frames = &changed;
    value.contract.input = .{ .batch = .{ .mode_parameter = "u32", .lengths = &.{ 1, 1 } } };
    try std.testing.expectError(error.BatchAlias, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects a 65 asset group" {
    var value = input();
    var many: [65]facts.OwnershipFact = undefined;
    for (&many, 0..) |*entry, index| entry.* = .{ .name = "asset", .encoding = .scalar, .state_offset = @intCast(index * 4), .guest_value = @intCast(index + 1), .transferred_value = @intCast(index + 66), .released_value = @intCast(index + 131) };
    value.frame_facts.ownership = &many;
    try std.testing.expectError(error.UnsupportedBound, state_ir.build_frame_map(value));
}

test "producer canonical frame map rejects zero absence sentinel" {
    var value = input();
    var leaves = [_]producer_contract.OwnershipLeaf{.{ .path = &path, .resource = "ticket", .handle_offset = 0, .drop_import = "drop", .bit = 0, .absence_sentinel = 0 }};
    value.contract.ownership.leaves = &leaves;
    try std.testing.expectError(error.ZeroSentinel, state_ir.build_frame_map(value));
}

test "producer lifecycle state IR accepts direct topology" {
    const ir = build_ir(contract(), lifecycle_map());
    try std.testing.expectEqual(@as(u32, 1), ir.asset_count);
    try std.testing.expectEqual(@as(u32, 1), ir.group_count);
    try std.testing.expectEqual(state_ir.AssetKind.resource, ir.assets[0].kind);
    try std.testing.expectEqual(state_ir.AssetDisposition.transfer_to_host, ir.assets[0].disposition);
    try std.testing.expectEqual(@as(u32, 0), ir.complete_write_barrier[0]);
    try std.testing.expectEqual(@as(u32, 1), ir.transfer_commit[0].asset_count);
    try std.testing.expectEqual(@as(u32, 0), ir.reverse_release[0].asset_index);
    try std.testing.expect(!ir.post_transfer_cancel.rolls_back_host_effects);
}

test "producer lifecycle IR records normal ready cleanup path" {
    const ir = build_ir(contract(), lifecycle_map());
    try std.testing.expectEqual(lifecycle_state.State.dropped, ir.normal_path.final_state);
    try std.testing.expectEqual(@as(u8, 3), ir.normal_path.len);
}

test "producer lifecycle IR records cancellation path without rollback" {
    const ir = build_ir(contract(), lifecycle_map());
    try std.testing.expectEqual(lifecycle_state.State.dropped, ir.cancel_path.final_state);
    try std.testing.expectEqual(@as(u8, 4), ir.cancel_path.len);
    try std.testing.expect(!ir.post_transfer_cancel.rolls_back_host_effects);
}

test "producer lifecycle IR records early-drop path" {
    const ir = build_ir(contract(), lifecycle_map());
    try std.testing.expectEqual(lifecycle_state.State.dropped, ir.early_drop_path.final_state);
    try std.testing.expectEqual(@as(u8, 3), ir.early_drop_path.len);
}

test "producer lifecycle IR rejects a path that cleans before terminal state" {
    var ir = build_ir(contract(), lifecycle_map());
    ir.normal_path.events[0] = .cleanup;
    try std.testing.expectError(error.InvalidLifecyclePath, state_ir.validate_lifecycle_ir(contract(), lifecycle_map(), ir));
}

test "producer lifecycle IR keeps one independent path per frame group" {
    var value = input();
    value.contract.input = .{ .batch = .{ .mode_parameter = "u32", .lengths = &.{ 1, 1 } } };
    const batched_fields = [_]facts.FrameFact{
        fields[0],
        fields[1],
        .{ .name = "state-2", .offset = 8, .width = 4, .alignment = 4, .role = .ownership_state },
    };
    const batched_ownership = [_]facts.OwnershipFact{
        ownership[0],
        .{ .name = "ticket-2", .encoding = .scalar, .state_offset = 8, .guest_value = 4, .transferred_value = 5, .released_value = 6 },
    };
    value.frame_facts.frames = &batched_fields;
    value.frame_facts.ownership = &batched_ownership;
    const map = try state_ir.build_frame_map(value);
    const ir = try state_ir.build_lifecycle_ir(value.contract, map);
    try std.testing.expectEqual(lifecycle_state.State.dropped, ir.normal_path.final_state);
    try std.testing.expectEqual(@as(u32, 0), ir.transfer_commit[0].group_index);
    try std.testing.expectEqual(@as(u32, 1), ir.transfer_commit[1].group_index);
}

test "producer lifecycle state IR accepts list backing topology" {
    const value = list_contract();
    const ir = build_ir(value, list_map());
    try std.testing.expectEqual(@as(u32, 2), ir.asset_count);
    try std.testing.expectEqual(state_ir.AssetKind.resource, ir.assets[0].kind);
    try std.testing.expectEqual(state_ir.AssetKind.list_backing, ir.assets[1].kind);
    try std.testing.expectEqual(state_ir.AssetDisposition.release_after_copy, ir.assets[1].disposition);
    try std.testing.expectEqualStrings("values", ir.assets[1].path[0]);
}

test "producer lifecycle state IR models list-only payload without a resource" {
    var value = list_contract();
    value.ownership = .{ .leaves = &.{}, .parents = &.{} };
    const ir = build_ir(value, list_map());
    try std.testing.expectEqual(@as(u32, 1), ir.asset_count);
    try std.testing.expectEqual(state_ir.AssetKind.list_backing, ir.assets[0].kind);
}

test "producer lifecycle state IR preserves nested child path and release order" {
    const inner = [_][]const u8{"inner"};
    const nested = [_][]const u8{ "inner", "ticket" };
    var value = contract();
    value.ownership = .{ .leaves = &.{.{ .path = &nested, .resource = "ticket", .handle_offset = 0, .drop_import = "drop", .bit = 0 }}, .parents = &.{.{ .path = &inner, .bit = 1 }} };
    const ir = build_ir(value, lifecycle_map());
    try std.testing.expectEqualStrings("inner", ir.assets[0].path[0]);
    try std.testing.expectEqualStrings("ticket", ir.assets[0].path[1]);
    try std.testing.expectEqual(ir.acquire_order[0], ir.reverse_release[0]);
}

test "producer lifecycle state IR isolates batched group ranges" {
    const batched_fields = [_]facts.FrameFact{
        fields[0],
        fields[1],
        .{ .name = "state-2", .offset = 8, .width = 4, .alignment = 4, .role = .ownership_state },
    };
    const batched_ownership = [_]facts.OwnershipFact{ ownership[0], .{ .name = "ticket-2", .encoding = .scalar, .state_offset = 8, .guest_value = 4, .transferred_value = 5, .released_value = 6 } };
    var value = input();
    value.contract.input = .{ .batch = .{ .mode_parameter = "u32", .lengths = &.{ 1, 1 } } };
    value.frame_facts.frames = &batched_fields;
    value.frame_facts.ownership = &batched_ownership;
    const map = try state_ir.build_frame_map(value);
    const ir = try state_ir.build_lifecycle_ir(value.contract, map);
    try std.testing.expectEqual(@as(u32, 2), ir.group_count);
    try std.testing.expectEqual(@as(u32, 2), ir.asset_count);
    try std.testing.expectEqual(@as(u32, 0), ir.groups[0].asset_start);
    try std.testing.expectEqual(@as(u32, 1), ir.groups[1].asset_start);
    try std.testing.expectEqual(@as(u32, 1), ir.transfer_commit[1].asset_start);
}

test "producer lifecycle state IR rejects transfer before complete write" {
    var ir = build_ir(contract(), lifecycle_map());
    ir.barrier_count = 0;
    try std.testing.expectError(error.TransferBeforeCompleteWrite, state_ir.validate_lifecycle_ir(contract(), lifecycle_map(), ir));
}

test "producer lifecycle state IR rejects partial group transfer" {
    var ir = build_ir(list_contract(), list_map());
    ir.transfer_commit[0].asset_count = 1;
    try std.testing.expectError(error.PartialGroupTransfer, state_ir.validate_lifecycle_ir(list_contract(), list_map(), ir));
}

test "producer lifecycle state IR rejects disposition mismatch" {
    var ir = build_ir(contract(), lifecycle_map());
    ir.assets[0].disposition = .release_after_copy;
    try std.testing.expectError(error.InvalidDisposition, state_ir.validate_lifecycle_ir(contract(), lifecycle_map(), ir));
}

test "producer lifecycle state IR rejects reverse release drift" {
    var ir = build_ir(list_contract(), list_map());
    ir.reverse_release[0] = .{ .group_index = 0, .asset_index = 0 };
    try std.testing.expectError(error.InvalidReverseRelease, state_ir.validate_lifecycle_ir(list_contract(), list_map(), ir));
}

test "producer lifecycle state IR rejects duplicate cleanup stage" {
    var ir = build_ir(list_contract(), list_map());
    ir.cleanup_order[1] = .resource;
    try std.testing.expectError(error.DuplicateCleanupStage, state_ir.validate_lifecycle_ir(list_contract(), list_map(), ir));
}

test "producer lifecycle state IR rejects parent before child cleanup" {
    var ir = build_ir(list_contract(), list_map());
    ir.cleanup_order[0] = .list;
    ir.cleanup_order[1] = .resource;
    try std.testing.expectError(error.ParentCleanupBeforeChild, state_ir.validate_lifecycle_ir(list_contract(), list_map(), ir));
}

test "producer lifecycle state IR rejects terminal before cleanup" {
    var ir = build_ir(list_contract(), list_map());
    ir.cleanup_count = 1;
    try std.testing.expectError(error.TerminalBeforeCleanup, state_ir.validate_lifecycle_ir(list_contract(), list_map(), ir));
}

test "producer lifecycle state IR rejects post-transfer rollback" {
    var ir = build_ir(contract(), lifecycle_map());
    ir.post_transfer_cancel.rolls_back_host_effects = true;
    try std.testing.expectError(error.PostTransferRollback, state_ir.validate_lifecycle_ir(contract(), lifecycle_map(), ir));
}

test "producer lifecycle state IR rejects malformed canonical map" {
    var map = lifecycle_map();
    var changed = ownership;
    changed[0].state_offset = 128;
    map.ownership = &changed;
    try std.testing.expectError(error.InvalidAsset, state_ir.build_lifecycle_ir(contract(), map));
}

test "producer lifecycle state IR rejects variant guard drift" {
    var fixture = try OptionResourceFixture.init(std.testing.allocator);
    defer fixture.deinit();
    const guarded = fixture.with_contract(contract());

    try producer_contract.validate_contract(guarded);
    const map = lifecycle_map();
    try state_ir.validate_frame_map(map, guarded);
    var ir = try state_ir.build_lifecycle_ir(guarded, map);
    var changed_guards = [_]producer_contract.VariantOwnershipGuard{option_resource_guards[0]};
    changed_guards[0].tag = 2;
    ir.assets[0].variant_guards = &changed_guards;
    try std.testing.expectError(error.InvalidAsset, state_ir.validate_lifecycle_ir(guarded, map, ir));
}
