//! Normalize producer payload ownership and linear-memory facts from one
//! measured ABI tree.
const std = @import("std");
const contract = @import("codegen_component_producer_contract.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");

pub const NormalizeError = error{
    DescriptorIdentityMismatch,
    ValuePlanMismatch,
    SourceMeasuredMismatch,
    UnknownResourceAction,
    DuplicateOwnershipPath,
    IncompleteCleanupLedger,
    InvalidAllocationLimit,
    BorrowedResource,
    UnsupportedIndirectFacts,
    InvalidListAllocation,
    TooManyOwnershipEntries,
};

pub const AllocationLimit = struct {
    path: []const []const u8,
    maximum: u32,
};

pub const Input = struct {
    descriptor_identity: value_plan.DescriptorIdentity,
    source_type: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    value_plan: *const value_plan.ValuePlan,
    resource_actions: []const p3_async_manifest.RecursivePayloadResourceAction,
    allocation_limits: []const AllocationLimit,
};

pub const NormalizedPayload = struct {
    payload: contract.PayloadPlan,
    ownership: contract.OwnershipTransferPlan,
};

pub fn normalize(
    allocator: std.mem.Allocator,
    input: Input,
) (NormalizeError || std.mem.Allocator.Error)!NormalizedPayload {
    if (!same_descriptor_identity(input.descriptor_identity, input.value_plan.descriptor)) {
        return error.DescriptorIdentityMismatch;
    }
    if (input.value_plan.direction != .lower) return error.ValuePlanMismatch;
    if (input.value_plan.cleanup_ledger.entries.len != input.value_plan.linear_assets.len + input.value_plan.resources.len) {
        return error.IncompleteCleanupLedger;
    }
    input.value_plan.validate() catch return error.ValuePlanMismatch;
    input.source_type.validate() catch return error.SourceMeasuredMismatch;
    p3_async_manifest.validate_recursive_payload_layout(allocator, input.source_type, input.measured) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.SourceMeasuredMismatch,
    };

    const matches = input.value_plan.matches_measured(input.source_type, input.measured) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.SourceMeasuredMismatch,
    };
    if (!matches) return error.ValuePlanMismatch;

    if (input.value_plan.has_indirect_layout()) return error.UnsupportedIndirectFacts;

    const list_allocations = try build_list_allocations(allocator, input);
    errdefer free_payload_list_allocations(allocator, list_allocations);
    const ownership = try build_ownership(allocator, input);
    errdefer free_ownership(allocator, ownership);

    return .{
        .payload = .{
            .source_type = input.source_type,
            .measured = input.measured,
            .value_plan = input.value_plan,
            .list_allocations = list_allocations,
        },
        .ownership = ownership,
    };
}

fn build_list_allocations(
    allocator: std.mem.Allocator,
    input: Input,
) (NormalizeError || std.mem.Allocator.Error)![]contract.PayloadListAllocation {
    var allocations: std.ArrayList(contract.PayloadListAllocation) = .empty;
    errdefer {
        for (allocations.items) |allocation| free_payload_list_allocation(allocator, allocation);
        allocations.deinit(allocator);
    }

    for (input.value_plan.linear_assets) |asset| {
        if (asset.kind != .list and asset.kind != .map) continue;
        const allocation = try build_one_list_allocation(allocator, input, asset);
        allocations.append(allocator, allocation) catch |err| {
            free_payload_list_allocation(allocator, allocation);
            return err;
        };
    }

    for (input.allocation_limits, 0..) |limit, index| {
        if (limit.maximum == 0) return error.InvalidAllocationLimit;
        for (input.allocation_limits[0..index]) |previous| {
            if (same_path(previous.path, limit.path)) return error.InvalidAllocationLimit;
        }
        for (allocations.items) |allocation| {
            if (same_path(allocation.path, limit.path)) break;
        } else {
            return error.InvalidAllocationLimit;
        }
    }

    return allocations.toOwnedSlice(allocator);
}

