const std = @import("std");
const p3_async_manifest = @import("p3_async_manifest.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");
const producer_payload_plan = @import("codegen_component_producer_payload_plan.zig");
const measured_node_clone = @import("codegen_component_measured_node_clone.zig");

/// This module contains the immutable facts shared by the private producer
/// emitters. Slices borrow the descriptor/lexer storage owned by the caller;
/// the contract never mutates or reallocates that storage.
pub const ContractError = error{
    InvalidContract,
    InvalidSourceContract,
    InvalidSinkContract,
    InvalidPayloadLayout,
    InvalidOwnershipPath,
    InvalidOwnershipParent,
    DuplicateOwnershipBit,
    DuplicateOwnershipPath,
    ZeroHandleAbsenceSentinel,
    MissingDropImport,
    TransferBeforeCompleteWrite,
    NonReverseOwnershipCleanup,
    InvalidCleanupOrder,
    DuplicateCleanupStage,
    ParentCleanupBeforeChild,
    InvalidListAllocation,
    DuplicateListAllocationPath,
    ListAllocationOwnershipOverlap,
    InvalidProducerInputPolicy,
    UnsupportedProducerContract,
    OutOfMemory,
};

pub const SourceContract = struct {
    module: []const u8,
    import_name: []const u8,
    core_params: []const []const u8,
    core_results: []const []const u8,
};

pub const SinkContract = struct {
    module: []const u8,
    member: []const u8,
    capacity: u32,
    read_import: []const u8,
    write_import: []const u8,
    drop_import: []const u8,
};

pub const ScalarLayout = struct {
    core_type: []const u8,
    byte_size: u32,
    alignment: u32,
};

pub const ListLayout = struct {
    pointer_offset: u32,
    length_offset: u32,
    element_stride: u32,
    max_items: u32,
};

pub const ListAllocation = struct {
    path: []const []const u8,
    element_core_type: []const u8,
    pointer_offset: u32,
    length_offset: u32,
    element_stride: u32,
    max_items: u32,
    release_import: []const u8,
};

pub const PayloadAllocationKind = enum { list, map };

pub const PayloadListAllocation = struct {
    kind: PayloadAllocationKind,
    path: []const []const u8,
    pointer_offset: u32,
    length_offset: u32,
    element_byte_size: u32,
    element_alignment: u32,
    element_stride: u32,
    element_core_words: []const wit_abi_layout.CoreWord,
    max_items: u32,
    allocation: wit_abi_layout.AllocationAction,
    free: wit_abi_layout.FreeAction,
};

pub const PayloadPlan = struct {
    source_type: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    value_plan: *const value_plan.ValuePlan,
    list_allocations: []const PayloadListAllocation,
};

pub const PayloadLayout = union(enum) {
    scalar: ScalarLayout,
    record: p3_async_manifest.RecordLayout,
    list: ListLayout,
    measured: PayloadPlan,
};

pub const OwnershipLeaf = struct {
    path: []const []const u8,
    resource: []const u8,
    handle_offset: u32,
    drop_import: []const u8,
    bit: u8,
    variant_guards: []const VariantOwnershipGuard = &.{},
    /// A non-null zero value is explicitly forbidden. The handle value zero
    /// is a valid Component resource-table handle, never an absence marker.
    absence_sentinel: ?u32 = null,
};

pub const VariantOwnershipGuard = struct {
    variant_path: []const []const u8,
    case_name: []const u8,
    tag: u32,
};

pub const OwnershipParent = struct {
    path: []const []const u8,
    bit: u8,
};

pub const OwnershipTransferPlan = struct {
    leaves: []const OwnershipLeaf,
    parents: []const OwnershipParent,
    complete_write_required: bool = true,
    pre_transfer_reverse_order: bool = true,
};

pub const CleanupStage = enum {
    resource,
    list,
    stream,
    future,
    subtask,
    waitable,
    frame,
};

pub const TerminalContract = struct {
    close_action: []const u8,
    abort_action: ?[]const u8,
    cancel_action: []const u8,
    cleanup_order: []const CleanupStage,
};

pub const ProducerInputPolicy = union(enum) {
    none: void,
    runtime_count: struct {
        parameter: []const u8,
        maximum: u32,
        control_modes: []const u32 = &.{},
    },
    runtime_mode: struct {
        parameter: []const u8,
    },
    batch: struct {
        mode_parameter: []const u8,
        lengths: []const u32,
    },
    parameterized_pair: struct {
        mode_parameter: []const u8,
        left_seed_parameter: []const u8,
        right_seed_parameter: []const u8,
        producer_core_params: []const []const u8,
        producer_core_results: []const []const u8,
    },
};

pub const ProducerContract = struct {
    descriptor_id: []const u8,
    /// The registry hash is carried through the normalized plan so a caller
    /// cannot accidentally pair measured layout with a different WIT.
    descriptor_hash: ?[]const u8 = null,
    source: SourceContract,
    sink: SinkContract,
    payload: PayloadLayout,
    ownership: OwnershipTransferPlan,
    terminal: TerminalContract,
    input: ProducerInputPolicy,
    list_allocations: []const ListAllocation = &.{},
};

pub const ProducerDescriptorView = struct {
    descriptor_id: []const u8,
    descriptor_hash: []const u8,
    source: SourceContract,
    source_binding_required: bool,
    sink: SinkContract,
    input: ProducerInputPolicy,
    entry_params: []const p3_async_manifest.ProducerEntryParam,
    terminal: TerminalContract,
    payload: PayloadLayout,
    ownership: OwnershipTransferPlan,
    contract: ProducerContract,
};

pub fn validate_contract(value: ProducerContract) ContractError!void {
    if (value.descriptor_id.len == 0) return error.InvalidContract;
    if (value.descriptor_hash) |hash| {
        if (hash.len == 0) return error.InvalidContract;
    }
    if (value.source.module.len == 0 or value.source.import_name.len == 0) {
        return error.InvalidSourceContract;
    }
    if (value.sink.module.len == 0 or value.sink.member.len == 0 or
        value.sink.read_import.len == 0 or value.sink.write_import.len == 0 or
        value.sink.drop_import.len == 0)
    {
        return error.InvalidSinkContract;
    }

    switch (value.payload) {
        .measured => |payload| {
            if (value.descriptor_hash) |hash| {
                if (!std.mem.eql(u8, hash, payload.value_plan.descriptor.schema_hash)) return error.InvalidContract;
            }
            try validate_measured_payload(payload, value.ownership);
        },
        .scalar => |layout| {
            if (layout.core_type.len == 0 or layout.byte_size == 0 or layout.alignment == 0) {
                return error.InvalidPayloadLayout;
            }
        },
        .record => |layout| {
            try validate_record_layout(layout);
        },
        .list => |layout| {
            if (layout.pointer_offset == 0 or layout.length_offset == 0 or
                layout.pointer_offset == layout.length_offset or layout.element_stride == 0 or
                layout.max_items == 0) return error.InvalidPayloadLayout;
        },
    }

    if (value.payload != .measured) {
        for (value.ownership.leaves) |leaf| {
            if (leaf.variant_guards.len != 0) return error.InvalidOwnershipPath;
        }
    }

    if (!value.ownership.complete_write_required) return error.TransferBeforeCompleteWrite;
    if (!value.ownership.pre_transfer_reverse_order) return error.NonReverseOwnershipCleanup;
    try validate_ownership(value.ownership, value.payload == .measured);
    try validate_record_ownership_paths(value.payload, value.ownership);
    try validate_list_allocations(value.list_allocations, value.ownership);
    try validate_input_policy(value.input);
    try validate_terminal(value.terminal);
}

fn validate_input_policy(input: ProducerInputPolicy) ContractError!void {
    switch (input) {
        .none => {},
        .runtime_count => |policy| {
            if (policy.parameter.len == 0 or policy.maximum == 0) return error.InvalidProducerInputPolicy;
            var previous: ?u32 = null;
            for (policy.control_modes) |mode| {
                if (mode <= policy.maximum or (previous != null and mode <= previous.?)) {
                    return error.InvalidProducerInputPolicy;
                }
                previous = mode;
            }
        },
        .runtime_mode => |policy| {
            if (policy.parameter.len == 0) return error.InvalidProducerInputPolicy;
        },
        .batch => |policy| {
            if (policy.mode_parameter.len == 0 or policy.lengths.len == 0) return error.InvalidProducerInputPolicy;
        },
        .parameterized_pair => |policy| {
            if (policy.mode_parameter.len == 0 or policy.left_seed_parameter.len == 0 or
                policy.right_seed_parameter.len == 0 or policy.producer_core_params.len == 0 or
                policy.producer_core_results.len == 0)
            {
                return error.InvalidProducerInputPolicy;
            }
            for (policy.producer_core_params) |core_type| {
                if (core_type.len == 0) return error.InvalidProducerInputPolicy;
            }
            for (policy.producer_core_results) |core_type| {
                if (core_type.len == 0) return error.InvalidProducerInputPolicy;
            }
        },
    }
}

