//! Ordered synchronous canonical-memory operations.
//!
//! This module is deliberately an execution-independent boundary. It turns a
//! measured marshal tree into a fixed operation order and validates arithmetic
//! used by a future WAT emitter. It does not emit WAT, access memory, or run a
//! host call.
const std = @import("std");
const marshal = @import("codegen_component_marshal_plan.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const component_abi = @import("codegen_component_abi_plan.zig");
const marshal_walk = @import("codegen_component_marshal_walk.zig");
const wit_types = @import("wit_abi_types.zig");
const wit_layout = @import("wit_abi_layout.zig");

pub const MemoryOperation = enum {
    read_gc_span,
    flatten_gc_fields,
    validate_linear_range,
    cabi_realloc_alloc,
    copy_to_linear,
    canonical_call,
    copy_from_linear,
    construct_gc_value,
    publish_gc_root,
    cabi_realloc_free,
};

pub const CopyShape = enum {
    scalar,
    text_bytes,
    list_elements,
    list_text_elements,
    list_list_elements,
    list_map_elements,
    list_tuple_elements,
    list_record_elements,
    list_variant_elements,
    map_entries,
    record_fields,
    tuple_fields,
    variant,
};

pub const ManagedTextField = struct {
    field_index: u32,
    pointer_offset: u32,
    length_offset: u32,
};

pub const ScalarListElementKind = enum {
    byte,
    u32,
};

pub const ManagedScalarListField = struct {
    field_index: u32,
    pointer_offset: u32,
    length_offset: u32,
    element_kind: ScalarListElementKind,
    element_byte_size: u32,
    element_alignment: u32,
    element_stride: u32,
    capacity: u32,
};

pub const TupleLinearList = struct {
    field_index: u32,
    path: []const u32,
    scalar_kind: wit_types.ScalarKind,
    element_shape: TupleLinearElementShape = .scalar,
    element_stride: u32,
    element_alignment: u32,
    pointer_offset: u32,
    length_offset: u32,
};

pub const TupleLinearElementShape = enum {
    scalar,
    tuple,
    record,
};

pub const TupleLinearMap = struct {
    path: []const u32,
    key_kind: wit_types.ScalarKind,
    value_kind: wit_types.ScalarKind,
    element_stride: u32,
    element_alignment: u32,
    pointer_offset: u32,
    length_offset: u32,
    key_offset: u32,
    value_offset: u32,
};

pub const ManagedScalarListPairLower = struct {
    first: ManagedScalarListField,
    second: ManagedScalarListField,
};

pub const ManagedTextScalarListPairLower = struct {
    text: ManagedTextField,
    first: ManagedScalarListField,
    second: ManagedScalarListField,
};

pub const ManagedTextByteU32ListLower = struct {
    text: ManagedTextField,
    bytes: ManagedScalarListField,
    values: ManagedScalarListField,
};

pub const ManagedMixedScalarListLower = struct {
    text: ManagedTextField,
    scalar_list: ManagedScalarListField,
};

pub const MemoryPlan = struct {
    direction: marshal.Direction,
    copy_shape: CopyShape,
    element_stride: u32,
    scalar_core_type: ?wit_layout.CoreWord = null,
    element_core_type: ?wit_layout.CoreWord = null,
    element_scalar_kind: ?wit_types.ScalarKind = null,
    result_area_pointer_offset: ?u32 = null,
    result_area_length_offset: ?u32 = null,
    variant_tag_offset: ?u32 = null,
    record_field_count: u32 = 0,
    record_indirect: ?wit_layout.IndirectMeasurement = null,
    record_managed_text_lower: bool = false,
    managed_text_fields: [2]ManagedTextField = undefined,
    managed_text_field_count: u8 = 0,
    record_managed_scalar_list_lower: bool = false,
    managed_scalar_list_field: ?ManagedScalarListField = null,
    record_managed_scalar_list_pair_lower: bool = false,
    managed_scalar_list_pair_lower: ?ManagedScalarListPairLower = null,
    record_managed_text_scalar_list_pair_lower: bool = false,
    managed_text_scalar_list_pair_lower: ?ManagedTextScalarListPairLower = null,
    record_managed_text_byte_u32_list_lower: bool = false,
    managed_text_byte_u32_list_lower: ?ManagedTextByteU32ListLower = null,
    record_managed_mixed_scalar_list_lower: bool = false,
    managed_mixed_scalar_list_lower: ?ManagedMixedScalarListLower = null,
    record_mixed_text_two_u32_lists_lift: bool = false,
    /// The root record is returned through the canonical ABI result area.
    /// The root indirect asset describes that area and must not be copied or
    /// freed as a child linear span.
    record_root_result_area_lift: bool = false,
    /// A root list whose aggregate elements contain recursively measured
    /// linear assets uses the same asset/cleanup ledger as root records.
    recursive_root_list_elements: bool = false,
    /// An aggregate with nested linear assets uses the measured-node visitor
    /// for lower/lift planning, regardless of its root node kind.
    recursive_aggregate: bool = false,
    /// Direct list children of a root Tuple, in source field order. The slice
    /// is owned by this plan when it is non-empty.
    tuple_linear_lists: []const TupleLinearList = &.{},
    tuple_linear_maps: []const TupleLinearMap = &.{},
    owned_operations: []const MemoryOperation = &.{},
    allocator: ?std.mem.Allocator = null,
    map_pair_byte_size: ?u32 = null,
    map_pair_alignment: ?u32 = null,
    map_key_offset: ?u32 = null,
    map_value_offset: ?u32 = null,
    operations: []const MemoryOperation,
};

pub fn deinit_memory_plan(plan: *MemoryPlan) void {
    if (plan.allocator) |allocator| {
        for (plan.tuple_linear_lists) |list| {
            if (list.path.len != 0) allocator.free(list.path);
        }
        if (plan.tuple_linear_lists.len != 0) allocator.free(plan.tuple_linear_lists);
        for (plan.tuple_linear_maps) |map| {
            if (map.path.len != 0) allocator.free(map.path);
        }
        if (plan.tuple_linear_maps.len != 0) allocator.free(plan.tuple_linear_maps);
        if (plan.owned_operations.len != 0) allocator.free(plan.owned_operations);
    }
    plan.tuple_linear_lists = &.{};
    plan.tuple_linear_maps = &.{};
    plan.owned_operations = &.{};
    plan.allocator = null;
}

const ManagedTextFields = struct {
    fields: [2]ManagedTextField,
    count: u8,
};

pub fn build_sync_memory_plan(plan: *const marshal.SyncValuePlan) !MemoryPlan {
    return build_sync_memory_plan_with_allocator(std.heap.page_allocator, plan);
}

pub fn build_sync_memory_plan_with_allocator(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
) !MemoryPlan {
    try marshal.validate_sync_value_plan(plan);
    const measured = plan.root.measured orelse return error.MeasuredLayoutRequired;

    if (try build_recursive_aggregate_memory_plan(allocator, plan)) |memory_plan| {
        return memory_plan;
    }

    switch (plan.root.kind) {
        .scalar => {
            _ = plan.root.scalar_kind orelse return error.UnsupportedMarshalShape;
            return .{
                .direction = plan.direction,
                .copy_shape = .scalar,
                .element_stride = 0,
                .scalar_core_type = measured.core_type orelse return error.MeasuredScalarCoreTypeMissing,
                .operations = &scalar_operations,
            };
        },
        .text => {
            const asset = try recursive_root_asset(plan, .text);
            const pointer_offset = if (asset) |value| value.pointer_offset orelse return error.MeasuredResultAreaPointerMissing else measured.pointer_offset;
            const length_offset = if (asset) |value| value.length_offset orelse return error.MeasuredResultAreaLengthMissing else measured.length_offset;
            return .{
                .direction = plan.direction,
                .copy_shape = .text_bytes,
                .element_stride = 1,
                .result_area_pointer_offset = pointer_offset,
                .result_area_length_offset = length_offset,
                .operations = operations_for(plan.direction),
            };
        },
        .list => {
            if (plan.root.children.len != 1) return error.MeasuredChildMissing;
            const asset = try recursive_root_asset(plan, .list);
            const child = plan.root.children[0].measured orelse return error.MeasuredChildMissing;
            if (plan.root.children[0].kind == .list) {
                try validate_scalar_list_field(&plan.root);
                const stride = measured.element_stride orelse return error.MeasuredElementStrideMissing;
                const element_byte_size = measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                const element_alignment = measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                if (child.offset != 0 or element_byte_size != child.byte_size or
                    element_alignment != child.alignment or stride < child.byte_size or
                    stride % child.alignment != 0)
                {
                    return error.UnsupportedMarshalShape;
                }
                const recursive_operations = (try build_recursive_asset_operations(allocator, plan)) orelse
                    return error.UnsupportedMarshalShape;
                return .{
                    .direction = plan.direction,
                    .copy_shape = .list_list_elements,
                    .element_stride = stride,
                    .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                    .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                    .owned_operations = recursive_operations,
                    .allocator = allocator,
                    .recursive_root_list_elements = true,
                    .operations = recursive_operations,
                };
            }
            if (plan.root.children[0].kind == .text) {
                if (child.byte_size != 8 or child.alignment != 4 or
                    child.pointer_offset == null or child.length_offset == null or child.offset != 0)
                {
                    return error.UnsupportedMarshalShape;
                }
                const element_size = measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                const element_alignment = measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                const stride = measured.element_stride orelse return error.MeasuredElementStrideMissing;
                if (element_size != child.byte_size or element_alignment != child.alignment or
                    stride < element_size or stride % element_alignment != 0)
                {
                    return error.UnsupportedMarshalShape;
                }
                const recursive_operations = (try build_recursive_asset_operations(allocator, plan)) orelse
                    return error.UnsupportedMarshalShape;
                return .{
                    .direction = plan.direction,
                    .copy_shape = .list_text_elements,
                    .element_stride = stride,
                    .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                    .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                    .owned_operations = recursive_operations,
                    .allocator = allocator,
                    .recursive_root_list_elements = true,
                    .operations = recursive_operations,
                };
            }
            if (plan.root.children[0].kind == .option or plan.root.children[0].kind == .result or
                plan.root.children[0].kind == .variant)
            {
                try validate_scalar_variant_list_element(&plan.root.children[0]);
                const stride = measured.element_stride orelse return error.MeasuredElementStrideMissing;
                const element_byte_size = measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                const element_alignment = measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                if (child.offset != 0 or element_byte_size != child.byte_size or
                    element_alignment != child.alignment or stride != child.byte_size)
                {
                    return error.UnsupportedMarshalShape;
                }
                return .{
                    .direction = plan.direction,
                    .copy_shape = .list_variant_elements,
                    .element_stride = stride,
                    .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                    .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                    .operations = operations_for(plan.direction),
                };
            }
            if (plan.root.children[0].kind == .tuple or plan.root.children[0].kind == .record) {
                try validate_scalar_tuple_list_element(&plan.root.children[0]);
                const stride = if (asset) |value| value.element_stride orelse return error.MeasuredElementStrideMissing else measured.element_stride orelse return error.MeasuredElementStrideMissing;
                const tuple_size = child.byte_size;
                const tuple_alignment = child.alignment;
                const element_byte_size = if (asset) |value| value.element_byte_size orelse return error.MeasuredElementByteSizeMissing else measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                const element_alignment = if (asset) |value| value.element_alignment orelse return error.MeasuredElementAlignmentMissing else measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                if (element_byte_size != tuple_size or
                    element_alignment != tuple_alignment or
                    stride < tuple_size or
                    stride % tuple_alignment != 0 or
                    child.offset != 0)
                {
                    return error.UnsupportedMarshalShape;
                }
                const recursive_operations = if (plan.root.children[0].kind == .record or plan.root.children[0].kind == .tuple)
                    try build_recursive_asset_operations(allocator, plan)
                else
                    null;
                return .{
                    .direction = plan.direction,
                    .copy_shape = if (plan.root.children[0].kind == .tuple) .list_tuple_elements else .list_record_elements,
                    .element_stride = stride,
                    .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                    .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                    .owned_operations = recursive_operations orelse &.{},
                    .allocator = if (recursive_operations != null) allocator else null,
                    .recursive_root_list_elements = recursive_operations != null,
                    .operations = recursive_operations orelse operations_for(plan.direction),
                };
            }
            if (plan.root.children[0].kind == .map) {
                try validate_scalar_map_list_element(&plan.root.children[0]);
                const stride = measured.element_stride orelse return error.MeasuredElementStrideMissing;
                const element_byte_size = measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                const element_alignment = measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                if (child.offset != 0 or element_byte_size != child.byte_size or
                    element_alignment != child.alignment or stride < child.byte_size or
                    stride % child.alignment != 0)
                {
                    return error.UnsupportedMarshalShape;
                }
                const recursive_operations = (try build_recursive_asset_operations(allocator, plan)) orelse
                    return error.UnsupportedMarshalShape;
                return .{
                    .direction = plan.direction,
                    .copy_shape = .list_map_elements,
                    .element_stride = stride,
                    .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                    .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                    .owned_operations = recursive_operations,
                    .allocator = allocator,
                    .recursive_root_list_elements = true,
                    .operations = recursive_operations,
                };
            }
            const element_kind = plan.root.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
            const expected = scalar_list_element_layout(element_kind) orelse return error.UnsupportedMarshalShape;
            const stride = measured.element_stride orelse return error.MeasuredElementStrideMissing;
            const element_byte_size = if (asset) |value| value.element_byte_size orelse return error.MeasuredElementByteSizeMissing else measured.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
            const element_alignment = if (asset) |value| value.element_alignment orelse return error.MeasuredElementAlignmentMissing else measured.element_alignment orelse return error.MeasuredElementAlignmentMissing;
            if (element_byte_size != expected.byte_size or
                element_alignment != expected.alignment or
                stride != expected.byte_size or
                child.byte_size != expected.byte_size or
                child.alignment != expected.alignment or
                (child.core_type != expected.core_type and
                    !(element_kind == .u8 and child.core_type == null)))
            {
                return error.UnsupportedMarshalShape;
            }
            return .{
                .direction = plan.direction,
                .copy_shape = .list_elements,
                .element_stride = stride,
                .element_core_type = if (element_kind == .u8) null else expected.core_type,
                .element_scalar_kind = element_kind,
                .result_area_pointer_offset = if (asset) |value| value.pointer_offset else measured.pointer_offset,
                .result_area_length_offset = if (asset) |value| value.length_offset else measured.length_offset,
                .operations = operations_for(plan.direction),
            };
        },
        .map => {
            if (plan.root.children.len != 2) return error.MeasuredChildCountMismatch;
            const asset = try recursive_root_asset(plan, .map);
            const map_measured = plan.root.measured orelse return error.MeasuredLayoutRequired;
            const stride = if (asset) |value| value.element_stride orelse return error.MeasuredElementStrideMissing else map_measured.element_stride orelse return error.MeasuredElementStrideMissing;
            const pair_size = if (asset) |value| value.element_byte_size orelse return error.MeasuredElementByteSizeMissing else map_measured.map_pair_byte_size orelse return error.MeasuredElementByteSizeMissing;
            const pair_alignment = if (asset) |value| value.element_alignment orelse return error.MeasuredElementAlignmentMissing else map_measured.map_pair_alignment orelse return error.MeasuredElementAlignmentMissing;
            try validate_map_node(&plan.root, stride, pair_size, pair_alignment);
            try validate_map_operation_lifetime(plan.direction, map_operations_for(plan.direction));
            return .{
                .direction = plan.direction,
                .copy_shape = .map_entries,
                .element_stride = stride,
                .result_area_pointer_offset = if (asset) |value| value.pointer_offset else map_measured.pointer_offset,
                .result_area_length_offset = if (asset) |value| value.length_offset else map_measured.length_offset,
                .map_pair_byte_size = pair_size,
                .map_pair_alignment = pair_alignment,
                .map_key_offset = map_measured.map_key_offset,
                .map_value_offset = map_measured.map_value_offset,
                .operations = map_operations_for(plan.direction),
            };
        },
        .option, .result, .variant => {
            if (plan.root.variant_tag_offset == null) {
                return error.UnsupportedMarshalShape;
            }
            for (plan.root.variant_cases) |case| {
                if (case.payload_child) |child_index| {
                    try validate_variant_payload_node(&plan.root.children[child_index]);
                }
            }
            return .{
                .direction = plan.direction,
                .copy_shape = .variant,
                .element_stride = 0,
                .variant_tag_offset = plan.root.variant_tag_offset,
                .operations = if (plan.direction == .lower)
                    &variant_lower_operations
                else
                    &variant_lift_operations,
            };
        },
        .record => {
            if (plan.root.children.len == 0 or plan.root.children.len > std.math.maxInt(u32)) {
                return error.UnsupportedMarshalShape;
            }
            const record_root_result_area_lift = if (plan.recursive) |*recursive|
                plan.direction == .lift and has_root_result_area_lift(plan, recursive)
            else
                false;
            const record_root_result_area_map_lift = if (plan.recursive) |*recursive|
                plan.direction == .lift and has_root_result_area_map_lift(plan, recursive)
            else
                false;
            if ((contains_node_kind(&plan.root, .map) or contains_node_kind(&plan.root, .tuple) or
                node_contains_variant(&plan.root)) and !record_root_result_area_map_lift)
            {
                const tuple_linear_lists = try validate_tuple_node(allocator, &plan.root, plan.direction);
                errdefer {
                    for (tuple_linear_lists) |list| if (list.path.len != 0) allocator.free(list.path);
                    if (tuple_linear_lists.len != 0) allocator.free(tuple_linear_lists);
                }
                const tuple_linear_maps = try collect_tuple_maps(allocator, &plan.root, plan.direction);
                errdefer {
                    for (tuple_linear_maps) |map| if (map.path.len != 0) allocator.free(map.path);
                    if (tuple_linear_maps.len != 0) allocator.free(tuple_linear_maps);
                }
                if (plan.direction == .lift and (tuple_linear_lists.len != 0 or tuple_linear_maps.len != 0) and plan.root.measured.?.indirect == null) {
                    return error.UnsupportedMarshalShape;
                }
                const linear_value_count = tuple_linear_lists.len + tuple_linear_maps.len;
                const owned_operations = try build_tuple_operations(allocator, plan.direction, linear_value_count);
                return .{
                    .direction = plan.direction,
                    .copy_shape = .tuple_fields,
                    .element_stride = 0,
                    .record_field_count = @intCast(plan.root.children.len),
                    .tuple_linear_lists = tuple_linear_lists,
                    .tuple_linear_maps = tuple_linear_maps,
                    .owned_operations = owned_operations,
                    .allocator = allocator,
                    .operations = if (linear_value_count != 0) owned_operations else &scalar_operations,
                };
            }
            const managed_text = if (plan.direction == .lower)
                managed_text_fields_for_root(&plan.root)
            else
                null;
            const managed_text_lower = managed_text != null;
            const managed_mixed_scalar_list = if (plan.direction == .lower)
                managed_mixed_scalar_list_lower_for_root(&plan.root)
            else
                null;
            const managed_scalar_list_pair = if (plan.direction == .lower)
                managed_scalar_list_pair_lower_for_root(&plan.root)
            else
                null;
            const managed_text_scalar_list_pair = if (plan.direction == .lower)
                managed_text_scalar_list_pair_lower_for_root(&plan.root)
            else
                null;
            const managed_text_byte_u32_list = if (plan.direction == .lower)
                managed_text_byte_u32_list_lower_for_root(&plan.root)
            else
                null;
            const managed_scalar_list = if (plan.direction == .lower and !managed_text_lower and managed_scalar_list_pair == null)
                managed_scalar_list_field_for_root(&plan.root)
            else
                null;
            const mixed_text_two_u32_lists_lift = plan.direction == .lift and
                record_is_mixed_text_two_u32_lists_lift(&plan.root);
            const recursive_operations = if (managed_mixed_scalar_list == null and
                managed_scalar_list_pair == null and
                managed_text_scalar_list_pair == null and
                managed_text_byte_u32_list == null and
                !managed_text_lower and
                managed_scalar_list == null and
                !mixed_text_two_u32_lists_lift)
                try build_recursive_asset_operations(allocator, plan)
            else
                null;
            if (recursive_operations) |owned_operations| {
                return .{
                    .direction = plan.direction,
                    .copy_shape = .record_fields,
                    .element_stride = 0,
                    .record_field_count = @intCast(plan.root.children.len),
                    .owned_operations = owned_operations,
                    .allocator = allocator,
                    .record_root_result_area_lift = record_root_result_area_lift,
                    .operations = owned_operations,
                };
            }
            if (plan.direction == .lift) {
                try validate_record_lift_node(&plan.root, true);
            } else if (managed_mixed_scalar_list == null and managed_scalar_list_pair == null and
                managed_text_scalar_list_pair == null and managed_text_byte_u32_list == null and
                !managed_text_lower and managed_scalar_list == null)
            {
                try validate_record_lower_node(&plan.root, managed_text_lower);
            }
            const record_indirect = plan.root.measured.?.indirect;
            if (record_indirect) |indirect| {
                if (plan.direction != .lower or indirect.core_words.len != 1 or
                    indirect.core_words[0] != .i32 or indirect.allocation != .cabi_realloc or
                    indirect.free != .cabi_realloc)
                {
                    return error.UnsupportedMarshalShape;
                }
            }
            var managed_text_fields: [2]ManagedTextField = undefined;
            var managed_text_field_count: u8 = 0;
            if (managed_text) |fields| {
                managed_text_fields = fields.fields;
                managed_text_field_count = fields.count;
            }
            return .{
                .direction = plan.direction,
                .copy_shape = .record_fields,
                .element_stride = 0,
                .record_field_count = @intCast(plan.root.children.len),
                .record_indirect = record_indirect,
                .record_managed_text_lower = managed_text_lower,
                .managed_text_fields = managed_text_fields,
                .managed_text_field_count = managed_text_field_count,
                .record_managed_scalar_list_lower = managed_scalar_list != null,
                .managed_scalar_list_field = managed_scalar_list,
                .record_managed_scalar_list_pair_lower = managed_scalar_list_pair != null,
                .managed_scalar_list_pair_lower = managed_scalar_list_pair,
                .record_managed_text_scalar_list_pair_lower = managed_text_scalar_list_pair != null,
                .managed_text_scalar_list_pair_lower = managed_text_scalar_list_pair,
                .record_managed_text_byte_u32_list_lower = managed_text_byte_u32_list != null,
                .managed_text_byte_u32_list_lower = managed_text_byte_u32_list,
                .record_managed_mixed_scalar_list_lower = managed_mixed_scalar_list != null,
                .managed_mixed_scalar_list_lower = managed_mixed_scalar_list,
                .record_mixed_text_two_u32_lists_lift = mixed_text_two_u32_lists_lift,
                .operations = if (record_indirect != null)
                    &record_indirect_lower_operations
                else if (managed_text_scalar_list_pair != null)
                    &record_managed_text_scalar_list_pair_lower_operations
                else if (managed_text_byte_u32_list != null)
                    &record_managed_text_scalar_list_pair_lower_operations
                else if (managed_scalar_list_pair != null)
                    &record_managed_scalar_list_pair_lower_operations
                else if (managed_mixed_scalar_list != null)
                    &record_managed_mixed_scalar_list_lower_operations
                else if (managed_text_field_count == 2)
                    &record_managed_text_lower_multi_operations
                else if (managed_text_lower)
                    &record_managed_text_lower_operations
                else if (managed_scalar_list != null)
                    &record_managed_scalar_list_lower_operations
                else if (mixed_text_two_u32_lists_lift)
                    &record_mixed_text_two_u32_lists_lift_operations
                else if (plan.direction == .lower)
                    &record_lower_operations
                else
                    &record_lift_operations,
            };
        },
        .tuple => {
            const tuple_linear_lists = try validate_tuple_node(allocator, &plan.root, plan.direction);
            errdefer {
                for (tuple_linear_lists) |list| if (list.path.len != 0) allocator.free(list.path);
                if (tuple_linear_lists.len != 0) allocator.free(tuple_linear_lists);
            }
            const tuple_linear_maps = try collect_tuple_maps(allocator, &plan.root, plan.direction);
            errdefer {
                for (tuple_linear_maps) |map| if (map.path.len != 0) allocator.free(map.path);
                if (tuple_linear_maps.len != 0) allocator.free(tuple_linear_maps);
            }
            if (plan.direction == .lift and (tuple_linear_lists.len != 0 or tuple_linear_maps.len != 0) and plan.root.measured.?.indirect == null) {
                return error.UnsupportedMarshalShape;
            }
            const linear_value_count = tuple_linear_lists.len + tuple_linear_maps.len;
            const owned_operations = try build_tuple_operations(allocator, plan.direction, linear_value_count);
            return .{
                .direction = plan.direction,
                .copy_shape = .tuple_fields,
                .element_stride = 0,
                .record_field_count = @intCast(plan.root.children.len),
                .tuple_linear_lists = tuple_linear_lists,
                .tuple_linear_maps = tuple_linear_maps,
                .owned_operations = owned_operations,
                .allocator = allocator,
                .operations = if (linear_value_count != 0)
                    owned_operations
                else
                    &scalar_operations,
            };
        },
    }
}

fn build_recursive_aggregate_memory_plan(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
) !?MemoryPlan {
    if (plan.root.kind != .list) {
        return null;
    }
    if (plan.root.kind == .list and
        (plan.root.children.len != 1 or
            (plan.root.children[0].kind != .record and plan.root.children[0].kind != .tuple and
                plan.root.children[0].kind != .map)))
    {
        return null;
    }
    const recursive = plan.recursive orelse return null;
    var has_nested_asset = false;
    for (recursive.linear_assets) |asset| {
        if (asset.path.len != 0) {
            has_nested_asset = true;
            break;
        }
    }
    if (!has_nested_asset) return null;

    const root_result_area_lift = has_root_result_area_lift(plan, &recursive);
    if (!recursive_aggregate_indirection_supported(allocator, plan, &recursive, root_result_area_lift)) {
        return null;
    }
    try validate_recursive_aggregate_plan(allocator, plan, &recursive, root_result_area_lift);

    const operations = try build_recursive_asset_operation_sequence(
        allocator,
        &recursive,
        root_result_area_lift,
        true,
    );
    return .{
        .direction = plan.direction,
        .copy_shape = switch (plan.root.kind) {
            .list => switch (plan.root.children[0].kind) {
                .record => .list_record_elements,
                .tuple => .list_tuple_elements,
                .map => .list_map_elements,
                else => unreachable,
            },
            .map => .map_entries,
            .record => .record_fields,
            .tuple => .tuple_fields,
            else => unreachable,
        },
        .element_stride = plan.root.measured.?.element_stride orelse 0,
        .record_field_count = if (plan.root.kind == .record or plan.root.kind == .tuple)
            @intCast(plan.root.children.len)
        else
            0,
        .result_area_pointer_offset = plan.root.measured.?.pointer_offset,
        .result_area_length_offset = plan.root.measured.?.length_offset,
        .owned_operations = operations,
        .allocator = allocator,
        .record_root_result_area_lift = root_result_area_lift,
        .recursive_root_list_elements = plan.root.kind == .list,
        .recursive_aggregate = true,
        .operations = operations,
    };
}

fn recursive_aggregate_indirection_supported(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
    root_result_area_lift: bool,
) bool {
    var scan = IndirectionScan{
        .recursive = recursive,
        .allow_root_result_area = root_result_area_lift,
    };
    marshal_walk.walk(allocator, &plan.root, &scan, IndirectionScan.visit) catch return false;
    for (recursive.linear_assets) |asset| {
        if (asset.kind != .indirect) continue;
        if (asset.path.len == 0) {
            if (!root_result_area_lift or !is_root_result_area_asset(asset)) return false;
            continue;
        }
        const node = recursive_record_node_at_path(&plan.root, asset.path) orelse return false;
        const facts = node.measured orelse return false;
        const indirect = facts.slot_indirect orelse return false;
        if (node.kind != .scalar or facts.indirect != null or indirect.core_words.len != 1 or
            indirect.core_words[0] != .i32 or indirect.allocation != .cabi_realloc or
            indirect.free != .cabi_realloc or asset.allocation != indirect.allocation or
            asset.free != indirect.free)
        {
            return false;
        }
    }
    return true;
}

const IndirectionScan = struct {
    recursive: *const value_plan.ValuePlan,
    allow_root_result_area: bool,

    fn visit(self: *IndirectionScan, node: *const marshal.MarshalNode, path: []const usize) !void {
        const facts = node.measured orelse return error.MeasuredChildMissing;
        if (facts.slot_indirect) |indirect| {
            if (node.kind != .scalar or indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or
                !recursive_aggregate_has_indirect_asset(self.recursive, path))
            {
                return error.UnsupportedMarshalShape;
            }
        } else if (recursive_aggregate_has_indirect_asset(self.recursive, path) and
            !(self.allow_root_result_area and path.len == 0 and facts.indirect != null))
        {
            return error.UnsupportedMarshalShape;
        }
        if (facts.indirect != null and
            !(self.allow_root_result_area and path.len == 0 and
                (node.kind == .record or node.kind == .tuple)))
        {
            return error.UnsupportedMarshalShape;
        }
    }
};

fn validate_recursive_aggregate_plan(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
    root_result_area_lift: bool,
) !void {
    if (node_contains_variant(&plan.root)) return error.UnsupportedMarshalShape;
    var context = RecursiveAggregateValidation{
        .recursive = recursive,
        .root_result_area_lift = root_result_area_lift,
    };
    try marshal_walk.walk(allocator, &plan.root, &context, RecursiveAggregateValidation.visit);

    for (recursive.linear_assets) |asset| {
        const node = recursive_record_node_at_path(&plan.root, asset.path) orelse
            return error.UnsupportedMarshalShape;
        try validate_recursive_aggregate_asset(plan, recursive, node, asset, root_result_area_lift);
    }
}

const RecursiveAggregateValidation = struct {
    recursive: *const value_plan.ValuePlan,
    root_result_area_lift: bool,

    fn visit(self: *RecursiveAggregateValidation, node: *const marshal.MarshalNode, path: []const usize) !void {
        const facts = node.measured orelse return error.MeasuredChildMissing;
        if (facts.byte_size == 0 or facts.alignment == 0 or !std.math.isPowerOfTwo(facts.alignment)) {
            return error.UnsupportedMarshalShape;
        }
        if (facts.indirect != null and
            !(self.root_result_area_lift and path.len == 0 and
                (node.kind == .record or node.kind == .tuple)))
        {
            return error.UnsupportedMarshalShape;
        }

        switch (node.kind) {
            .scalar => {
                const kind = node.scalar_kind orelse return error.UnsupportedMarshalShape;
                if (facts.core_type == null and
                    !(kind == .u8 and facts.byte_size == 1 and facts.alignment == 1))
                {
                    return error.MeasuredScalarCoreTypeMissing;
                }
            },
            .text => {
                if (node.children.len != 0 or node.canonical_shape != .ptr_len or
                    facts.byte_size != 8 or facts.alignment != 4 or
                    facts.pointer_offset == null or facts.length_offset == null)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .list => try validate_recursive_aggregate_list(node),
            .map => try validate_recursive_aggregate_map(node),
            .record, .tuple => try validate_recursive_aggregate_fields(node),
            .option, .result, .variant => return error.UnsupportedMarshalShape,
        }

        if (node.kind == .text or node.kind == .list or node.kind == .map) {
            if (!recursive_aggregate_has_asset(self.recursive, path, node.kind)) {
                return error.UnsupportedMarshalShape;
            }
        }
    }
};

fn validate_recursive_aggregate_list(node: *const marshal.MarshalNode) !void {
    if (node.children.len != 1 or node.canonical_shape != .ptr_len) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or
        facts.pointer_offset == null or facts.length_offset == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const element_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const element_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    if (element_size == 0 or element_alignment == 0 or !std.math.isPowerOfTwo(element_alignment) or
        stride < element_size or stride % element_alignment != 0)
    {
        return error.UnsupportedMarshalShape;
    }

    const element = &node.children[0];
    const element_facts = element.measured orelse return error.MeasuredChildMissing;
    if (element_facts.offset != 0 or element_facts.byte_size > element_size or
        element_facts.alignment != element_alignment)
    {
        return error.UnsupportedMarshalShape;
    }
    if (element.kind == .scalar) {
        const kind = element.scalar_kind orelse return error.UnsupportedMarshalShape;
        const expected = wit_layout.scalar_list_element_measurement(kind);
        if (element_size != expected.byte_size or element_alignment != expected.alignment or
            stride != expected.byte_size or
            (element_facts.core_type != null and element_facts.core_type != expected.core_type))
        {
            return error.UnsupportedMarshalShape;
        }
    } else if (element_facts.byte_size != element_size or stride < element_facts.byte_size) {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_recursive_aggregate_map(node: *const marshal.MarshalNode) !void {
    if (node.children.len != 2 or node.canonical_shape != .ptr_len) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or
        facts.pointer_offset == null or facts.length_offset == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const pair_size = facts.map_pair_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const pair_alignment = facts.map_pair_alignment orelse return error.MeasuredElementAlignmentMissing;
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    if (pair_size == 0 or pair_alignment == 0 or !std.math.isPowerOfTwo(pair_alignment) or
        stride < pair_size or stride % pair_alignment != 0)
    {
        return error.UnsupportedMarshalShape;
    }

    const key = &node.children[0];
    const value = &node.children[1];
    if (key.kind != .scalar and key.kind != .text) return error.UnsupportedMarshalShape;
    if (value.kind == .option or value.kind == .result or value.kind == .variant) {
        return error.UnsupportedMarshalShape;
    }
    for (node.children, 0..) |*child, index| {
        const child_facts = child.measured orelse return error.MeasuredChildMissing;
        const offset = if (index == 0)
            facts.map_key_offset orelse return error.MeasuredChildMissing
        else
            facts.map_value_offset orelse return error.MeasuredChildMissing;
        if (child_facts.offset != offset or offset > pair_size or
            child_facts.byte_size > pair_size - offset)
        {
            return error.UnsupportedMarshalShape;
        }
    }
}

fn validate_recursive_aggregate_fields(node: *const marshal.MarshalNode) !void {
    if (node.children.len == 0) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    for (node.children) |*child| {
        const child_facts = child.measured orelse return error.MeasuredChildMissing;
        if (child_facts.offset > facts.byte_size or
            child_facts.byte_size > facts.byte_size - child_facts.offset or
            child_facts.alignment == 0 or facts.alignment % child_facts.alignment != 0)
        {
            return error.UnsupportedMarshalShape;
        }
    }
}

fn validate_recursive_aggregate_asset(
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
    node: *const marshal.MarshalNode,
    asset: value_plan.LinearAsset,
    root_result_area_lift: bool,
) !void {
    if (asset.node_index >= recursive.nodes.len or asset.allocation != .cabi_realloc or
        asset.free != .cabi_realloc)
    {
        return error.UnsupportedMarshalShape;
    }
    if (!std.mem.eql(u32, recursive.nodes[asset.node_index].path, asset.path)) {
        return error.UnsupportedMarshalShape;
    }
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (asset.kind == .indirect) {
        if (asset.path.len == 0) {
            const indirect = facts.indirect orelse return error.UnsupportedMarshalShape;
            if (!root_result_area_lift or !is_root_result_area_asset(asset) or node != &plan.root or
                indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or
                indirect.allocation != .cabi_realloc or indirect.free != .cabi_realloc or
                asset.allocation != indirect.allocation or asset.free != indirect.free)
            {
                return error.UnsupportedMarshalShape;
            }
            return;
        }
        const indirect = facts.slot_indirect orelse return error.UnsupportedMarshalShape;
        if (node.kind != .scalar or facts.indirect != null or indirect.core_words.len != 1 or
            indirect.core_words[0] != .i32 or asset.allocation != indirect.allocation or
            asset.free != indirect.free)
        {
            return error.UnsupportedMarshalShape;
        }
        return;
    }
    const expected_kind: ?value_plan.LinearAssetKind = switch (node.kind) {
        .text => .text,
        .list => .list,
        .map => .map,
        else => null,
    };
    if (asset.kind != expected_kind orelse return error.UnsupportedMarshalShape) {
        return error.UnsupportedMarshalShape;
    }
    if (asset.pointer_offset != facts.pointer_offset or asset.length_offset != facts.length_offset) {
        return error.UnsupportedMarshalShape;
    }
    if (asset.kind == .map and
        (asset.element_byte_size != facts.map_pair_byte_size or
            asset.element_alignment != facts.map_pair_alignment or
            asset.element_stride != facts.element_stride))
    {
        return error.UnsupportedMarshalShape;
    }
    if (asset.kind == .list and
        (asset.element_byte_size != facts.element_byte_size or
            asset.element_alignment != facts.element_alignment or
            asset.element_stride != facts.element_stride))
    {
        return error.UnsupportedMarshalShape;
    }
}

fn recursive_aggregate_has_asset(
    recursive: *const value_plan.ValuePlan,
    path: []const usize,
    kind: marshal.NodeKind,
) bool {
    const expected: value_plan.LinearAssetKind = switch (kind) {
        .text => .text,
        .list => .list,
        .map => .map,
        else => return false,
    };
    for (recursive.linear_assets) |asset| {
        if (asset.kind != expected or asset.path.len != path.len) continue;
        var matches = true;
        for (asset.path, path) |asset_index, node_index| {
            if (asset_index != node_index) {
                matches = false;
                break;
            }
        }
        if (matches) return true;
    }
    return false;
}

fn recursive_aggregate_has_indirect_asset(
    recursive: *const value_plan.ValuePlan,
    path: []const usize,
) bool {
    for (recursive.linear_assets) |asset| {
        if (asset.kind != .indirect or asset.path.len != path.len) continue;
        var matches = true;
        for (asset.path, path) |asset_index, node_index| {
            if (asset_index != node_index) {
                matches = false;
                break;
            }
        }
        if (matches) return true;
    }
    return false;
}

fn recursive_root_asset(
    plan: *const marshal.SyncValuePlan,
    kind: value_plan.LinearAssetKind,
) !?*const value_plan.LinearAsset {
    if (plan.recursive) |*recursive| return recursive.root_linear_asset(kind);
    return null;
}

fn build_recursive_asset_operations(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
) !?[]const MemoryOperation {
    const recursive = plan.recursive orelse return null;
    var needs_generic = false;
    for (recursive.linear_assets) |asset| {
        if (asset.path.len != 0) {
            needs_generic = true;
            break;
        }
    }
    if (!needs_generic) return null;

    if (plan.root.kind == .list) {
        try validate_recursive_list_shape(plan, &recursive);
        return try build_recursive_asset_operation_sequence(allocator, &recursive, false, true);
    }

    if (plan.root.kind != .record) return error.UnsupportedMarshalShape;
    // Nested text/list/map assets still require a root result area. Field-level
    // indirect scalar slots are handled by the same recursive emitter because
    // their canonical results are pointers even when the root record is direct.
    if (plan.direction == .lift and !has_root_result_area_lift(plan, &recursive)) {
        for (recursive.linear_assets) |asset| {
            if (asset.kind != .indirect) return null;
        }
    }

    try validate_recursive_record_shape(allocator, plan, &recursive);
    const root_result_area_lift = has_root_result_area_lift(plan, &recursive);

    var operations = std.ArrayList(MemoryOperation).empty;
    errdefer operations.deinit(allocator);
    if (plan.direction == .lower) {
        try operations.append(allocator, .read_gc_span);
        for (recursive.linear_assets) |asset| {
            try operations.append(allocator, .validate_linear_range);
            try operations.append(allocator, .cabi_realloc_alloc);
            try operations.append(allocator, if (asset.kind == .indirect) .flatten_gc_fields else .copy_to_linear);
        }
        try operations.append(allocator, .canonical_call);
    } else {
        try operations.append(allocator, .canonical_call);
        var asset_index = recursive.linear_assets.len;
        while (asset_index != 0) {
            asset_index -= 1;
            const asset = recursive.linear_assets[asset_index];
            if (root_result_area_lift and is_root_result_area_asset(asset)) continue;
            try operations.append(allocator, .validate_linear_range);
            try operations.append(allocator, .copy_from_linear);
        }
        try operations.append(allocator, .construct_gc_value);
        try operations.append(allocator, .publish_gc_root);
    }
    for (recursive.cleanup_ledger.entries) |entry| {
        if (entry.kind != .linear) continue;
        if (root_result_area_lift and entry.index < recursive.linear_assets.len and
            is_root_result_area_asset(recursive.linear_assets[entry.index])) continue;
        try operations.append(allocator, .cabi_realloc_free);
    }
    return try operations.toOwnedSlice(allocator);
}

fn build_recursive_asset_operation_sequence(
    allocator: std.mem.Allocator,
    recursive: *const value_plan.ValuePlan,
    root_result_area_lift: bool,
    parent_first: bool,
) ![]const MemoryOperation {
    var operations = std.ArrayList(MemoryOperation).empty;
    errdefer operations.deinit(allocator);
    if (recursive.direction == .lower) {
        try operations.append(allocator, .read_gc_span);
        if (parent_first) {
            try append_recursive_asset_copy_operations(allocator, &operations, recursive, root_result_area_lift, true);
        } else {
            for (recursive.linear_assets) |asset| {
                try operations.append(allocator, .validate_linear_range);
                try operations.append(allocator, .cabi_realloc_alloc);
                try operations.append(allocator, if (asset.kind == .indirect) .flatten_gc_fields else .copy_to_linear);
            }
        }
        try operations.append(allocator, .canonical_call);
    } else {
        try operations.append(allocator, .canonical_call);
        if (parent_first) {
            try append_recursive_asset_copy_operations(allocator, &operations, recursive, root_result_area_lift, false);
        } else {
            var asset_index = recursive.linear_assets.len;
            while (asset_index != 0) {
                asset_index -= 1;
                const asset = recursive.linear_assets[asset_index];
                if (root_result_area_lift and is_root_result_area_asset(asset)) continue;
                try operations.append(allocator, .validate_linear_range);
                try operations.append(allocator, .copy_from_linear);
            }
        }
        try operations.append(allocator, .construct_gc_value);
        try operations.append(allocator, .publish_gc_root);
    }
    for (recursive.cleanup_ledger.entries) |entry| {
        if (entry.kind != .linear) continue;
        if (root_result_area_lift and entry.index < recursive.linear_assets.len and
            is_root_result_area_asset(recursive.linear_assets[entry.index])) continue;
        try operations.append(allocator, .cabi_realloc_free);
    }
    return try operations.toOwnedSlice(allocator);
}

fn append_recursive_asset_copy_operations(
    allocator: std.mem.Allocator,
    operations: *std.ArrayList(MemoryOperation),
    recursive: *const value_plan.ValuePlan,
    root_result_area_lift: bool,
    lower: bool,
) !void {
    var max_depth: usize = 0;
    for (recursive.linear_assets) |asset| max_depth = @max(max_depth, asset.path.len);
    var depth: usize = 0;
    while (depth <= max_depth) : (depth += 1) {
        for (recursive.linear_assets) |asset| {
            if (asset.path.len != depth) continue;
            if (root_result_area_lift and is_root_result_area_asset(asset)) continue;
            try operations.append(allocator, .validate_linear_range);
            if (lower) {
                try operations.append(allocator, .cabi_realloc_alloc);
                try operations.append(allocator, if (asset.kind == .indirect) .flatten_gc_fields else .copy_to_linear);
            } else {
                try operations.append(allocator, .copy_from_linear);
            }
        }
    }
}

fn validate_recursive_list_shape(
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
) !void {
    if (plan.root.kind != .list or plan.root.children.len != 1 or recursive.linear_assets.len < 2) {
        return error.UnsupportedMarshalShape;
    }
    const element = &plan.root.children[0];
    if (element.kind == .text) {
        const facts = element.measured orelse return error.MeasuredChildMissing;
        if (facts.byte_size != 8 or facts.alignment != 4 or facts.pointer_offset == null or
            facts.length_offset == null or facts.offset != 0 or facts.slot_indirect != null or
            facts.indirect != null)
        {
            return error.UnsupportedMarshalShape;
        }
    } else if (element.kind == .record or element.kind == .tuple) {
        try validate_scalar_tuple_list_element(element);
    } else if (element.kind == .list) {
        try validate_scalar_list_field(&plan.root);
    } else if (element.kind == .map) {
        try validate_scalar_map_list_element(element);
    } else return error.UnsupportedMarshalShape;

    const root_asset = recursive.linear_assets[0];
    if (root_asset.path.len != 0 or root_asset.kind != .list or
        root_asset.pointer_offset == null or root_asset.length_offset == null or
        root_asset.element_stride == null or root_asset.element_alignment == null)
    {
        return error.UnsupportedMarshalShape;
    }
    for (recursive.linear_assets[1..]) |asset| {
        if (asset.path.len == 0) return error.UnsupportedMarshalShape;
        const node = recursive_record_node_at_path(&plan.root, asset.path) orelse
            return error.UnsupportedMarshalShape;
        switch (asset.kind) {
            .map => {
                try validate_scalar_map_list_element(node);
            },
            .list => {
                if (node.kind != .list or node.measured == null or
                    node.measured.?.pointer_offset == null or node.measured.?.length_offset == null or
                    node.measured.?.element_stride == null or node.measured.?.element_alignment == null)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .text => {
                if (node.kind != .text or node.measured == null or
                    node.measured.?.byte_size != 8 or node.measured.?.alignment != 4 or
                    node.measured.?.pointer_offset == null or node.measured.?.length_offset == null or
                    node.measured.?.slot_indirect != null or node.measured.?.indirect != null)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .indirect => {
                const facts = node.measured orelse return error.MeasuredChildMissing;
                const indirect = facts.slot_indirect orelse return error.UnsupportedMarshalShape;
                if (node.kind != .scalar or facts.indirect != null or indirect.core_words.len != 1 or
                    indirect.core_words[0] != .i32 or asset.allocation != .cabi_realloc or
                    asset.free != .cabi_realloc)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
        }
    }
}

fn is_root_result_area_asset(asset: value_plan.LinearAsset) bool {
    return asset.node_index == 0 and asset.path.len == 0 and asset.kind == .indirect;
}

fn has_root_result_area_lift(
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
) bool {
    if (plan.direction != .lift or
        (plan.root.kind != .record and plan.root.kind != .tuple)) return false;
    if (plan.root.measured == null or plan.root.measured.?.indirect == null) return false;
    for (recursive.linear_assets) |asset| {
        if (is_root_result_area_asset(asset)) return true;
    }
    return false;
}

fn has_root_result_area_map_lift(
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
) bool {
    return has_root_result_area_lift(plan, recursive) and
        contains_node_kind(&plan.root, .map) and
        !contains_node_kind(&plan.root, .tuple) and
        !node_contains_variant(&plan.root);
}

fn validate_recursive_record_shape(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
    recursive: *const value_plan.ValuePlan,
) !void {
    if (plan.root.kind != .record) return error.UnsupportedMarshalShape;
    const root_result_area_lift = plan.direction == .lift and has_root_result_area_lift(plan, recursive);
    if (root_result_area_lift and
        !recursive_aggregate_indirection_supported(allocator, plan, recursive, true))
    {
        return error.UnsupportedMarshalShape;
    }
    if (root_result_area_lift) {
        for (recursive.linear_assets) |asset| {
            const node = recursive_record_node_at_path(&plan.root, asset.path) orelse
                return error.UnsupportedMarshalShape;
            try validate_recursive_aggregate_asset(plan, recursive, node, asset, true);
        }
    }

    if (plan.direction == .lift) {
        for (recursive.linear_assets) |asset| {
            if (asset.path.len == 0) {
                if (!root_result_area_lift or !is_root_result_area_asset(asset)) {
                    return error.UnsupportedMarshalShape;
                }
                continue;
            }
            const node = recursive_record_node_at_path(&plan.root, asset.path) orelse
                return error.UnsupportedMarshalShape;
            switch (asset.kind) {
                .indirect => {
                    if (node.kind != .scalar or node.measured == null or node.measured.?.slot_indirect == null) {
                        return error.UnsupportedMarshalShape;
                    }
                },
                .text => {
                    if (!root_result_area_lift or node.kind != .text or node.measured == null or
                        node.measured.?.pointer_offset == null or node.measured.?.length_offset == null)
                    {
                        return error.UnsupportedMarshalShape;
                    }
                },
                .list => {
                    if (!root_result_area_lift or node.kind != .list or node.measured == null or
                        node.measured.?.pointer_offset == null or node.measured.?.length_offset == null or
                        node.children.len != 1 or node.children[0].kind != .scalar)
                    {
                        return error.UnsupportedMarshalShape;
                    }
                    _ = node.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
                },
                .map => {
                    if (!root_result_area_lift or node.kind != .map or node.measured == null) {
                        return error.UnsupportedMarshalShape;
                    }
                    const stride = asset.element_stride orelse return error.MeasuredElementStrideMissing;
                    const pair_size = asset.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
                    const pair_alignment = asset.element_alignment orelse return error.MeasuredElementAlignmentMissing;
                    try validate_result_area_map_node(node, stride, pair_size, pair_alignment);
                },
            }
        }
        return;
    }

    if (plan.direction != .lower) return error.UnsupportedMarshalShape;

    var has_text = false;
    var has_list = false;
    for (recursive.linear_assets) |asset| {
        if (asset.path.len == 0) return error.UnsupportedMarshalShape;

        const node = recursive_record_node_at_path(&plan.root, asset.path) orelse
            return error.UnsupportedMarshalShape;
        switch (asset.kind) {
            .text => {
                if (node.kind != .text or node.measured.?.slot_indirect != null) {
                    return error.UnsupportedMarshalShape;
                }
                has_text = true;
            },
            .list => {
                if (node.kind != .list or node.measured.?.slot_indirect != null or
                    node.children.len != 1 or node.children[0].kind != .scalar)
                {
                    return error.UnsupportedMarshalShape;
                }
                has_list = true;
            },
            .indirect => {
                if (node.kind != .scalar) return error.UnsupportedMarshalShape;
            },
            .map => return error.UnsupportedMarshalShape,
        }
    }

    // The bounded mixed text/list routes still own this shape's capacity and
    // accepted-length contract. Do not let a malformed descriptor drift into
    // the generic route before those facts are part of ValuePlan.
    if (has_text and has_list) return error.UnsupportedMarshalShape;
}

fn recursive_record_node_at_path(
    root: *const marshal.MarshalNode,
    path: []const u32,
) ?*const marshal.MarshalNode {
    var node = root;
    for (path) |field_index| {
        switch (node.kind) {
            .record, .tuple, .map, .list => {},
            else => return null,
        }
        if (field_index >= node.children.len) {
            return null;
        }
        node = &node.children[field_index];
    }
    return node;
}

fn validate_result_area_map_node(
    node: *const marshal.MarshalNode,
    stride: u32,
    pair_size: u32,
    pair_alignment: u32,
) !void {
    if (node.kind != .map or node.children.len != 2 or node.canonical_shape != .ptr_len or
        stride < pair_size or pair_size == 0 or pair_alignment == 0 or
        !std.math.isPowerOfTwo(pair_alignment) or stride % pair_alignment != 0)
    {
        return error.UnsupportedMarshalShape;
    }
    const map_facts = node.measured orelse return error.MeasuredChildMissing;
    if (map_facts.byte_size != 8 or map_facts.alignment != 4 or
        map_facts.pointer_offset == null or map_facts.length_offset == null or
        map_facts.capacity == null or map_facts.map_pair_byte_size != pair_size or
        map_facts.map_pair_alignment != pair_alignment or map_facts.element_stride != stride)
    {
        return error.UnsupportedMarshalShape;
    }
    try validate_result_area_pointer_length_slots(
        map_facts.byte_size,
        map_facts.pointer_offset,
        map_facts.length_offset,
    );

    for (node.children) |*child| {
        const facts = child.measured orelse return error.MeasuredChildMissing;
        if (facts.offset > pair_size -| facts.byte_size) return error.UnsupportedMarshalShape;
        switch (child.kind) {
            .scalar => {
                const kind = child.scalar_kind orelse return error.UnsupportedMarshalShape;
                const expected = wit_layout.scalar_list_element_measurement(kind);
                if (facts.indirect != null or
                    facts.byte_size != expected.byte_size or facts.alignment != expected.alignment or
                    facts.core_type != expected.core_type)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .map => {
                if (child.canonical_shape != .ptr_len or facts.byte_size != 8 or facts.alignment != 4 or
                    facts.indirect != null or facts.slot_indirect != null or
                    facts.pointer_offset == null or facts.length_offset == null)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            else => return error.UnsupportedMarshalShape,
        }
    }
}

fn validate_result_area_pointer_length_slots(
    byte_size: u32,
    pointer_offset: ?u32,
    length_offset: ?u32,
) !void {
    const pointer = pointer_offset orelse return error.MeasuredResultAreaPointerMissing;
    const length = length_offset orelse return error.MeasuredResultAreaLengthMissing;
    if (byte_size < 8 or pointer % 4 != 0 or length % 4 != 0 or
        pointer > byte_size - 4 or length > byte_size - 4 or pointer == length)
    {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_scalar_tuple_list_element(node: *const marshal.MarshalNode) !void {
    if ((node.kind != .tuple and node.kind != .record) or node.children.len == 0) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size == 0 or facts.alignment == 0 or facts.indirect != null) {
        return error.UnsupportedMarshalShape;
    }
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => {
                const child_facts = child.measured orelse return error.MeasuredChildMissing;
                _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
            },
            .text => {
                const child_facts = child.measured orelse return error.MeasuredChildMissing;
                if (child.canonical_shape != .ptr_len or child_facts.byte_size != 8 or
                    child_facts.alignment != 4 or child_facts.pointer_offset == null or
                    child_facts.length_offset == null or child_facts.indirect != null or
                    child_facts.slot_indirect != null)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .tuple, .record => try validate_scalar_tuple_list_element(child),
            .map => try validate_scalar_map_list_element(child),
            .list => try validate_scalar_list_field(child),
            else => return error.UnsupportedMarshalShape,
        }
    }
}

fn validate_scalar_list_field(node: *const marshal.MarshalNode) anyerror!void {
    if (node.kind != .list or node.children.len != 1 or node.canonical_shape != .ptr_len) {
        return error.UnsupportedMarshalShape;
    }
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or facts.indirect != null or
        facts.pointer_offset == null or facts.length_offset == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const element = &node.children[0];
    if (element.kind == .list) {
        const element_facts = element.measured orelse return error.MeasuredChildMissing;
        const element_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
        const element_stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
        const element_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
        if (element_facts.offset != 0 or element_facts.byte_size != 8 or element_facts.alignment != 4 or
            element_facts.slot_indirect != null or element_facts.indirect != null or
            element_size != 8 or element_stride != 8 or element_alignment != 4)
        {
            return error.UnsupportedMarshalShape;
        }
        return validate_scalar_list_field(element);
    }
    if (element.kind == .map) {
        const element_facts = element.measured orelse return error.MeasuredChildMissing;
        const element_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
        const element_stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
        const element_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
        if (element_facts.offset != 0 or element_facts.byte_size > element_size or
            element_facts.alignment != element_alignment or element_facts.slot_indirect != null or
            element_stride < element_facts.byte_size or element_stride % element_alignment != 0)
        {
            return error.UnsupportedMarshalShape;
        }
        try validate_scalar_map_list_element(element);
        return;
    }
    if (element.kind == .tuple or element.kind == .record) {
        const element_facts = element.measured orelse return error.MeasuredChildMissing;
        const element_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
        const element_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
        const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
        if (element_facts.offset != 0 or element_facts.byte_size > element_size or
            element_facts.alignment != element_alignment or stride < element_facts.byte_size or
            stride % element_alignment != 0)
        {
            return error.UnsupportedMarshalShape;
        }
        return validate_nested_map_value_aggregate(element, element_size);
    }
    if (element.kind != .scalar) return error.UnsupportedMarshalShape;
    const kind = element.scalar_kind orelse return error.UnsupportedMarshalShape;
    const expected = scalar_list_element_layout(kind) orelse return error.UnsupportedMarshalShape;
    const element_facts = element.measured orelse return error.MeasuredChildMissing;
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const byte_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    if (element_facts.offset != 0 or element_facts.byte_size != expected.byte_size or
        element_facts.alignment != expected.alignment or element_facts.core_type != expected.core_type or
        byte_size != expected.byte_size or alignment != expected.alignment or stride != expected.byte_size)
    {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_scalar_map_list_element(node: *const marshal.MarshalNode) anyerror!void {
    const pair_size = try validate_map_list_element_layout(node);
    const key = &node.children[0];
    if (key.kind != .scalar) return error.UnsupportedMarshalShape;
    try validate_scalar_map_pair_field(key, pair_size);
    const value = &node.children[1];
    switch (value.kind) {
        .scalar => try validate_scalar_map_pair_field(value, pair_size),
        .list => {
            const value_facts = value.measured orelse return error.MeasuredChildMissing;
            if (value_facts.offset > pair_size -| value_facts.byte_size) return error.UnsupportedMarshalShape;
            try validate_nested_map_value_list(value);
        },
        .map => try validate_nested_map_pair_field(value, pair_size),
        .tuple, .record => try validate_nested_map_value_aggregate(value, pair_size),
        else => return error.UnsupportedMarshalShape,
    }
}

fn validate_map_list_element_layout(node: *const marshal.MarshalNode) !u32 {
    if (node.kind != .map or node.children.len != 2) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or facts.indirect != null or
        facts.pointer_offset == null or facts.length_offset == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const pair_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const pair_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    if (pair_size == 0 or stride < pair_size or pair_alignment == 0 or
        !std.math.isPowerOfTwo(pair_alignment) or stride % pair_alignment != 0)
    {
        return error.UnsupportedMarshalShape;
    }
    return pair_size;
}

fn validate_scalar_map_pair_field(child: *const marshal.MarshalNode, pair_size: u32) !void {
    const kind = child.scalar_kind orelse return error.UnsupportedMarshalShape;
    const expected = scalar_list_element_layout(kind) orelse return error.UnsupportedMarshalShape;
    const child_facts = child.measured orelse return error.MeasuredChildMissing;
    if (child_facts.indirect != null or child_facts.slot_indirect != null or
        child_facts.byte_size != expected.byte_size or
        child_facts.alignment != expected.alignment or
        child_facts.core_type != expected.core_type or
        child_facts.offset > pair_size -| child_facts.byte_size)
    {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_nested_map_pair_field(child: *const marshal.MarshalNode, pair_size: u32) !void {
    if (child.kind != .map) return error.UnsupportedMarshalShape;
    const facts = child.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or facts.indirect != null or
        facts.pointer_offset == null or facts.length_offset == null or
        facts.offset > pair_size -| facts.byte_size)
    {
        return error.UnsupportedMarshalShape;
    }
    try validate_scalar_map_list_element(child);
}

fn validate_nested_map_value_list(node: *const marshal.MarshalNode) !void {
    if (node.kind != .list or node.children.len != 1) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or facts.indirect != null or
        facts.pointer_offset == null or facts.length_offset == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const element_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const element_alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    if (element_size == 0 or stride < element_size or element_alignment == 0 or
        !std.math.isPowerOfTwo(element_alignment) or stride % element_alignment != 0)
    {
        return error.UnsupportedMarshalShape;
    }
    const element = &node.children[0];
    if (element.kind == .scalar) {
        try validate_scalar_list_field(node);
        return;
    }
    if (element.kind == .map) {
        const element_facts = element.measured orelse return error.MeasuredChildMissing;
        if (element_facts.byte_size == 0 or element_facts.alignment == 0 or
            element_facts.offset > element_size -| element_facts.byte_size)
        {
            return error.UnsupportedMarshalShape;
        }
        try validate_scalar_map_list_element(element);
        return;
    }
    if (element.kind != .tuple and element.kind != .record) return error.UnsupportedMarshalShape;
    try validate_nested_map_value_aggregate(element, element_size);
}

fn validate_nested_map_value_aggregate(node: *const marshal.MarshalNode, parent_size: u32) anyerror!void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size == 0 or facts.alignment == 0 or facts.indirect != null or
        facts.offset > parent_size -| facts.byte_size)
    {
        return error.UnsupportedMarshalShape;
    }
    for (node.children) |*child| {
        const child_facts = child.measured orelse return error.MeasuredChildMissing;
        switch (child.kind) {
            .scalar => {
                _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                if (child_facts.slot_indirect != null or child_facts.indirect != null or
                    child_facts.offset > facts.byte_size -| child_facts.byte_size)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .text => {
                if (child.canonical_shape != .ptr_len or child_facts.byte_size != 8 or
                    child_facts.alignment != 4 or child_facts.pointer_offset == null or
                    child_facts.length_offset == null or child_facts.slot_indirect != null or
                    child_facts.indirect != null or child_facts.offset > facts.byte_size -| child_facts.byte_size)
                {
                    return error.UnsupportedMarshalShape;
                }
            },
            .tuple, .record => try validate_nested_map_value_aggregate(child, facts.byte_size),
            .list => {
                if (child_facts.slot_indirect != null or child_facts.offset > facts.byte_size -| child_facts.byte_size) {
                    return error.UnsupportedMarshalShape;
                }
                try validate_scalar_list_field(child);
            },
            .map => try validate_nested_map_pair_field(child, facts.byte_size),
            else => return error.UnsupportedMarshalShape,
        }
    }
}

fn validate_scalar_variant_list_element(node: *const marshal.MarshalNode) !void {
    if (node.kind != .option and node.kind != .result and node.kind != .variant) {
        return error.UnsupportedMarshalShape;
    }
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size == 0 or facts.alignment == 0 or facts.indirect != null or node.variant_tag_offset == null) {
        return error.UnsupportedMarshalShape;
    }
    for (node.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            if (child_index >= node.children.len) return error.MeasuredChildCountMismatch;
            const child = &node.children[child_index];
            switch (child.kind) {
                .scalar => {
                    const child_facts = child.measured orelse return error.MeasuredChildMissing;
                    _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                    if (child_facts.offset > facts.byte_size -| child_facts.byte_size) {
                        return error.UnsupportedMarshalShape;
                    }
                },
                .tuple, .record => try validate_scalar_variant_aggregate_node(child),
                else => return error.UnsupportedMarshalShape,
            }
        }
    }
}

fn validate_scalar_variant_aggregate_node(node: *const marshal.MarshalNode) !void {
    if ((node.kind != .tuple and node.kind != .record) or node.children.len == 0) {
        return error.UnsupportedMarshalShape;
    }
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size == 0 or facts.alignment == 0 or facts.indirect != null) {
        return error.UnsupportedMarshalShape;
    }
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => {
                const child_facts = child.measured orelse return error.MeasuredChildMissing;
                _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                if (child_facts.offset > facts.byte_size -| child_facts.byte_size) {
                    return error.UnsupportedMarshalShape;
                }
            },
            .tuple, .record => try validate_scalar_variant_aggregate_node(child),
            else => return error.UnsupportedMarshalShape,
        }
    }
}

const tuple_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .flatten_gc_fields,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
};

const tuple_lift_operations = [_]MemoryOperation{
    .canonical_call,
    .read_gc_span,
    .validate_linear_range,
    .copy_from_linear,
    .cabi_realloc_free,
    .construct_gc_value,
    .publish_gc_root,
};

fn validate_tuple_node(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    direction: marshal.Direction,
) ![]const TupleLinearList {
    try validate_tuple_node_at(node, direction, true);
    var lists = std.ArrayList(TupleLinearList).empty;
    errdefer {
        for (lists.items) |list| if (list.path.len != 0) allocator.free(list.path);
        lists.deinit(allocator);
    }
    var path = std.ArrayList(u32).empty;
    defer path.deinit(allocator);
    try collect_tuple_lists(allocator, node, direction, &path, &lists);
    return try lists.toOwnedSlice(allocator);
}

fn validate_tuple_node_at(node: *const marshal.MarshalNode, direction: marshal.Direction, is_root: bool) !void {
    if ((node.kind != .tuple and node.kind != .record) or node.children.len == 0) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size == 0 or facts.alignment == 0 or (!is_root and facts.indirect != null)) {
        return error.UnsupportedMarshalShape;
    }
    if (is_root and facts.indirect != null) {
        const indirect = facts.indirect.?;
        if (direction != .lift or indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or
            indirect.allocation != .cabi_realloc or indirect.free != .cabi_realloc)
        {
            return error.UnsupportedMarshalShape;
        }
    }
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => {
                const child_facts = child.measured orelse return error.MeasuredChildMissing;
                _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
            },
            .tuple, .record => try validate_tuple_node_at(child, direction, false),
            .list => {
                _ = try tuple_linear_list_for(child, 0, direction);
            },
            .map => {
                _ = try tuple_linear_map_for(child);
            },
            .option, .result, .variant => try validate_tuple_variant_node(child),
            else => return error.UnsupportedMarshalShape,
        }
    }
    if (is_root and facts.indirect != null and direction != .lift) {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_tuple_variant_node(node: *const marshal.MarshalNode) anyerror!void {
    if (node.kind != .option and node.kind != .result and node.kind != .variant) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.indirect != null or node.variant_tag_offset == null) return error.UnsupportedMarshalShape;
    for (node.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            if (child_index >= node.children.len) return error.MeasuredChildCountMismatch;
            const child = &node.children[child_index];
            switch (child.kind) {
                .scalar => {
                    const child_facts = child.measured orelse return error.MeasuredChildMissing;
                    _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                },
                .option, .result, .variant => try validate_tuple_variant_node(child),
                .tuple, .record => try validate_variant_aggregate_node(child),
                else => return error.UnsupportedMarshalShape,
            }
        }
    }
}

fn validate_variant_aggregate_node(node: *const marshal.MarshalNode) anyerror!void {
    if ((node.kind != .tuple and node.kind != .record) or node.children.len == 0) {
        return error.UnsupportedMarshalShape;
    }
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.indirect != null) return error.UnsupportedMarshalShape;
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => {
                const child_facts = child.measured orelse return error.MeasuredChildMissing;
                _ = child_facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
            },
            .tuple, .record => try validate_variant_aggregate_node(child),
            .option, .result, .variant => try validate_tuple_variant_node(child),
            else => return error.UnsupportedMarshalShape,
        }
    }
}