fn build_one_list_allocation(
    allocator: std.mem.Allocator,
    input: Input,
    asset: value_plan.LinearAsset,
) (NormalizeError || std.mem.Allocator.Error)!contract.PayloadListAllocation {
    const source_at_path = type_at_numeric_path(input.source_type, asset.path) orelse return error.ValuePlanMismatch;
    const expected_kind: contract.PayloadAllocationKind = switch (source_at_path.kind()) {
        .list => .list,
        .map => .map,
        else => return error.ValuePlanMismatch,
    };
    if ((asset.kind == .list and expected_kind != .list) or (asset.kind == .map and expected_kind != .map)) {
        return error.ValuePlanMismatch;
    }

    const measured = measured_at_path(input.source_type, input.measured, asset.path) orelse return error.SourceMeasuredMismatch;
    const capacity = allocation_capacity(measured) orelse return error.InvalidListAllocation;
    if (capacity == 0) return error.InvalidListAllocation;

    const pointer_offset = asset.pointer_offset orelse return error.InvalidListAllocation;
    const length_offset = asset.length_offset orelse return error.InvalidListAllocation;
    const element_byte_size = asset.element_byte_size orelse return error.InvalidListAllocation;
    const element_alignment = asset.element_alignment orelse return error.InvalidListAllocation;
    const element_stride = asset.element_stride orelse return error.InvalidListAllocation;
    if (pointer_offset == length_offset or element_byte_size == 0 or element_alignment == 0 or
        (element_alignment & (element_alignment - 1)) != 0 or element_stride < element_byte_size or
        asset.allocation == .none or asset.free == .none)
    {
        return error.InvalidListAllocation;
    }

    const path = try names_for_numeric_path(allocator, input.source_type, asset.path);
    errdefer free_path(allocator, path);
    var maximum = capacity;
    var found_limit = false;
    for (input.allocation_limits) |limit| {
        if (!same_path(path, limit.path)) continue;
        if (found_limit or limit.maximum == 0 or limit.maximum > capacity) return error.InvalidAllocationLimit;
        found_limit = true;
        maximum = limit.maximum;
    }

    const element_core_words = try allocation_element_words(allocator, input, source_at_path, asset.path);
    errdefer allocator.free(element_core_words);
    return .{
        .kind = expected_kind,
        .path = path,
        .pointer_offset = pointer_offset,
        .length_offset = length_offset,
        .element_byte_size = element_byte_size,
        .element_alignment = element_alignment,
        .element_stride = element_stride,
        .element_core_words = element_core_words,
        .max_items = maximum,
        .allocation = asset.allocation,
        .free = asset.free,
    };
}

fn allocation_element_words(
    allocator: std.mem.Allocator,
    input: Input,
    source: *const wit_abi_types.AbiType,
    path: []const u32,
) (NormalizeError || std.mem.Allocator.Error)![]wit_abi_layout.CoreWord {
    var words: std.ArrayList(wit_abi_layout.CoreWord) = .empty;
    errdefer words.deinit(allocator);

    switch (source.kind()) {
        .list => {
            const element_path = try append_path(allocator, path, 0);
            defer allocator.free(element_path);
            const node = value_plan_node_at_path(input.value_plan, element_path) orelse return error.ValuePlanMismatch;
            try words.appendSlice(allocator, node.canonical_words);
        },
        .map => {
            inline for (.{ 0, 1 }) |index| {
                const element_path = try append_path(allocator, path, index);
                defer allocator.free(element_path);
                const node = value_plan_node_at_path(input.value_plan, element_path) orelse return error.ValuePlanMismatch;
                try words.appendSlice(allocator, node.canonical_words);
            }
        },
        else => return error.ValuePlanMismatch,
    }
    if (words.items.len == 0) return error.InvalidListAllocation;
    return words.toOwnedSlice(allocator);
}

fn allocation_capacity(measured: marshal_types.MeasuredNode) ?u32 {
    return switch (measured.layout) {
        .list => |facts| facts.capacity,
        .byte_list => |facts| facts.capacity,
        .map => |facts| facts.capacity,
        else => null,
    };
}