fn input_policy_from_producer(producer: p3_async_manifest.ProducerCanonical) ContractError!ProducerInputPolicy {
    const has_count = producer.runtime_count_param != null or producer.runtime_max != null;
    const has_batch = producer.batch_count != null or producer.batch_lengths != null;

    if (has_count) {
        if (producer.runtime_count_param == null or producer.runtime_max == null or
            producer.runtime_mode_param != null or has_batch)
        {
            return error.UnsupportedProducerContract;
        }
        return .{ .runtime_count = .{
            .parameter = producer.runtime_count_param.?,
            .maximum = producer.runtime_max.?,
        } };
    }

    if (has_batch) {
        if (producer.runtime_mode_param == null or producer.batch_count == null or producer.batch_lengths == null) {
            return error.UnsupportedProducerContract;
        }
        const batch_count = std.math.cast(u32, producer.batch_lengths.?.len) orelse
            return error.UnsupportedProducerContract;
        if (producer.batch_count.? != batch_count) return error.UnsupportedProducerContract;
        return .{ .batch = .{
            .mode_parameter = producer.runtime_mode_param.?,
            .lengths = producer.batch_lengths.?,
        } };
    }

    if (producer.runtime_mode_param) |parameter| {
        return .{ .runtime_mode = .{ .parameter = parameter } };
    }
    return .{ .none = {} };
}

fn validate_measured_payload(payload: PayloadPlan, ownership: OwnershipTransferPlan) ContractError!void {
    payload.source_type.validate() catch return error.InvalidPayloadLayout;
    payload.value_plan.validate() catch |err| switch (err) {
        error.CleanupLedgerMismatch => return error.InvalidPayloadLayout,
        else => return error.InvalidPayloadLayout,
    };
    if (payload.value_plan.direction != .lower) return error.InvalidPayloadLayout;
    const matches = payload.value_plan.matches_measured(payload.source_type, payload.measured) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidPayloadLayout,
    };
    if (!matches) return error.InvalidPayloadLayout;
    if (payload.value_plan.has_indirect_layout()) return error.InvalidPayloadLayout;
    try validate_payload_list_allocations(payload);

    var next_node: usize = 0;
    validate_measured_source_node(payload.source_type, payload.value_plan, &next_node, &.{}, null) catch
        return error.InvalidPayloadLayout;
    if (next_node != payload.value_plan.nodes.len) {
        return error.InvalidPayloadLayout;
    }

    if (payload.value_plan.resources.len != ownership.leaves.len) return error.InvalidOwnershipPath;
    for (ownership.leaves) |leaf| {
        const source_resource = resource_at_path(payload.source_type, leaf.path) orelse return error.InvalidOwnershipPath;
        var matched_resource: ?value_plan.ResourceLeaf = null;
        for (payload.value_plan.resources) |resource| {
            if (!numeric_path_matches_named_path(payload.source_type, resource.path, leaf.path)) continue;
            if (matched_resource != null) return error.InvalidOwnershipPath;
            matched_resource = resource;
        }
        const resource = matched_resource orelse return error.InvalidOwnershipPath;
        if (resource.mode != .own or source_resource.mode != .own or
            !std.mem.eql(u8, resource.type_name, leaf.resource) or
            !std.mem.eql(u8, source_resource.name, leaf.resource) or
            resource.node_index >= payload.value_plan.nodes.len or
            payload.value_plan.nodes[resource.node_index].offset != leaf.handle_offset or
            !resource_drop_import_matches(leaf.drop_import, leaf.resource))
        {
            return error.InvalidOwnershipPath;
        }
        try validate_variant_ownership_guards(payload.source_type, leaf);
    }
    for (ownership.parents) |parent| {
        const parent_type = type_at_path(payload.source_type, parent.path) orelse return error.InvalidOwnershipParent;
        switch (parent_type.kind()) {
            .record, .tuple, .list, .map, .option, .result, .variant => {},
            else => return error.InvalidOwnershipParent,
        }
    }
}

fn validate_payload_list_allocations(payload: PayloadPlan) ContractError!void {
    var expected_count: usize = 0;
    for (payload.value_plan.linear_assets) |asset| {
        if (asset.kind == .list or asset.kind == .map) expected_count += 1;
    }
    if (expected_count != payload.list_allocations.len) return error.InvalidListAllocation;

    for (payload.list_allocations, 0..) |allocation, index| {
        const allocation_type = type_at_path(payload.source_type, allocation.path) orelse return error.InvalidListAllocation;
        const expected_kind: PayloadAllocationKind = switch (allocation_type.kind()) {
            .list => .list,
            .map => .map,
            else => return error.InvalidListAllocation,
        };
        if (allocation.kind != expected_kind or allocation.pointer_offset == allocation.length_offset or
            allocation.element_byte_size == 0 or allocation.element_alignment == 0 or
            (allocation.element_alignment & (allocation.element_alignment - 1)) != 0 or
            allocation.element_stride < allocation.element_byte_size or allocation.element_core_words.len == 0 or
            allocation.max_items == 0 or allocation.allocation == .none or allocation.free == .none)
        {
            return error.InvalidListAllocation;
        }
        for (payload.list_allocations[0..index]) |previous| {
            if (same_path(previous.path, allocation.path)) return error.DuplicateListAllocationPath;
        }

        var matched_asset = false;
        for (payload.value_plan.linear_assets) |asset| {
            if (asset.kind != .list and asset.kind != .map) continue;
            if (!numeric_path_matches_named_path(payload.source_type, asset.path, allocation.path)) continue;
            if (matched_asset or !payload_list_allocation_matches_asset(payload, allocation, asset)) {
                return error.InvalidListAllocation;
            }
            matched_asset = true;
        }
        if (!matched_asset) return error.InvalidListAllocation;
    }
}

fn payload_list_allocation_matches_asset(
    payload: PayloadPlan,
    allocation: PayloadListAllocation,
    asset: value_plan.LinearAsset,
) bool {
    const expected_kind: PayloadAllocationKind = switch (asset.kind) {
        .list => .list,
        .map => .map,
        else => return false,
    };
    if (allocation.kind != expected_kind or
        allocation.pointer_offset != (asset.pointer_offset orelse return false) or
        allocation.length_offset != (asset.length_offset orelse return false) or
        allocation.element_byte_size != (asset.element_byte_size orelse return false) or
        allocation.element_alignment != (asset.element_alignment orelse return false) or
        allocation.element_stride != (asset.element_stride orelse return false) or
        allocation.allocation != asset.allocation or allocation.free != asset.free or allocation.max_items == 0)
    {
        return false;
    }

    const measured = measured_node_at_index(payload.measured, asset.node_index) orelse return false;
    const capacity = switch (measured.layout) {
        .list => |facts| facts.capacity,
        .byte_list => |facts| facts.capacity,
        .map => |facts| facts.capacity,
        else => return false,
    };
    return allocation.max_items <= capacity and payload_element_words_match(payload, allocation, asset);
}

fn payload_element_words_match(
    payload: PayloadPlan,
    allocation: PayloadListAllocation,
    asset: value_plan.LinearAsset,
) bool {
    switch (asset.kind) {
        .list => {
            const element = value_plan_child_node(payload.value_plan, asset.path, 0) orelse return false;
            return std.mem.eql(wit_abi_layout.CoreWord, allocation.element_core_words, element.canonical_words);
        },
        .map => {
            const key = value_plan_child_node(payload.value_plan, asset.path, 0) orelse return false;
            const value = value_plan_child_node(payload.value_plan, asset.path, 1) orelse return false;
            const expected_length = std.math.add(usize, key.canonical_words.len, value.canonical_words.len) catch return false;
            if (allocation.element_core_words.len != expected_length) return false;
            return std.mem.eql(wit_abi_layout.CoreWord, allocation.element_core_words[0..key.canonical_words.len], key.canonical_words) and
                std.mem.eql(wit_abi_layout.CoreWord, allocation.element_core_words[key.canonical_words.len..], value.canonical_words);
        },
        else => return false,
    }
}

