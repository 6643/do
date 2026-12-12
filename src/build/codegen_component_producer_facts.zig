const std = @import("std");
const producer_contract = @import("codegen_component_producer_contract.zig");
const codegen_constants = @import("codegen_constants.zig");

/// Immutable producer layout facts shared by production consumers and probes.
pub const FactError = error{
    InvalidIdentity,
    InvalidFrameSize,
    InvalidFrame,
    FrameOutside,
    FrameMisaligned,
    FrameOverlap,
    InvalidOwnership,
    OwnershipStateOutsideFrame,
    InvalidBinding,
    BindingOutsidePayload,
    BindingOutsideFrame,
    BindingOverlap,
    MissingLifecycle,
};

pub const FrameRole = enum { result_tag, result_payload, waitable, readable, writable, ownership_state, subtask, pending_write, mode, count, seed, payload, resource_handle, list_pointer, list_length, list_element_area, construction_resource_tracker, construction_resource_tracker_pointer, construction_resource_tracker_count };
pub const FrameFact = struct { name: []const u8, offset: u32, width: u32, alignment: u32, role: FrameRole };
pub const OwnershipEncoding = enum { scalar, mask, batched_scalar };
pub const OwnershipFact = struct { name: []const u8, encoding: OwnershipEncoding, state_offset: u32, guest_value: u32, transferred_value: u32, released_value: u32 };
pub const CanonicalBinding = struct { name: []const u8, canonical_offset: u32, payload_size: u32, frame_offset: u32, width: u32 };
pub const LifecycleAnchor = struct { name: []const u8, required_text: []const []const u8, ordered_anchors: []const []const u8 };
pub const MarkerBinding = struct { name: []const u8, expected_value: ?[]const u8 = null };

pub const RouteFrameFacts = struct {
    route_id: []const u8,
    descriptor_id: []const u8 = "",
    template_name: []const u8 = "",
    frame_size: u32,
    frames: []const FrameFact,
    ownership: []const OwnershipFact,
    bindings: []const CanonicalBinding,
    lifecycle: []const LifecycleAnchor,
    markers: []const MarkerBinding = &.{},
};

pub const FactReport = struct {
    route_id: []const u8,
    frame_count: usize,
    ownership_count: usize,
    binding_count: usize,
    lifecycle_count: usize,
};

pub const direct_route_id = "owned-record-direct";
pub const direct_descriptor_id = "do:g6-2-owned-record-producer@0.1.0";
pub const direct_descriptor_hash = "6c1406962ee4c4e3eec5b3b4a866acfd1d8eb6ee159ce5b4077df113063d1ace";

const direct_frames = [_]FrameFact{
    .{ .name = "result-tag", .offset = 0, .width = 4, .alignment = 4, .role = .result_tag },
    .{ .name = "result-payload", .offset = 4, .width = 4, .alignment = 4, .role = .result_payload },
    .{ .name = "waitable-set", .offset = 8, .width = 4, .alignment = 4, .role = .waitable },
    .{ .name = "readable", .offset = 12, .width = 4, .alignment = 4, .role = .readable },
    .{ .name = "writable", .offset = 16, .width = 4, .alignment = 4, .role = .writable },
    .{ .name = "ownership-state", .offset = 20, .width = 4, .alignment = 4, .role = .ownership_state },
    .{ .name = "sink-subtask", .offset = 32, .width = 4, .alignment = 4, .role = .subtask },
    .{ .name = "pending-write", .offset = 36, .width = 4, .alignment = 4, .role = .pending_write },
    .{ .name = "mode", .offset = 40, .width = 4, .alignment = 4, .role = .mode },
    .{ .name = "record-slot", .offset = 64, .width = 4, .alignment = 4, .role = .resource_handle },
};

const direct_ownership = [_]OwnershipFact{
    .{ .name = "resource-or-list", .encoding = .scalar, .state_offset = 20, .guest_value = 1, .transferred_value = 2, .released_value = 3 },
};

