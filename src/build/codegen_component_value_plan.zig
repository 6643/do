//! Recursive measured value/layout facts shared by sync and async lowering.
//!
//! This module owns no WAT emission. It turns an AbiType tree plus measured
//! canonical layout facts into a flat, path-addressable plan. Linear memory
//! assets and resource leaves are recorded separately so later emitters can
//! share one cleanup ledger.
const std = @import("std");
const marshal_types = @import("codegen_component_marshal_types.zig");
const wit_types = @import("wit_abi_types.zig");
const wit_layout = @import("wit_abi_layout.zig");

pub const DescriptorIdentity = marshal_types.DescriptorIdentity;
pub const Direction = marshal_types.Direction;

pub const LinearAssetKind = enum {
    text,
    list,
    map,
    indirect,
};

pub const LayoutPath = []const u32;

pub const LayoutNode = struct {
    path: []u32,
    kind: wit_types.AbiTypeKind,
    storage_domain: u32,
    offset: u32,
    byte_size: u32,
    alignment: u32,
    /// Indirect metadata attached by the containing aggregate slot.
    slot_indirect: ?wit_layout.IndirectMeasurement,
    /// Indirect metadata owned by this node's measured layout.
    indirect: ?wit_layout.IndirectMeasurement,
    canonical_words: []wit_layout.CoreWord,
};

pub const LinearAsset = struct {
    node_index: u32,
    path: []u32,
    kind: LinearAssetKind,
    storage_domain: u32,
    pointer_offset: ?u32,
    length_offset: ?u32,
    element_byte_size: ?u32,
    element_alignment: ?u32,
    element_stride: ?u32,
    allocation: wit_layout.AllocationAction,
    free: wit_layout.FreeAction,
};

pub const ResourceLeaf = struct {
    node_index: u32,
    path: []u32,
    type_name: []u8,
    mode: wit_types.ResourceMode,
};

pub const CleanupEntryKind = enum { linear, resource };

pub const CleanupEntry = struct {
    kind: CleanupEntryKind,
    index: u32,
    node_index: u32,
};

fn cleanup_entry_node_descending(_: void, lhs: CleanupEntry, rhs: CleanupEntry) bool {
    return lhs.node_index > rhs.node_index;
}

pub const CleanupLedger = struct {
    entries: []CleanupEntry,

    pub fn deinit(self: *CleanupLedger, allocator: std.mem.Allocator) void {
        if (self.entries.len != 0) allocator.free(self.entries);
        self.entries = &.{};
    }

    pub fn validate(
        self: *const CleanupLedger,
        nodes: []const LayoutNode,
        assets: []const LinearAsset,
        resources: []const ResourceLeaf,
    ) !void {
        if (self.entries.len != assets.len + resources.len) return error.CleanupLedgerMismatch;
        var previous_node_index: ?u32 = null;
        for (self.entries, 0..) |entry, entry_index| {
            if (entry.node_index >= nodes.len) return error.CleanupNodeIndexOutOfBounds;
            if (previous_node_index) |previous| {
                if (entry.node_index > previous) return error.CleanupOrderMismatch;
            }
            previous_node_index = entry.node_index;
            switch (entry.kind) {
                .linear => {
                    if (entry.index >= assets.len) return error.CleanupAssetIndexOutOfBounds;
                    if (assets[entry.index].node_index != entry.node_index) return error.CleanupNodeMismatch;
                },
                .resource => {
                    if (entry.index >= resources.len) return error.CleanupResourceIndexOutOfBounds;
                    if (resources[entry.index].node_index != entry.node_index) return error.CleanupNodeMismatch;
                },
            }
            for (self.entries[0..entry_index]) |previous| {
                if (previous.kind == entry.kind and previous.index == entry.index) {
                    return error.DuplicateCleanupEntry;
                }
            }
        }
    }
};