fn validate_tuple_record_node(node: *const marshal.MarshalNode, direction: marshal.Direction) !void {
    if (node.kind != .record) return error.UnsupportedMarshalShape;
    try validate_tuple_node_at(node, direction, false);
}

fn collect_tuple_lists(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    direction: marshal.Direction,
    path: *std.ArrayList(u32),
    lists: *std.ArrayList(TupleLinearList),
) !void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, field_index| {
        try path.append(allocator, @intCast(field_index));
        switch (child.kind) {
            .tuple => try collect_tuple_lists(allocator, child, direction, path, lists),
            .record => try collect_tuple_lists(allocator, child, direction, path, lists),
            .list => {
                const path_copy = try allocator.dupe(u32, path.items);
                errdefer allocator.free(path_copy);
                var list = try tuple_linear_list_for(child, @intCast(field_index), direction);
                list.path = path_copy;
                try lists.append(allocator, list);
            },
            .scalar => {},
            .map => {},
            .option, .result, .variant => {},
            else => return error.UnsupportedMarshalShape,
        }
        _ = path.pop();
    }
}

fn collect_tuple_maps(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    direction: marshal.Direction,
) ![]const TupleLinearMap {
    var maps = std.ArrayList(TupleLinearMap).empty;
    errdefer {
        for (maps.items) |map| if (map.path.len != 0) allocator.free(map.path);
        maps.deinit(allocator);
    }
    var path = std.ArrayList(u32).empty;
    defer path.deinit(allocator);
    try collect_tuple_maps_at(allocator, node, direction, &path, &maps);
    return maps.toOwnedSlice(allocator);
}