const direct_bindings = [_]CanonicalBinding{
    .{ .name = "ticket", .canonical_offset = 0, .payload_size = 4, .frame_offset = 64, .width = 4 },
};

const direct_lifecycle = [_]LifecycleAnchor{
    .{
        .name = "record-lifecycle",
        .required_text = &.{ "(func $release-guest-record", "(func $transfer-record", "(func $post-transfer-cancel", "(func $cleanup" },
        .ordered_anchors = &.{ "(func $release-guest-record", "(func $transfer-record", "(func $post-transfer-cancel", "(func $cleanup" },
    },
};

const direct_markers = [_]MarkerBinding{
    .{ .name = "producer-record-byte-size", .expected_value = "4" },
    .{ .name = "producer-record-ticket-offset", .expected_value = "0" },
    .{ .name = "producer-stream-capacity", .expected_value = "1" },
    .{ .name = "producer-ticket-seed", .expected_value = "111" },
    .{ .name = "producer-record-transfer" },
    .{ .name = "producer-resource-drop-exactly-once" },
    .{ .name = "producer-child-before-parent-cleanup" },
};

pub fn direct_route_facts() RouteFrameFacts {
    return .{
        .route_id = direct_route_id,
        .descriptor_id = direct_descriptor_id,
        .template_name = "owned_record_stream_producer_template.wat",
        .frame_size = 128,
        .frames = &direct_frames,
        .ownership = &direct_ownership,
        .bindings = &direct_bindings,
        .lifecycle = &direct_lifecycle,
        .markers = &direct_markers,
    };
}

pub const ContractFactsError = error{ InvalidContract, InvalidPayload, UnsupportedBound, OutOfMemory };