pub const ValuePlan = struct {
    allocator: std.mem.Allocator,
    descriptor: DescriptorIdentity,
    direction: Direction,
    nodes: []LayoutNode,
    linear_assets: []LinearAsset,
    resources: []ResourceLeaf,
    cleanup_ledger: CleanupLedger,
    canonical_words: []wit_layout.CoreWord,

    pub fn deinit(self: *ValuePlan) void {
        for (self.nodes) |node| {
            self.allocator.free(node.path);
            if (node.canonical_words.len != 0) self.allocator.free(node.canonical_words);
        }
        for (self.linear_assets) |asset| self.allocator.free(asset.path);
        for (self.resources) |resource| {
            self.allocator.free(resource.path);
            self.allocator.free(resource.type_name);
        }
        if (self.nodes.len != 0) self.allocator.free(self.nodes);
        if (self.linear_assets.len != 0) self.allocator.free(self.linear_assets);
        if (self.resources.len != 0) self.allocator.free(self.resources);
        self.cleanup_ledger.deinit(self.allocator);
        if (self.canonical_words.len != 0) self.allocator.free(self.canonical_words);
        self.allocator.free(self.descriptor.package);
        self.allocator.free(self.descriptor.world);
        self.allocator.free(self.descriptor.member);
        self.allocator.free(self.descriptor.revision);
        self.allocator.free(self.descriptor.schema_hash);
        self.* = undefined;
    }

    pub fn validate(self: *const ValuePlan) !void {
        if (self.nodes.len == 0) return error.EmptyValuePlan;
        if (self.nodes[0].path.len != 0) return error.InvalidRootPath;
        for (self.nodes) |node| {
            if (!is_power_of_two(node.alignment)) return error.InvalidAlignment;
            _ = std.math.add(u32, node.offset, node.byte_size) catch return error.OffsetOverflow;
            for (node.canonical_words) |word| _ = word;
        }
        if (!std.mem.eql(wit_layout.CoreWord, self.canonical_words, self.nodes[0].canonical_words)) {
            return error.CanonicalWordDrift;
        }
        try self.cleanup_ledger.validate(self.nodes, self.linear_assets, self.resources);
    }

    pub fn root_linear_asset(self: *const ValuePlan, kind: LinearAssetKind) !*const LinearAsset {
        var found: ?*const LinearAsset = null;
        for (self.linear_assets) |*asset| {
            if (asset.node_index != 0 or asset.kind != kind) continue;
            if (found != null) return error.DuplicateRootLinearAsset;
            found = asset;
        }
        return found orelse error.MissingRootLinearAsset;
    }

    pub fn matches_measured(
        self: *const ValuePlan,
        source: *const wit_types.AbiType,
        measured: marshal_types.MeasuredNode,
    ) !bool {
        var scratch = std.heap.ArenaAllocator.init(self.allocator);
        defer scratch.deinit();

        var expected = try build(scratch.allocator(), self.descriptor, source, self.direction, measured);
        defer expected.deinit();
        return same_value_plan(self, &expected);
    }

    pub fn has_indirect_layout(self: *const ValuePlan) bool {
        for (self.nodes) |node| {
            if (node.slot_indirect != null or node.indirect != null) return true;
        }
        for (self.linear_assets) |asset| {
            if (asset.kind == .indirect) return true;
        }
        return false;
    }
};

fn same_value_plan(left: *const ValuePlan, right: *const ValuePlan) bool {
    if (!same_descriptor_identity(left.descriptor, right.descriptor) or left.direction != right.direction or
        !std.mem.eql(wit_layout.CoreWord, left.canonical_words, right.canonical_words) or
        left.nodes.len != right.nodes.len or left.linear_assets.len != right.linear_assets.len or
        left.resources.len != right.resources.len or
        left.cleanup_ledger.entries.len != right.cleanup_ledger.entries.len)
    {
        return false;
    }

    for (left.nodes, right.nodes) |left_node, right_node| {
        if (left_node.kind != right_node.kind or left_node.storage_domain != right_node.storage_domain or
            left_node.offset != right_node.offset or left_node.byte_size != right_node.byte_size or
            left_node.alignment != right_node.alignment or
            !std.mem.eql(u32, left_node.path, right_node.path) or
            !same_optional_indirect(left_node.slot_indirect, right_node.slot_indirect) or
            !same_optional_indirect(left_node.indirect, right_node.indirect) or
            !std.mem.eql(wit_layout.CoreWord, left_node.canonical_words, right_node.canonical_words))
        {
            return false;
        }
    }

    for (left.linear_assets, right.linear_assets) |left_asset, right_asset| {
        if (left_asset.node_index != right_asset.node_index or left_asset.kind != right_asset.kind or
            left_asset.storage_domain != right_asset.storage_domain or
            left_asset.pointer_offset != right_asset.pointer_offset or
            left_asset.length_offset != right_asset.length_offset or
            left_asset.element_byte_size != right_asset.element_byte_size or
            left_asset.element_alignment != right_asset.element_alignment or
            left_asset.element_stride != right_asset.element_stride or
            left_asset.allocation != right_asset.allocation or left_asset.free != right_asset.free or
            !std.mem.eql(u32, left_asset.path, right_asset.path))
        {
            return false;
        }
    }

    for (left.resources, right.resources) |left_resource, right_resource| {
        if (left_resource.node_index != right_resource.node_index or left_resource.mode != right_resource.mode or
            !std.mem.eql(u8, left_resource.type_name, right_resource.type_name) or
            !std.mem.eql(u32, left_resource.path, right_resource.path))
        {
            return false;
        }
    }

    for (left.cleanup_ledger.entries, right.cleanup_ledger.entries) |left_entry, right_entry| {
        if (left_entry.kind != right_entry.kind or left_entry.index != right_entry.index or
            left_entry.node_index != right_entry.node_index)
        {
            return false;
        }
    }
    return true;
}