fn build_ownership(
    allocator: std.mem.Allocator,
    input: Input,
) (NormalizeError || std.mem.Allocator.Error)!contract.OwnershipTransferPlan {
    const resources = input.value_plan.resources;
    if (resources.len > 256) return error.TooManyOwnershipEntries;
    for (input.resource_actions, 0..) |action, index| {
        for (input.resource_actions[0..index]) |previous| {
            if (same_path(previous.path, action.path)) return error.DuplicateOwnershipPath;
        }
    }
    if (input.resource_actions.len != resources.len) return error.UnknownResourceAction;

    var leaves: std.ArrayList(contract.OwnershipLeaf) = .empty;
    errdefer {
        for (leaves.items) |leaf| {
            free_path(allocator, leaf.path);
            allocator.free(leaf.variant_guards);
        }
        leaves.deinit(allocator);
    }
    var parents: std.ArrayList(contract.OwnershipParent) = .empty;
    errdefer parents.deinit(allocator);
    const used_actions = try allocator.alloc(bool, input.resource_actions.len);
    defer allocator.free(used_actions);
    @memset(used_actions, false);

    for (resources, 0..) |resource, resource_index| {
        if (resource.mode == .borrow) return error.BorrowedResource;
        if (resource.node_index >= input.value_plan.nodes.len) return error.ValuePlanMismatch;

        const path = try names_for_numeric_path(allocator, input.source_type, resource.path);
        var path_owned = true;
        errdefer if (path_owned) free_path(allocator, path);
        var matched_action: ?usize = null;
        for (input.resource_actions, 0..) |action, action_index| {
            if (!same_path(path, action.path)) continue;
            if (matched_action != null or used_actions[action_index]) return error.DuplicateOwnershipPath;
            if (!std.mem.eql(u8, action.resource, resource.type_name) or
                !drop_import_matches(action.drop_import, resource.type_name))
            {
                return error.UnknownResourceAction;
            }
            matched_action = action_index;
        }
        const action_index = matched_action orelse return error.UnknownResourceAction;
        used_actions[action_index] = true;

        const guards = try variant_guards_for_path(allocator, input.source_type, resource.path, path);
        var guards_owned = true;
        errdefer if (guards_owned) allocator.free(guards);
        const node = input.value_plan.nodes[resource.node_index];
        try append_resource_parents(allocator, &parents, input.source_type, path, resources.len);
        leaves.append(allocator, .{
            .path = path,
            .resource = resource.type_name,
            .handle_offset = node.offset,
            .drop_import = input.resource_actions[action_index].drop_import,
            .bit = @intCast(resource_index),
            .variant_guards = guards,
        }) catch |err| {
            return err;
        };
        path_owned = false;
        guards_owned = false;
    }

    for (used_actions) |used| {
        if (!used) return error.UnknownResourceAction;
    }

    const leaf_slice = try leaves.toOwnedSlice(allocator);
    errdefer {
        for (leaf_slice) |leaf| {
            free_path(allocator, leaf.path);
            allocator.free(leaf.variant_guards);
        }
        allocator.free(leaf_slice);
    }
    const parent_slice = try parents.toOwnedSlice(allocator);
    return .{ .leaves = leaf_slice, .parents = parent_slice };
}

fn append_resource_parents(
    allocator: std.mem.Allocator,
    parents: *std.ArrayList(contract.OwnershipParent),
    source: *const wit_abi_types.AbiType,
    path: []const []const u8,
    resource_count: usize,
) (NormalizeError || std.mem.Allocator.Error)!void {
    if (path.len == 0) return;
    for (1..path.len) |prefix_length| {
        const parent_type = type_at_name_path(source, path[0..prefix_length]) orelse return error.ValuePlanMismatch;
        if (!is_aggregate(parent_type.kind())) continue;
        const parent_path = path[0..prefix_length];
        for (parents.items) |previous| {
            if (same_path(previous.path, parent_path)) break;
        } else {
            if (resource_count + parents.items.len >= 256) return error.TooManyOwnershipEntries;
            try parents.append(allocator, .{
                .path = parent_path,
                .bit = @intCast(resource_count + parents.items.len),
            });
        }
    }
}

fn is_aggregate(kind: wit_abi_types.AbiTypeKind) bool {
    return switch (kind) {
        .tuple, .record, .option, .result, .variant, .list, .map => true,
        .unit, .scalar, .text, .resource => false,
    };
}