/// Derive one shared frame description from normalized producer facts.
/// Allocation ownership belongs to the caller's allocator, usually the plan arena.
pub fn route_facts_from_contract(
    allocator: std.mem.Allocator,
    contract: producer_contract.ProducerContract,
) ContractFactsError!RouteFrameFacts {
    producer_contract.validate_contract(contract) catch return error.InvalidContract;
    const payload_size = contract_payload_size(contract) orelse return error.InvalidPayload;
    if (payload_size == 0) return error.InvalidPayload;

    const route_id = std.fmt.allocPrint(allocator, "producer:{s}", .{contract.descriptor_id}) catch return error.OutOfMemory;
    const group_count = switch (contract.input) {
        .batch => |policy| blk: {
            if (policy.lengths.len == 0 or policy.lengths.len > 3) return error.UnsupportedBound;
            break :blk policy.lengths.len;
        },
        else => @as(usize, if (contract.ownership.leaves.len == 0) 0 else 1),
    };
    const tracker_capacity = try construction_tracker_capacity(contract);
    const payload_slots = std.math.mul(u32, payload_size, @intCast(group_count)) catch return error.UnsupportedBound;
    const payload_end = std.math.add(u32, 64, payload_slots) catch return error.UnsupportedBound;
    const tracker_offset = if (tracker_capacity == 0) 0 else align_forward_u32(payload_end, 4) catch return error.UnsupportedBound;
    const tracker_bytes = std.math.mul(u32, tracker_capacity, 8) catch return error.UnsupportedBound;
    if (tracker_capacity != 0 and @as(u64, tracker_offset) + tracker_bytes > 128) return error.UnsupportedBound;

    var frames = std.ArrayList(FrameFact).empty;
    const fixed_frames = [_]FrameFact{
        .{ .name = "result-tag", .offset = 0, .width = 4, .alignment = 4, .role = .result_tag },
        .{ .name = "result-payload", .offset = 4, .width = 4, .alignment = 4, .role = .result_payload },
        .{ .name = "waitable-set", .offset = 8, .width = 4, .alignment = 4, .role = .waitable },
        .{ .name = "readable", .offset = 12, .width = 4, .alignment = 4, .role = .readable },
        .{ .name = "writable", .offset = 16, .width = 4, .alignment = 4, .role = .writable },
        .{ .name = "sink-subtask", .offset = 32, .width = 4, .alignment = 4, .role = .subtask },
        .{ .name = "pending-write", .offset = 36, .width = 4, .alignment = 4, .role = .pending_write },
        .{ .name = "construction-resource-tracker", .offset = codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_POINTER_OFFSET, .width = 4, .alignment = 4, .role = .construction_resource_tracker_pointer },
        .{ .name = "construction-resource-count", .offset = codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET, .width = 4, .alignment = 4, .role = .construction_resource_tracker_count },
        .{ .name = "payload-value", .offset = 64, .width = 4, .alignment = 4, .role = .payload },
    };
    frames.appendSlice(allocator, &fixed_frames) catch return error.OutOfMemory;
    if (tracker_capacity != 0) frames.append(allocator, .{
        .name = "construction-resource-handles",
        .offset = tracker_offset,
        .width = tracker_bytes,
        .alignment = 4,
        .role = .construction_resource_tracker,
    }) catch return error.OutOfMemory;

    switch (contract.input) {
        .none => {},
        .runtime_count => frames.append(allocator, .{
            .name = "producer-count",
            .offset = 40,
            .width = 4,
            .alignment = 4,
            .role = .count,
        }) catch return error.OutOfMemory,
        .runtime_mode, .batch => frames.append(allocator, .{
            .name = "producer-mode",
            .offset = 40,
            .width = 4,
            .alignment = 4,
            .role = .mode,
        }) catch return error.OutOfMemory,
        .parameterized_pair => {
            frames.appendSlice(allocator, &.{
                .{ .name = "producer-mode", .offset = 40, .width = 4, .alignment = 4, .role = .mode },
                .{ .name = "producer-left-seed", .offset = 44, .width = 4, .alignment = 4, .role = .seed },
                .{ .name = "producer-right-seed", .offset = 48, .width = 4, .alignment = 4, .role = .seed },
            }) catch return error.OutOfMemory;
        },
    }

    var ownership_facts: []OwnershipFact = &.{};
    if (group_count != 0) {
        if (20 + group_count * 4 > 32) return error.UnsupportedBound;
        for (0..group_count) |index| {
            const offset = 20 + @as(u32, @intCast(index)) * 4;
            frames.append(allocator, .{
                .name = if (group_count == 1) "producer-ownership-state" else try std.fmt.allocPrint(allocator, "producer-ownership-state-{d}", .{index}),
                .offset = offset,
                .width = 4,
                .alignment = 4,
                .role = .ownership_state,
            }) catch return error.OutOfMemory;
        }
        ownership_facts = allocator.alloc(OwnershipFact, group_count) catch return error.OutOfMemory;
        for (ownership_facts, 0..) |*fact, index| {
            fact.* = .{
                .name = if (group_count == 1) "producer-ownership" else try std.fmt.allocPrint(allocator, "producer-ownership-{d}", .{index}),
                .encoding = if (group_count == 1) .mask else .batched_scalar,
                .state_offset = 20 + @as(u32, @intCast(index)) * 4,
                .guest_value = 1,
                .transferred_value = 2,
                .released_value = 3,
            };
        }
    }

    const payload_binding = try allocator.alloc(CanonicalBinding, 1);
    payload_binding[0] = .{
        .name = "payload-value",
        .canonical_offset = 0,
        .payload_size = payload_size,
        .frame_offset = 64,
        .width = @min(payload_size, 4),
    };
    const markers = try allocator.alloc(MarkerBinding, 2);
    markers[0] = .{ .name = "producer-stream-capacity", .expected_value = try std.fmt.allocPrint(allocator, "{d}", .{contract.sink.capacity}) };
    markers[1] = .{ .name = "producer-payload-size", .expected_value = try std.fmt.allocPrint(allocator, "{d}", .{payload_size}) };
    const lifecycle_anchors = [_][]const u8{
        "(func $validate-payload",
        "(func $release-payload",
        "(func $transfer-after-complete-write",
        "(func $release-pre-transfer-in-reverse-order",
        "(func $cleanup",
    };
    const lifecycle = try allocator.alloc(LifecycleAnchor, 1);
    lifecycle[0] = .{
        .name = "producer-lifecycle",
        .required_text = &lifecycle_anchors,
        .ordered_anchors = &lifecycle_anchors,
    };

    return .{
        .route_id = route_id,
        .descriptor_id = contract.descriptor_id,
        .template_name = "producer_stream_template.wat",
        .frame_size = 128,
        .frames = try frames.toOwnedSlice(allocator),
        .ownership = ownership_facts,
        .bindings = payload_binding,
        .lifecycle = lifecycle,
        .markers = markers,
    };
}

