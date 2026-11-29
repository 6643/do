//! Shared measured canonical boundary types.
//!
//! This leaf module is intentionally independent of marshal planning and
//! value planning so both consumers can share the same measured input without
//! creating an import cycle.
const wit_layout = @import("wit_abi_layout.zig");

pub const DescriptorIdentity = struct {
    package: []const u8,
    world: []const u8,
    member: []const u8,
    revision: []const u8,
    schema_hash: []const u8,
};

pub const Direction = enum { lift, lower };

pub const MeasuredNode = struct {
    layout: MeasuredLayout,
    children: []const MeasuredNode = &.{},
    /// Indirect metadata attached to the containing aggregate slot. The
    /// layout union carries a node's own result-area facts; this slot fact is
    /// supplied by the parent record/map measurement.
    slot_indirect: ?wit_layout.IndirectMeasurement = null,
};

pub const MeasuredLayout = union(enum) {
    scalar: wit_layout.ScalarMeasurement,
    text: wit_layout.TextLayoutMeasurement,
    list: wit_layout.ListLayoutMeasurement,
    byte_list: wit_layout.ByteListLayoutMeasurement,
    map: wit_layout.MapLayoutMeasurement,
    record: wit_layout.RecordMeasurement,
    tuple: wit_layout.TupleMeasurement,
    variant: wit_layout.VariantMeasurement,
};