fn same_descriptor_identity(left: DescriptorIdentity, right: DescriptorIdentity) bool {
    return std.mem.eql(u8, left.package, right.package) and
        std.mem.eql(u8, left.world, right.world) and
        std.mem.eql(u8, left.member, right.member) and
        std.mem.eql(u8, left.revision, right.revision) and
        std.mem.eql(u8, left.schema_hash, right.schema_hash);
}

fn same_optional_indirect(
    left: ?wit_layout.IndirectMeasurement,
    right: ?wit_layout.IndirectMeasurement,
) bool {
    if (left == null or right == null) return left == null and right == null;
    const left_value = left.?;
    const right_value = right.?;
    return left_value.allocation == right_value.allocation and left_value.free == right_value.free and
        std.mem.eql(wit_layout.CoreWord, left_value.core_words, right_value.core_words);
}

const BuildContext = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(LayoutNode),
    linear_assets: std.ArrayList(LinearAsset),
    resources: std.ArrayList(ResourceLeaf),
    cleanup_order: std.ArrayList(CleanupEntry),
    next_storage_domain: u32 = 1,

    fn init(allocator: std.mem.Allocator) BuildContext {
        return .{
            .allocator = allocator,
            .nodes = .empty,
            .linear_assets = .empty,
            .resources = .empty,
            .cleanup_order = .empty,
        };
    }

    fn deinit(self: *BuildContext) void {
        for (self.nodes.items) |node| {
            self.allocator.free(node.path);
            if (node.canonical_words.len != 0) self.allocator.free(node.canonical_words);
        }
        for (self.linear_assets.items) |asset| self.allocator.free(asset.path);
        for (self.resources.items) |resource| {
            self.allocator.free(resource.path);
            self.allocator.free(resource.type_name);
        }
        self.nodes.deinit(self.allocator);
        self.linear_assets.deinit(self.allocator);
        self.resources.deinit(self.allocator);
        self.cleanup_order.deinit(self.allocator);
    }

    fn new_storage_domain(self: *BuildContext) !u32 {
        const domain = self.next_storage_domain;
        self.next_storage_domain = std.math.add(u32, domain, 1) catch return error.StorageDomainOverflow;
        return domain;
    }

    fn append_node(
        self: *BuildContext,
        path: []const u32,
        source: *const wit_types.AbiType,
        storage_domain: u32,
        offset: u32,
        byte_size: u32,
        alignment: u32,
        slot_indirect: ?wit_layout.IndirectMeasurement,
        indirect: ?wit_layout.IndirectMeasurement,
    ) !u32 {
        const owned_path = try self.allocator.dupe(u32, path);
        errdefer self.allocator.free(owned_path);
        try self.nodes.append(self.allocator, .{
            .path = owned_path,
            .kind = source.kind(),
            .storage_domain = storage_domain,
            .offset = offset,
            .byte_size = byte_size,
            .alignment = alignment,
            .slot_indirect = slot_indirect,
            .indirect = indirect,
            .canonical_words = &.{},
        });
        return @intCast(self.nodes.items.len - 1);
    }

    fn append_asset(
        self: *BuildContext,
        node_index: u32,
        path: []const u32,
        kind: LinearAssetKind,
        storage_domain: u32,
        pointer_offset: ?u32,
        length_offset: ?u32,
        element_byte_size: ?u32,
        element_alignment: ?u32,
        element_stride: ?u32,
        allocation: wit_layout.AllocationAction,
        free: wit_layout.FreeAction,
    ) !void {
        if (allocation == .none or free == .none) return error.MissingLinearStorageActions;
        const asset_index: u32 = @intCast(self.linear_assets.items.len);
        try self.linear_assets.append(self.allocator, .{
            .node_index = node_index,
            .path = try self.allocator.dupe(u32, path),
            .kind = kind,
            .storage_domain = storage_domain,
            .pointer_offset = pointer_offset,
            .length_offset = length_offset,
            .element_byte_size = element_byte_size,
            .element_alignment = element_alignment,
            .element_stride = element_stride,
            .allocation = allocation,
            .free = free,
        });
        try self.cleanup_order.append(self.allocator, .{ .kind = .linear, .index = asset_index, .node_index = node_index });
    }

    fn append_resource(
        self: *BuildContext,
        node_index: u32,
        path: []const u32,
        type_name: []const u8,
        mode: wit_types.ResourceMode,
    ) !void {
        const resource_index: u32 = @intCast(self.resources.items.len);
        try self.cleanup_order.append(self.allocator, .{ .kind = .resource, .index = resource_index, .node_index = node_index });
        const owned_path = try self.allocator.dupe(u32, path);
        errdefer self.allocator.free(owned_path);
        const owned_type_name = try self.allocator.dupe(u8, type_name);
        errdefer self.allocator.free(owned_type_name);
        try self.resources.append(self.allocator, .{
            .node_index = node_index,
            .path = owned_path,
            .type_name = owned_type_name,
            .mode = mode,
        });
    }
};

