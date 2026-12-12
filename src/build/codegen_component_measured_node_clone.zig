const std = @import("std");
const marshal_types = @import("codegen_component_marshal_types.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");

/// Clone manifest-owned measurement facts into the producer plan arena.
/// The caller releases partial clones by deinitializing that arena on error.
pub fn clone_into_arena(
    allocator: std.mem.Allocator,
    source: marshal_types.MeasuredNode,
) std.mem.Allocator.Error!marshal_types.MeasuredNode {
    const children = try allocator.alloc(marshal_types.MeasuredNode, source.children.len);
    for (source.children, children) |child, *target| target.* = try clone_into_arena(allocator, child);
    return .{
        .layout = try clone_layout(allocator, source.layout),
        .children = children,
        .slot_indirect = try clone_indirect(allocator, source.slot_indirect),
    };
}

fn clone_layout(allocator: std.mem.Allocator, source: marshal_types.MeasuredLayout) std.mem.Allocator.Error!marshal_types.MeasuredLayout {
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
) std.mem.Allocator.Error!?wit_abi_layout.IndirectMeasurement {
    const measurement = source orelse return null;
    return .{
        .core_words = try allocator.dupe(wit_abi_layout.CoreWord, measurement.core_words),
        .allocation = measurement.allocation,
        .free = measurement.free,
    };
}