fn variant_guards_for_path(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    numeric_path: []const u32,
    named_path: []const []const u8,
) (NormalizeError || std.mem.Allocator.Error)![]contract.VariantOwnershipGuard {
    var guards: std.ArrayList(contract.VariantOwnershipGuard) = .empty;
    errdefer guards.deinit(allocator);
    var current = source;
    for (numeric_path, 0..) |index, path_index| {
        if (variant_case_at(current, index)) |case| {
            if (case.payload == null) return error.ValuePlanMismatch;
            try guards.append(allocator, .{
                .variant_path = named_path[0..path_index],
                .case_name = case.name,
                .tag = case.tag,
            });
            current = case.payload.?;
        } else {
            current = (path_child(current, index) orelse return error.ValuePlanMismatch).value;
        }
    }
    return guards.toOwnedSlice(allocator);
}

const PathChild = struct {
    name: []const u8,
    value: *const wit_abi_types.AbiType,
};

const VariantCase = struct {
    name: []const u8,
    tag: u32,
    payload: ?*const wit_abi_types.AbiType,
};

fn path_child(source: *const wit_abi_types.AbiType, index: u32) ?PathChild {
    return switch (source.kind()) {
        .list => if (index == 0) .{ .name = "element", .value = source.list_element().? } else null,
        .map => if (index == 0)
            .{ .name = "key", .value = source.map_key().? }
        else if (index == 1)
            .{ .name = "value", .value = source.map_value().? }
        else
            null,
        .tuple => if (source.tuple_element_at(index)) |value|
            .{ .name = "", .value = value }
        else
            null,
        .record => if (source.record_field_at(index)) |field|
            .{ .name = field.name, .value = field.value }
        else
            null,
        .option => if (index == 1) .{ .name = "some", .value = source.option_value().? } else null,
        .result => if (index == 0)
            if (source.result_ok()) |value| .{ .name = "ok", .value = value } else null
        else if (index == 1)
            if (source.result_err()) |value| .{ .name = "err", .value = value } else null
        else
            null,
        .variant => if (source.variant_case_at(index)) |case|
            if (case.payload) |value| .{ .name = case.name, .value = value } else null
        else
            null,
        .unit, .scalar, .text, .resource => null,
    };
}

fn variant_case_at(source: *const wit_abi_types.AbiType, index: u32) ?VariantCase {
    return switch (source.kind()) {
        .option => if (index == 0)
            .{ .name = "none", .tag = 0, .payload = null }
        else if (index == 1)
            .{ .name = "some", .tag = 1, .payload = source.option_value() }
        else
            null,
        .result => if (index == 0)
            .{ .name = "ok", .tag = 0, .payload = source.result_ok() }
        else if (index == 1)
            .{ .name = "err", .tag = 1, .payload = source.result_err() }
        else
            null,
        .variant => if (source.variant_case_at(index)) |case|
            .{ .name = case.name, .tag = case.tag, .payload = case.payload }
        else
            null,
        else => null,
    };
}

fn type_at_numeric_path(
    source: *const wit_abi_types.AbiType,
    path: []const u32,
) ?*const wit_abi_types.AbiType {
    var current = source;
    for (path) |index| current = (path_child(current, index) orelse return null).value;
    return current;
}

fn type_at_name_path(
    source: *const wit_abi_types.AbiType,
    path: []const []const u8,
) ?*const wit_abi_types.AbiType {
    var current = source;
    for (path) |segment| {
        var matched: ?*const wit_abi_types.AbiType = null;
        if (current.kind() == .tuple) {
            const index = std.fmt.parseInt(u32, segment, 10) catch return null;
            matched = (path_child(current, index) orelse return null).value;
        } else {
            const count = child_count(current) orelse return null;
            for (0..count) |index| {
                const child = path_child(current, @intCast(index)) orelse continue;
                if (std.mem.eql(u8, child.name, segment)) {
                    matched = child.value;
                    break;
                }
            }
        }
        current = matched orelse return null;
    }
    return current;
}