pub fn build(
    allocator: std.mem.Allocator,
    descriptor: DescriptorIdentity,
    source: *const wit_types.AbiType,
    direction: Direction,
    measured: marshal_types.MeasuredNode,
) !ValuePlan {
    try validate_descriptor(descriptor);
    try source.validate();

    var context = BuildContext.init(allocator);
    errdefer context.deinit();
    const root_index = try build_node(&context, source, measured, &.{}, 0, 0, true);
    if (root_index != 0) return error.InvalidRootIndex;

    const root_words = try allocator.dupe(wit_layout.CoreWord, context.nodes.items[0].canonical_words);
    errdefer allocator.free(root_words);
    const cleanup_entries = try context.cleanup_order.toOwnedSlice(allocator);
    errdefer allocator.free(cleanup_entries);
    std.mem.reverse(CleanupEntry, cleanup_entries);
    std.mem.sort(CleanupEntry, cleanup_entries, {}, cleanup_entry_node_descending);

    const nodes = try context.nodes.toOwnedSlice(allocator);
    errdefer {
        for (nodes) |node| {
            allocator.free(node.path);
            if (node.canonical_words.len != 0) allocator.free(node.canonical_words);
        }
        allocator.free(nodes);
    }
    const linear_assets = try context.linear_assets.toOwnedSlice(allocator);
    errdefer {
        for (linear_assets) |asset| allocator.free(asset.path);
        allocator.free(linear_assets);
    }
    const resources = try context.resources.toOwnedSlice(allocator);
    errdefer {
        for (resources) |resource| {
            allocator.free(resource.path);
            allocator.free(resource.type_name);
        }
        allocator.free(resources);
    }

    var result = ValuePlan{
        .allocator = allocator,
        .descriptor = try duplicate_descriptor(allocator, descriptor),
        .direction = direction,
        .nodes = nodes,
        .linear_assets = linear_assets,
        .resources = resources,
        .cleanup_ledger = .{ .entries = cleanup_entries },
        .canonical_words = root_words,
    };
    errdefer result.deinit();
    try result.validate();
    return result;
}

fn duplicate_descriptor(allocator: std.mem.Allocator, descriptor: DescriptorIdentity) !DescriptorIdentity {
    const package = try allocator.dupe(u8, descriptor.package);
    errdefer allocator.free(package);
    const world = try allocator.dupe(u8, descriptor.world);
    errdefer allocator.free(world);
    const member = try allocator.dupe(u8, descriptor.member);
    errdefer allocator.free(member);
    const revision = try allocator.dupe(u8, descriptor.revision);
    errdefer allocator.free(revision);
    const schema_hash = try allocator.dupe(u8, descriptor.schema_hash);
    errdefer allocator.free(schema_hash);
    return .{
        .package = package,
        .world = world,
        .member = member,
        .revision = revision,
        .schema_hash = schema_hash,
    };
}

