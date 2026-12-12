//! Converts the bounded legacy producer layout records into the shared
//! measured payload representation at the descriptor input boundary.
const std = @import("std");
const contract = @import("codegen_component_producer_contract.zig");
const manifest = @import("p3_async_manifest.zig");
const marshal = @import("codegen_component_marshal_types.zig");
const payload_plan = @import("codegen_component_producer_payload_plan.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const layout = @import("wit_abi_layout.zig");
const abi = @import("wit_abi_types.zig");

const AdapterError = error{UnsupportedLegacyPayload} || std.mem.Allocator.Error;

const LegacyField = struct {
    name: []const u8,
    source_type: []const u8,
    storage: []const []const u8,
    ownership: manifest.RecordOwnership,
    resource: ?[]const u8,
    nested_fields: []const LegacyField,
};

const LegacyValue = struct {
    source: *abi.AbiType,
    measured: marshal.MeasuredNode,
    offset: u32,
    byte_size: u32,
    alignment: u32,
};

const FieldExtent = struct {
    start: u32,
    end: u32,
    alignment: u32,
};

const Builder = struct {
    allocator: std.mem.Allocator,
    record_layout: manifest.RecordLayout,
    list_allocations: []const contract.ListAllocation,
    used_fields: []bool,

    fn record(
        self: *Builder,
        fields: []const LegacyField,
        base: u32,
        byte_size: u32,
        alignment: u32,
        path: []const []const u8,
    ) AdapterError!LegacyValue {
        if (fields.len == 0) return error.UnsupportedLegacyPayload;
        const values = try self.allocator.alloc(LegacyValue, fields.len);
        const specs = try self.allocator.alloc(abi.FieldSpec, fields.len);
        const measured_fields = try self.allocator.alloc(layout.FieldMeasurement, fields.len);
        const measured_children = try self.allocator.alloc(marshal.MeasuredNode, fields.len);

        for (fields, 0..) |field_info, index| {
            const field_path = try append_path(self.allocator, path, field_info.name);
            const value = try self.field(field_info, field_path);
            if (value.offset < base) return error.UnsupportedLegacyPayload;
            values[index] = value;
            specs[index] = .{ .name = field_info.name, .value = value.source };
            measured_fields[index] = .{
                .name = field_info.name,
                .offset = value.offset - base,
                .byte_size = value.byte_size,
                .alignment = value.alignment,
                .indirect = null,
            };
            measured_children[index] = value.measured;
        }

        const source = try self.allocator.create(abi.AbiType);
        source.* = abi.AbiType.record(self.allocator, specs) catch return error.UnsupportedLegacyPayload;
        return .{
            .source = source,
            .measured = .{
                .layout = .{ .record = .{
                    .byte_size = byte_size,
                    .alignment = alignment,
                    .fields = measured_fields,
                } },
                .children = measured_children,
            },
            .offset = base,
            .byte_size = byte_size,
            .alignment = alignment,
        };
    }

    fn field(self: *Builder, field_info: LegacyField, path: []const []const u8) AdapterError!LegacyValue {
        if (field_info.nested_fields.len != 0) {
            const bounds = try self.extent(field_info.nested_fields);
            const nested = try self.record(
                field_info.nested_fields,
                bounds.start,
                align_size(bounds.end - bounds.start, bounds.alignment) catch return error.UnsupportedLegacyPayload,
                bounds.alignment,
                path,
            );
            return .{ .source = nested.source, .measured = nested.measured, .offset = nested.offset, .byte_size = nested.byte_size, .alignment = nested.alignment };
        }

        if (is_list_type(field_info.source_type)) return self.list_field(field_info, path);
        const storage = try self.single_storage_field(field_info);
        const source = try self.leaf_type(field_info.source_type, field_info.ownership, field_info.resource);
        const scalar = scalar_facts(field_info.source_type, field_info.resource != null) orelse return error.UnsupportedLegacyPayload;
        if (!std.mem.eql(u8, storage.core_type, @tagName(scalar.core_type)) or
            storage.offset % scalar.alignment != 0 or
            storage.offset > self.record_layout.byte_size -| scalar.byte_size)
        {
            return error.UnsupportedLegacyPayload;
        }
        const source_ptr = try self.allocator.create(abi.AbiType);
        source_ptr.* = source;
        return .{
            .source = source_ptr,
            .measured = .{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = scalar.byte_size,
                .alignment = scalar.alignment,
                .core_type = scalar.core_type,
            } } },
            .offset = storage.offset,
            .byte_size = scalar.byte_size,
            .alignment = scalar.alignment,
        };
    }

    fn list_field(self: *Builder, field_info: LegacyField, path: []const []const u8) AdapterError!LegacyValue {
        const storage = try self.single_storage_field(field_info);
        if (!std.mem.eql(u8, storage.core_type, "i32")) return error.UnsupportedLegacyPayload;
        const allocation = self.list_allocation(path) orelse return error.UnsupportedLegacyPayload;
        const element_name = list_element_name(field_info.source_type) orelse return error.UnsupportedLegacyPayload;
        const scalar = scalar_facts(element_name, false) orelse return error.UnsupportedLegacyPayload;
        if (!std.mem.eql(u8, allocation.element_core_type, scalar_name_for_core(scalar.core_type)) or
            allocation.max_items == 0 or allocation.element_stride < scalar.byte_size)
        {
            return error.UnsupportedLegacyPayload;
        }
        const child_source = try self.allocator.create(abi.AbiType);
        child_source.* = abi.AbiType.scalar(self.allocator, scalar.kind);
        const source = try self.allocator.create(abi.AbiType);
        source.* = abi.AbiType.list(self.allocator, child_source) catch return error.UnsupportedLegacyPayload;
        const child = marshal.MeasuredNode{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = scalar.byte_size,
            .alignment = scalar.alignment,
            .core_type = scalar.core_type,
        } } };
        const children = try self.allocator.alloc(marshal.MeasuredNode, 1);
        children[0] = child;
        const accepted = try accepted_lengths(self.allocator, allocation.max_items);
        return .{
            .source = source,
            .measured = .{
                .layout = .{ .list = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = scalar.byte_size,
                    .element_stride = allocation.element_stride,
                    .element_alignment = scalar.alignment,
                    .ticket_offset = 0,
                    .capacity = allocation.max_items,
                    .accepted_lengths = accepted,
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = children,
            },
            .offset = storage.offset,
            .byte_size = 8,
            .alignment = 4,
        };
    }

    fn list_allocation(self: *Builder, path: []const []const u8) ?contract.ListAllocation {
        for (self.list_allocations) |allocation| {
            if (same_path(path, allocation.path)) return allocation;
        }
        return null;
    }

    fn single_storage_field(self: *Builder, source: LegacyField) AdapterError!manifest.RecordField {
        if (source.storage.len != 1) return error.UnsupportedLegacyPayload;
        for (self.record_layout.fields, 0..) |field_info, index| {
            if (!std.mem.eql(u8, field_info.name, source.storage[0])) continue;
            if (self.used_fields[index]) return error.UnsupportedLegacyPayload;
            self.used_fields[index] = true;
            return field_info;
        }
        return error.UnsupportedLegacyPayload;
    }

    fn extent(self: *Builder, fields: []const LegacyField) AdapterError!FieldExtent {
        var start: ?u32 = null;
        var end: u32 = 0;
        var alignment: u32 = 1;
        for (fields) |field_info| {
            if (field_info.nested_fields.len != 0) {
                const nested = try self.extent(field_info.nested_fields);
                start = if (start) |current| @min(current, nested.start) else nested.start;
                end = @max(end, nested.end);
                alignment = @max(alignment, nested.alignment);
                continue;
            }
            const storage = try self.find_storage_field(field_info);
            const field_size = if (is_list_type(field_info.source_type)) @as(u32, 8) else blk: {
                const scalar = scalar_facts(field_info.source_type, field_info.resource != null) orelse return error.UnsupportedLegacyPayload;
                if (!std.mem.eql(u8, storage.core_type, @tagName(scalar.core_type))) return error.UnsupportedLegacyPayload;
                break :blk scalar.byte_size;
            };
            start = if (start) |current| @min(current, storage.offset) else storage.offset;
            end = @max(end, std.math.add(u32, storage.offset, field_size) catch return error.UnsupportedLegacyPayload);
            alignment = @max(alignment, if (is_list_type(field_info.source_type)) 4 else scalar_facts(field_info.source_type, field_info.resource != null).?.alignment);
        }
        return .{ .start = start orelse return error.UnsupportedLegacyPayload, .end = end, .alignment = alignment };
    }

    fn find_storage_field(self: *Builder, source: LegacyField) AdapterError!manifest.RecordField {
        if (source.storage.len != 1) return error.UnsupportedLegacyPayload;
        for (self.record_layout.fields) |field_info| {
            if (std.mem.eql(u8, field_info.name, source.storage[0])) return field_info;
        }
        return error.UnsupportedLegacyPayload;
    }

    fn leaf_type(
        self: *Builder,
        source_type: []const u8,
        ownership: manifest.RecordOwnership,
        resource: ?[]const u8,
    ) AdapterError!abi.AbiType {
        if (resource) |name| {
            const mode: abi.ResourceMode = if (ownership == .borrow) .borrow else .own;
            return abi.AbiType.resource(self.allocator, name, mode) catch return error.UnsupportedLegacyPayload;
        }
        if (ownership != .none) return error.UnsupportedLegacyPayload;
        const scalar = std.meta.stringToEnum(abi.ScalarKind, source_type) orelse return error.UnsupportedLegacyPayload;
        return abi.AbiType.scalar(self.allocator, scalar);
    }
};