fn collect_tuple_maps_at(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    direction: marshal.Direction,
    path: *std.ArrayList(u32),
    maps: *std.ArrayList(TupleLinearMap),
) !void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, @intCast(index));
        switch (child.kind) {
            .tuple, .record => try collect_tuple_maps_at(allocator, child, direction, path, maps),
            .map => {
                var map = try tuple_linear_map_for(child);
                map.path = try allocator.dupe(u32, path.items);
                try maps.append(allocator, map);
            },
            else => {},
        }
        _ = path.pop();
    }
}

fn tuple_linear_map_for(node: *const marshal.MarshalNode) !TupleLinearMap {
    if (node.kind != .map or node.children.len != 2) return error.UnsupportedMarshalShape;
    const key = &node.children[0];
    const value = &node.children[1];
    if (key.kind != .scalar or value.kind != .scalar) return error.UnsupportedMarshalShape;
    const key_kind = key.scalar_kind orelse return error.UnsupportedMarshalShape;
    const value_kind = value.scalar_kind orelse return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    const pointer_offset = facts.pointer_offset orelse return error.MeasuredResultAreaPointerMissing;
    const length_offset = facts.length_offset orelse return error.MeasuredResultAreaLengthMissing;
    const key_facts = key.measured orelse return error.MeasuredChildMissing;
    const value_facts = value.measured orelse return error.MeasuredChildMissing;
    const stride = facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const byte_size = facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
    const alignment = facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    const key_size = scalar_list_element_layout(key_kind) orelse return error.UnsupportedMarshalShape;
    const value_size = scalar_list_element_layout(value_kind) orelse return error.UnsupportedMarshalShape;
    if (stride < byte_size or key_facts.byte_size != key_size.byte_size or
        key_facts.alignment != key_size.alignment or value_facts.byte_size != value_size.byte_size or
        value_facts.alignment != value_size.alignment or
        key_facts.offset > byte_size -| key_facts.byte_size or
        value_facts.offset > byte_size -| value_facts.byte_size or alignment == 0)
    {
        return error.UnsupportedMarshalShape;
    }
    return .{
        .path = &.{},
        .key_kind = key_kind,
        .value_kind = value_kind,
        .element_stride = stride,
        .element_alignment = alignment,
        .pointer_offset = pointer_offset,
        .length_offset = length_offset,
        .key_offset = key_facts.offset,
        .value_offset = value_facts.offset,
    };
}