fn names_for_numeric_path(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    path: []const u32,
) (NormalizeError || std.mem.Allocator.Error)![][]const u8 {
    const names = try allocator.alloc([]const u8, path.len);
    var initialized: usize = 0;
    errdefer {
        free_path(allocator, names[0..initialized]);
        allocator.free(names);
    }

    var current = source;
    for (path, 0..) |index, path_index| {
        const child = path_child(current, index) orelse return error.ValuePlanMismatch;
        const name = if (current.kind() == .tuple)
            try std.fmt.allocPrint(allocator, "{d}", .{index})
        else
            try allocator.dupe(u8, child.name);
        names[path_index] = name;
        initialized += 1;
        current = child.value;
    }
    return names;
}

fn child_count(source: *const wit_abi_types.AbiType) ?usize {
    return switch (source.kind()) {
        .list => 1,
        .map => 2,
        .tuple => source.tuple_element_count(),
        .record => source.record_field_count(),
        .option => 2,
        .result => 2,
        .variant => source.variant_case_count(),
        .unit, .scalar, .text, .resource => null,
    };
}

fn measured_at_path(
    source: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    path: []const u32,
) ?marshal_types.MeasuredNode {
    var current_source = source;
    var current_measured = measured;
    for (path) |index| {
        const child = path_child(current_source, index) orelse return null;
        const child_index = measured_child_index(current_source, index) orelse return null;
        if (child_index >= current_measured.children.len) return null;
        current_measured = current_measured.children[child_index];
        current_source = child.value;
    }
    return current_measured;
}

fn measured_child_index(source: *const wit_abi_types.AbiType, source_index: u32) ?usize {
    if (source.kind() != .option and source.kind() != .result and source.kind() != .variant) return source_index;
    const current_case = variant_case_at(source, source_index) orelse return null;
    if (current_case.payload == null) return null;
    var measured_index: usize = 0;
    for (0..source_index) |prior_index| {
        if (variant_case_at(source, @intCast(prior_index)).?.payload != null) measured_index += 1;
    }
    return measured_index;
}

fn value_plan_node_at_path(plan: *const value_plan.ValuePlan, path: []const u32) ?*const value_plan.LayoutNode {
    for (plan.nodes) |*node| {
        if (std.mem.eql(u32, node.path, path)) return node;
    }
    return null;
}

fn append_path(allocator: std.mem.Allocator, path: []const u32, index: u32) std.mem.Allocator.Error![]u32 {
    const result = try allocator.alloc(u32, path.len + 1);
    @memcpy(result[0..path.len], path);
    result[path.len] = index;
    return result;
}

fn same_descriptor_identity(left: value_plan.DescriptorIdentity, right: value_plan.DescriptorIdentity) bool {
    return std.mem.eql(u8, left.package, right.package) and
        std.mem.eql(u8, left.world, right.world) and
        std.mem.eql(u8, left.member, right.member) and
        std.mem.eql(u8, left.revision, right.revision) and
        std.mem.eql(u8, left.schema_hash, right.schema_hash);
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_segment, right_segment| {
        if (!std.mem.eql(u8, left_segment, right_segment)) return false;
    }
    return true;
}

fn drop_import_matches(actual: []const u8, resource: []const u8) bool {
    const prefix = "[resource-drop]";
    return actual.len == prefix.len + resource.len and
        std.mem.startsWith(u8, actual, prefix) and
        std.mem.eql(u8, actual[prefix.len..], resource);
}

fn free_payload_list_allocations(allocator: std.mem.Allocator, allocations: []contract.PayloadListAllocation) void {
    for (allocations) |allocation| free_payload_list_allocation(allocator, allocation);
    allocator.free(allocations);
}

fn free_payload_list_allocation(allocator: std.mem.Allocator, allocation: contract.PayloadListAllocation) void {
    free_path(allocator, allocation.path);
    allocator.free(allocation.element_core_words);
}

fn free_ownership(allocator: std.mem.Allocator, ownership: contract.OwnershipTransferPlan) void {
    for (ownership.leaves) |leaf| {
        free_path(allocator, leaf.path);
        allocator.free(leaf.variant_guards);
    }
    allocator.free(ownership.leaves);
    allocator.free(ownership.parents);
}

fn free_path(allocator: std.mem.Allocator, path: []const []const u8) void {
    for (path) |segment| allocator.free(segment);
    allocator.free(path);
}