pub fn normalize(
    allocator: std.mem.Allocator,
    descriptor: manifest.Descriptor,
    input: contract.ProducerContract,
) AdapterError!contract.ProducerContract {
    if (input.payload == .measured) return input;

    const record_layout = switch (input.payload) {
        .record => |record| record,
        .list => descriptor.canonical.record_layout orelse manifest.RecordLayout{
            .name = "",
            .byte_size = 0,
            .fields = &.{},
            .source_fields = &.{},
        },
        else => return error.UnsupportedLegacyPayload,
    };
    var builder = Builder{
        .allocator = allocator,
        .record_layout = record_layout,
        .list_allocations = input.list_allocations,
        .used_fields = try allocator.alloc(bool, record_layout.fields.len),
    };
    @memset(builder.used_fields, false);

    const model = switch (input.payload) {
        .record => blk: {
            const fields = try copy_fields(allocator, record_layout.source_fields);
            const root = try builder.record(fields, 0, record_layout.byte_size, record_layout.alignment, &.{});
            break :blk root;
        },
        .list => try build_root_list(allocator, descriptor, builder),
        else => unreachable,
    };
    if (input.payload == .record) {
        for (builder.used_fields) |used| if (!used) return error.UnsupportedLegacyPayload;
    }

    const source_actions = try collect_resource_actions(allocator, model.source, input.ownership);
    const limits = try allocation_limits(allocator, input.list_allocations);
    const descriptor_hash = descriptor.wit_sha256 orelse return error.UnsupportedLegacyPayload;
    const value = try allocator.create(value_plan.ValuePlan);
    value.* = value_plan.build(allocator, .{
        .package = descriptor.wit.package,
        .world = descriptor.wit.world,
        .member = descriptor.wit.operation,
        .revision = "p3-async-wit-v1",
        .schema_hash = descriptor_hash,
    }, model.source, .lower, model.measured) catch return error.UnsupportedLegacyPayload;
    const normalized = payload_plan.normalize(allocator, .{
        .descriptor_identity = value.descriptor,
        .source_type = model.source,
        .measured = model.measured,
        .value_plan = value,
        .resource_actions = source_actions,
        .allocation_limits = limits,
    }) catch return error.UnsupportedLegacyPayload;

    var result = input;
    result.payload = .{ .measured = normalized.payload };
    result.ownership = normalized.ownership;
    result.list_allocations = &.{};
    contract.validate_contract(result) catch return error.UnsupportedLegacyPayload;
    return result;
}