fn contains_node_kind(node: *const marshal.MarshalNode, kind: marshal.NodeKind) bool {
    if (node.kind == kind) return true;
    for (node.children) |*child| {
        if (contains_node_kind(child, kind)) return true;
    }
    return false;
}

pub fn node_contains_variant(node: *const marshal.MarshalNode) bool {
    return contains_node_kind(node, .option) or
        contains_node_kind(node, .result) or
        contains_node_kind(node, .variant);
}

fn tuple_linear_list_for(
    child: *const marshal.MarshalNode,
    field_index: u32,
    direction: marshal.Direction,
) !TupleLinearList {
    if (child.kind != .list or child.children.len != 1) return error.UnsupportedMarshalShape;
    const element = &child.children[0];
    const child_facts = child.measured orelse return error.MeasuredChildMissing;
    const element_facts = element.measured orelse return error.MeasuredChildMissing;
    const pointer_offset = child_facts.pointer_offset orelse return error.MeasuredResultAreaPointerMissing;
    const length_offset = child_facts.length_offset orelse return error.MeasuredResultAreaLengthMissing;
    const stride = child_facts.element_stride orelse return error.MeasuredElementStrideMissing;
    const alignment = child_facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
    var scalar_kind: wit_types.ScalarKind = .u8;
    var element_shape: TupleLinearElementShape = .scalar;
    if (element.kind == .tuple or element.kind == .record) {
        try validate_scalar_tuple_list_element(element);
        const element_byte_size = child_facts.element_byte_size orelse return error.MeasuredElementByteSizeMissing;
        const element_alignment = child_facts.element_alignment orelse return error.MeasuredElementAlignmentMissing;
        if (element_facts.offset != 0 or element_facts.byte_size != element_byte_size or
            element_facts.alignment != element_alignment or stride != element_facts.byte_size)
        {
            return error.UnsupportedMarshalShape;
        }
        element_shape = if (element.kind == .tuple) .tuple else .record;
    } else {
        scalar_kind = element.scalar_kind orelse return error.UnsupportedMarshalShape;
        const expected = wit_layout.scalar_list_element_measurement(scalar_kind);
        const expected_stride = expected.byte_size;
        if (stride != expected_stride or alignment != expected_stride or
            element_facts.byte_size != expected.byte_size or element_facts.alignment != expected.alignment or
            (scalar_kind != .u8 and element_facts.core_type != expected.core_type) or
            (scalar_kind == .u8 and element_facts.core_type != null and element_facts.core_type != expected.core_type))
        {
            return error.UnsupportedMarshalShape;
        }
    }
    if (direction == .lift and child_facts.pointer_offset == null) return error.UnsupportedMarshalShape;
    return .{
        .field_index = field_index,
        .path = &.{},
        .scalar_kind = scalar_kind,
        .element_shape = element_shape,
        .element_stride = stride,
        .element_alignment = alignment,
        .pointer_offset = pointer_offset,
        .length_offset = length_offset,
    };
}

fn build_tuple_operations(
    allocator: std.mem.Allocator,
    direction: marshal.Direction,
    list_count: usize,
) ![]const MemoryOperation {
    if (list_count == 0) return &.{};
    const length = switch (direction) {
        .lower => std.math.add(usize, 3, std.math.mul(usize, list_count, 4) catch return error.OffsetOverflow) catch return error.OffsetOverflow,
        .lift => std.math.add(usize, 4, std.math.mul(usize, list_count, 3) catch return error.OffsetOverflow) catch return error.OffsetOverflow,
    };
    const operations = try allocator.alloc(MemoryOperation, length);
    var index: usize = 0;
    if (direction == .lower) {
        operations[index] = .read_gc_span;
        index += 1;
        operations[index] = .flatten_gc_fields;
        index += 1;
        for (0..list_count) |_| {
            operations[index] = .validate_linear_range;
            index += 1;
            operations[index] = .cabi_realloc_alloc;
            index += 1;
            operations[index] = .copy_to_linear;
            index += 1;
        }
        operations[index] = .canonical_call;
        index += 1;
        for (0..list_count) |_| {
            operations[index] = .cabi_realloc_free;
            index += 1;
        }
    } else {
        operations[index] = .canonical_call;
        index += 1;
        operations[index] = .read_gc_span;
        index += 1;
        for (0..list_count) |_| {
            operations[index] = .validate_linear_range;
            index += 1;
            operations[index] = .copy_from_linear;
            index += 1;
        }
        for (0..list_count) |_| {
            operations[index] = .cabi_realloc_free;
            index += 1;
        }
        operations[index] = .construct_gc_value;
        index += 1;
        operations[index] = .publish_gc_root;
        index += 1;
    }
    return operations;
}