fn value_plan_child_node(
    plan: *const value_plan.ValuePlan,
    parent_path: []const u32,
    child_index: u32,
) ?*const value_plan.LayoutNode {
    var found: ?*const value_plan.LayoutNode = null;
    for (plan.nodes) |*node| {
        if (node.path.len != parent_path.len + 1 or
            !std.mem.startsWith(u32, node.path, parent_path) or
            node.path[parent_path.len] != child_index) continue;
        if (found != null) return null;
        found = node;
    }
    return found;
}

fn measured_node_at_index(
    measured: marshal_types.MeasuredNode,
    target_index: u32,
) ?marshal_types.MeasuredNode {
    var next_index: usize = 0;
    return measured_node_at_index_from(measured, target_index, &next_index);
}

fn measured_node_at_index_from(
    measured: marshal_types.MeasuredNode,
    target_index: u32,
    next_index: *usize,
) ?marshal_types.MeasuredNode {
    const current_index = next_index.*;
    next_index.* += 1;
    if (current_index == target_index) return measured;
    for (measured.children) |child| {
        if (measured_node_at_index_from(child, target_index, next_index)) |found| return found;
    }
    return null;
}

fn numeric_path_matches_named_path(
    source: *const wit_abi_types.AbiType,
    numeric_path: []const u32,
    named_path: []const []const u8,
) bool {
    if (numeric_path.len != named_path.len) return false;
    var current = source;
    for (numeric_path, named_path) |index, name| {
        current = switch (current.kind()) {
            .list => if (index == 0 and std.mem.eql(u8, name, "element"))
                current.list_element() orelse return false
            else
                return false,
            .map => if (index == 0 and std.mem.eql(u8, name, "key"))
                current.map_key() orelse return false
            else if (index == 1 and std.mem.eql(u8, name, "value"))
                current.map_value() orelse return false
            else
                return false,
            .tuple => blk: {
                const named_index = std.fmt.parseInt(u32, name, 10) catch return false;
                if (named_index != index) return false;
                break :blk current.tuple_element_at(@intCast(index)) orelse return false;
            },
            .record => blk: {
                const field = current.record_field_at(@intCast(index)) orelse return false;
                if (!std.mem.eql(u8, field.name, name)) return false;
                break :blk field.value;
            },
            .option => if (index == 1 and std.mem.eql(u8, name, "some"))
                current.option_value() orelse return false
            else
                return false,
            .result => if (index == 0 and std.mem.eql(u8, name, "ok"))
                current.result_ok() orelse return false
            else if (index == 1 and std.mem.eql(u8, name, "err"))
                current.result_err() orelse return false
            else
                return false,
            .variant => blk: {
                const case = current.variant_case_at(@intCast(index)) orelse return false;
                if (!std.mem.eql(u8, case.name, name)) return false;
                break :blk case.payload orelse return false;
            },
            .unit, .scalar, .text, .resource => return false,
        };
    }
    return true;
}

fn validate_measured_source_node(
    source: *const wit_abi_types.AbiType,
    plan: *const value_plan.ValuePlan,
    next_node: *usize,
    parent_path: []const u32,
    child_index: ?u32,
) anyerror!void {
    if (next_node.* >= plan.nodes.len) return error.MeasuredChildCountMismatch;
    const node_index = next_node.*;
    const node = plan.nodes[node_index];
    if (node.kind != source.kind() or node.path.len != parent_path.len + @intFromBool(child_index != null)) {
        return error.MeasuredKindMismatch;
    }
    if (parent_path.len != 0 and !std.mem.eql(u32, node.path[0..parent_path.len], parent_path)) {
        return error.InvalidNodePath;
    }
    if (child_index) |index| {
        if (node.path[node.path.len - 1] != index) return error.InvalidNodePath;
    } else if (node.path.len != 0) {
        return error.InvalidNodePath;
    }

    next_node.* += 1;
    try validate_node_resources(source, node_index, plan);
    try validate_node_assets(source, node_index, node, plan);
    switch (source.kind()) {
        .unit, .scalar, .text, .resource => {},
        .list => try validate_measured_source_node(
            source.list_element() orelse return error.MeasuredChildMissing,
            plan,
            next_node,
            node.path,
            0,
        ),
        .map => {
            try validate_measured_source_node(source.map_key() orelse return error.MeasuredChildMissing, plan, next_node, node.path, 0);
            try validate_measured_source_node(source.map_value() orelse return error.MeasuredChildMissing, plan, next_node, node.path, 1);
        },
        .tuple => {
            const count = source.tuple_element_count() orelse return error.MeasuredChildMissing;
            for (0..count) |index| {
                try validate_measured_source_node(source.tuple_element_at(index) orelse return error.MeasuredChildMissing, plan, next_node, node.path, @intCast(index));
            }
        },
        .record => {
            const count = source.record_field_count() orelse return error.MeasuredChildMissing;
            for (0..count) |index| {
                try validate_measured_source_node(source.record_field_at(index).?.value, plan, next_node, node.path, @intCast(index));
            }
        },
        .option => if (source.option_value()) |child| {
            try validate_measured_source_node(child, plan, next_node, node.path, 1);
        },
        .result => {
            if (source.result_ok()) |child| try validate_measured_source_node(child, plan, next_node, node.path, 0);
            if (source.result_err()) |child| try validate_measured_source_node(child, plan, next_node, node.path, 1);
        },
        .variant => {
            const count = source.variant_case_count() orelse return error.MeasuredChildMissing;
            for (0..count) |index| {
                const case = source.variant_case_at(index) orelse return error.MeasuredChildMissing;
                if (case.payload) |child| try validate_measured_source_node(child, plan, next_node, node.path, @intCast(index));
            }
        },
    }
}

const ResourcePathMatch = struct {
    name: []const u8,
    mode: wit_abi_types.ResourceMode,
};

fn resource_at_path(source: *const wit_abi_types.AbiType, path: []const []const u8) ?ResourcePathMatch {
    const resource = type_at_path(source, path) orelse return null;
    if (resource.kind() != .resource) return null;
    return .{
        .name = resource.resource_name() orelse return null,
        .mode = resource.resource_mode() orelse return null,
    };
}

fn resource_drop_import_matches(actual: []const u8, resource: []const u8) bool {
    const prefix = "[resource-drop]";
    return actual.len == prefix.len + resource.len and
        std.mem.startsWith(u8, actual, prefix) and
        std.mem.eql(u8, actual[prefix.len..], resource);
}

fn type_at_path(source: *const wit_abi_types.AbiType, path: []const []const u8) ?*const wit_abi_types.AbiType {
    if (path.len == 0) return source;
    const next = path[0];
    return switch (source.kind()) {
        .list => if (std.mem.eql(u8, next, "element")) type_at_path(source.list_element() orelse return null, path[1..]) else null,
        .map => if (std.mem.eql(u8, next, "key"))
            type_at_path(source.map_key() orelse return null, path[1..])
        else if (std.mem.eql(u8, next, "value"))
            type_at_path(source.map_value() orelse return null, path[1..])
        else
            null,
        .tuple => blk: {
            const index = std.fmt.parseInt(usize, next, 10) catch break :blk null;
            const count = source.tuple_element_count() orelse break :blk null;
            if (index >= count) break :blk null;
            break :blk type_at_path(source.tuple_element_at(index) orelse break :blk null, path[1..]);
        },
        .record => blk: {
            const count = source.record_field_count() orelse break :blk null;
            for (0..count) |index| {
                const field = source.record_field_at(index) orelse continue;
                if (std.mem.eql(u8, field.name, next)) break :blk type_at_path(field.value, path[1..]);
            }
            break :blk null;
        },
        .option => if (std.mem.eql(u8, next, "some")) type_at_path(source.option_value() orelse return null, path[1..]) else null,
        .result => if (std.mem.eql(u8, next, "ok"))
            type_at_path(source.result_ok() orelse return null, path[1..])
        else if (std.mem.eql(u8, next, "err"))
            type_at_path(source.result_err() orelse return null, path[1..])
        else
            null,
        .variant => blk: {
            const count = source.variant_case_count() orelse break :blk null;
            for (0..count) |index| {
                const case = source.variant_case_at(index) orelse continue;
                if (std.mem.eql(u8, case.name, next)) break :blk type_at_path(case.payload orelse break :blk null, path[1..]);
            }
            break :blk null;
        },
        else => null,
    };
}