fn build_root_list(
    allocator: std.mem.Allocator,
    descriptor: manifest.Descriptor,
    builder_value: Builder,
) AdapterError!LegacyValue {
    var builder = builder_value;
    if (descriptor.canonical.scalar_list_layout) |facts| {
        const scalar_source = try allocator.create(abi.AbiType);
        scalar_source.* = abi.AbiType.scalar(allocator, .u32);
        const source = try allocator.create(abi.AbiType);
        source.* = abi.AbiType.list(allocator, scalar_source) catch return error.UnsupportedLegacyPayload;
        const child = marshal.MeasuredNode{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } };
        const children = try allocator.alloc(marshal.MeasuredNode, 1);
        children[0] = child;
        const accepted = try accepted_lengths(allocator, facts.max_items);
        return .{
            .source = source,
            .measured = .{
                .layout = .{ .list = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = 4,
                    .element_stride = facts.element_stride,
                    .element_alignment = 4,
                    .ticket_offset = 0,
                    .capacity = facts.max_items,
                    .accepted_lengths = accepted,
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = children,
            },
            .offset = 0,
            .byte_size = 8,
            .alignment = 4,
        };
    }

    const facts = descriptor.canonical.list_resource_layout orelse return error.UnsupportedLegacyPayload;
    const record_layout = descriptor.canonical.record_layout orelse return error.UnsupportedLegacyPayload;
    builder.record_layout = record_layout;
    builder.used_fields = try allocator.alloc(bool, record_layout.fields.len);
    @memset(builder.used_fields, false);
    const fields = try copy_fields(allocator, record_layout.source_fields);
    const element = try builder.record(fields, 0, record_layout.byte_size, record_layout.alignment, &.{});
    for (builder.used_fields) |used| if (!used) return error.UnsupportedLegacyPayload;
    if (facts.element_stride < element.byte_size or facts.max_items == 0) return error.UnsupportedLegacyPayload;
    const source = try allocator.create(abi.AbiType);
    source.* = abi.AbiType.list(allocator, element.source) catch return error.UnsupportedLegacyPayload;
    const children = try allocator.alloc(marshal.MeasuredNode, 1);
    children[0] = element.measured;
    const accepted = try accepted_lengths(allocator, facts.max_items);
    return .{
        .source = source,
        .measured = .{
            .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = element.byte_size,
                .element_stride = facts.element_stride,
                .element_alignment = element.alignment,
                .ticket_offset = facts.ticket_offset,
                .capacity = facts.max_items,
                .accepted_lengths = accepted,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = children,
        },
        .offset = 0,
        .byte_size = 8,
        .alignment = 4,
    };
}