fn construction_tracker_capacity(contract: producer_contract.ProducerContract) ContractFactsError!u32 {
    if (contract.ownership.leaves.len == 0) return 0;

    var total: u64 = 0;
    for (contract.ownership.leaves) |leaf| {
        var repetitions: u64 = 1;
        switch (contract.payload) {
            .measured => |payload| {
                if (payload.list_allocations.len != 0) {
                    for (payload.list_allocations) |allocation| {
                        if (!path_is_prefix(allocation.path, leaf.path)) continue;
                        repetitions = std.math.mul(u64, repetitions, allocation.max_items) catch return error.UnsupportedBound;
                    }
                } else {
                    for (contract.list_allocations) |allocation| {
                        if (!path_is_prefix(allocation.path, leaf.path)) continue;
                        repetitions = std.math.mul(u64, repetitions, allocation.max_items) catch return error.UnsupportedBound;
                    }
                }
            },
            else => for (contract.list_allocations) |allocation| {
                if (!path_is_prefix(allocation.path, leaf.path)) continue;
                repetitions = std.math.mul(u64, repetitions, allocation.max_items) catch return error.UnsupportedBound;
            },
        }
        total = std.math.add(u64, total, repetitions) catch return error.UnsupportedBound;
    }
    const capacity = total;
    if (capacity > std.math.maxInt(u32)) return error.UnsupportedBound;
    return @intCast(capacity);
}

fn path_is_prefix(prefix: []const []const u8, path: []const []const u8) bool {
    if (prefix.len > path.len) return false;
    for (prefix, path[0..prefix.len]) |prefix_part, path_part| {
        if (!std.mem.eql(u8, prefix_part, path_part)) return false;
    }
    return true;
}

fn align_forward_u32(value: u32, alignment: u32) error{Overflow}!u32 {
    const mask = alignment - 1;
    const rounded = std.math.add(u32, value, mask) catch return error.Overflow;
    return rounded & ~mask;
}

fn contract_payload_size(contract: producer_contract.ProducerContract) ?u32 {
    return switch (contract.payload) {
        .scalar => |layout| layout.byte_size,
        .record => |layout| layout.byte_size,
        .list => 8,
        .measured => |payload| if (payload.value_plan.nodes.len == 0) null else payload.value_plan.nodes[0].byte_size,
    };
}

pub fn route_facts_equal(left: RouteFrameFacts, right: RouteFrameFacts) bool {
    if (!std.mem.eql(u8, left.route_id, right.route_id) or
        !std.mem.eql(u8, left.descriptor_id, right.descriptor_id) or
        !std.mem.eql(u8, left.template_name, right.template_name) or
        left.frame_size != right.frame_size or left.frames.len != right.frames.len or
        left.ownership.len != right.ownership.len or left.bindings.len != right.bindings.len or
        left.lifecycle.len != right.lifecycle.len or left.markers.len != right.markers.len)
    {
        return false;
    }

    for (left.frames, right.frames) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name) or a.offset != b.offset or a.width != b.width or
            a.alignment != b.alignment or a.role != b.role) return false;
    }
    for (left.ownership, right.ownership) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name) or a.encoding != b.encoding or a.state_offset != b.state_offset or
            a.guest_value != b.guest_value or a.transferred_value != b.transferred_value or
            a.released_value != b.released_value) return false;
    }
    for (left.bindings, right.bindings) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name) or a.canonical_offset != b.canonical_offset or
            a.payload_size != b.payload_size or a.frame_offset != b.frame_offset or a.width != b.width) return false;
    }
    for (left.lifecycle, right.lifecycle) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name) or !string_lists_equal(a.required_text, b.required_text) or
            !string_lists_equal(a.ordered_anchors, b.ordered_anchors)) return false;
    }
    for (left.markers, right.markers) |a, b| {
        if (!std.mem.eql(u8, a.name, b.name) or !optional_string_equal(a.expected_value, b.expected_value)) return false;
    }
    return true;
}