fn build_node(
    context: *BuildContext,
    source: *const wit_types.AbiType,
    measured: marshal_types.MeasuredNode,
    path: []const u32,
    storage_domain: u32,
    node_offset: u32,
    root: bool,
) !u32 {
    const facts = node_facts(source, measured, root, node_offset) catch |err| return err;
    const index = try context.append_node(
        path,
        source,
        storage_domain,
        facts.offset,
        facts.byte_size,
        facts.alignment,
        facts.slot_indirect,
        facts.indirect,
    );
    if (facts.slot_indirect) |indirect| {
        try context.append_asset(index, path, .indirect, storage_domain, null, null, null, null, null, indirect.allocation, indirect.free);
    }
    if (facts.indirect) |indirect| {
        try context.append_asset(index, path, .indirect, storage_domain, null, null, null, null, null, indirect.allocation, indirect.free);
    }

    var children = std.ArrayList(u32).empty;
    defer children.deinit(context.allocator);
    switch (source.kind()) {
        .unit => return error.UnsupportedValueShape,
        .scalar => if (measured.children.len != 0) return error.MeasuredChildCountMismatch,
        .resource => {
            if (measured.children.len != 0) return error.MeasuredChildCountMismatch;
            try context.append_resource(
                index,
                path,
                source.resource_name() orelse return error.UnsupportedValueShape,
                source.resource_mode() orelse return error.UnsupportedValueShape,
            );
        },
        .text => {
            if (measured.children.len != 0) return error.MeasuredChildCountMismatch;
            const text = switch (measured.layout) {
                .text => |value| value,
                else => return error.MeasuredKindMismatch,
            };
            try context.append_asset(index, path, .text, storage_domain, text.pointer_offset, text.length_offset, null, null, null, text.allocation, text.free);
        },
        .list => {
            const element = source.list_element() orelse return error.UnsupportedValueShape;
            const child_domain = try context.new_storage_domain();
            if (root) switch (measured.layout) {
                .list => |value| try context.append_asset(index, path, .list, storage_domain, value.pointer_offset, value.length_offset, value.element_byte_size, value.element_alignment, value.element_stride, value.allocation, value.free),
                .byte_list => |value| try context.append_asset(index, path, .list, storage_domain, value.pointer_offset, value.length_offset, value.element_byte_size, value.element_alignment, value.element_stride, value.allocation, value.free),
                else => unreachable,
            };
            const child_measured = switch (measured.layout) {
                .list => if (measured.children.len == 1) measured.children[0] else return error.MeasuredChildCountMismatch,
                .byte_list => if (measured.children.len == 1) measured.children[0] else synthetic_byte_child(element, measured.layout.byte_list),
                else => return error.MeasuredKindMismatch,
            };
            const child_path = try append_path(context.allocator, path, 0);
            defer context.allocator.free(child_path);
            const child_index = try build_node(context, element, child_measured, child_path, child_domain, 0, false);
            try children.append(context.allocator, child_index);
            if (!root) switch (measured.layout) {
                .list => |value| try context.append_asset(index, path, .list, storage_domain, value.pointer_offset, value.length_offset, value.element_byte_size, value.element_alignment, value.element_stride, value.allocation, value.free),
                .byte_list => |value| try context.append_asset(index, path, .list, storage_domain, value.pointer_offset, value.length_offset, value.element_byte_size, value.element_alignment, value.element_stride, value.allocation, value.free),
                else => unreachable,
            };
        },
        .map => {
            const key = source.map_key() orelse return error.UnsupportedValueShape;
            const value = source.map_value() orelse return error.UnsupportedValueShape;
            const facts_map = switch (measured.layout) {
                .map => |layout| layout,
                else => return error.MeasuredKindMismatch,
            };
            if (measured.children.len != 2) return error.MeasuredChildCountMismatch;
            const child_domain = try context.new_storage_domain();
            const key_path = try append_path(context.allocator, path, 0);
            defer context.allocator.free(key_path);
            var key_measured = measured.children[0];
            key_measured.slot_indirect = facts_map.key.indirect;
            const key_index = try build_node(context, key, key_measured, key_path, child_domain, facts_map.key.offset, false);
            try children.append(context.allocator, key_index);
            const value_path = try append_path(context.allocator, path, 1);
            defer context.allocator.free(value_path);
            var value_measured = measured.children[1];
            value_measured.slot_indirect = facts_map.value.indirect;
            const value_index = try build_node(context, value, value_measured, value_path, child_domain, facts_map.value.offset, false);
            try children.append(context.allocator, value_index);
            try context.append_asset(index, path, .map, storage_domain, facts_map.pointer_offset, facts_map.length_offset, facts_map.element_byte_size, facts_map.element_alignment, facts_map.element_stride, facts_map.allocation, facts_map.free);
        },
        .record => {
            const record = switch (measured.layout) {
                .record => |layout| layout,
                else => return error.MeasuredKindMismatch,
            };
            const count = source.record_field_count() orelse return error.UnsupportedValueShape;
            if (record.fields.len != count or measured.children.len != count) return error.MeasuredChildCountMismatch;
            const child_domain = if (record.indirect != null) try context.new_storage_domain() else storage_domain;
            for (0..count) |field_index| {
                const field = source.record_field_at(field_index) orelse return error.UnsupportedValueShape;
                if (!std.mem.eql(u8, field.name, record.fields[field_index].name)) return error.MeasuredFieldMismatch;
                const child_path = try append_path(context.allocator, path, @intCast(field_index));
                defer context.allocator.free(child_path);
                const child_offset = if (record.indirect != null) record.fields[field_index].offset else try add_offset(node_offset, record.fields[field_index].offset);
                var child_measured = measured.children[field_index];
                child_measured.slot_indirect = record.fields[field_index].indirect;
                const child_index = try build_node(context, field.value, child_measured, child_path, child_domain, child_offset, false);
                try children.append(context.allocator, child_index);
            }
        },
        .tuple => {
            const tuple = switch (measured.layout) {
                .tuple => |layout| layout,
                else => return error.MeasuredKindMismatch,
            };
            const count = source.tuple_element_count() orelse return error.UnsupportedValueShape;
            if (tuple.fields.len != count or measured.children.len != count) return error.MeasuredChildCountMismatch;
            const child_domain = if (tuple.indirect != null) try context.new_storage_domain() else storage_domain;
            for (0..count) |field_index| {
                const field = source.tuple_element_at(field_index) orelse return error.UnsupportedValueShape;
                const child_path = try append_path(context.allocator, path, @intCast(field_index));
                defer context.allocator.free(child_path);
                const child_offset = if (tuple.indirect != null) tuple.fields[field_index].offset else try add_offset(node_offset, tuple.fields[field_index].offset);
                var child_measured = measured.children[field_index];
                child_measured.slot_indirect = tuple.fields[field_index].indirect;
                const child_index = try build_node(context, field, child_measured, child_path, child_domain, child_offset, false);
                try children.append(context.allocator, child_index);
            }
        },
        .option, .result, .variant => {
            const variant = switch (measured.layout) {
                .variant => |layout| layout,
                else => return error.MeasuredKindMismatch,
            };
            const child_domain = if (variant.indirect != null) try context.new_storage_domain() else storage_domain;
            var measured_child_index: usize = 0;
            const case_count = switch (source.kind()) {
                .option => 2,
                .result => 2,
                .variant => source.variant_case_count() orelse return error.UnsupportedValueShape,
                else => unreachable,
            };
            if (variant.cases.len != case_count) return error.MeasuredChildCountMismatch;
            for (0..case_count) |case_index| {
                const payload = variant_payload(source, case_index) orelse continue;
                if (measured_child_index >= measured.children.len) return error.MeasuredChildCountMismatch;
                const payload_measurement = variant.cases[case_index].payload orelse return error.MeasuredChildMissing;
                const child_path = try append_path(context.allocator, path, @intCast(case_index));
                defer context.allocator.free(child_path);
                const child_offset = if (variant.indirect != null) payload_measurement.offset else try add_offset(node_offset, payload_measurement.offset);
                const child_index = try build_node(context, payload, measured.children[measured_child_index], child_path, child_domain, child_offset, false);
                try children.append(context.allocator, child_index);
                measured_child_index += 1;
            }
            if (measured_child_index != measured.children.len) return error.MeasuredChildCountMismatch;
        },
    }

    const words = try canonical_words(context.allocator, source.kind(), measured, context.nodes.items, children.items);
    context.nodes.items[index].canonical_words = words;
    return index;
}