fn copy_fields(allocator: std.mem.Allocator, source_fields: []const manifest.RecordSourceField) AdapterError![]LegacyField {
    const fields = try allocator.alloc(LegacyField, source_fields.len);
    for (source_fields, 0..) |field_info, index| {
        const nested_fields = if (field_info.nested_path) |path| blk: {
            if (path.segments.len != 0) return error.UnsupportedLegacyPayload;
            const nested = try allocator.alloc(LegacyField, 1);
            const storage = try allocator.alloc([]const u8, 1);
            storage[0] = path.leaf.storage_name;
            nested[0] = .{
                .name = path.leaf.name,
                .source_type = path.leaf.source_type,
                .storage = storage,
                .ownership = .own,
                .resource = path.leaf.resource,
                .nested_fields = &.{},
            };
            break :blk nested;
        } else &.{};
        fields[index] = .{
            .name = field_info.name,
            .source_type = field_info.source_type,
            .storage = field_info.storage,
            .ownership = field_info.ownership,
            .resource = field_info.resource,
            .nested_fields = nested_fields,
        };
    }
    return fields;
}

fn collect_resource_actions(
    allocator: std.mem.Allocator,
    source: *const abi.AbiType,
    ownership: contract.OwnershipTransferPlan,
) AdapterError![]manifest.RecursivePayloadResourceAction {
    var actions: std.ArrayList(manifest.RecursivePayloadResourceAction) = .empty;
    var path: std.ArrayList([]const u8) = .empty;
    const expected_drop = if (ownership.leaves.len == 0) null else ownership.leaves[0].drop_import;
    for (ownership.leaves) |leaf| {
        if (!std.mem.eql(u8, expected_drop.?, leaf.drop_import)) return error.UnsupportedLegacyPayload;
    }
    try visit_resources(allocator, source, &path, expected_drop, &actions);
    return actions.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

fn visit_resources(
    allocator: std.mem.Allocator,
    source: *const abi.AbiType,
    path: *std.ArrayList([]const u8),
    expected_drop: ?[]const u8,
    actions: *std.ArrayList(manifest.RecursivePayloadResourceAction),
) AdapterError!void {
    switch (source.kind()) {
        .resource => {
            const name = source.resource_name() orelse return error.UnsupportedLegacyPayload;
            if (source.resource_mode() != .own) return error.UnsupportedLegacyPayload;
            const drop_import = try std.fmt.allocPrint(allocator, "[resource-drop]{s}", .{name});
            if (expected_drop == null or !std.mem.eql(u8, expected_drop.?, drop_import)) return error.UnsupportedLegacyPayload;
            const owned_path = try allocator.dupe([]const u8, path.items);
            actions.append(allocator, .{ .path = owned_path, .resource = name, .drop_import = drop_import }) catch return error.OutOfMemory;
        },
        .record => {
            const count = source.record_field_count() orelse return error.UnsupportedLegacyPayload;
            for (0..count) |index| {
                const field_info = source.record_field_at(index) orelse return error.UnsupportedLegacyPayload;
                try visit_child(allocator, field_info.name, field_info.value, path, expected_drop, actions);
            }
        },
        .list => try visit_child(allocator, "element", source.list_element() orelse return error.UnsupportedLegacyPayload, path, expected_drop, actions),
        else => {},
    }
}

fn visit_child(
    allocator: std.mem.Allocator,
    name: []const u8,
    source: *const abi.AbiType,
    path: *std.ArrayList([]const u8),
    expected_drop: ?[]const u8,
    actions: *std.ArrayList(manifest.RecursivePayloadResourceAction),
) AdapterError!void {
    path.append(allocator, name) catch return error.OutOfMemory;
    defer _ = path.pop();
    try visit_resources(allocator, source, path, expected_drop, actions);
}

fn allocation_limits(
    allocator: std.mem.Allocator,
    allocations: []const contract.ListAllocation,
) AdapterError![]payload_plan.AllocationLimit {
    const limits = try allocator.alloc(payload_plan.AllocationLimit, allocations.len);
    for (allocations, 0..) |allocation, index| {
        limits[index] = .{ .path = allocation.path, .maximum = allocation.max_items };
    }
    return limits;
}

fn accepted_lengths(allocator: std.mem.Allocator, capacity: u32) AdapterError![]u32 {
    if (capacity == 0 or capacity > 64) return error.UnsupportedLegacyPayload;
    const lengths = try allocator.alloc(u32, @as(usize, capacity) + 1);
    for (lengths, 0..) |*length, index| length.* = @intCast(index);
    return lengths;
}

const ScalarFacts = struct {
    kind: abi.ScalarKind,
    core_type: layout.CoreWord,
    byte_size: u32,
    alignment: u32,
};

fn scalar_facts(source_type: []const u8, is_resource: bool) ?ScalarFacts {
    if (is_resource) return .{ .kind = .u32, .core_type = .i32, .byte_size = 4, .alignment = 4 };
    const kind = std.meta.stringToEnum(abi.ScalarKind, source_type) orelse return null;
    return switch (kind) {
        .bool, .u8, .i8 => .{ .kind = kind, .core_type = .i32, .byte_size = 1, .alignment = 1 },
        .u16, .i16 => .{ .kind = kind, .core_type = .i32, .byte_size = 2, .alignment = 2 },
        .u32, .i32 => .{ .kind = kind, .core_type = .i32, .byte_size = 4, .alignment = 4 },
        .u64, .i64 => .{ .kind = kind, .core_type = .i64, .byte_size = 8, .alignment = 8 },
        .f32 => .{ .kind = kind, .core_type = .f32, .byte_size = 4, .alignment = 4 },
        .f64 => .{ .kind = kind, .core_type = .f64, .byte_size = 8, .alignment = 8 },
    };
}

fn scalar_name_for_core(core_type: layout.CoreWord) []const u8 {
    return switch (core_type) {
        .i32 => "u32",
        .i64 => "u64",
        .f32 => "f32",
        .f64 => "f64",
    };
}

fn is_list_type(source_type: []const u8) bool {
    return std.mem.startsWith(u8, source_type, "list<") and std.mem.endsWith(u8, source_type, ">");
}

fn list_element_name(source_type: []const u8) ?[]const u8 {
    if (!is_list_type(source_type) or source_type.len <= "list<>".len) return null;
    return source_type[5 .. source_type.len - 1];
}

fn append_path(
    allocator: std.mem.Allocator,
    parent: []const []const u8,
    segment: []const u8,
) AdapterError![][]const u8 {
    const path = try allocator.alloc([]const u8, parent.len + 1);
    @memcpy(path[0..parent.len], parent);
    path[parent.len] = segment;
    return path;
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_part, right_part| {
        if (!std.mem.eql(u8, left_part, right_part)) return false;
    }
    return true;
}

fn align_size(value: u32, alignment: u32) error{Overflow}!u32 {
    const sum = std.math.add(u32, value, alignment - 1) catch return error.Overflow;
    return sum & ~(alignment - 1);
}