fn validate_variant_payload_node(node: *const marshal.MarshalNode) !void {
    switch (node.kind) {
        .scalar => {
            const facts = node.measured orelse return error.MeasuredChildMissing;
            _ = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
        },
        .text => {
            const facts = node.measured orelse return error.MeasuredChildMissing;
            if (facts.pointer_offset == null or facts.length_offset == null) return error.UnsupportedMarshalShape;
        },
        .list => {
            if (node.children.len != 1 or node.children[0].kind != .scalar) return error.UnsupportedMarshalShape;
            const facts = node.measured orelse return error.MeasuredChildMissing;
            if (facts.element_stride == null or facts.pointer_offset == null or facts.length_offset == null) {
                return error.UnsupportedMarshalShape;
            }
            try validate_variant_payload_node(&node.children[0]);
        },
        .option, .result, .variant => {
            const facts = node.measured orelse return error.MeasuredChildMissing;
            if (facts.indirect != null or node.variant_tag_offset == null) return error.UnsupportedMarshalShape;
            for (node.variant_cases) |case| {
                if (case.payload_child) |child_index| {
                    try validate_variant_payload_node(&node.children[child_index]);
                }
            }
        },
        .tuple => return error.UnsupportedMarshalShape,
        else => return error.UnsupportedMarshalShape,
    }
}

const variant_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .canonical_call,
};

const variant_lift_operations = [_]MemoryOperation{
    .canonical_call,
    .construct_gc_value,
};

fn scalar_list_element_layout(kind: wit_types.ScalarKind) ?wit_layout.PayloadMeasurement {
    return switch (kind) {
        .bool, .u8, .u16, .u32, .u64, .i32, .i64, .f32, .f64 => wit_layout.scalar_list_element_measurement(kind),
        .i8, .i16 => null,
    };
}

pub fn record_contains_text(node: *const marshal.MarshalNode) bool {
    if (node.kind == .text) return true;
    for (node.children) |*child| {
        if (record_contains_text(child)) return true;
    }
    return false;
}

pub fn record_contains_list(node: *const marshal.MarshalNode) bool {
    if (node.kind == .list) return true;
    for (node.children) |*child| {
        if (record_contains_list(child)) return true;
    }
    return false;
}

pub fn record_contains_u32_list(node: *const marshal.MarshalNode) bool {
    if (node.kind == .list and node.children.len == 1 and node.children[0].scalar_kind == .u32) return true;
    for (node.children) |*child| {
        if (record_contains_u32_list(child)) return true;
    }
    return false;
}

pub fn record_contains_byte_list(node: *const marshal.MarshalNode) bool {
    if (node.kind == .list and node.children.len == 1 and node.children[0].scalar_kind == .u8) return true;
    for (node.children) |*child| {
        if (record_contains_byte_list(child)) return true;
    }
    return false;
}

pub fn variant_contains_linear_payload(node: *const marshal.MarshalNode) bool {
    if (node.kind != .option and node.kind != .result and node.kind != .variant) return false;
    for (node.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            const child = &node.children[child_index];
            if (child.kind == .text or child.kind == .list or variant_contains_linear_payload(child)) return true;
        }
    }
    return false;
}

pub fn variant_contains_u32_list(node: *const marshal.MarshalNode) bool {
    if (node.kind == .list and node.children.len == 1 and node.children[0].scalar_kind == .u32) return true;
    if (node.kind != .option and node.kind != .result and node.kind != .variant) return false;
    for (node.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            if (variant_contains_u32_list(&node.children[child_index])) return true;
        }
    }
    return false;
}

pub fn record_is_mixed_text_two_u32_lists_lift(node: *const marshal.MarshalNode) bool {
    if (node.kind != .record or node.children.len != 4) return false;
    const root = node.measured orelse return false;
    if (root.byte_size != 28 or root.alignment != 4 or root.indirect != null) return false;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return false;
    const code_facts = code.measured orelse return false;
    if (code_facts.offset != 0 or code_facts.byte_size != 4 or code_facts.alignment != 4 or
        code_facts.core_type != .i32)
    {
        return false;
    }

    const label = &node.children[1];
    if (label.kind != .text) return false;
    const label_facts = label.measured orelse return false;
    if (label_facts.offset != 4 or label_facts.byte_size != 8 or label_facts.alignment != 4 or
        label_facts.pointer_offset != 0 or label_facts.length_offset != 4)
    {
        return false;
    }

    return is_mixed_text_two_u32_list_field(&node.children[2], 12, 3) and
        is_mixed_text_two_u32_list_field(&node.children[3], 20, 2);
}

fn is_mixed_text_two_u32_list_field(node: *const marshal.MarshalNode, offset: u32, capacity: u32) bool {
    if (node.kind != .list or node.children.len != 1) return false;
    const facts = node.measured orelse return false;
    if (facts.offset != offset or facts.byte_size != 8 or facts.alignment != 4 or
        facts.pointer_offset != 0 or facts.length_offset != 4 or facts.element_stride != 4 or
        facts.element_byte_size != 4 or facts.element_alignment != 4 or facts.capacity != capacity)
    {
        return false;
    }
    const element = &node.children[0];
    if (element.kind != .scalar or element.scalar_kind != .u32) return false;
    const element_facts = element.measured orelse return false;
    return element_facts.offset == 0 and element_facts.byte_size == 4 and
        element_facts.alignment == 4 and element_facts.core_type == .i32;
}

test "canonical marshal ops admit a measured scalar tuple without linear memory" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer source.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-ops@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:1212121212121212121212121212121212121212121212121212121212121212",
    }, &source, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 8, .byte_size = 8, .alignment = 8 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.tuple_fields, memory_plan.copy_shape);
    try std.testing.expectEqualSlices(MemoryOperation, &.{.canonical_call}, memory_plan.operations);
}

test "canonical marshal ops lower a field indirect asset before a later scalar" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var third = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer third.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
        .{ .name = "third", .value = &third },
    });
    defer source.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-field-indirect@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3131313131313131313131313131313131313131313131313131313131313131",
    }, &source, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{
                    .name = "first",
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .indirect = .{
                        .core_words = &.{ .i32, .i64 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    },
                },
                .{
                    .name = "second",
                    .offset = 8,
                    .byte_size = 8,
                    .alignment = 8,
                    .indirect = .{ .core_words = &.{.i64}, .allocation = .cabi_realloc, .free = .cabi_realloc },
                },
                .{ .name = "third", .offset = 16, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqualSlices(component_abi.CanonicalWord, &.{ .i32, .i64, .i64, .i32 }, plan.canonical_signature.parameters);
    var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
    defer deinit_memory_plan(&memory_plan);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .flatten_gc_fields,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .flatten_gc_fields,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

fn validate_record_lift_node(node: *const marshal.MarshalNode, is_root: bool) !void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;
    const measured = node.measured orelse return error.MeasuredChildMissing;
    if (measured.indirect != null) return error.UnsupportedMarshalShape;
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => try validate_flat_record_scalar(child),
            .record => try validate_record_lift_node(child, false),
            .text => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                if (facts.pointer_offset == null or facts.length_offset == null) {
                    return error.MeasuredResultAreaPointerMissing;
                }
            },
            .list => {
                if (!is_root) return error.UnsupportedMarshalShape;
                if (child.children.len == 1 and child.children[0].scalar_kind == .u8) {
                    try validate_byte_list_lift_node(child);
                } else {
                    try validate_u32_list_lift_node(child);
                }
            },
            .map => return error.UnsupportedMarshalShape,
            .tuple => try validate_tuple_node_at(child, .lift, false),
            .option, .result, .variant => try validate_tuple_variant_node(child),
        }
    }
}

fn validate_map_node(
    node: *const marshal.MarshalNode,
    stride: u32,
    pair_size: u32,
    pair_alignment: u32,
) !void {
    if (node.kind != .map or node.children.len != 2) return error.UnsupportedMarshalShape;
    if (node.canonical_shape != .ptr_len or stride < pair_size or pair_alignment == 0) {
        return error.UnsupportedMarshalShape;
    }
    const measured = node.measured orelse return error.MeasuredChildMissing;
    if (measured.byte_size != 8 or measured.alignment != 4 or
        measured.pointer_offset == null or measured.length_offset == null or
        measured.capacity == null)
    {
        return error.UnsupportedMarshalShape;
    }
    const key = &node.children[0];
    if (key.kind != .scalar and key.kind != .text) return error.UnsupportedMarshalShape;
    const key_facts = key.measured orelse return error.MeasuredChildMissing;
    const value = &node.children[1];
    const value_facts = value.measured orelse return error.MeasuredChildMissing;
    if (key_facts.byte_size == 0 or value_facts.byte_size == 0 or
        key_facts.offset > pair_size -| key_facts.byte_size or
        value_facts.offset > pair_size -| value_facts.byte_size)
    {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_byte_list_lift_node(node: *const marshal.MarshalNode) !void {
    if (node.kind != .list or node.children.len != 1) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or
        facts.pointer_offset != 0 or facts.length_offset != 4 or facts.element_stride != 1)
    {
        return error.UnsupportedMarshalShape;
    }
    const element = &node.children[0];
    if (element.kind != .scalar or element.scalar_kind != .u8) return error.UnsupportedMarshalShape;
    const element_facts = element.measured orelse return error.MeasuredChildMissing;
    if (element_facts.byte_size != 1 or element_facts.alignment != 1) {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_u32_list_lift_node(node: *const marshal.MarshalNode) !void {
    if (node.kind != .list or node.children.len != 1) return error.UnsupportedMarshalShape;
    const facts = node.measured orelse return error.MeasuredChildMissing;
    if (facts.byte_size != 8 or facts.alignment != 4 or
        facts.pointer_offset != 0 or facts.length_offset != 4 or facts.element_stride != 4)
    {
        return error.UnsupportedMarshalShape;
    }
    const element = &node.children[0];
    if (element.kind != .scalar or element.scalar_kind != .u32) return error.UnsupportedMarshalShape;
    const element_facts = element.measured orelse return error.MeasuredChildMissing;
    if (element_facts.byte_size != 4 or element_facts.alignment != 4 or element_facts.core_type != .i32) {
        return error.UnsupportedMarshalShape;
    }
}

fn validate_record_lower_node(node: *const marshal.MarshalNode, allow_managed_text: bool) !void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;
    _ = node.measured orelse return error.MeasuredChildMissing;
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => try validate_flat_record_scalar(child),
            .record => {
                if ((child.measured orelse return error.MeasuredChildMissing).indirect != null) {
                    return error.UnsupportedMarshalShape;
                }
                try validate_record_lower_node(child, false);
            },
            .tuple => try validate_tuple_node_at(child, .lower, false),
            .text => {
                if (!allow_managed_text or (index != 1 and index != 2)) return error.UnsupportedMarshalShape;
                try validate_managed_text_child(child);
            },
            .option, .result, .variant => return error.UnsupportedMarshalShape,
            else => return error.UnsupportedMarshalShape,
        }
    }
}

fn managed_text_fields_for_root(node: *const marshal.MarshalNode) ?ManagedTextFields {
    if (node.kind != .record or (node.children.len != 2 and node.children.len != 3)) return null;
    if ((node.measured orelse return null).indirect != null) return null;
    const scalar = &node.children[0];
    if (scalar.kind != .scalar or scalar.scalar_kind != .u32) return null;
    const scalar_facts = scalar.measured orelse return null;
    if (scalar_facts.core_type != .i32) return null;

    var fields: [2]ManagedTextField = undefined;
    for (node.children[1..], 0..) |*text, field_slot| {
        if (text.kind != .text) return null;
        const facts = text.measured orelse return null;
        if (!has_managed_text_layout(text)) return null;
        fields[field_slot] = .{
            .field_index = @intCast(field_slot + 1),
            .pointer_offset = facts.pointer_offset orelse return null,
            .length_offset = facts.length_offset orelse return null,
        };
    }
    return .{ .fields = fields, .count = @intCast(node.children.len - 1) };
}

fn managed_scalar_list_field_for_root(node: *const marshal.MarshalNode) ?ManagedScalarListField {
    if (node.kind != .record or node.children.len != 2) return null;
    if ((node.measured orelse return null).indirect != null) return null;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return null;
    const code_facts = code.measured orelse return null;
    if (code_facts.core_type != .i32 or code_facts.byte_size != 4 or code_facts.alignment != 4) return null;

    return managed_scalar_list_field_for_child(&node.children[1], 1, 4);
}

fn managed_scalar_list_pair_lower_for_root(node: *const marshal.MarshalNode) ?ManagedScalarListPairLower {
    if (node.kind != .record or node.children.len != 3) return null;
    const root_facts = node.measured orelse return null;
    if (root_facts.indirect != null or root_facts.byte_size != 20 or root_facts.alignment != 4) return null;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return null;
    const code_facts = code.measured orelse return null;
    if (code_facts.offset != 0 or code_facts.byte_size != 4 or code_facts.alignment != 4 or code_facts.core_type != .i32) {
        return null;
    }

    const first = managed_scalar_list_field_for_child(&node.children[1], 1, 4) orelse return null;
    const second = managed_scalar_list_field_for_child(&node.children[2], 2, 12) orelse return null;
    if (first.element_kind != .u32 or second.element_kind != .u32) return null;
    return .{ .first = first, .second = second };
}

fn managed_text_scalar_list_pair_lower_for_root(node: *const marshal.MarshalNode) ?ManagedTextScalarListPairLower {
    if (node.kind != .record or node.children.len != 4) return null;
    const root_facts = node.measured orelse return null;
    if (root_facts.indirect != null or root_facts.byte_size != 28 or root_facts.alignment != 4) return null;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return null;
    const code_facts = code.measured orelse return null;
    if (code_facts.offset != 0 or code_facts.byte_size != 4 or code_facts.alignment != 4 or code_facts.core_type != .i32) {
        return null;
    }

    const label = &node.children[1];
    if (label.kind != .text or !has_managed_text_layout(label)) return null;
    const label_facts = label.measured orelse return null;
    if (label_facts.offset != 4 or label_facts.pointer_offset.? != 0 or label_facts.length_offset.? != 4) return null;

    const first = managed_scalar_list_field_for_child(&node.children[2], 2, 12) orelse return null;
    const second = managed_scalar_list_field_for_child(&node.children[3], 3, 20) orelse return null;
    if (first.element_kind != .u32 or second.element_kind != .u32) return null;
    return .{
        .text = .{
            .field_index = 1,
            .pointer_offset = label_facts.pointer_offset.?,
            .length_offset = label_facts.length_offset.?,
        },
        .first = first,
        .second = second,
    };
}

fn managed_text_byte_u32_list_lower_for_root(node: *const marshal.MarshalNode) ?ManagedTextByteU32ListLower {
    if (node.kind != .record or node.children.len != 4) return null;
    const root_facts = node.measured orelse return null;
    if (root_facts.indirect != null or root_facts.byte_size != 28 or root_facts.alignment != 4) return null;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return null;
    const code_facts = code.measured orelse return null;
    if (code_facts.offset != 0 or code_facts.byte_size != 4 or code_facts.alignment != 4 or code_facts.core_type != .i32) {
        return null;
    }

    const label = &node.children[1];
    if (label.kind != .text or !has_managed_text_layout(label)) return null;
    const label_facts = label.measured orelse return null;
    if (label_facts.offset != 4 or label_facts.pointer_offset.? != 0 or label_facts.length_offset.? != 4) return null;

    const bytes = managed_scalar_list_field_for_child(&node.children[2], 2, 12) orelse return null;
    const values = managed_scalar_list_field_for_child(&node.children[3], 3, 20) orelse return null;
    if (bytes.element_kind != .byte or values.element_kind != .u32) return null;
    if (bytes.capacity != 4 or values.capacity != 3) return null;
    return .{
        .text = .{
            .field_index = 1,
            .pointer_offset = label_facts.pointer_offset.?,
            .length_offset = label_facts.length_offset.?,
        },
        .bytes = bytes,
        .values = values,
    };
}

fn managed_scalar_list_field_for_child(
    node: *const marshal.MarshalNode,
    field_index: u32,
    expected_offset: u32,
) ?ManagedScalarListField {
    if (node.kind != .list or node.children.len != 1) return null;
    const payload_facts = node.measured orelse return null;
    if (payload_facts.offset != expected_offset or payload_facts.byte_size != 8 or payload_facts.alignment != 4 or
        payload_facts.pointer_offset != 0 or payload_facts.length_offset != 4)
    {
        return null;
    }
    const element = &node.children[0];
    if (element.kind != .scalar) return null;
    const element_facts = element.measured orelse return null;
    const kind = switch (element.scalar_kind orelse return null) {
        .u8 => ScalarListElementKind.byte,
        .u32 => ScalarListElementKind.u32,
        else => return null,
    };
    const expected_size: u32 = switch (kind) {
        .byte => 1,
        .u32 => 4,
    };
    const expected_alignment: u32 = expected_size;
    if (element_facts.byte_size != expected_size or element_facts.alignment != expected_alignment or
        (kind == .u32 and element_facts.core_type != .i32) or
        (kind == .byte and element_facts.core_type != null)) return null;
    const element_stride = payload_facts.element_stride orelse return null;
    if (element_stride != expected_size) return null;
    const element_byte_size = payload_facts.element_byte_size orelse return null;
    const element_alignment = payload_facts.element_alignment orelse return null;
    const capacity = payload_facts.capacity orelse return null;
    if (element_byte_size != expected_size or element_alignment != expected_alignment or capacity == 0) return null;

    return .{
        .field_index = field_index,
        .pointer_offset = payload_facts.pointer_offset orelse return null,
        .length_offset = payload_facts.length_offset orelse return null,
        .element_kind = kind,
        .element_byte_size = element_byte_size,
        .element_alignment = element_alignment,
        .element_stride = element_stride,
        .capacity = capacity,
    };
}

fn managed_mixed_scalar_list_lower_for_root(node: *const marshal.MarshalNode) ?ManagedMixedScalarListLower {
    if (node.kind != .record or node.children.len != 3) return null;
    const root_facts = node.measured orelse return null;
    if (root_facts.indirect != null or root_facts.byte_size != 20 or root_facts.alignment != 4) return null;

    const code = &node.children[0];
    if (code.kind != .scalar or code.scalar_kind != .u32) return null;
    const code_facts = code.measured orelse return null;
    if (code_facts.offset != 0 or code_facts.byte_size != 4 or code_facts.alignment != 4 or code_facts.core_type != .i32) {
        return null;
    }

    const label = &node.children[1];
    if (label.kind != .text or label.measured == null or !has_managed_text_layout(label)) return null;
    const label_facts = label.measured.?;
    if (label_facts.offset != 4 or label_facts.pointer_offset.? != 0 or label_facts.length_offset.? != 4) return null;

    const payload = &node.children[2];
    if (payload.kind != .list or payload.children.len != 1) return null;
    const payload_facts = payload.measured orelse return null;
    if (payload_facts.offset != 12 or payload_facts.byte_size != 8 or payload_facts.alignment != 4 or
        payload_facts.pointer_offset != 0 or payload_facts.length_offset != 4 or
        payload_facts.capacity == null or payload_facts.capacity.? == 0)
    {
        return null;
    }
    const element = &payload.children[0];
    if (element.kind != .scalar) return null;
    const element_facts = element.measured orelse return null;
    const element_kind = switch (element.scalar_kind orelse return null) {
        .u8 => ScalarListElementKind.byte,
        .u32 => ScalarListElementKind.u32,
        else => return null,
    };
    const expected_size: u32 = switch (element_kind) {
        .byte => 1,
        .u32 => 4,
    };
    if (element_facts.byte_size != expected_size or element_facts.alignment != expected_size or
        (element_kind == .byte and element_facts.core_type != null) or
        (element_kind == .u32 and element_facts.core_type != .i32)) return null;
    if (payload_facts.element_byte_size != expected_size or
        payload_facts.element_stride != expected_size or
        payload_facts.element_alignment != expected_size) return null;

    return .{
        .text = .{
            .field_index = 1,
            .pointer_offset = label_facts.pointer_offset.?,
            .length_offset = label_facts.length_offset.?,
        },
        .scalar_list = .{
            .field_index = 2,
            .pointer_offset = payload_facts.pointer_offset.?,
            .length_offset = payload_facts.length_offset.?,
            .element_kind = element_kind,
            .element_byte_size = payload_facts.element_byte_size.?,
            .element_alignment = payload_facts.element_alignment.?,
            .element_stride = payload_facts.element_stride.?,
            .capacity = payload_facts.capacity.?,
        },
    };
}