fn validate_variant_ownership_guards(
    source: *const wit_abi_types.AbiType,
    leaf: OwnershipLeaf,
) ContractError!void {
    var guard_index: usize = 0;
    for (leaf.path, 0..) |case_name, path_index| {
        const variant_type = type_at_path(source, leaf.path[0..path_index]) orelse return error.InvalidOwnershipPath;
        if (variant_type.kind() != .option and variant_type.kind() != .result and variant_type.kind() != .variant) continue;
        if (type_at_path(variant_type, leaf.path[path_index .. path_index + 1]) == null) return error.InvalidOwnershipPath;
        if (guard_index >= leaf.variant_guards.len) return error.InvalidOwnershipPath;

        const tag = variant_case_tag(variant_type, case_name) orelse return error.InvalidOwnershipPath;
        const guard = leaf.variant_guards[guard_index];
        if (!same_path(guard.variant_path, leaf.path[0..path_index]) or
            !std.mem.eql(u8, guard.case_name, case_name) or guard.tag != tag) return error.InvalidOwnershipPath;
        guard_index += 1;
    }
    if (guard_index != leaf.variant_guards.len) return error.InvalidOwnershipPath;
}

fn variant_case_tag(source: *const wit_abi_types.AbiType, name: []const u8) ?u32 {
    return switch (source.kind()) {
        .option => if (std.mem.eql(u8, name, "some")) 1 else null,
        .result => if (std.mem.eql(u8, name, "ok"))
            0
        else if (std.mem.eql(u8, name, "err"))
            1
        else
            null,
        .variant => blk: {
            const count = source.variant_case_count() orelse break :blk null;
            for (0..count) |index| {
                const case = source.variant_case_at(index) orelse continue;
                if (std.mem.eql(u8, case.name, name)) break :blk case.tag;
            }
            break :blk null;
        },
        else => null,
    };
}

fn validate_node_resources(source: *const wit_abi_types.AbiType, node_index: usize, plan: *const value_plan.ValuePlan) !void {
    var matching_resources: usize = 0;
    for (plan.resources) |resource| {
        if (resource.node_index != node_index) continue;
        matching_resources += 1;
        if (source.kind() != .resource or
            !std.mem.eql(u8, resource.type_name, source.resource_name() orelse return error.ResourceTypeMismatch) or
            resource.mode != (source.resource_mode() orelse return error.ResourceTypeMismatch) or
            !std.mem.eql(u32, resource.path, plan.nodes[node_index].path)) return error.ResourceTypeMismatch;
    }
    if (matching_resources != @intFromBool(source.kind() == .resource)) return error.ResourceTypeMismatch;
}

fn validate_node_assets(
    source: *const wit_abi_types.AbiType,
    node_index: usize,
    node: value_plan.LayoutNode,
    plan: *const value_plan.ValuePlan,
) !void {
    var ordinary_asset_count: usize = 0;
    var indirect_asset_count: usize = 0;
    for (plan.linear_assets) |asset| {
        if (asset.node_index != node_index) continue;
        if (!std.mem.eql(u32, asset.path, node.path)) return error.LinearAssetPathMismatch;
        if (asset.kind == .indirect) {
            indirect_asset_count += 1;
            continue;
        }
        ordinary_asset_count += 1;
        const expected_kind: value_plan.LinearAssetKind = switch (source.kind()) {
            .text => .text,
            .list => .list,
            .map => .map,
            else => return error.LinearAssetKindMismatch,
        };
        if (asset.kind != expected_kind) return error.LinearAssetKindMismatch;
    }

    const expected_ordinary_count: usize = switch (source.kind()) {
        .text, .list, .map => 1,
        else => 0,
    };
    const expected_indirect_count = @as(usize, @intFromBool(node.slot_indirect != null)) + @intFromBool(node.indirect != null);
    if (ordinary_asset_count != expected_ordinary_count or indirect_asset_count != expected_indirect_count) {
        return error.LinearAssetMismatch;
    }
}

const CoreFieldLayout = struct {
    byte_size: u32,
    alignment: u32,
};

fn validate_record_layout(layout: p3_async_manifest.RecordLayout) ContractError!void {
    if (layout.name.len == 0 or layout.byte_size == 0 or !is_power_of_two(layout.alignment)) {
        return error.InvalidPayloadLayout;
    }

    for (layout.fields, 0..) |field, field_index| {
        if (field.name.len == 0) return error.InvalidPayloadLayout;
        const field_layout = core_field_layout(field.core_type) orelse return error.InvalidPayloadLayout;
        if (field.offset % field_layout.alignment != 0 or
            field_layout.byte_size > layout.byte_size or
            field.offset > layout.byte_size - field_layout.byte_size)
        {
            return error.InvalidPayloadLayout;
        }

        const field_end = field.offset + field_layout.byte_size;
        for (layout.fields[0..field_index]) |previous| {
            if (std.mem.eql(u8, previous.name, field.name)) return error.InvalidPayloadLayout;
            const previous_layout = core_field_layout(previous.core_type) orelse return error.InvalidPayloadLayout;
            const previous_end = previous.offset + previous_layout.byte_size;
            if (field.offset < previous_end and previous.offset < field_end) {
                return error.InvalidPayloadLayout;
            }
        }
    }
}

fn core_field_layout(core_type: []const u8) ?CoreFieldLayout {
    if (std.mem.eql(u8, core_type, "i32") or std.mem.eql(u8, core_type, "f32")) {
        return .{ .byte_size = 4, .alignment = 4 };
    }
    if (std.mem.eql(u8, core_type, "i64") or std.mem.eql(u8, core_type, "f64")) {
        return .{ .byte_size = 8, .alignment = 8 };
    }
    return null;
}

fn is_power_of_two(value: u32) bool {
    return value != 0 and (value & (value - 1)) == 0;
}

fn validate_record_ownership_paths(
    payload: PayloadLayout,
    ownership: OwnershipTransferPlan,
) ContractError!void {
    const layout = switch (payload) {
        .record => |record| record,
        else => return,
    };

    for (ownership.leaves) |leaf| {
        if (!record_ownership_path_matches(layout, leaf)) return error.InvalidOwnershipPath;
    }
}

fn record_ownership_path_matches(
    layout: p3_async_manifest.RecordLayout,
    leaf: OwnershipLeaf,
) bool {
    if (leaf.path.len == 0) return false;
    if (layout.source_fields.len == 0) {
        for (layout.fields) |field| {
            if (!std.mem.eql(u8, field.name, leaf.path[leaf.path.len - 1])) continue;
            return std.mem.eql(u8, field.core_type, "i32") and field.offset == leaf.handle_offset;
        }
        return false;
    }

    for (layout.source_fields) |field| {
        const storage = owned_storage_for_path(
            field.name,
            field.source_type,
            field.storage,
            field.ownership,
            field.resource,
            field.drop_import,
            field.nested_fields,
            leaf.path,
            0,
            leaf.resource,
            leaf.drop_import,
        ) orelse continue;
        for (layout.fields) |measured_field| {
            if (std.mem.eql(u8, measured_field.name, storage) and
                std.mem.eql(u8, measured_field.core_type, "i32") and
                measured_field.offset == leaf.handle_offset)
            {
                return true;
            }
        }
    }
    return false;
}

fn owned_storage_for_path(
    name: []const u8,
    source_type: []const u8,
    storage: []const []const u8,
    ownership: p3_async_manifest.RecordOwnership,
    resource: ?[]const u8,
    drop_import: ?[]const u8,
    nested_fields: []const p3_async_manifest.RecordNestedField,
    path: []const []const u8,
    path_index: usize,
    expected_resource: []const u8,
    expected_drop_import: []const u8,
) ?[]const u8 {
    if (path_index >= path.len or !std.mem.eql(u8, name, path[path_index])) return null;
    if (path_index + 1 == path.len) {
        if (ownership != .own or !std.mem.eql(u8, source_type, expected_resource) or
            resource == null or !std.mem.eql(u8, resource.?, expected_resource) or
            drop_import == null or !std.mem.eql(u8, drop_import.?, expected_drop_import) or
            storage.len != 1)
        {
            return null;
        }
        return storage[0];
    }

    for (nested_fields) |field| {
        if (owned_storage_for_path(
            field.name,
            field.source_type,
            field.storage,
            field.ownership,
            field.resource,
            field.drop_import,
            field.nested_fields,
            path,
            path_index + 1,
            expected_resource,
            expected_drop_import,
        )) |owned_storage| return owned_storage;
    }
    return null;
}