const NodeFacts = struct {
    offset: u32,
    byte_size: u32,
    alignment: u32,
    slot_indirect: ?wit_layout.IndirectMeasurement,
    indirect: ?wit_layout.IndirectMeasurement,
};

fn node_facts(source: *const wit_types.AbiType, measured: marshal_types.MeasuredNode, root: bool, node_offset: u32) !NodeFacts {
    return switch (measured.layout) {
        .scalar => |facts| blk: {
            if (source.kind() != .scalar and source.kind() != .resource) return error.MeasuredKindMismatch;
            const expected = if (source.kind() == .resource) wit_layout.CoreWord.i32 else facts.core_type;
            if (expected != facts.core_type) return error.ScalarTypeMismatch;
            if (!is_power_of_two(facts.alignment) or facts.byte_size == 0) return error.InvalidAlignment;
            break :blk .{ .offset = if (root) facts.offset else node_offset, .byte_size = facts.byte_size, .alignment = facts.alignment, .slot_indirect = measured.slot_indirect, .indirect = null };
        },
        .text => |facts| blk: {
            if (source.kind() != .text) return error.MeasuredKindMismatch;
            if (facts.byte_size != 8 or facts.alignment != 4) return error.TextLayoutMismatch;
            try validate_descriptor_slots(facts.pointer_offset, facts.length_offset);
            break :blk .{ .offset = node_offset, .byte_size = facts.byte_size, .alignment = facts.alignment, .slot_indirect = measured.slot_indirect, .indirect = null };
        },
        .list => |facts| blk: {
            if (source.kind() != .list) return error.MeasuredKindMismatch;
            if (facts.element_stride == 0 or facts.element_byte_size == 0 or !is_power_of_two(facts.element_alignment)) return error.InvalidListLayout;
            try validate_descriptor_slots(facts.pointer_offset, facts.length_offset);
            if (facts.element_stride < facts.element_byte_size) return error.InvalidStride;
            break :blk .{ .offset = node_offset, .byte_size = 8, .alignment = 4, .slot_indirect = measured.slot_indirect, .indirect = null };
        },
        .byte_list => |facts| blk: {
            if (source.kind() != .list) return error.MeasuredKindMismatch;
            if (facts.element_byte_size != 1 or facts.element_stride != 1 or facts.element_alignment != 1) return error.InvalidListLayout;
            try validate_descriptor_slots(facts.pointer_offset, facts.length_offset);
            break :blk .{ .offset = node_offset, .byte_size = 8, .alignment = 4, .slot_indirect = measured.slot_indirect, .indirect = null };
        },
        .map => |facts| blk: {
            if (source.kind() != .map) return error.MeasuredKindMismatch;
            try validate_span(facts.pointer_offset, 4, 8);
            try validate_span(facts.length_offset, 4, 8);
            if (facts.element_stride < facts.element_byte_size or facts.element_byte_size == 0 or !is_power_of_two(facts.element_alignment)) return error.InvalidMapLayout;
            try validate_span(facts.key.offset, facts.key.byte_size, facts.element_byte_size);
            try validate_span(facts.value.offset, facts.value.byte_size, facts.element_byte_size);
            break :blk .{ .offset = node_offset, .byte_size = 8, .alignment = 4, .slot_indirect = measured.slot_indirect, .indirect = null };
        },
        .record => |facts| blk: {
            if (source.kind() != .record) return error.MeasuredKindMismatch;
            try validate_container(facts.byte_size, facts.alignment);
            break :blk .{ .offset = node_offset, .byte_size = facts.byte_size, .alignment = facts.alignment, .slot_indirect = measured.slot_indirect, .indirect = facts.indirect };
        },
        .tuple => |facts| blk: {
            if (source.kind() != .tuple) return error.MeasuredKindMismatch;
            try validate_container(facts.byte_size, facts.alignment);
            break :blk .{ .offset = node_offset, .byte_size = facts.byte_size, .alignment = facts.alignment, .slot_indirect = measured.slot_indirect, .indirect = facts.indirect };
        },
        .variant => |facts| blk: {
            if (source.kind() != .option and source.kind() != .result and source.kind() != .variant) return error.MeasuredKindMismatch;
            try validate_container(facts.byte_size, facts.alignment);
            try validate_span(facts.tag_offset, 4, facts.byte_size);
            break :blk .{ .offset = node_offset, .byte_size = facts.byte_size, .alignment = facts.alignment, .slot_indirect = measured.slot_indirect, .indirect = facts.indirect };
        },
    };
}