fn has_managed_text_layout(node: *const marshal.MarshalNode) bool {
    const facts = node.measured orelse return false;
    return facts.pointer_offset != null and facts.length_offset != null and
        facts.byte_size == 8 and facts.alignment == 4;
}

fn validate_managed_text_child(node: *const marshal.MarshalNode) !void {
    if (node.kind != .text or !has_managed_text_layout(node)) return error.UnsupportedMarshalShape;
}

fn validate_flat_record_scalar(child: *const marshal.MarshalNode) !void {
    if (child.kind != .scalar) return error.UnsupportedMarshalShape;
    switch (child.scalar_kind orelse return error.UnsupportedMarshalShape) {
        .u32, .u64, .i64 => {},
        else => return error.UnsupportedMarshalShape,
    }
    const facts = child.measured orelse return error.MeasuredChildMissing;
    if (facts.core_type == null) return error.MeasuredScalarCoreTypeMissing;
}

pub fn validate_linear_span(pointer: u32, length: u32, memory_size: u32) !void {
    if (pointer > memory_size) return error.PointerOutOfBounds;
    if (length > memory_size - pointer) return error.LengthOutOfBounds;
}

pub fn copy_byte_count(length: u32, stride: u32) !u32 {
    if (stride == 0) return error.InvalidCopyStride;
    const total = @as(u64, length) * @as(u64, stride);
    if (total > std.math.maxInt(u32)) return error.CopyByteCountOverflow;
    return @as(u32, @intCast(total));
}

/// Keep canonical map spans inside one synchronous operation frame. Lowering
/// must copy before the call and release only after it; lifting must construct
/// and publish the GC value before releasing the result-area span.
pub fn validate_map_operation_lifetime(
    direction: marshal.Direction,
    operations: []const MemoryOperation,
) !void {
    const expected = map_operations_for(direction);
    if (operations.len != expected.len) return error.InvalidMapOperationLifetime;
    for (operations, 0..) |operation, index| {
        if (operation != expected[index]) return error.InvalidMapOperationLifetime;
    }
}

fn operations_for(direction: marshal.Direction) []const MemoryOperation {
    return switch (direction) {
        .lower => &lower_operations,
        .lift => &lift_operations,
    };
}

fn map_operations_for(direction: marshal.Direction) []const MemoryOperation {
    return switch (direction) {
        .lower => &map_lower_operations,
        .lift => &map_lift_operations,
    };
}

const lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
};

const lift_operations = [_]MemoryOperation{
    .canonical_call,
    .validate_linear_range,
    .copy_from_linear,
    .construct_gc_value,
    .publish_gc_root,
    .cabi_realloc_free,
};

const scalar_operations = [_]MemoryOperation{
    .canonical_call,
};

const map_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
};

const map_lift_operations = [_]MemoryOperation{
    .canonical_call,
    .validate_linear_range,
    .copy_from_linear,
    .construct_gc_value,
    .publish_gc_root,
    .cabi_realloc_free,
};

const record_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .flatten_gc_fields,
    .canonical_call,
};

const record_indirect_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .flatten_gc_fields,
    .canonical_call,
    .cabi_realloc_free,
};

const record_managed_text_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
};

const record_managed_text_lower_multi_operations = [_]MemoryOperation{
    .read_gc_span,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
    .cabi_realloc_free,
};

const record_managed_scalar_list_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
};

const record_managed_scalar_list_pair_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
    .cabi_realloc_free,
};

const record_managed_text_scalar_list_pair_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
    .cabi_realloc_free,
    .cabi_realloc_free,
};

const record_managed_mixed_scalar_list_lower_operations = [_]MemoryOperation{
    .read_gc_span,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .validate_linear_range,
    .cabi_realloc_alloc,
    .copy_to_linear,
    .canonical_call,
    .cabi_realloc_free,
    .cabi_realloc_free,
};

const record_lift_operations = [_]MemoryOperation{
    .canonical_call,
    .validate_linear_range,
    .copy_from_linear,
    .construct_gc_value,
    .publish_gc_root,
};

const record_mixed_text_two_u32_lists_lift_operations = [_]MemoryOperation{
    .canonical_call,
    .validate_linear_range,
    .validate_linear_range,
    .validate_linear_range,
    .validate_linear_range,
    .copy_from_linear,
    .copy_from_linear,
    .copy_from_linear,
    .construct_gc_value,
    .publish_gc_root,
    .cabi_realloc_free,
    .cabi_realloc_free,
    .cabi_realloc_free,
};

test "marshal operation plan preserves lower and lift ordering" {
    try std.testing.expectEqual(MemoryOperation.read_gc_span, lower_operations[0]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, lower_operations[5]);
    try std.testing.expectEqual(MemoryOperation.canonical_call, lift_operations[0]);
    try std.testing.expectEqual(MemoryOperation.publish_gc_root, lift_operations[4]);
}

test "marshal operation plan admits only the measured managed-text record lower root" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
    });
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-managed-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);
    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_text_lower);
    try std.testing.expectEqual(@as(u8, 1), memory_plan.managed_text_field_count);
    try std.testing.expectEqual(ManagedTextField{ .field_index = 1, .pointer_offset = 0, .length_offset = 4 }, memory_plan.managed_text_fields[0]);
    try std.testing.expectEqual(@as(usize, 5), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[3]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[4]);
}

test "marshal operation plan orders two managed-text lower fields" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var note = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer note.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "note", .value = &note },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-managed-lower-multi@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "note", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(@as(u8, 2), memory_plan.managed_text_field_count);
    try std.testing.expectEqual(ManagedTextField{ .field_index = 1, .pointer_offset = 0, .length_offset = 4 }, memory_plan.managed_text_fields[0]);
    try std.testing.expectEqual(ManagedTextField{ .field_index = 2, .pointer_offset = 0, .length_offset = 4 }, memory_plan.managed_text_fields[1]);
    try std.testing.expectEqual(@as(usize, 8), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.read_gc_span, memory_plan.operations[0]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_alloc, memory_plan.operations[1]);
    try std.testing.expectEqual(MemoryOperation.copy_to_linear, memory_plan.operations[2]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_alloc, memory_plan.operations[3]);
    try std.testing.expectEqual(MemoryOperation.copy_to_linear, memory_plan.operations[4]);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[5]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[6]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[7]);
}

test "marshal operation plan admits measured text assets at distinct record fields" {
    var first = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer first.deinit();
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var last = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer last.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "code", .value = &code },
        .{ .name = "last", .value = &last },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-managed-lower-invalid@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "first", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "code", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "last", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan(&plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 3), memory_plan.record_field_count);
    try std.testing.expect(memory_plan.owned_operations.len != 0);

    const recursive = plan.recursive orelse return error.UnsupportedMarshalShape;
    var seen = [_]bool{ false, false, false };
    for (recursive.linear_assets) |asset| {
        if (asset.kind != .text) continue;
        try std.testing.expectEqual(@as(usize, 1), asset.path.len);
        const field_index: usize = @intCast(asset.path[0]);
        try std.testing.expect(field_index < seen.len);
        try std.testing.expect(!seen[field_index]);
        seen[field_index] = true;
    }
    try std.testing.expectEqualSlices(bool, &.{ true, false, true }, &seen);
}

test "marshal operation plan admits measured scalar direct calls" {
    var value = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.scalar",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &value, .lower, .{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.scalar, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(usize, 1), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[0]);
}

test "marshal operation plan admits measured u32 list copies" {
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:4444444444444444444444444444444444444444444444444444444444444444",
    }, &value, .lower, .{ .layout = .{ .list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 4,
        .element_stride = 4,
        .element_alignment = 4,
        .ticket_offset = 0,
        .capacity = 4,
        .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } }, .children = &.{.{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.list_elements, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 4), memory_plan.element_stride);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
}

test "marshal operation plan admits measured text list copies" {
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &text);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-text@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:2424242424242424242424242424242424242424242424242424242424242424",
    }, &value, .lower, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{ .layout = .{ .text = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } } }},
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(@as(u32, 8), memory_plan.element_stride);
    try std.testing.expect(memory_plan.operations.len >= 6);
}

test "marshal operation plan admits a list of measured scalar lists" {
    var scalar = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer scalar.deinit();
    var inner = try wit_types.AbiType.list(std.testing.allocator, &scalar);
    defer inner.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &inner);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-list@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:2626262626262626262626262626262626262626262626262626262626262626",
    }, &value, .lower, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }},
        }},
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expectEqual(CopyShape.list_list_elements, memory_plan.copy_shape);
    try std.testing.expect(memory_plan.recursive_root_list_elements);
    try std.testing.expectEqual(@as(usize, 10), memory_plan.owned_operations.len);
}

test "marshal operation plan admits a list of scalar tuples" {
    var first = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .i32);
    defer second.deinit();
    var element = try @import("wit_abi_types.zig").AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer element.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-tuple@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3737373737373737373737373737373737373737373737373737373737373737",
    }, &value, .lower, .{ .layout = .{ .list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 8,
        .element_stride = 8,
        .element_alignment = 4,
        .ticket_offset = 0,
        .capacity = 2,
        .accepted_lengths = &.{ 0, 2 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } }, .children = &.{.{
        .layout = .{ .tuple = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.list_tuple_elements, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 8), memory_plan.element_stride);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
}

test "marshal operation plan admits a list of scalar variants" {
    var payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer payload.deinit();
    var option = try wit_types.AbiType.option(std.testing.allocator, &payload);
    defer option.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &option);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-option@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
    }, &value, .lower, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .variant = .{
                .tag_offset = 0,
                .payload_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .cases = &.{
                    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
                    .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{
                        .offset = 4,
                        .byte_size = 4,
                        .alignment = 4,
                        .core_type = .i32,
                    } },
                },
            } },
            .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }},
        }},
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan(&plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expectEqual(CopyShape.list_variant_elements, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 8), memory_plan.element_stride);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
}

test "marshal operation plan admits a measured scalar map pair-list" {
    var key = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var value = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var map = try @import("wit_abi_types.zig").AbiType.map(std.testing.allocator, &key, &value);
    defer map.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-map@1.0.0",
        .world = "probe",
        .member = "api.lookup",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:5555555555555555555555555555555555555555555555555555555555555555",
    }, &map, .lower, .{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            .capacity = 4,
            .accepted_lengths = &.{ 0, 1, 4 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.map_entries, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 8), memory_plan.element_stride);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.read_gc_span, memory_plan.operations[0]);
    try std.testing.expectEqual(MemoryOperation.copy_to_linear, memory_plan.operations[3]);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[4]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[5]);
}

test "marshal value plan binds a list of measured scalar maps" {
    var key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var map = try wit_types.AbiType.map(std.testing.allocator, &key, &value);
    defer map.deinit();
    var list = try wit_types.AbiType.list(std.testing.allocator, &map);
    defer list.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-map@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:5757575757575757575757575757575757575757575757575757575757575757",
    }, &list, .lower, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .map = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 8,
                .element_stride = 8,
                .element_alignment = 4,
                .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
                .capacity = 2,
                .accepted_lengths = &.{ 0, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            },
        }},
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(marshal.NodeKind.list, plan.root.kind);
    try std.testing.expectEqual(marshal.NodeKind.map, plan.root.children[0].kind);
    try std.testing.expectEqual(@as(?u32, 8), plan.root.children[0].measured.?.map_pair_byte_size);
    try std.testing.expectEqual(@as(?u32, 8), plan.root.children[0].measured.?.element_stride);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.list_map_elements, memory_plan.copy_shape);
    try std.testing.expect(memory_plan.recursive_root_list_elements);
    try std.testing.expectEqual(MemoryOperation.read_gc_span, memory_plan.operations[0]);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[memory_plan.operations.len - 3]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[memory_plan.operations.len - 1]);
}

test "recursive result-area map plan traverses nested map assets and cleans them in reverse" {
    var outer_key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer outer_key.deinit();
    var inner_key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_key.deinit();
    var inner_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_value.deinit();
    var inner_map = try wit_types.AbiType.map(std.testing.allocator, &inner_key, &inner_value);
    defer inner_map.deinit();
    var entries = try wit_types.AbiType.map(std.testing.allocator, &outer_key, &inner_map);
    defer entries.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{.{ .name = "entries", .value = &entries }});
    defer source.deinit();

    const inner_map_node = marshal.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const outer_map_node = marshal.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 12,
            .element_stride = 12,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 8, .alignment = 4 },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            inner_map_node,
        },
    };
    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
            .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc },
        } },
        .children = &.{outer_map_node},
    };

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-nested-map@1.0.0",
        .world = "probe",
        .member = "api.receive",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:4141414141414141414141414141414141414141414141414141414141414141",
    }, &source, .lift, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
    defer deinit_memory_plan(&memory_plan);
    const expected = [_]MemoryOperation{
        .canonical_call,
        .validate_linear_range,
        .copy_from_linear,
        .validate_linear_range,
        .copy_from_linear,
        .construct_gc_value,
        .publish_gc_root,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

test "recursive root-list map plan uses every measured asset and reverse cleanup" {
    var outer_key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer outer_key.deinit();
    var inner_key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_key.deinit();
    var inner_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_value.deinit();
    var inner_map = try wit_types.AbiType.map(std.testing.allocator, &inner_key, &inner_value);
    defer inner_map.deinit();
    var entries = try wit_types.AbiType.map(std.testing.allocator, &outer_key, &inner_map);
    defer entries.deinit();
    var tail = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer tail.deinit();
    var element = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "entries", .value = &entries },
        .{ .name = "tail", .value = &tail },
    });
    defer element.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &element);
    defer source.deinit();

    const inner_map_node = marshal.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const outer_map_node = marshal.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 12,
            .element_stride = 12,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 8, .alignment = 4 },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            inner_map_node,
        },
    };
    const element_node = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "tail", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            outer_map_node,
            .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const measured = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 12,
            .element_stride = 12,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{element_node},
    };

    const descriptor: marshal.DescriptorIdentity = .{
        .package = "demo:marshal-list-record-nested-map@1.0.0",
        .world = "probe",
        .member = "api.receive",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:4242424242424242424242424242424242424242424242424242424242424242",
    };
    const lift_plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, descriptor, &source, .lift, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, lift_plan);
    var lift_memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &lift_plan);
    defer deinit_memory_plan(&lift_memory_plan);
    const expected_lift = [_]MemoryOperation{
        .canonical_call,
        .validate_linear_range,
        .copy_from_linear,
        .validate_linear_range,
        .copy_from_linear,
        .validate_linear_range,
        .copy_from_linear,
        .construct_gc_value,
        .publish_gc_root,
        .cabi_realloc_free,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqual(CopyShape.list_record_elements, lift_memory_plan.copy_shape);
    try std.testing.expectEqual(@as(usize, 3), lift_plan.recursive.?.linear_assets.len);
    try std.testing.expectEqualSlices(MemoryOperation, &expected_lift, lift_memory_plan.operations);
    try std.testing.expect(lift_memory_plan.recursive_root_list_elements);

    const lower_plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, descriptor, &source, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, lower_plan);
    var lower_memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &lower_plan);
    defer deinit_memory_plan(&lower_memory_plan);
    const expected_lower = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected_lower, lower_memory_plan.operations);
    try std.testing.expect(lower_memory_plan.recursive_root_list_elements);
}

test "recursive root-list map plan admits a scalar list map value" {
    var key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var item = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer item.deinit();
    var values = try wit_types.AbiType.list(std.testing.allocator, &item);
    defer values.deinit();
    var entries = try wit_types.AbiType.map(std.testing.allocator, &key, &values);
    defer entries.deinit();
    var element = try wit_types.AbiType.record(std.testing.allocator, &.{.{ .name = "entries", .value = &entries }});
    defer element.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &element);
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{
                .layout = .{ .record = .{
                    .byte_size = 8,
                    .alignment = 4,
                    .fields = &.{.{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
                } },
                .children = &.{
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
                            .accepted_lengths = &.{ 0, 1, 2 },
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
                                    .accepted_lengths = &.{ 0, 1, 2 },
                                    .allocation = .cabi_realloc,
                                    .free = .cabi_realloc,
                                } },
                                .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
                            },
                        },
                    },
                },
            },
        },
    };

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-record-map-list-value@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
    }, &source, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan(&plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expectEqual(CopyShape.list_record_elements, memory_plan.copy_shape);
}

test "map operation lifetime keeps lower span owned until call then frees it" {
    const operations = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
    };
    try validate_map_operation_lifetime(.lower, &operations);
}

test "map operation lifetime copies lift result before publishing and freeing" {
    const operations = [_]MemoryOperation{
        .canonical_call,
        .validate_linear_range,
        .copy_from_linear,
        .construct_gc_value,
        .publish_gc_root,
        .cabi_realloc_free,
    };
    try validate_map_operation_lifetime(.lift, &operations);
}

test "map operation lifetime rejects free before lower canonical call" {
    const operations = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .cabi_realloc_free,
        .canonical_call,
    };
    try std.testing.expectError(error.InvalidMapOperationLifetime, validate_map_operation_lifetime(.lower, &operations));
}

test "map operation lifetime rejects lift publish before result copy" {
    const operations = [_]MemoryOperation{
        .canonical_call,
        .validate_linear_range,
        .publish_gc_root,
        .copy_from_linear,
        .construct_gc_value,
        .cabi_realloc_free,
    };
    try std.testing.expectError(error.InvalidMapOperationLifetime, validate_map_operation_lifetime(.lift, &operations));
}

test "map operation lifetime rejects an async escape marker" {
    const operations = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .publish_gc_root,
        .cabi_realloc_free,
    };
    try std.testing.expectError(error.InvalidMapOperationLifetime, validate_map_operation_lifetime(.lower, &operations));
}