fn validate_ownership(ownership: OwnershipTransferPlan, allow_root: bool) ContractError!void {
    for (ownership.leaves, 0..) |leaf, index| {
        if (leaf.path.len == 0 and !allow_root) return error.InvalidOwnershipPath;
        if (leaf.resource.len == 0) return error.InvalidContract;
        if (leaf.drop_import.len == 0) return error.MissingDropImport;
        if (leaf.absence_sentinel) |sentinel| {
            if (sentinel == 0) return error.ZeroHandleAbsenceSentinel;
        }
        for (ownership.leaves[0..index]) |prior| {
            if (prior.bit == leaf.bit) return error.DuplicateOwnershipBit;
            if (same_path(prior.path, leaf.path)) return error.DuplicateOwnershipPath;
        }
        for (ownership.parents) |parent| {
            if (parent.bit == leaf.bit) return error.DuplicateOwnershipBit;
            if (same_path(parent.path, leaf.path)) return error.DuplicateOwnershipPath;
        }
    }

    for (ownership.parents, 0..) |parent, index| {
        if (parent.path.len == 0) return error.InvalidOwnershipParent;
        for (ownership.parents[0..index]) |prior| {
            if (prior.bit == parent.bit) return error.DuplicateOwnershipBit;
            if (same_path(prior.path, parent.path)) return error.DuplicateOwnershipPath;
        }
        var has_child = false;
        for (ownership.leaves) |leaf| {
            if (is_strict_prefix(parent.path, leaf.path)) {
                has_child = true;
                break;
            }
        }
        if (!has_child) return error.InvalidOwnershipParent;
    }
}

fn validate_list_allocations(
    allocations: []const ListAllocation,
    ownership: OwnershipTransferPlan,
) ContractError!void {
    for (allocations, 0..) |allocation, index| {
        if (allocation.path.len == 0 or allocation.element_core_type.len == 0 or
            allocation.release_import.len == 0 or
            allocation.pointer_offset == allocation.length_offset or
            allocation.element_stride == 0 or allocation.max_items == 0)
            return error.InvalidListAllocation;

        for (allocations[0..index]) |prior| {
            if (same_path(prior.path, allocation.path)) return error.DuplicateListAllocationPath;
        }
        for (ownership.leaves) |leaf| {
            if (same_path(leaf.path, allocation.path)) return error.ListAllocationOwnershipOverlap;
        }
    }
}

fn validate_terminal(terminal: TerminalContract) ContractError!void {
    if (terminal.close_action.len == 0 or terminal.cancel_action.len == 0 or terminal.cleanup_order.len == 0) {
        return error.InvalidCleanupOrder;
    }
    if (terminal.abort_action) |action| {
        if (action.len == 0) return error.InvalidCleanupOrder;
    }

    var seen: [@typeInfo(CleanupStage).@"enum".field_names.len]bool = @splat(false);
    var previous_rank: u8 = 0;
    for (terminal.cleanup_order, 0..) |stage, index| {
        const ordinal = @backingInt(stage);
        if (seen[ordinal]) return error.DuplicateCleanupStage;
        seen[ordinal] = true;
        if (index != 0 and ordinal < previous_rank) return error.ParentCleanupBeforeChild;
        previous_rank = ordinal;
    }
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_segment, right_segment| {
        if (!std.mem.eql(u8, left_segment, right_segment)) return false;
    }
    return true;
}

fn is_strict_prefix(prefix: []const []const u8, path: []const []const u8) bool {
    if (prefix.len >= path.len) return false;
    for (prefix, path[0..prefix.len]) |prefix_segment, path_segment| {
        if (!std.mem.eql(u8, prefix_segment, path_segment)) return false;
    }
    return true;
}

const RecordProducerKind = enum {
    direct,
    mixed,
    pair,
    triple,
    nested,
    list,
    dynamic_list,
    batched_list,
};

const direct_ticket_path = [_][]const u8{"ticket"};
const mixed_ticket_path = [_][]const u8{"ticket"};
const pair_left_path = [_][]const u8{"left"};
const pair_right_path = [_][]const u8{"right"};
const triple_left_path = [_][]const u8{"left"};
const triple_middle_path = [_][]const u8{"middle"};
const triple_right_path = [_][]const u8{"right"};
const nested_inner_path = [_][]const u8{"inner"};
const nested_inner_ticket_path = [_][]const u8{ "inner", "ticket" };
const list_owned_values_path = [_][]const u8{"values"};
const list_owned_ticket_path = [_][]const u8{"ticket"};
const two_list_first_path = [_][]const u8{"first"};
const two_list_second_path = [_][]const u8{"second"};
const two_list_ticket_path = [_][]const u8{"ticket"};
const list_path = [_][]const u8{"list"};
const list_ticket_path = [_][]const u8{ "list", "ticket" };

// These arrays are intentionally module constants. The current producer
// registry admits only the named private layouts below, so conversion can
// borrow path storage without introducing an ownership/deinit obligation.
const direct_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &direct_ticket_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const mixed_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &mixed_ticket_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const pair_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &pair_left_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    .{ .path = &pair_right_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1 },
};
const triple_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &triple_left_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
    .{ .path = &triple_middle_path, .resource = "ticket", .handle_offset = 4, .drop_import = "[resource-drop]ticket", .bit = 1 },
    .{ .path = &triple_right_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 2 },
};
const nested_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &nested_inner_ticket_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const nested_ticket_parents = [_]OwnershipParent{
    .{ .path = &nested_inner_path, .bit = 1 },
};
const list_owned_record_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &list_owned_ticket_path, .resource = "ticket", .handle_offset = 8, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const list_owned_record_allocations = [_]ListAllocation{
    .{
        .path = &list_owned_values_path,
        .element_core_type = "u32",
        .pointer_offset = 0,
        .length_offset = 4,
        .element_stride = 4,
        .max_items = 3,
        .release_import = "cabi_realloc",
    },
};
const two_list_owned_record_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &two_list_ticket_path, .resource = "ticket", .handle_offset = 16, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const two_list_owned_record_allocations = [_]ListAllocation{
    .{
        .path = &two_list_first_path,
        .element_core_type = "u32",
        .pointer_offset = 0,
        .length_offset = 4,
        .element_stride = 4,
        .max_items = 3,
        .release_import = "cabi_realloc",
    },
    .{
        .path = &two_list_second_path,
        .element_core_type = "u32",
        .pointer_offset = 8,
        .length_offset = 12,
        .element_stride = 4,
        .max_items = 3,
        .release_import = "cabi_realloc",
    },
};
const list_ticket_leaves = [_]OwnershipLeaf{
    .{ .path = &list_ticket_path, .resource = "ticket", .handle_offset = 0, .drop_import = "[resource-drop]ticket", .bit = 0 },
};
const list_ticket_parents = [_]OwnershipParent{
    .{ .path = &list_path, .bit = 1 },
};

/// Convert one already-admitted manifest shape to the private normalized
/// contract. This function deliberately accepts the shape alongside its
/// descriptor so callers cannot use a neighboring descriptor's measured
/// layout. All returned slices borrow descriptor storage or the constants
/// above; callers release only the registry that owns descriptor storage.
pub fn producer_contract_from_shape(
    descriptor: p3_async_manifest.Descriptor,
    shape: p3_async_manifest.LoweringShape,
) ContractError!ProducerContract {
    if (descriptor.locator.len == 0 or descriptor.member.len == 0 or
        descriptor.wit_sha256 == null or descriptor.wit_sha256.?.len == 0)
        return error.UnsupportedProducerContract;

    return switch (shape) {
        .owned_record_stream_producer => |value| build_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            .direct,
        ),
        .record_resource_mixed_stream_producer => |value| build_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            .mixed,
        ),
        .record_resource_pair_stream_producer => |value| build_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            .pair,
        ),
        .record_resource_triple_stream_producer => |value| build_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            .triple,
        ),
        .record_resource_nested_stream_producer => |value| build_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            .nested,
        ),
        .record_resource_pair_parameterized_stream_producer => |value| build_parameterized_pair_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
        ),
        .record_resource_list_owned_record_stream_producer => |value| build_list_owned_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
            value.record_list_layout,
        ),
        .record_resource_two_list_owned_record_stream_producer => |value| build_two_list_owned_record_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.producer,
            value.stream,
        ),
        .record_resource_list_stream_producer => |value| build_list_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.list_layout,
            value.producer,
            value.stream,
            .list,
        ),
        .record_resource_list_stream_dynamic_producer => |value| build_list_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.list_layout,
            value.producer,
            value.stream,
            .dynamic_list,
        ),
        .record_resource_list_stream_batched_producer => |value| build_list_contract(
            descriptor,
            value.element,
            value.record_layout,
            value.list_layout,
            value.producer,
            value.stream,
            .batched_list,
        ),
        .scalar_list_stream_producer => |value| build_scalar_list_contract(
            descriptor,
            value.element,
            value.list_layout,
            value.producer,
            value.stream,
        ),
        else => error.UnsupportedProducerContract,
    };
}