fn canonical_words(
    allocator: std.mem.Allocator,
    kind: wit_types.AbiTypeKind,
    measured: marshal_types.MeasuredNode,
    nodes: []const LayoutNode,
    children: []const u32,
) ![]wit_layout.CoreWord {
    if (measured.slot_indirect) |indirect| {
        return allocator.dupe(wit_layout.CoreWord, indirect.core_words);
    }
    if (layout_indirect(measured.layout)) |indirect| {
        return allocator.dupe(wit_layout.CoreWord, indirect.core_words);
    }
    var words = std.ArrayList(wit_layout.CoreWord).empty;
    errdefer words.deinit(allocator);
    switch (kind) {
        .unit => {},
        .scalar, .resource => {
            const facts = switch (measured.layout) {
                .scalar => |value| value,
                else => return error.MeasuredKindMismatch,
            };
            try words.append(allocator, facts.core_type);
        },
        .text, .list, .map => try words.appendSlice(allocator, &.{ .i32, .i32 }),
        .record, .tuple => for (children) |child| try words.appendSlice(allocator, nodes[child].canonical_words),
        .option, .result, .variant => {
            try words.append(allocator, .i32);
            var largest: []const wit_layout.CoreWord = &.{};
            for (children) |child| {
                if (nodes[child].canonical_words.len > largest.len) largest = nodes[child].canonical_words;
            }
            try words.appendSlice(allocator, largest);
        },
    }
    return words.toOwnedSlice(allocator);
}