test "marshal operation plan admits a bounded u32 list record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-u32-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expect(memory_plan.record_managed_scalar_list_lower);
    try std.testing.expectEqual(ScalarListElementKind.u32, memory_plan.managed_scalar_list_field.?.element_kind);
    try std.testing.expectEqual(@as(u32, 4), memory_plan.managed_scalar_list_field.?.element_stride);
    try std.testing.expectEqual(@as(u32, 3), memory_plan.managed_scalar_list_field.?.capacity);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
}

test "marshal operation plan admits a bounded two u32 list record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var first_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer first_element.deinit();
    var first = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &first_element);
    defer first.deinit();
    var second_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer second_element.deinit();
    var second = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &second_element);
    defer second.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-two-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:two-u32-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "first", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "second", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expect(memory_plan.record_managed_scalar_list_pair_lower);
    const pair = memory_plan.managed_scalar_list_pair_lower orelse unreachable;
    try std.testing.expectEqual(@as(u32, 1), pair.first.field_index);
    try std.testing.expectEqual(@as(u32, 2), pair.second.field_index);
    try std.testing.expectEqual(ScalarListElementKind.u32, pair.first.element_kind);
    try std.testing.expectEqual(ScalarListElementKind.u32, pair.second.element_kind);
    try std.testing.expectEqual(@as(u32, 3), pair.first.capacity);
    try std.testing.expectEqual(@as(u32, 2), pair.second.capacity);
    try std.testing.expectEqual(@as(usize, 10), memory_plan.operations.len);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

test "marshal operation plan admits a bounded byte-list record through the shared route" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-byte-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_scalar_list_lower);
    try std.testing.expectEqual(ScalarListElementKind.byte, memory_plan.managed_scalar_list_field.?.element_kind);
    try std.testing.expectEqual(@as(u32, 1), memory_plan.managed_scalar_list_field.?.element_stride);
    try std.testing.expectEqual(@as(u32, 4), memory_plan.managed_scalar_list_field.?.capacity);
    try std.testing.expectEqual(@as(usize, 6), memory_plan.operations.len);
}

test "marshal operation plan admits a bounded mixed text and byte-list record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-scalar-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-scalar-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_mixed_scalar_list_lower);
    const mixed = memory_plan.managed_mixed_scalar_list_lower orelse unreachable;
    try std.testing.expectEqual(@as(u32, 1), mixed.text.field_index);
    try std.testing.expectEqual(@as(u32, 2), mixed.scalar_list.field_index);
    try std.testing.expectEqual(ScalarListElementKind.byte, mixed.scalar_list.element_kind);
    try std.testing.expectEqual(@as(u32, 1), mixed.scalar_list.element_stride);
    try std.testing.expectEqual(@as(u32, 4), mixed.scalar_list.capacity);
    try std.testing.expectEqual(@as(usize, 10), memory_plan.operations.len);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

test "marshal operation plan admits exact mixed text byte/u32 lists and rejects capacity drift" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var byte_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer byte_element.deinit();
    var bytes = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &byte_element);
    defer bytes.deinit();
    var value_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value_element.deinit();
    var values = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &value_element);
    defer values.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "bytes", .value = &bytes },
        .{ .name = "values", .value = &values },
    });
    defer value.deinit();

    var plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-text-byte-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-text-byte-u32-lists-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 28,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "bytes", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "values", .offset = 20, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_text_byte_u32_list_lower);
    const mixed = memory_plan.managed_text_byte_u32_list_lower orelse unreachable;
    try std.testing.expectEqual(ScalarListElementKind.byte, mixed.bytes.element_kind);
    try std.testing.expectEqual(ScalarListElementKind.u32, mixed.values.element_kind);
    try std.testing.expectEqual(@as(u32, 4), mixed.bytes.capacity);
    try std.testing.expectEqual(@as(u32, 3), mixed.values.capacity);
    try std.testing.expectEqual(@as(usize, 13), memory_plan.operations.len);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);

    plan.root.children[2].measured.?.capacity = 5;
    plan.root.children[3].measured.?.capacity = 4;
    try std.testing.expectError(error.UnsupportedMarshalShape, build_sync_memory_plan(&plan));
}

test "marshal operation plan admits a bounded mixed text and u32-list record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-text-u32-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-text-u32-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{
                .layout = .{ .list = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = 4,
                    .element_stride = 4,
                    .element_alignment = 4,
                    .ticket_offset = 0,
                    .capacity = 3,
                    .accepted_lengths = &.{ 0, 1, 2, 3 },
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = &.{.{ .layout = .{ .scalar = .{
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .core_type = .i32,
                } } }},
            },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_mixed_scalar_list_lower);
    const mixed = memory_plan.managed_mixed_scalar_list_lower orelse unreachable;
    try std.testing.expectEqual(@as(u32, 1), mixed.text.field_index);
    try std.testing.expectEqual(@as(u32, 2), mixed.scalar_list.field_index);
    try std.testing.expectEqual(ScalarListElementKind.u32, mixed.scalar_list.element_kind);
    try std.testing.expectEqual(@as(u32, 4), mixed.scalar_list.element_byte_size);
    try std.testing.expectEqual(@as(u32, 4), mixed.scalar_list.element_alignment);
    try std.testing.expectEqual(@as(u32, 4), mixed.scalar_list.element_stride);
    try std.testing.expectEqual(@as(u32, 3), mixed.scalar_list.capacity);
    try std.testing.expectEqual(@as(usize, 10), memory_plan.operations.len);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

test "marshal operation plan admits a bounded mixed text and two u32-list record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var first_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer first_element.deinit();
    var first = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &first_element);
    defer first.deinit();
    var second_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer second_element.deinit();
    var second = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &second_element);
    defer second.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-text-two-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-text-two-u32-lists-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 28,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "first", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "second", .offset = 20, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expect(memory_plan.record_managed_text_scalar_list_pair_lower);
    const mixed = memory_plan.managed_text_scalar_list_pair_lower orelse unreachable;
    try std.testing.expectEqual(@as(u32, 1), mixed.text.field_index);
    try std.testing.expectEqual(@as(u32, 2), mixed.first.field_index);
    try std.testing.expectEqual(@as(u32, 3), mixed.second.field_index);
    try std.testing.expectEqual(@as(u32, 3), mixed.first.capacity);
    try std.testing.expectEqual(@as(u32, 2), mixed.second.capacity);
    try std.testing.expectEqual(@as(usize, 13), memory_plan.operations.len);
    const expected = [_]MemoryOperation{
        .read_gc_span,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .validate_linear_range,
        .cabi_realloc_alloc,
        .copy_to_linear,
        .canonical_call,
        .cabi_realloc_free,
        .cabi_realloc_free,
        .cabi_realloc_free,
    };
    try std.testing.expectEqualSlices(MemoryOperation, &expected, memory_plan.operations);
}

test "marshal operation plan admits measured scalar record lift" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "count", .value = &count },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:5555555555555555555555555555555555555555555555555555555555555555",
    }, &value, .lift, .{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "count", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expectEqual(@as(u32, 2), memory_plan.record_field_count);
    try std.testing.expectEqual(@as(usize, 5), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[0]);
    try std.testing.expectEqual(MemoryOperation.publish_gc_root, memory_plan.operations[4]);
}

test "marshal operation plan admits measured nested scalar record lift" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u64);
    defer count.deinit();
    var header = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "count", .value = &count },
    });
    defer header.deinit();
    var status = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .i64);
    defer status.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "header", .value = &header },
        .{ .name = "status", .value = &status },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-nested@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:7777777777777777777777777777777777777777777777777777777777777777",
    }, &value, .lift, .{
        .layout = .{ .record = .{
            .byte_size = 32,
            .alignment = 8,
            .fields = &.{
                .{ .name = "header", .offset = 0, .byte_size = 16, .alignment = 8, .indirect = null },
                .{ .name = "status", .offset = 16, .byte_size = 8, .alignment = 8, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .record = .{
                .byte_size = 16,
                .alignment = 8,
                .fields = &.{
                    .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                    .{ .name = "count", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = null },
                },
            } }, .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            } },
            .{ .layout = .{ .scalar = .{ .offset = 16, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expectEqual(marshal.Direction.lift, memory_plan.direction);
    try std.testing.expectEqual(@as(u32, 2), memory_plan.record_field_count);
    try std.testing.expectEqual(@as(usize, 5), memory_plan.operations.len);
}

test "marshal operation plan admits measured scalar record lower" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "count", .value = &count },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:6666666666666666666666666666666666666666666666666666666666666666",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "count", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const memory_plan = try build_sync_memory_plan(&plan);
    try std.testing.expectEqual(CopyShape.record_fields, memory_plan.copy_shape);
    try std.testing.expectEqual(marshal.Direction.lower, memory_plan.direction);
    try std.testing.expectEqual(@as(u32, 2), memory_plan.record_field_count);
    try std.testing.expectEqual(@as(usize, 3), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.read_gc_span, memory_plan.operations[0]);
    try std.testing.expectEqual(MemoryOperation.flatten_gc_fields, memory_plan.operations[1]);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[2]);
}

test "marshal operation plan admits multiple direct tuple list children" {
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var byte = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var first = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &byte);
    defer first.deinit();
    var value = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var second = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &value);
    defer second.deinit();
    var tuple = try @import("wit_abi_types.zig").AbiType.tuple(std.testing.allocator, &.{ &count, &first, &second });
    defer tuple.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-two-lists@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:7777777777777777777777777777777777777777777777777777777777777777",
    }, &tuple, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 4, .byte_size = 8, .alignment = 4 },
                .{ .offset = 12, .byte_size = 8, .alignment = 4 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expectEqual(@as(usize, 2), memory_plan.tuple_linear_lists.len);
    try std.testing.expectEqual(@as(u32, 1), memory_plan.tuple_linear_lists[0].field_index);
    try std.testing.expectEqual(@as(u32, 2), memory_plan.tuple_linear_lists[1].field_index);
    try std.testing.expectEqual(@as(usize, 11), memory_plan.operations.len);
    try std.testing.expectEqual(MemoryOperation.canonical_call, memory_plan.operations[8]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[9]);
    try std.testing.expectEqual(MemoryOperation.cabi_realloc_free, memory_plan.operations[10]);
}

const AggregateTransitionKind = enum { scalar, text, list, map, record, tuple };
const AggregateTransitionMapKey = enum { scalar, text };

const AggregateTransitionMeasurement = struct {
    node: marshal.MeasuredNode,
    byte_size: u32,
    alignment: u32,
};

pub const AggregateTransitionTestSupport = struct {
    pub const Kind = AggregateTransitionKind;
    pub const MapKey = AggregateTransitionMapKey;
    pub const Measurement = AggregateTransitionMeasurement;

    pub fn build_type(
        allocator: std.mem.Allocator,
        parent_kind: Kind,
        child_kind: Kind,
        key_kind: MapKey,
    ) !wit_types.AbiType {
        return build_aggregate_transition_type(allocator, parent_kind, child_kind, key_kind);
    }

    pub fn build_value_type(
        allocator: std.mem.Allocator,
        kind: Kind,
        key_kind: MapKey,
    ) !wit_types.AbiType {
        return build_aggregate_transition_value_type(allocator, kind, key_kind);
    }

    pub fn build_measurement(
        allocator: std.mem.Allocator,
        parent_kind: Kind,
        child_kind: Kind,
        key_kind: MapKey,
        direction: marshal.Direction,
    ) !Measurement {
        return build_aggregate_transition_measurement(allocator, parent_kind, child_kind, key_kind, direction);
    }

    pub fn build_value_measurement(
        allocator: std.mem.Allocator,
        kind: Kind,
        key_kind: MapKey,
    ) !Measurement {
        return build_aggregate_transition_value_measurement(allocator, kind, key_kind);
    }
};

pub const IndirectAggregateTestSupport = struct {
    pub fn build_padded_map_value_plan(
        allocator: std.mem.Allocator,
        direction: marshal.Direction,
    ) !marshal.SyncValuePlan {
        return build_root_list_indirect_map_value_plan(allocator, direction, false);
    }

    pub fn build_padded_map_sibling_indirect_plan(
        allocator: std.mem.Allocator,
        direction: marshal.Direction,
    ) !marshal.SyncValuePlan {
        return build_root_list_indirect_map_value_plan(allocator, direction, true);
    }

    pub fn build_result_area_map_indirect_value_plan(
        allocator: std.mem.Allocator,
        direction: marshal.Direction,
    ) !marshal.SyncValuePlan {
        return build_root_result_area_indirect_map_value_plan(allocator, direction);
    }

    pub fn build_padded_tuple_indirect_scalar_plan(
        allocator: std.mem.Allocator,
        direction: marshal.Direction,
    ) !marshal.SyncValuePlan {
        return build_root_list_tuple_indirect_scalar_plan(allocator, direction);
    }
};

test "component marshal plan admits every measured aggregate parent-child transition" {
    const parents = [_]AggregateTransitionKind{ .record, .tuple, .list, .map };
    const children = [_]AggregateTransitionKind{ .scalar, .text, .list, .map, .record, .tuple };
    const directions = [_]marshal.Direction{ .lower, .lift };

    for (parents) |parent_kind| {
        const key_count: usize = if (parent_kind == .map) 2 else 1;
        for (0..key_count) |key_index| {
            const key_kind: AggregateTransitionMapKey = if (key_index == 0) .scalar else .text;
            for (children) |child_kind| {
                for (directions) |direction| {
                    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
                    defer arena.deinit();
                    const fixture_allocator = arena.allocator();
                    var source = try build_root_list_transition_type(
                        fixture_allocator,
                        parent_kind,
                        child_kind,
                        key_kind,
                    );
                    defer source.deinit();
                    const measured = try build_root_list_transition_measurement(
                        fixture_allocator,
                        parent_kind,
                        child_kind,
                        key_kind,
                    );

                    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
                        .package = "demo:aggregate-transition@1.0.0",
                        .world = "probe",
                        .member = "api.transition",
                        .revision = "wit-resolver-v1",
                        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
                    }, &source, direction, measured);
                    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

                    var memory_plan = build_sync_memory_plan_with_allocator(std.testing.allocator, &plan) catch |err| {
                        std.debug.print(
                            "first rejected transition {s}->{s}, key={s}, direction={s}: {s}\n",
                            .{
                                @tagName(parent_kind),
                                @tagName(child_kind),
                                @tagName(key_kind),
                                @tagName(direction),
                                @errorName(err),
                            },
                        );
                        return err;
                    };
                    defer deinit_memory_plan(&memory_plan);
                    try std.testing.expectEqual(direction, memory_plan.direction);
                }
            }
        }
    }
}

test "component marshal recursive transition paths keep same-shaped siblings distinct" {
    for ([_]marshal.Direction{ .lower, .lift }) |direction| {
        var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
        defer arena.deinit();
        const fixture_allocator = arena.allocator();
        var left = try build_aggregate_transition_value_type(fixture_allocator, .list, .scalar);
        defer left.deinit();
        var right = try build_aggregate_transition_value_type(fixture_allocator, .list, .scalar);
        defer right.deinit();
        var element = try wit_types.AbiType.record(fixture_allocator, &.{
            .{ .name = "left", .value = &left },
            .{ .name = "right", .value = &right },
        });
        defer element.deinit();

        const left_measurement = try build_aggregate_transition_value_measurement(fixture_allocator, .list, .scalar);
        const right_measurement = try build_aggregate_transition_value_measurement(fixture_allocator, .list, .scalar);
        const children = try fixture_allocator.alloc(marshal.MeasuredNode, 2);
        children[0] = left_measurement.node;
        children[1] = right_measurement.node;
        const fields = try fixture_allocator.alloc(wit_layout.FieldMeasurement, 2);
        fields[0] = .{ .name = "left", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null };
        fields[1] = .{ .name = "right", .offset = 8, .byte_size = 8, .alignment = 4, .indirect = null };
        const element_measurement = marshal.MeasuredNode{
            .layout = .{ .record = .{
                .byte_size = 16,
                .alignment = 4,
                .fields = fields,
                .indirect = null,
            } },
            .children = children,
        };
        var source = try wit_types.AbiType.list(fixture_allocator, &element);
        defer source.deinit();
        const root_children = try fixture_allocator.alloc(marshal.MeasuredNode, 1);
        root_children[0] = element_measurement;
        const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
            .package = "demo:aggregate-transition-siblings@1.0.0",
            .world = "probe",
            .member = "api.transition",
            .revision = "wit-resolver-v1",
            .schema_hash = "sha256:cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd",
        }, &source, direction, .{
            .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 16,
                .element_stride = 16,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = root_children,
        });
        defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

        var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
        defer deinit_memory_plan(&memory_plan);
        try std.testing.expect(memory_plan.recursive_aggregate);
        var seen = [_]bool{ false, false };
        for (plan.recursive.?.linear_assets) |asset| {
            if (asset.kind != .list or asset.path.len == 0) continue;
            try std.testing.expectEqual(@as(usize, 2), asset.path.len);
            try std.testing.expectEqual(@as(usize, 0), asset.path[0]);
            try std.testing.expect(asset.path[1] < seen.len);
            const sibling_index: usize = @intCast(asset.path[1]);
            try std.testing.expect(!seen[sibling_index]);
            seen[sibling_index] = true;
        }
        try std.testing.expectEqualSlices(bool, &.{ true, true }, &seen);
    }
}

fn build_root_list_transition_type(
    allocator: std.mem.Allocator,
    parent_kind: AggregateTransitionTestSupport.Kind,
    child_kind: AggregateTransitionTestSupport.Kind,
    key_kind: AggregateTransitionTestSupport.MapKey,
) !wit_types.AbiType {
    const support = AggregateTransitionTestSupport;
    var parent = try support.build_type(allocator, parent_kind, child_kind, key_kind);
    defer parent.deinit();
    var element = try wit_types.AbiType.record(allocator, &.{.{ .name = "value", .value = &parent }});
    defer element.deinit();
    return wit_types.AbiType.list(allocator, &element);
}

fn build_root_list_transition_measurement(
    allocator: std.mem.Allocator,
    parent_kind: AggregateTransitionTestSupport.Kind,
    child_kind: AggregateTransitionTestSupport.Kind,
    key_kind: AggregateTransitionTestSupport.MapKey,
) !marshal.MeasuredNode {
    const support = AggregateTransitionTestSupport;
    const parent = try support.build_measurement(allocator, parent_kind, child_kind, key_kind, .lower);
    const element_children = try allocator.alloc(marshal.MeasuredNode, 1);
    element_children[0] = parent.node;
    const element_fields = try allocator.alloc(wit_layout.FieldMeasurement, 1);
    element_fields[0] = .{
        .name = "value",
        .offset = 0,
        .byte_size = parent.byte_size,
        .alignment = parent.alignment,
        .indirect = null,
    };
    const element = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = parent.byte_size,
            .alignment = parent.alignment,
            .fields = element_fields,
        } },
        .children = element_children,
    };
    const root_children = try allocator.alloc(marshal.MeasuredNode, 1);
    root_children[0] = element;
    return .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = parent.byte_size,
            .element_stride = align_transition_size(parent.byte_size, parent.alignment),
            .element_alignment = parent.alignment,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = root_children,
    };
}