/// Convert an admitted producer descriptor through its normalized evidence.
pub fn producer_contract_from_descriptor(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
) ContractError!ProducerContract {
    const view = try producer_descriptor_view(allocator, descriptor);
    return view.contract;
}

pub fn producer_descriptor_view(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
) ContractError!ProducerDescriptorView {
    if (descriptor.canonical.producer_entry_params.len == 0) return error.UnsupportedProducerContract;
    const shape = p3_async_manifest.lowering_shape(descriptor) orelse
        return error.UnsupportedProducerContract;
    const contract = switch (shape) {
        .recursive_record_stream_producer => |value| try recursive_contract_from_descriptor(allocator, descriptor, value),
        else => try producer_contract_from_shape(descriptor, shape),
    };
    const descriptor_hash = descriptor.wit_sha256 orelse return error.UnsupportedProducerContract;
    return .{
        .descriptor_id = contract.descriptor_id,
        .descriptor_hash = descriptor_hash,
        .source = contract.source,
        .source_binding_required = descriptor.canonical.producer != null or
            descriptor.canonical.parameterized_owned_record_pair_producer != null,
        .sink = contract.sink,
        .input = contract.input,
        .entry_params = descriptor.canonical.producer_entry_params,
        .terminal = contract.terminal,
        .payload = contract.payload,
        .ownership = contract.ownership,
        .contract = contract,
    };
}

/// Temporary input adapter retained while legacy route emitters migrate to the
/// generic descriptor view.
pub fn producer_contract_from_legacy_descriptor(
    descriptor: p3_async_manifest.Descriptor,
) ContractError!ProducerContract {
    const shape = p3_async_manifest.lowering_shape(descriptor) orelse
        return error.UnsupportedProducerContract;
    if (shape == .recursive_record_stream_producer) return error.UnsupportedProducerContract;
    return producer_contract_from_shape(descriptor, shape);
}

fn recursive_contract_from_descriptor(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    shape: p3_async_manifest.RecursiveRecordStreamProducerShape,
) ContractError!ProducerContract {
    const canonical = descriptor.canonical.recursive_payload orelse return error.UnsupportedProducerContract;
    const descriptor_hash = descriptor.wit_sha256 orelse return error.UnsupportedProducerContract;
    const source_type = allocator.create(wit_abi_types.AbiType) catch return error.OutOfMemory;
    source_type.* = canonical.source_type.clone(allocator) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedProducerContract,
    };
    const measured = measured_node_clone.clone_into_arena(allocator, canonical.measured) catch return error.OutOfMemory;
    const value_plan_storage = allocator.create(value_plan.ValuePlan) catch return error.OutOfMemory;
    value_plan_storage.* = value_plan.build(allocator, .{
        .package = descriptor.wit.package,
        .world = descriptor.wit.world,
        .member = descriptor.wit.operation,
        .revision = "p3-async-wit-v1",
        .schema_hash = descriptor_hash,
    }, source_type, .lower, measured) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedProducerContract,
    };
    const normalized = producer_payload_plan.normalize(allocator, .{
        .descriptor_identity = value_plan_storage.descriptor,
        .source_type = source_type,
        .measured = measured,
        .value_plan = value_plan_storage,
        .resource_actions = canonical.resource_actions,
        .allocation_limits = &.{},
    }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedProducerContract,
    };
    return measured_stream_contract(descriptor, shape, normalized.payload, normalized.ownership) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.UnsupportedProducerContract,
    };
}

fn build_record_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    layout: p3_async_manifest.RecordLayout,
    producer: p3_async_manifest.ProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
    kind: RecordProducerKind,
) ContractError!ProducerContract {
    if (!record_descriptor_matches(descriptor, element, producer, stream) or
        !record_effect_matches(descriptor, kind)) return error.UnsupportedProducerContract;

    const ownership = switch (kind) {
        .direct => try ownership_for_direct(layout),
        .mixed => try ownership_for_mixed(layout),
        .pair => try ownership_for_pair(layout),
        .triple => try ownership_for_triple(layout),
        .nested => try ownership_for_nested(layout),
        else => return error.UnsupportedProducerContract,
    };
    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = source_from_producer(producer),
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .record = layout },
        .ownership = ownership,
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = try input_policy_from_producer(producer),
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn build_list_owned_record_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    layout: p3_async_manifest.RecordLayout,
    producer: p3_async_manifest.ProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
    record_list_layout: p3_async_manifest.RecordListLayout,
) ContractError!ProducerContract {
    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-owned-record-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8feb303ff5150142314a3b8b0aab59c4ca1b177b3f2981eaaa68bed38470ea88") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !std.mem.eql(u8, element, "list-entry") or
        !std.mem.eql(u8, stream.element, "list-entry") or
        !record_descriptor_matches(descriptor, element, producer, stream) or
        !valid_list_owned_record_layout(layout) or
        !valid_record_list_layout(record_list_layout) or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-list-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-entry") or
        producer.source_core_params.len != 2 or
        !std.mem.eql(u8, producer.source_core_params[0], "i32") or
        !std.mem.eql(u8, producer.source_core_params[1], "i32") or
        producer.source_core_results.len != 0 or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream"))
        return error.UnsupportedProducerContract;

    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = source_from_producer(producer),
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .record = layout },
        .ownership = try ownership_for_list_owned_record(layout),
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = try input_policy_from_producer(producer),
        .list_allocations = &list_owned_record_allocations,
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn build_two_list_owned_record_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    layout: p3_async_manifest.RecordLayout,
    producer: p3_async_manifest.ProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
) ContractError!ProducerContract {
    if (!std.mem.eql(u8, descriptor.effect, "record-resource-two-list-owned-record-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-two-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "14ba67e070346a127e75c7dfd73c71d6082ad7d9385c7d803834319dabc6404a") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-two-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-two-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !std.mem.eql(u8, element, "two-list-entry") or
        !std.mem.eql(u8, stream.element, "two-list-entry") or
        !record_descriptor_matches(descriptor, element, producer, stream) or
        !valid_two_list_owned_record_layout(layout) or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-two-list-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        producer.source_core_params.len != 1 or
        !std.mem.eql(u8, producer.source_core_params[0], "i32") or
        producer.source_core_results.len != 1 or
        !std.mem.eql(u8, producer.source_core_results[0], "i32") or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-two-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream"))
        return error.UnsupportedProducerContract;

    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = source_from_producer(producer),
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .record = layout },
        .ownership = .{ .leaves = &two_list_owned_record_ticket_leaves, .parents = &.{} },
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = try input_policy_from_producer(producer),
        .list_allocations = &two_list_owned_record_allocations,
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn build_parameterized_pair_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    layout: p3_async_manifest.RecordLayout,
    producer: p3_async_manifest.ParameterizedOwnedRecordPairProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
) ContractError!ProducerContract {
    if (!std.mem.eql(u8, descriptor.effect, "record-resource-pair-parameterized-stream-producer") or
        !std.mem.eql(u8, element, "resource-pair") or
        !record_descriptor_matches_common(descriptor, stream) or
        producer.stream_capacity == 0 or producer.source_module.len == 0 or
        producer.source_import_name.len == 0 or producer.resource_drop_import.len == 0 or
        producer.terminal.len == 0 or producer.runtime_mode_param.len == 0 or
        producer.left_seed_param.len == 0 or producer.right_seed_param.len == 0 or
        producer.producer_core_params.len == 0 or producer.producer_core_results.len == 0)
        return error.UnsupportedProducerContract;
    const ownership = try ownership_for_pair(layout);
    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = .{
            .module = producer.source_module,
            .import_name = producer.source_import_name,
            .core_params = producer.source_core_params,
            .core_results = producer.source_core_results,
        },
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .record = layout },
        .ownership = ownership,
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = .{ .parameterized_pair = .{
            .mode_parameter = producer.runtime_mode_param,
            .left_seed_parameter = producer.left_seed_param,
            .right_seed_parameter = producer.right_seed_param,
            .producer_core_params = producer.producer_core_params,
            .producer_core_results = producer.producer_core_results,
        } },
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn build_list_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    record_layout: p3_async_manifest.RecordLayout,
    list_layout: p3_async_manifest.ListResourceLayout,
    producer: p3_async_manifest.ProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
    kind: RecordProducerKind,
) ContractError!ProducerContract {
    if (!producer_descriptor_matches(descriptor, stream) or
        !std.mem.eql(u8, stream.element, "list<resource-entry>") or
        !std.mem.eql(u8, element, "resource-entry") or
        !list_effect_matches(descriptor, kind) or
        !valid_owned_record_layout(record_layout, "resource-entry", &.{"ticket"}, &.{0}) or
        list_layout.result_pointer_offset == 0 or list_layout.result_length_offset == 0 or
        list_layout.element_stride == 0 or list_layout.max_items == 0 or
        list_layout.ticket_offset != 0) return error.UnsupportedProducerContract;
    if (kind == .list and (producer.runtime_count_param != null or producer.runtime_max != null or
        producer.batch_count != null or producer.batch_lengths != null))
        return error.UnsupportedProducerContract;
    if (kind == .dynamic_list and (producer.runtime_count_param == null or producer.runtime_max == null or
        producer.runtime_mode_param != null or producer.batch_count != null or producer.batch_lengths != null))
        return error.UnsupportedProducerContract;
    if (kind == .batched_list and (producer.runtime_count_param != null or producer.runtime_max != null or
        producer.runtime_mode_param == null or producer.batch_count == null or producer.batch_lengths == null))
        return error.UnsupportedProducerContract;

    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = source_from_producer(producer),
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .list = .{
            .pointer_offset = list_layout.result_pointer_offset,
            .length_offset = list_layout.result_length_offset,
            .element_stride = list_layout.element_stride,
            .max_items = list_layout.max_items,
        } },
        .ownership = .{
            .leaves = &list_ticket_leaves,
            .parents = &list_ticket_parents,
        },
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = try input_policy_from_producer(producer),
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn build_scalar_list_contract(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    list_layout: p3_async_manifest.ScalarListLayout,
    producer: p3_async_manifest.ScalarListProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
) ContractError!ProducerContract {
    if (!std.mem.eql(u8, descriptor.effect, "scalar-list-stream-producer") or
        !std.mem.eql(u8, element, "list<u32>") or
        !producer_descriptor_matches(descriptor, stream) or
        !std.mem.eql(u8, stream.element, element) or
        list_layout.result_pointer_offset == 0 or list_layout.result_length_offset == 0 or
        list_layout.element_stride == 0 or list_layout.max_items == 0 or
        producer.stream_capacity == 0 or producer.runtime_max == 0 or
        producer.runtime_count_param.len == 0) return error.UnsupportedProducerContract;

    const value = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        // Scalar-list producers have no separate make-ticket operation. The
        // descriptor's measured async operation is the only source fact.
        .source = .{
            .module = descriptor.canonical.async_import_module,
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .sink = sink_from_stream(descriptor, stream, producer.stream_capacity),
        .payload = .{ .list = .{
            .pointer_offset = list_layout.result_pointer_offset,
            .length_offset = list_layout.result_length_offset,
            .element_stride = list_layout.element_stride,
            .max_items = list_layout.max_items,
        } },
        .ownership = .{ .leaves = &.{}, .parents = &.{} },
        .terminal = terminal_from_stream(producer.terminal, stream),
        .input = .{ .runtime_count = .{
            .parameter = producer.runtime_count_param,
            .maximum = producer.runtime_max,
            .control_modes = producer.control_modes,
        } },
    };
    validate_contract(value) catch return error.UnsupportedProducerContract;
    return value;
}