fn variant_payload(source: *const wit_types.AbiType, index: usize) ?*const wit_types.AbiType {
    return switch (source.kind()) {
        .option => if (index == 1) source.option_value() else null,
        .result => if (index == 0) source.result_ok() else if (index == 1) source.result_err() else null,
        .variant => source.variant_case_at(index).?.payload,
        else => null,
    };
}

fn synthetic_byte_child(source: *const wit_types.AbiType, facts: wit_layout.ByteListLayoutMeasurement) marshal_types.MeasuredNode {
    return .{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = facts.element_byte_size,
        .alignment = facts.element_alignment,
        .core_type = if (source.kind() == .scalar and source.scalar_kind() == .u8) .i32 else .i32,
    } } };
}

fn append_path(allocator: std.mem.Allocator, path: []const u32, index: u32) ![]u32 {
    const result = try allocator.alloc(u32, path.len + 1);
    @memcpy(result[0..path.len], path);
    result[path.len] = index;
    return result;
}

fn add_offset(base: u32, offset: u32) !u32 {
    return std.math.add(u32, base, offset) catch error.OffsetOverflow;
}

fn validate_descriptor(descriptor: DescriptorIdentity) !void {
    if (descriptor.package.len == 0 or descriptor.world.len == 0 or descriptor.member.len == 0 or descriptor.revision.len == 0) return error.InvalidDescriptorIdentity;
    if (descriptor.schema_hash.len == 0) return error.InvalidDescriptorIdentity;
}

fn validate_container(byte_size: u32, alignment: u32) !void {
    if (byte_size == 0 or !is_power_of_two(alignment)) return error.InvalidAlignment;
}

fn validate_span(offset: u32, size: u32, container: u32) !void {
    const end = std.math.add(u32, offset, size) catch return error.OffsetOverflow;
    if (end > container) return error.LayoutOutOfBounds;
}

fn validate_descriptor_slots(pointer_offset: u32, length_offset: u32) !void {
    if (!is_aligned(pointer_offset, 4) or !is_aligned(length_offset, 4)) return error.MisalignedOffset;
    if (pointer_offset > std.math.maxInt(u32) - 4 or length_offset > std.math.maxInt(u32) - 4) {
        return error.OffsetOverflow;
    }
    if (pointer_offset == length_offset) return error.LayoutOutOfBounds;
}

fn is_power_of_two(value: u32) bool {
    return value != 0 and (value & (value - 1)) == 0;
}

fn is_aligned(value: u32, alignment: u32) bool {
    return alignment != 0 and value % alignment == 0;
}

fn has_indirect(layout: marshal_types.MeasuredLayout) bool {
    return layout_indirect(layout) != null;
}

fn layout_indirect(layout: marshal_types.MeasuredLayout) ?wit_layout.IndirectMeasurement {
    return switch (layout) {
        .record => |value| value.indirect,
        .tuple => |value| value.indirect,
        .variant => |value| value.indirect,
        else => null,
    };
}