fn string_lists_equal(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |a, b| if (!std.mem.eql(u8, a, b)) return false;
    return true;
}

fn optional_string_equal(left: ?[]const u8, right: ?[]const u8) bool {
    if (left == null or right == null) return left == null and right == null;
    return std.mem.eql(u8, left.?, right.?);
}

pub fn validate_route_facts(facts: RouteFrameFacts) FactError!void {
    _ = try validate(facts);
}

pub fn validate(facts: RouteFrameFacts) FactError!FactReport {
    if (facts.route_id.len == 0 or facts.descriptor_id.len == 0) return error.InvalidIdentity;
    // A resource-free producer can still own a list backing allocation. Its
    // frame has no resource ownership facts, so an empty ownership table is
    // valid when the remaining frame, binding, and lifecycle facts are
    // present.
    if (facts.frame_size == 0 or facts.frames.len == 0 or facts.bindings.len == 0 or facts.lifecycle.len == 0) return error.InvalidFrameSize;
    for (facts.frames, 0..) |field, index| {
        if (field.name.len == 0 or field.width == 0 or field.alignment == 0) return error.InvalidFrame;
        if (field.offset % field.alignment != 0) return error.FrameMisaligned;
        try range(facts.frame_size, field.offset, field.width, error.FrameOutside);
        for (facts.frames[0..index]) |prior| if (overlap(prior.offset, prior.width, field.offset, field.width)) return error.FrameOverlap;
    }
    for (facts.ownership) |ownership| {
        if (ownership.name.len == 0 or ownership.guest_value == ownership.transferred_value) return error.InvalidOwnership;
        if (ownership.encoding != .mask and (ownership.guest_value == ownership.released_value or ownership.transferred_value == ownership.released_value)) return error.InvalidOwnership;
        try range(facts.frame_size, ownership.state_offset, 4, error.OwnershipStateOutsideFrame);
    }
    for (facts.bindings, 0..) |binding, index| {
        if (binding.name.len == 0 or binding.width == 0 or binding.payload_size == 0) return error.InvalidBinding;
        try range(binding.payload_size, binding.canonical_offset, binding.width, error.BindingOutsidePayload);
        try range(facts.frame_size, binding.frame_offset, binding.width, error.BindingOutsideFrame);
        for (facts.bindings[0..index]) |prior| {
            if (overlap(prior.canonical_offset, prior.width, binding.canonical_offset, binding.width) or
                overlap(prior.frame_offset, prior.width, binding.frame_offset, binding.width)) return error.BindingOverlap;
        }
    }
    for (facts.lifecycle) |lifecycle| {
        if (lifecycle.name.len == 0 or lifecycle.required_text.len == 0 or lifecycle.ordered_anchors.len == 0) return error.MissingLifecycle;
        for (lifecycle.required_text) |required| if (required.len == 0) return error.MissingLifecycle;
        for (lifecycle.ordered_anchors) |anchor| if (anchor.len == 0) return error.MissingLifecycle;
    }
    return .{ .route_id = facts.route_id, .frame_count = facts.frames.len, .ownership_count = facts.ownership.len, .binding_count = facts.bindings.len, .lifecycle_count = facts.lifecycle.len };
}

fn range(limit: u32, offset: u32, width: u32, comptime failure: FactError) FactError!void {
    if (width == 0 or offset > limit or width > limit - offset) return failure;
}

fn overlap(left_offset: u32, left_width: u32, right_offset: u32, right_width: u32) bool {
    return left_offset < right_offset +% right_width and right_offset < left_offset +% left_width;
}