fn record_descriptor_matches(
    descriptor: p3_async_manifest.Descriptor,
    element: []const u8,
    producer: p3_async_manifest.ProducerCanonical,
    stream: p3_async_manifest.StreamCanonical,
) bool {
    return producer_descriptor_matches(descriptor, stream) and
        std.mem.eql(u8, stream.element, element) and
        producer.stream_capacity != 0 and producer.source_module.len != 0 and
        producer.source_import_name.len != 0 and producer.resource_drop_import.len != 0 and
        producer.terminal.len != 0;
}

fn record_effect_matches(descriptor: p3_async_manifest.Descriptor, kind: RecordProducerKind) bool {
    return switch (kind) {
        .direct => std.mem.eql(u8, descriptor.effect, "record-resource-stream-producer"),
        .mixed => std.mem.eql(u8, descriptor.effect, "record-resource-mixed-stream-producer"),
        .pair => std.mem.eql(u8, descriptor.effect, "record-resource-pair-stream-producer"),
        .triple => std.mem.eql(u8, descriptor.effect, "record-resource-triple-stream-producer"),
        .nested => std.mem.eql(u8, descriptor.effect, "record-resource-nested-stream-producer"),
        else => false,
    };
}

fn list_effect_matches(descriptor: p3_async_manifest.Descriptor, kind: RecordProducerKind) bool {
    return switch (kind) {
        .list => std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-producer"),
        .dynamic_list => std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-dynamic-producer"),
        .batched_list => std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-batched-producer"),
        else => false,
    };
}

fn record_descriptor_matches_common(
    descriptor: p3_async_manifest.Descriptor,
    stream: p3_async_manifest.StreamCanonical,
) bool {
    return producer_descriptor_matches(descriptor, stream);
}

fn producer_descriptor_matches(
    descriptor: p3_async_manifest.Descriptor,
    stream: p3_async_manifest.StreamCanonical,
) bool {
    return descriptor.params.len == 1 and descriptor.params[0].len > "stream<>".len and
        std.mem.startsWith(u8, descriptor.params[0], "stream<") and
        std.mem.endsWith(u8, descriptor.params[0], ">") and
        descriptor.canonical.async_import_module.len != 0 and
        descriptor.canonical.async_import_name.len != 0 and
        std.mem.eql(u8, stream.element, descriptor.params[0][7 .. descriptor.params[0].len - 1]) and
        std.mem.eql(u8, descriptor.member, "consume-via-stream") and
        std.mem.eql(u8, stream.read.import_name, "[async-lower][stream-read-0]consume-via-stream") and
        std.mem.eql(u8, stream.write.import_name, "[async-lower][stream-write-0]consume-via-stream") and
        std.mem.eql(u8, stream.drop_writable.import_name, "[stream-drop-writable-0]consume-via-stream");
}

pub fn measured_stream_contract(
    descriptor: p3_async_manifest.Descriptor,
    shape: p3_async_manifest.RecursiveRecordStreamProducerShape,
    payload: PayloadPlan,
    ownership: OwnershipTransferPlan,
) ContractError!ProducerContract {
    const result = ProducerContract{
        .descriptor_id = descriptor.locator,
        .descriptor_hash = descriptor.wit_sha256,
        .source = source_from_producer(shape.producer),
        .sink = sink_from_stream(descriptor, shape.stream, shape.producer.stream_capacity),
        .payload = .{ .measured = payload },
        .ownership = ownership,
        .terminal = terminal_from_stream(shape.producer.terminal, shape.stream),
        .input = try input_policy_from_producer(shape.producer),
    };
    try validate_contract(result);
    return result;
}

fn source_from_producer(producer: p3_async_manifest.ProducerCanonical) SourceContract {
    return .{
        .module = producer.source_module,
        .import_name = producer.source_import_name,
        .core_params = producer.source_core_params,
        .core_results = producer.source_core_results,
    };
}

fn sink_from_stream(
    descriptor: p3_async_manifest.Descriptor,
    stream: p3_async_manifest.StreamCanonical,
    capacity: u32,
) SinkContract {
    return .{
        .module = descriptor.canonical.async_import_module,
        .member = descriptor.member,
        .capacity = capacity,
        .read_import = stream.read.import_name,
        .write_import = stream.write.import_name,
        .drop_import = stream.drop_writable.import_name,
    };
}

fn terminal_from_stream(terminal: []const u8, stream: p3_async_manifest.StreamCanonical) TerminalContract {
    return .{
        .close_action = terminal,
        .abort_action = null,
        .cancel_action = stream.cancel_write.import_name,
        .cleanup_order = &.{ .resource, .list, .stream, .future, .subtask, .waitable, .frame },
    };
}

fn ownership_for_direct(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!valid_owned_record_layout(layout, "resource-entry", &.{"ticket"}, &.{0})) return error.UnsupportedProducerContract;
    return .{ .leaves = &direct_ticket_leaves, .parents = &.{} };
}