fn build_aggregate_transition_type(
    allocator: std.mem.Allocator,
    parent_kind: AggregateTransitionKind,
    child_kind: AggregateTransitionKind,
    key_kind: AggregateTransitionMapKey,
) !wit_types.AbiType {
    var child_type = try build_aggregate_transition_value_type(allocator, child_kind, key_kind);
    defer child_type.deinit();
    return switch (parent_kind) {
        .record => wit_types.AbiType.record(allocator, &.{.{ .name = "value", .value = &child_type }}),
        .tuple => wit_types.AbiType.tuple(allocator, &.{&child_type}),
        .list => wit_types.AbiType.list(allocator, &child_type),
        .map => blk: {
            var key_type = build_aggregate_transition_key_type(allocator, key_kind);
            defer key_type.deinit();
            break :blk try wit_types.AbiType.map(allocator, &key_type, &child_type);
        },
        else => error.UnsupportedMarshalShape,
    };
}

fn build_aggregate_transition_value_type(
    allocator: std.mem.Allocator,
    kind: AggregateTransitionKind,
    key_kind: AggregateTransitionMapKey,
) !wit_types.AbiType {
    return switch (kind) {
        .scalar => wit_types.AbiType.scalar(allocator, .u32),
        .text => wit_types.AbiType.text(allocator),
        .list => blk: {
            var scalar = wit_types.AbiType.scalar(allocator, .u32);
            defer scalar.deinit();
            break :blk try wit_types.AbiType.list(allocator, &scalar);
        },
        .map => blk: {
            var key = build_aggregate_transition_key_type(allocator, key_kind);
            defer key.deinit();
            var scalar = wit_types.AbiType.scalar(allocator, .u32);
            defer scalar.deinit();
            break :blk try wit_types.AbiType.map(allocator, &key, &scalar);
        },
        .record => blk: {
            var scalar = wit_types.AbiType.scalar(allocator, .u32);
            defer scalar.deinit();
            break :blk try wit_types.AbiType.record(allocator, &.{.{ .name = "field", .value = &scalar }});
        },
        .tuple => blk: {
            var scalar = wit_types.AbiType.scalar(allocator, .u32);
            defer scalar.deinit();
            break :blk try wit_types.AbiType.tuple(allocator, &.{&scalar});
        },
    };
}

fn build_aggregate_transition_key_type(
    allocator: std.mem.Allocator,
    kind: AggregateTransitionMapKey,
) wit_types.AbiType {
    return switch (kind) {
        .scalar => wit_types.AbiType.scalar(allocator, .u32),
        .text => wit_types.AbiType.text(allocator),
    };
}

fn build_aggregate_transition_measurement(
    allocator: std.mem.Allocator,
    parent_kind: AggregateTransitionKind,
    child_kind: AggregateTransitionKind,
    key_kind: AggregateTransitionMapKey,
    direction: marshal.Direction,
) !AggregateTransitionMeasurement {
    switch (parent_kind) {
        .record, .tuple => {
            const child = try build_aggregate_transition_value_measurement(allocator, child_kind, key_kind);
            const children = try allocator.alloc(marshal.MeasuredNode, 1);
            children[0] = child.node;
            const root_indirect: ?wit_layout.IndirectMeasurement = if (direction == .lift and
                (child_kind == .text or child_kind == .list or child_kind == .map))
                .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc }
            else
                null;
            if (parent_kind == .record) {
                const fields = try allocator.alloc(wit_layout.FieldMeasurement, 1);
                fields[0] = .{
                    .name = "value",
                    .offset = 0,
                    .byte_size = child.byte_size,
                    .alignment = child.alignment,
                    .indirect = null,
                };
                return .{
                    .node = .{
                        .layout = .{ .record = .{
                            .byte_size = child.byte_size,
                            .alignment = child.alignment,
                            .fields = fields,
                            .indirect = root_indirect,
                        } },
                        .children = children,
                    },
                    .byte_size = child.byte_size,
                    .alignment = child.alignment,
                };
            }
            const fields = try allocator.alloc(wit_layout.TupleFieldMeasurement, 1);
            fields[0] = .{
                .offset = 0,
                .byte_size = child.byte_size,
                .alignment = child.alignment,
            };
            return .{
                .node = .{
                    .layout = .{ .tuple = .{
                        .byte_size = child.byte_size,
                        .alignment = child.alignment,
                        .fields = fields,
                        .indirect = root_indirect,
                    } },
                    .children = children,
                },
                .byte_size = child.byte_size,
                .alignment = child.alignment,
            };
        },
        .list => {
            const element = try build_aggregate_transition_value_measurement(allocator, child_kind, key_kind);
            const children = try allocator.alloc(marshal.MeasuredNode, 1);
            children[0] = element.node;
            const stride = align_transition_size(element.byte_size, element.alignment);
            return .{
                .node = .{
                    .layout = .{ .list = .{
                        .pointer_offset = 0,
                        .length_offset = 4,
                        .element_byte_size = element.byte_size,
                        .element_stride = stride,
                        .element_alignment = element.alignment,
                        .ticket_offset = 0,
                        .capacity = 2,
                        .accepted_lengths = &.{ 0, 1, 2 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    } },
                    .children = children,
                },
                .byte_size = 8,
                .alignment = 4,
            };
        },
        .map => {
            const key = try build_aggregate_transition_value_measurement(
                allocator,
                if (key_kind == .scalar) .scalar else .text,
                key_kind,
            );
            const value = try build_aggregate_transition_value_measurement(allocator, child_kind, key_kind);
            const pair_alignment = @max(key.alignment, value.alignment);
            const value_offset = align_transition_size(key.byte_size, value.alignment);
            const pair_size = align_transition_size(value_offset + value.byte_size, pair_alignment);
            const children = try allocator.alloc(marshal.MeasuredNode, 2);
            children[0] = key.node;
            children[1] = value.node;
            return .{
                .node = .{
                    .layout = .{ .map = .{
                        .pointer_offset = 0,
                        .length_offset = 4,
                        .element_byte_size = pair_size,
                        .element_stride = pair_size,
                        .element_alignment = pair_alignment,
                        .key = .{ .offset = 0, .byte_size = key.byte_size, .alignment = key.alignment },
                        .value = .{ .offset = value_offset, .byte_size = value.byte_size, .alignment = value.alignment },
                        .capacity = 2,
                        .accepted_lengths = &.{ 0, 1, 2 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    } },
                    .children = children,
                },
                .byte_size = 8,
                .alignment = 4,
            };
        },
        else => return error.UnsupportedMarshalShape,
    }
}

fn build_aggregate_transition_value_measurement(
    allocator: std.mem.Allocator,
    kind: AggregateTransitionKind,
    key_kind: AggregateTransitionMapKey,
) !AggregateTransitionMeasurement {
    switch (kind) {
        .scalar => return .{
            .node = .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .byte_size = 4,
            .alignment = 4,
        },
        .text => return .{
            .node = .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .byte_size = 8,
            .alignment = 4,
        },
        .list => {
            const scalar = try build_aggregate_transition_value_measurement(allocator, .scalar, key_kind);
            const children = try allocator.alloc(marshal.MeasuredNode, 1);
            children[0] = scalar.node;
            return .{
                .node = .{
                    .layout = .{ .list = .{
                        .pointer_offset = 0,
                        .length_offset = 4,
                        .element_byte_size = scalar.byte_size,
                        .element_stride = scalar.byte_size,
                        .element_alignment = scalar.alignment,
                        .ticket_offset = 0,
                        .capacity = 2,
                        .accepted_lengths = &.{ 0, 1, 2 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    } },
                    .children = children,
                },
                .byte_size = 8,
                .alignment = 4,
            };
        },
        .map => {
            const key = try build_aggregate_transition_value_measurement(
                allocator,
                if (key_kind == .scalar) .scalar else .text,
                key_kind,
            );
            const scalar = try build_aggregate_transition_value_measurement(allocator, .scalar, key_kind);
            const pair_alignment = @max(key.alignment, scalar.alignment);
            const value_offset = align_transition_size(key.byte_size, scalar.alignment);
            const pair_size = align_transition_size(value_offset + scalar.byte_size, pair_alignment);
            const children = try allocator.alloc(marshal.MeasuredNode, 2);
            children[0] = key.node;
            children[1] = scalar.node;
            return .{
                .node = .{
                    .layout = .{ .map = .{
                        .pointer_offset = 0,
                        .length_offset = 4,
                        .element_byte_size = pair_size,
                        .element_stride = pair_size,
                        .element_alignment = pair_alignment,
                        .key = .{ .offset = 0, .byte_size = key.byte_size, .alignment = key.alignment },
                        .value = .{ .offset = value_offset, .byte_size = scalar.byte_size, .alignment = scalar.alignment },
                        .capacity = 2,
                        .accepted_lengths = &.{ 0, 1, 2 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    } },
                    .children = children,
                },
                .byte_size = 8,
                .alignment = 4,
            };
        },
        .record, .tuple => {
            const scalar = try build_aggregate_transition_value_measurement(allocator, .scalar, key_kind);
            const children = try allocator.alloc(marshal.MeasuredNode, 1);
            children[0] = scalar.node;
            if (kind == .record) {
                const fields = try allocator.alloc(wit_layout.FieldMeasurement, 1);
                fields[0] = .{
                    .name = "field",
                    .offset = 0,
                    .byte_size = scalar.byte_size,
                    .alignment = scalar.alignment,
                    .indirect = null,
                };
                return .{
                    .node = .{
                        .layout = .{ .record = .{
                            .byte_size = scalar.byte_size,
                            .alignment = scalar.alignment,
                            .fields = fields,
                        } },
                        .children = children,
                    },
                    .byte_size = scalar.byte_size,
                    .alignment = scalar.alignment,
                };
            }
            const fields = try allocator.alloc(wit_layout.TupleFieldMeasurement, 1);
            fields[0] = .{
                .offset = 0,
                .byte_size = scalar.byte_size,
                .alignment = scalar.alignment,
            };
            return .{
                .node = .{
                    .layout = .{ .tuple = .{
                        .byte_size = scalar.byte_size,
                        .alignment = scalar.alignment,
                        .fields = fields,
                    } },
                    .children = children,
                },
                .byte_size = scalar.byte_size,
                .alignment = scalar.alignment,
            };
        },
    }
}

fn align_transition_size(value: u32, alignment: u32) u32 {
    const remainder = value % alignment;
    return if (remainder == 0) value else value + alignment - remainder;
}

fn build_root_list_indirect_map_value_plan(
    allocator: std.mem.Allocator,
    direction: marshal.Direction,
    indirect_key: bool,
) !marshal.SyncValuePlan {
    var key = wit_types.AbiType.scalar(allocator, .u32);
    defer key.deinit();
    var value = wit_types.AbiType.scalar(allocator, .u64);
    defer value.deinit();
    var map = try wit_types.AbiType.map(allocator, &key, &value);
    defer map.deinit();
    var source = try wit_types.AbiType.list(allocator, &map);
    defer source.deinit();

    const pointer_slot = wit_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    return try marshal.build_sync_value_plan_with_layout(allocator, .{
        .package = "demo:marshal-map-indirect-value@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
    }, &source, direction, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .map = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 16,
                .element_stride = 24,
                .element_alignment = 8,
                .key = .{
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .indirect = if (indirect_key) pointer_slot else null,
                },
                .value = .{
                    .offset = 8,
                    .byte_size = 8,
                    .alignment = 8,
                    .indirect = pointer_slot,
                },
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .core_type = .i32,
                } } },
                .{ .layout = .{ .scalar = .{
                    .offset = 8,
                    .byte_size = 8,
                    .alignment = 8,
                    .core_type = .i64,
                } } },
            },
        }},
    });
}

fn build_root_list_tuple_indirect_scalar_plan(
    allocator: std.mem.Allocator,
    direction: marshal.Direction,
) !marshal.SyncValuePlan {
    var first = wit_types.AbiType.scalar(allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(allocator, .u64);
    defer second.deinit();
    var element = try wit_types.AbiType.tuple(allocator, &.{ &first, &second });
    defer element.deinit();
    var source = try wit_types.AbiType.list(allocator, &element);
    defer source.deinit();

    const pointer_slot = wit_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    return marshal.build_sync_value_plan_with_layout(allocator, .{
        .package = "demo:marshal-root-list-tuple-indirect-u64@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:dededededededededededededededededededededededededededededededede",
    }, &source, direction, .{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 16,
            .element_stride = 24,
            .element_alignment = 8,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .tuple = .{
                .byte_size = 16,
                .alignment = 8,
                .fields = &.{
                    .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                    .{ .offset = 8, .byte_size = 8, .alignment = 8, .indirect = pointer_slot },
                },
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            },
        }},
    });
}

fn build_root_result_area_indirect_map_value_plan(
    allocator: std.mem.Allocator,
    direction: marshal.Direction,
) !marshal.SyncValuePlan {
    var key = wit_types.AbiType.scalar(allocator, .u32);
    defer key.deinit();
    var value = wit_types.AbiType.scalar(allocator, .u64);
    defer value.deinit();
    var entries = try wit_types.AbiType.map(allocator, &key, &value);
    defer entries.deinit();
    var source = try wit_types.AbiType.record(allocator, &.{.{ .name = "entries", .value = &entries }});
    defer source.deinit();

    const pointer_slot = wit_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
            .indirect = pointer_slot,
        } },
        .children = &.{.{
            .layout = .{ .map = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 16,
                .element_stride = 24,
                .element_alignment = 8,
                .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .value = .{ .offset = 8, .byte_size = 8, .alignment = 8, .indirect = pointer_slot },
                .capacity = 2,
                .accepted_lengths = &.{ 0, 1, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            },
        }},
    };
    return marshal.build_sync_value_plan_with_layout(allocator, .{
        .package = "demo:marshal-result-area-map-indirect-value@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd",
    }, &source, direction, measured);
}

test "marshal operation plan traverses an indirect scalar map value at padded pair offset" {
    inline for (.{ marshal.Direction.lower, marshal.Direction.lift }) |direction| {
        const plan = try build_root_list_indirect_map_value_plan(std.testing.allocator, direction, false);
        defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

        var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
        defer deinit_memory_plan(&memory_plan);

        try std.testing.expectEqual(CopyShape.list_map_elements, memory_plan.copy_shape);
        try std.testing.expect(memory_plan.recursive_aggregate);
        try std.testing.expectEqual(@as(u32, 8), memory_plan.element_stride);
        try std.testing.expectEqual(@as(?u32, 24), plan.root.children[0].measured.?.element_stride);
        try std.testing.expectEqual(@as(usize, 3), plan.recursive.?.linear_assets.len);
        try std.testing.expectEqual(value_plan.LinearAssetKind.indirect, plan.recursive.?.linear_assets[1].kind);
        try std.testing.expectEqualSlices(u32, &.{ 0, 1 }, plan.recursive.?.linear_assets[1].path);
    }
}

test "marshal operation plan traverses two sibling indirect scalar map pair fields" {
    inline for (.{ marshal.Direction.lower, marshal.Direction.lift }) |direction| {
        const plan = try build_root_list_indirect_map_value_plan(std.testing.allocator, direction, true);
        defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

        var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
        defer deinit_memory_plan(&memory_plan);

        try std.testing.expect(memory_plan.recursive_aggregate);
        try std.testing.expect(plan.root.children[0].children[0].measured.?.slot_indirect != null);
        try std.testing.expect(plan.root.children[0].children[1].measured.?.slot_indirect != null);
        try std.testing.expect(recursive_aggregate_has_indirect_asset(&plan.recursive.?, &.{ 0, 0 }));
        try std.testing.expect(recursive_aggregate_has_indirect_asset(&plan.recursive.?, &.{ 0, 1 }));
    }
}

test "result-area map plan traverses an indirect scalar value at padded pair offset" {
    const plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expect(plan.root.measured.?.indirect != null);
    try std.testing.expect(plan.root.children[0].children[1].measured.?.slot_indirect != null);
    try std.testing.expect(recursive_aggregate_has_indirect_asset(&plan.recursive.?, &.{ 0, 1 }));

    var memory_plan = try build_sync_memory_plan_with_allocator(std.testing.allocator, &plan);
    defer deinit_memory_plan(&memory_plan);
    try std.testing.expect(memory_plan.record_root_result_area_lift);
}

test "result-area map plan rejects an indirect scalar with a non-pointer core word" {
    var plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var child_facts = plan.root.children[0].children[1].measured.?;
    var indirect = child_facts.slot_indirect.?;
    indirect.core_words = &.{.i64};
    child_facts.slot_indirect = indirect;
    plan.root.children[0].children[1].measured = child_facts;

    try std.testing.expectError(
        error.UnsupportedMarshalShape,
        build_sync_memory_plan_with_allocator(std.testing.allocator, &plan),
    );
}

test "result-area map plan rejects missing indirect allocation or free actions" {
    inline for (.{ true, false }) |allocation_missing| {
        var plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
        defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

        var child_facts = plan.root.children[0].children[1].measured.?;
        var indirect = child_facts.slot_indirect.?;
        if (allocation_missing) {
            indirect.allocation = .none;
        } else {
            indirect.free = .none;
        }
        child_facts.slot_indirect = indirect;
        plan.root.children[0].children[1].measured = child_facts;

        try std.testing.expectError(
            error.UnsupportedMarshalShape,
            build_sync_memory_plan_with_allocator(std.testing.allocator, &plan),
        );
    }
}

test "result-area map plan rejects a non-pointer root result-area word" {
    var plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var root_facts = plan.root.measured.?;
    var indirect = root_facts.indirect.?;
    indirect.core_words = &.{.i64};
    root_facts.indirect = indirect;
    plan.root.measured = root_facts;

    try std.testing.expectError(
        error.UnsupportedMarshalShape,
        build_sync_memory_plan_with_allocator(std.testing.allocator, &plan),
    );
}

test "result-area map plan rejects incomplete and out-of-range pointer length offsets" {
    inline for (.{ true, false }) |invalid_pointer| {
        var plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
        defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

        var map_facts = plan.root.children[0].measured.?;
        if (invalid_pointer) {
            map_facts.pointer_offset = 8;
        } else {
            map_facts.length_offset = null;
        }
        plan.root.children[0].measured = map_facts;

        try std.testing.expectError(
            error.UnsupportedMarshalShape,
            build_sync_memory_plan_with_allocator(std.testing.allocator, &plan),
        );
    }
}

test "result-area map plan rejects a scalar alignment that disagrees with its type" {
    var plan = try build_root_result_area_indirect_map_value_plan(std.testing.allocator, .lift);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    var child_facts = plan.root.children[0].children[1].measured.?;
    child_facts.alignment = 4;
    plan.root.children[0].children[1].measured = child_facts;

    try std.testing.expectError(
        error.UnsupportedMarshalShape,
        build_sync_memory_plan_with_allocator(std.testing.allocator, &plan),
    );
}