fn ownership_for_mixed(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!std.mem.eql(u8, layout.name, "mixed-entry") or layout.byte_size != 8 or
        layout.alignment != 4 or layout.fields.len != 2 or layout.source_fields.len != 2 or
        !field_matches(layout.fields[0], "code", "i32", 0) or
        !field_matches(layout.fields[1], "ticket", "i32", 4))
        return error.UnsupportedProducerContract;

    const scalar = layout.source_fields[0];
    if (!std.mem.eql(u8, scalar.name, "code") or !std.mem.eql(u8, scalar.source_type, "u32") or
        scalar.storage.len != 1 or !std.mem.eql(u8, scalar.storage[0], "code") or
        scalar.ownership != .none or scalar.resource != null or scalar.drop_import != null or
        scalar.nested_fields.len != 0)
        return error.UnsupportedProducerContract;
    if (!owned_source_matches(layout.source_fields[1], "ticket"))
        return error.UnsupportedProducerContract;
    return .{ .leaves = &mixed_ticket_leaves, .parents = &.{} };
}

fn ownership_for_pair(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!valid_owned_record_layout(layout, "resource-pair", &.{ "left", "right" }, &.{ 0, 4 }))
        return error.UnsupportedProducerContract;
    return .{ .leaves = &pair_ticket_leaves, .parents = &.{} };
}

fn ownership_for_triple(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!valid_owned_record_layout(layout, "resource-triple", &.{ "left", "middle", "right" }, &.{ 0, 4, 8 }))
        return error.UnsupportedProducerContract;
    return .{ .leaves = &triple_ticket_leaves, .parents = &.{} };
}

fn ownership_for_nested(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!std.mem.eql(u8, layout.name, "outer") or layout.byte_size != 4 or layout.fields.len != 1 or
        layout.source_fields.len != 1 or !field_matches(layout.fields[0], "ticket", "i32", 0))
        return error.UnsupportedProducerContract;
    const outer = layout.source_fields[0];
    if (!std.mem.eql(u8, outer.name, "inner") or !std.mem.eql(u8, outer.source_type, "inner") or
        outer.storage.len != 0 or outer.ownership != .none or outer.resource != null or
        outer.drop_import != null or outer.nested_fields.len != 1) return error.UnsupportedProducerContract;
    const leaf = outer.nested_fields[0];
    if (!std.mem.eql(u8, leaf.name, "ticket") or !std.mem.eql(u8, leaf.source_type, "ticket") or
        leaf.storage.len != 1 or !std.mem.eql(u8, leaf.storage[0], "ticket") or
        leaf.ownership != .own or leaf.resource == null or !std.mem.eql(u8, leaf.resource.?, "ticket") or
        leaf.drop_import == null or !std.mem.eql(u8, leaf.drop_import.?, "[resource-drop]ticket") or
        leaf.nested_fields.len != 0) return error.UnsupportedProducerContract;
    return .{ .leaves = &nested_ticket_leaves, .parents = &nested_ticket_parents };
}

fn ownership_for_list_owned_record(layout: p3_async_manifest.RecordLayout) ContractError!OwnershipTransferPlan {
    if (!valid_list_owned_record_layout(layout)) return error.UnsupportedProducerContract;
    return .{ .leaves = &list_owned_record_ticket_leaves, .parents = &.{} };
}

fn valid_record_list_layout(layout: p3_async_manifest.RecordListLayout) bool {
    return layout.pointer_offset == 0 and
        layout.length_offset == 4 and
        layout.element_stride == 4 and
        layout.max_items == 3;
}

fn valid_list_owned_record_layout(layout: p3_async_manifest.RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "list-entry") or
        layout.byte_size != 12 or
        layout.alignment != 4 or
        layout.fields.len != 2 or
        layout.source_fields.len != 2 or
        !field_matches(layout.fields[0], "values", "i32", 0) or
        !field_matches(layout.fields[1], "ticket", "i32", 8)) return false;

    const values = layout.source_fields[0];
    const ticket = layout.source_fields[1];
    return std.mem.eql(u8, values.name, "values") and
        std.mem.eql(u8, values.source_type, "list<u32>") and
        values.storage.len == 1 and
        std.mem.eql(u8, values.storage[0], "values") and
        values.ownership == .none and
        values.resource == null and
        values.drop_import == null and
        values.nested_fields.len == 0 and
        owned_source_matches(ticket, "ticket");
}

fn valid_two_list_owned_record_layout(layout: p3_async_manifest.RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "two-list-entry") or
        layout.byte_size != 20 or
        layout.alignment != 4 or
        layout.fields.len != 3 or
        layout.source_fields.len != 3 or
        !field_matches(layout.fields[0], "first", "i32", 0) or
        !field_matches(layout.fields[1], "second", "i32", 8) or
        !field_matches(layout.fields[2], "ticket", "i32", 16)) return false;

    const first = layout.source_fields[0];
    const second = layout.source_fields[1];
    return valid_two_list_source_matches(first, "first") and
        valid_two_list_source_matches(second, "second") and
        owned_source_matches(layout.source_fields[2], "ticket");
}

fn valid_two_list_source_matches(field: p3_async_manifest.RecordSourceField, name: []const u8) bool {
    return std.mem.eql(u8, field.name, name) and
        std.mem.eql(u8, field.source_type, "list<u32>") and
        field.storage.len == 1 and
        std.mem.eql(u8, field.storage[0], name) and
        field.ownership == .none and
        field.resource == null and
        field.drop_import == null and
        field.nested_fields.len == 0;
}

fn valid_owned_record_layout(
    layout: p3_async_manifest.RecordLayout,
    name: []const u8,
    field_names: []const []const u8,
    offsets: []const u32,
) bool {
    if (!std.mem.eql(u8, layout.name, name) or layout.fields.len != field_names.len or
        layout.source_fields.len != field_names.len or offsets.len != field_names.len or
        layout.byte_size != @as(u32, @intCast(field_names.len * 4))) return false;
    for (field_names, 0..) |field_name, index| {
        if (!field_matches(layout.fields[index], field_name, "i32", offsets[index]) or
            !owned_source_matches(layout.source_fields[index], field_name)) return false;
    }
    return true;
}

fn field_matches(field: p3_async_manifest.RecordField, name: []const u8, core_type: []const u8, offset: u32) bool {
    return std.mem.eql(u8, field.name, name) and std.mem.eql(u8, field.core_type, core_type) and field.offset == offset;
}

fn owned_source_matches(field: p3_async_manifest.RecordSourceField, name: []const u8) bool {
    return std.mem.eql(u8, field.name, name) and std.mem.eql(u8, field.source_type, "ticket") and
        field.storage.len == 1 and std.mem.eql(u8, field.storage[0], name) and field.ownership == .own and
        field.resource != null and std.mem.eql(u8, field.resource.?, "ticket") and
        field.drop_import != null and std.mem.eql(u8, field.drop_import.?, "[resource-drop]ticket") and
        field.nested_fields.len == 0;
}

test "producer contract validates a minimal scalar plan" {
    const value = ProducerContract{
        .descriptor_id = "do:test/producer",
        .source = .{ .module = "source", .import_name = "make", .core_params = &.{}, .core_results = &.{"i32"} },
        .sink = .{ .module = "sink", .member = "consume", .capacity = 1, .read_import = "read", .write_import = "write", .drop_import = "drop" },
        .payload = .{ .scalar = .{ .core_type = "i32", .byte_size = 4, .alignment = 4 } },
        .ownership = .{ .leaves = &.{}, .parents = &.{} },
        .terminal = .{ .close_action = "close", .abort_action = null, .cancel_action = "cancel", .cleanup_order = &.{ .stream, .future, .waitable, .frame } },
        .input = .{ .none = {} },
    };
    try validate_contract(value);
}

test "mixed owned record producer normalizes scalar and resource fields" {
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find(
        "do:g6-2-owned-record-mixed-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    const contract = try producer_contract_from_legacy_descriptor(descriptor);
    const record = switch (contract.payload) {
        .record => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("mixed-entry", record.name);
    try std.testing.expectEqual(@as(u32, 8), record.byte_size);
    try std.testing.expectEqual(@as(u32, 4), record.alignment);
    try std.testing.expectEqual(@as(usize, 2), record.fields.len);
    try std.testing.expectEqualStrings("code", record.fields[0].name);
    try std.testing.expectEqual(@as(u32, 0), record.fields[0].offset);
    try std.testing.expectEqualStrings("ticket", record.fields[1].name);
    try std.testing.expectEqual(@as(u32, 4), record.fields[1].offset);
    try std.testing.expectEqual(@as(usize, 1), contract.ownership.leaves.len);
    try std.testing.expectEqualStrings("ticket", contract.ownership.leaves[0].path[0]);
    try std.testing.expectEqual(@as(u32, 4), contract.ownership.leaves[0].handle_offset);
    try std.testing.expectEqual(@as(u8, 0), contract.ownership.leaves[0].bit);
    try std.testing.expect(contract.ownership.parents.len == 0);
    try std.testing.expect(contract.ownership.complete_write_required);
}
