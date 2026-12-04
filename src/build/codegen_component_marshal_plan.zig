//! Synchronous, value-only canonical lift/lower plans.
//!
//! This module deliberately stops at the typed plan boundary. It does not
//! emit WAT, allocate linear memory, or admit resources and async shapes.
const std = @import("std");
const wit_types = @import("wit_abi_types.zig");
const wit_layout = @import("wit_abi_layout.zig");
const component_abi = @import("codegen_component_abi_plan.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");

pub const DescriptorIdentity = marshal_types.DescriptorIdentity;

pub const DescriptorRegistryEntry = DescriptorIdentity;

pub const Direction = marshal_types.Direction;

pub const NodeKind = enum {
    scalar,
    text,
    list,
    map,
    record,
    tuple,
    option,
    result,
    variant,
};

pub const CanonicalShape = enum {
    scalar,
    ptr_len,
    aggregate,
};

pub const MarshalNode = struct {
    kind: NodeKind,
    canonical_shape: CanonicalShape,
    scalar_kind: ?wit_types.ScalarKind = null,
    record_type_name: ?[]u8 = null,
    aggregate_type_name: ?[]u8 = null,
    provisional_offset: u32,
    provisional_size: u32,
    provisional_alignment: u32,
    measured: ?MeasuredFacts = null,
    children: []MarshalNode,
    contains_gc_reference: bool = false,
    variant_tag_offset: ?u32 = null,
    variant_cases: []VariantCase = &.{},
};

pub const VariantCase = struct {
    name: []u8,
    tag: u32,
    payload_child: ?usize,
    payload_offset: ?u32 = null,
    payload_byte_size: ?u32 = null,
    payload_alignment: ?u32 = null,
    payload_core_type: ?wit_layout.CoreWord = null,
};

pub const MeasuredFacts = struct {
    offset: u32,
    byte_size: u32,
    alignment: u32,
    element_stride: ?u32 = null,
    element_byte_size: ?u32 = null,
    element_alignment: ?u32 = null,
    capacity: ?u32 = null,
    core_type: ?wit_layout.CoreWord = null,
    pointer_offset: ?u32 = null,
    length_offset: ?u32 = null,
    map_key_offset: ?u32 = null,
    map_value_offset: ?u32 = null,
    map_pair_byte_size: ?u32 = null,
    map_pair_alignment: ?u32 = null,
    /// Indirect metadata supplied by the containing aggregate slot. This is
    /// distinct from `indirect`, which belongs to this node's own layout.
    slot_indirect: ?wit_layout.IndirectMeasurement = null,
    indirect: ?wit_layout.IndirectMeasurement = null,
};

pub const MeasuredNode = marshal_types.MeasuredNode;
pub const MeasuredLayout = marshal_types.MeasuredLayout;

pub const SyncValuePlan = struct {
    descriptor: DescriptorIdentity,
    direction: Direction,
    root: MarshalNode,
    abi: component_abi.AbiPlan,
    canonical_signature: component_abi.CanonicalSignature,
    canonical_type: []u8,
    contains_gc_reference: bool,
    recursive: ?value_plan.ValuePlan = null,
};

pub fn build_sync_value_plan(
    allocator: std.mem.Allocator,
    descriptor: DescriptorIdentity,
    source: *const wit_types.AbiType,
    direction: Direction,
) !SyncValuePlan {
    try validate_descriptor(descriptor);

    var root = try build_node(allocator, source, 0);
    errdefer deinit_node(allocator, root);
    try assign_tuple_record_type_names(allocator, &root);

    const canonical_type = try canonical_type_name(allocator, source);
    errdefer allocator.free(canonical_type);
    const slot = component_abi.CanonicalSlot{
        .source_type = source_type_name(source),
        .canonical_type = canonical_type,
        .direction = switch (direction) {
            .lift => .lift,
            .lower => .lower,
        },
        .contains_gc_reference = false,
    };
    const abi_plan = try component_abi.build_abi_plan(allocator, .{
        .package = descriptor.package,
        .world = descriptor.world,
        .member = descriptor.member,
        .arguments = if (direction == .lower) &.{slot} else &.{},
        .results = if (direction == .lift) &.{slot} else &.{},
    });
    errdefer component_abi.deinit_abi_plan(allocator, abi_plan);
    try component_abi.validate_abi_plan(abi_plan);
    var canonical_signature = try build_canonical_signature(allocator, &root, direction);
    errdefer canonical_signature.deinit(allocator);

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
        .descriptor = .{
            .package = package,
            .world = world,
            .member = member,
            .revision = revision,
            .schema_hash = schema_hash,
        },
        .direction = direction,
        .root = root,
        .abi = abi_plan,
        .canonical_signature = canonical_signature,
        .canonical_type = canonical_type,
        .contains_gc_reference = false,
    };
}

pub fn validate_descriptor_binding(
    descriptor: DescriptorIdentity,
    registry: DescriptorRegistryEntry,
) !void {
    try validate_descriptor(descriptor);
    try validate_descriptor(registry);
    if (!valid_sha256_hash(descriptor.schema_hash) or !valid_sha256_hash(registry.schema_hash)) {
        return error.InvalidDescriptorIdentity;
    }
    if (!std.mem.eql(u8, descriptor.package, registry.package) or
        !std.mem.eql(u8, descriptor.world, registry.world) or
        !std.mem.eql(u8, descriptor.member, registry.member) or
        !std.mem.eql(u8, descriptor.revision, registry.revision) or
        !std.mem.eql(u8, descriptor.schema_hash, registry.schema_hash))
    {
        return error.DescriptorDrift;
    }
}

pub fn build_sync_value_plan_with_registry(
    allocator: std.mem.Allocator,
    descriptor: DescriptorIdentity,
    registry: DescriptorRegistryEntry,
    source: *const wit_types.AbiType,
    direction: Direction,
) !SyncValuePlan {
    try validate_descriptor_binding(descriptor, registry);
    return build_sync_value_plan(allocator, descriptor, source, direction);
}

pub fn build_sync_value_plan_with_layout(
    allocator: std.mem.Allocator,
    descriptor: DescriptorIdentity,
    source: *const wit_types.AbiType,
    direction: Direction,
    measured: MeasuredNode,
) !SyncValuePlan {
    try validate_descriptor(descriptor);

    var root = try build_node(allocator, source, 0);
    errdefer deinit_node(allocator, root);
    try assign_tuple_record_type_names(allocator, &root);
    try bind_measured_node(allocator, &root, source, measured, null);
    var recursive = try value_plan.build(allocator, descriptor, source, direction, measured);
    errdefer recursive.deinit();

    const canonical_type = try canonical_type_name(allocator, source);
    errdefer allocator.free(canonical_type);
    const slot = component_abi.CanonicalSlot{
        .source_type = source_type_name(source),
        .canonical_type = canonical_type,
        .direction = switch (direction) {
            .lift => .lift,
            .lower => .lower,
        },
        .contains_gc_reference = false,
    };
    const abi_plan = try component_abi.build_abi_plan(allocator, .{
        .package = descriptor.package,
        .world = descriptor.world,
        .member = descriptor.member,
        .arguments = if (direction == .lower) &.{slot} else &.{},
        .results = if (direction == .lift) &.{slot} else &.{},
    });
    errdefer component_abi.deinit_abi_plan(allocator, abi_plan);
    try component_abi.validate_abi_plan(abi_plan);
    var canonical_signature = try build_canonical_signature(allocator, &root, direction);
    errdefer canonical_signature.deinit(allocator);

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
        .descriptor = .{
            .package = package,
            .world = world,
            .member = member,
            .revision = revision,
            .schema_hash = schema_hash,
        },
        .direction = direction,
        .root = root,
        .abi = abi_plan,
        .canonical_signature = canonical_signature,
        .canonical_type = canonical_type,
        .contains_gc_reference = false,
        .recursive = recursive,
    };
}

pub fn deinit_sync_value_plan(allocator: std.mem.Allocator, plan: SyncValuePlan) void {
    if (plan.recursive) |recursive| {
        var owned_recursive = recursive;
        owned_recursive.deinit();
    }
    deinit_node(allocator, plan.root);
    component_abi.deinit_abi_plan(allocator, plan.abi);
    allocator.free(plan.canonical_type);
    var canonical_signature = plan.canonical_signature;
    canonical_signature.deinit(allocator);
    allocator.free(plan.descriptor.package);
    allocator.free(plan.descriptor.world);
    allocator.free(plan.descriptor.member);
    allocator.free(plan.descriptor.revision);
    allocator.free(plan.descriptor.schema_hash);
}

pub fn validate_sync_value_plan(plan: *const SyncValuePlan) !void {
    if (plan.contains_gc_reference or node_contains_gc_reference(&plan.root)) {
        return error.GcReferenceCannotCrossCanonicalAbi;
    }
    try component_abi.validate_abi_plan(plan.abi);
    try component_abi.validate_canonical_signature(plan.canonical_signature);
    if (plan.recursive) |*recursive| try recursive.validate();
}

fn node_contains_gc_reference(node: *const MarshalNode) bool {
    if (node.contains_gc_reference) return true;
    for (node.children) |*child| {
        if (node_contains_gc_reference(child)) return true;
    }
    return false;
}

fn validate_descriptor(descriptor: DescriptorIdentity) !void {
    if (descriptor.package.len == 0 or descriptor.world.len == 0 or
        descriptor.member.len == 0 or descriptor.revision.len == 0 or
        descriptor.schema_hash.len == 0)
    {
        return error.InvalidDescriptorIdentity;
    }
}

fn valid_sha256_hash(value: []const u8) bool {
    if (value.len != "sha256:".len + 64 or !std.mem.startsWith(u8, value, "sha256:")) return false;
    for (value["sha256:".len..]) |ch| {
        if (!std.ascii.isHex(ch)) return false;
    }
    return true;
}

fn source_type_name(source: *const wit_types.AbiType) []const u8 {
    return switch (source.kind()) {
        .scalar => "scalar",
        .text => "text",
        .list => "list",
        .map => "map",
        .record => "record",
        .tuple => "tuple",
        .option => "option",
        .result => "result",
        .variant => "variant",
        else => "unsupported",
    };
}

fn canonical_type_name(allocator: std.mem.Allocator, source: *const wit_types.AbiType) ![]u8 {
    return switch (source.kind()) {
        .scalar => allocator.dupe(u8, switch (source.scalar_kind() orelse return error.UnsupportedMarshalShape) {
            .u64, .i64 => "i64",
            .f32 => "f32",
            .f64 => "f64",
            else => "i32",
        }),
        .text, .list, .map => allocator.dupe(u8, "(i32,i32)"),
        .record, .option, .result, .variant => allocator.dupe(u8, "memory"),
        .resource => error.ResourceBoundaryUnsupported,
        .tuple => blk: {
            var out = std.ArrayList(u8).empty;
            errdefer out.deinit(allocator);
            try out.append(allocator, '(');
            try append_tuple_canonical_type(allocator, &out, source);
            try out.append(allocator, ')');
            break :blk try out.toOwnedSlice(allocator);
        },
        .unit => error.UnsupportedMarshalShape,
    };
}

fn append_tuple_canonical_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    source: *const wit_types.AbiType,
) !void {
    switch (source.kind()) {
        .scalar => try out.appendSlice(allocator, switch (source.scalar_kind() orelse return error.UnsupportedMarshalShape) {
            .u64, .i64 => "i64",
            .f32 => "f32",
            .f64 => "f64",
            else => "i32",
        }),
        .tuple => {
            const count = source.tuple_element_count() orelse return error.UnsupportedMarshalShape;
            for (0..count) |index| {
                if (index != 0) try out.append(allocator, ',');
                try append_tuple_canonical_type(allocator, out, source.tuple_element_at(index) orelse return error.UnsupportedMarshalShape);
            }
        },
        .text, .list, .map => try out.appendSlice(allocator, "(i32,i32)"),
        .record, .option, .result, .variant => try out.appendSlice(allocator, "memory"),
        else => return error.UnsupportedMarshalShape,
    }
}

fn build_canonical_signature(
    allocator: std.mem.Allocator,
    node: *const MarshalNode,
    direction: Direction,
) !component_abi.CanonicalSignature {
    var parameters = std.ArrayList(component_abi.CanonicalWord).empty;
    errdefer parameters.deinit(allocator);
    var results = std.ArrayList(component_abi.CanonicalWord).empty;
    errdefer results.deinit(allocator);
    const case_count = if (node.kind == .option or node.kind == .result or node.kind == .variant)
        node.variant_cases.len
    else
        0;
    var cases = try allocator.alloc(component_abi.CanonicalCase, case_count);
    var initialized_cases: usize = 0;
    errdefer {
        for (cases[0..initialized_cases]) |*case| {
            if (case.payload) |*payload| allocator.free(payload.core_words);
        }
        allocator.free(cases);
    }

    const indirect = node.measured != null and node.measured.?.indirect != null;
    var discriminant: ?component_abi.CanonicalSpan = null;
    var result_area: ?component_abi.CanonicalSpan = null;
    if (case_count != 0) {
        discriminant = .{
            .offset = node.variant_tag_offset orelse 0,
            .byte_size = 4,
            .alignment = 4,
        };
        for (node.variant_cases, 0..) |case, index| {
            var payload: ?component_abi.CanonicalPayload = null;
            if (case.payload_child) |child_index| {
                var payload_words = std.ArrayList(component_abi.CanonicalWord).empty;
                defer payload_words.deinit(allocator);
                try append_node_core_words(allocator, &payload_words, &node.children[child_index]);
                const words = try allocator.dupe(component_abi.CanonicalWord, payload_words.items);
                const child = &node.children[child_index];
                payload = .{
                    .offset = case.payload_offset orelse child.provisional_offset,
                    .byte_size = case.payload_byte_size orelse child.provisional_size,
                    .alignment = case.payload_alignment orelse child.provisional_alignment,
                    .core_words = words,
                };
            }
            cases[index] = .{ .tag = case.tag, .payload = payload };
            initialized_cases += 1;
        }
    }

    if (direction == .lift and indirect) {
        const facts = node.measured.?;
        result_area = .{
            .offset = facts.offset,
            .byte_size = facts.byte_size,
            .alignment = facts.alignment,
        };
    }

    if (indirect) {
        try parameters.append(allocator, .i32);
    } else {
        var root_words = std.ArrayList(component_abi.CanonicalWord).empty;
        defer root_words.deinit(allocator);
        try append_node_core_words(allocator, &root_words, node);
        switch (direction) {
            .lower => try parameters.appendSlice(allocator, root_words.items),
            .lift => try results.appendSlice(allocator, root_words.items),
        }
    }
    if (direction == .lift and indirect and result_area == null) return error.MeasuredRootMissing;

    return .{
        .direction = switch (direction) {
            .lower => .lower,
            .lift => .lift,
        },
        .parameters = try parameters.toOwnedSlice(allocator),
        .results = try results.toOwnedSlice(allocator),
        .indirect = indirect,
        .result_area = result_area,
        .discriminant = discriminant,
        .cases = cases,
    };
}

fn append_node_core_words(
    allocator: std.mem.Allocator,
    words: *std.ArrayList(component_abi.CanonicalWord),
    node: *const MarshalNode,
) anyerror!void {
    if (node.measured) |facts| {
        if (facts.slot_indirect) |indirect| {
            for (indirect.core_words) |word| {
                try words.append(allocator, switch (word) {
                    .i32 => .i32,
                    .i64 => .i64,
                    .f32 => .f32,
                    .f64 => .f64,
                });
            }
            return;
        }
        if (facts.indirect != null) {
            try words.append(allocator, .i32);
            return;
        }
    }
    switch (node.kind) {
        .scalar => try words.append(allocator, core_word_for_scalar(node.scalar_kind orelse return error.UnsupportedMarshalShape)),
        .text, .list, .map => try words.appendSlice(allocator, &.{ .i32, .i32 }),
        .record, .tuple => for (node.children) |*child| try append_node_core_words(allocator, words, child),
        .option, .result, .variant => try append_variant_core_words(allocator, words, node),
    }
}

fn append_variant_core_words(
    allocator: std.mem.Allocator,
    words: *std.ArrayList(component_abi.CanonicalWord),
    node: *const MarshalNode,
) anyerror!void {
    try words.append(allocator, .i32);
    var selected_child: ?usize = null;
    var selected_count: usize = 0;
    for (node.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            var payload_words = std.ArrayList(component_abi.CanonicalWord).empty;
            defer payload_words.deinit(allocator);
            try append_node_core_words(allocator, &payload_words, &node.children[child_index]);
            if (payload_words.items.len > selected_count) {
                selected_count = payload_words.items.len;
                selected_child = child_index;
            }
        }
    }
    if (selected_child) |child_index| {
        try append_node_core_words(allocator, words, &node.children[child_index]);
    }
}

fn core_word_for_scalar(kind: wit_types.ScalarKind) component_abi.CanonicalWord {
    return switch (kind) {
        .u64, .i64 => .i64,
        .f32 => .f32,
        .f64 => .f64,
        else => .i32,
    };
}

fn build_node(allocator: std.mem.Allocator, source: *const wit_types.AbiType, offset: u32) anyerror!MarshalNode {
    return switch (source.kind()) {
        .scalar => scalar_node(source, offset),
        .text => .{
            .kind = .text,
            .canonical_shape = .ptr_len,
            .provisional_offset = offset,
            .provisional_size = 8,
            .provisional_alignment = 4,
            .children = &.{},
        },
        .list => {
            const element = source.list_element() orelse return error.UnsupportedMarshalShape;
            // List nodes are finite trees. Their element shape is admitted or
            // rejected later against its measured layout and operation plan.
            switch (element.kind()) {
                .scalar, .text, .list, .map, .tuple, .record, .option, .result, .variant => {},
                else => return error.UnsupportedMarshalShape,
            }
            var children = try allocator.alloc(MarshalNode, 1);
            errdefer allocator.free(children);
            children[0] = try build_node(allocator, element, 0);
            return .{
                .kind = .list,
                .canonical_shape = .ptr_len,
                .provisional_offset = offset,
                .provisional_size = 8,
                .provisional_alignment = 4,
                .children = children,
            };
        },
        .map => {
            const key = source.map_key() orelse return error.UnsupportedMarshalShape;
            const value = source.map_value() orelse return error.UnsupportedMarshalShape;
            if (key.kind() != .scalar and key.kind() != .text) return error.UnsupportedMarshalShape;

            var children = try allocator.alloc(MarshalNode, 2);
            var initialized: usize = 0;
            errdefer {
                for (children[0..initialized]) |child| deinit_node(allocator, child);
                allocator.free(children);
            }

            children[0] = try build_node(allocator, key, 0);
            initialized = 1;
            const value_alignment = try canonical_alignment(value);
            const value_offset = align_up(children[0].provisional_size, value_alignment);
            children[1] = try build_node(allocator, value, value_offset);
            initialized = 2;

            return .{
                .kind = .map,
                .canonical_shape = .ptr_len,
                .provisional_offset = offset,
                .provisional_size = 8,
                .provisional_alignment = 4,
                .children = children,
            };
        },
        .record => {
            const field_count = source.record_field_count() orelse return error.UnsupportedMarshalShape;
            var children = try allocator.alloc(MarshalNode, field_count);
            var initialized: usize = 0;
            errdefer {
                for (children[0..initialized]) |child| deinit_node(allocator, child);
                allocator.free(children);
            }

            var field_offset: u32 = 0;
            var record_alignment: u32 = 1;
            while (initialized < field_count) : (initialized += 1) {
                const field = source.record_field_at(initialized) orelse return error.UnsupportedMarshalShape;
                const field_alignment = try canonical_alignment(field.value);
                record_alignment = @max(record_alignment, field_alignment);
                const aligned_offset = align_up(field_offset, field_alignment);
                children[initialized] = try build_node(allocator, field.value, aligned_offset);
                if (field.value.kind() == .record) {
                    children[initialized].record_type_name = try allocator.dupe(u8, field.name);
                }
                field_offset = aligned_offset + children[initialized].provisional_size;
            }
            return .{
                .kind = .record,
                .canonical_shape = .aggregate,
                .provisional_offset = offset,
                .provisional_size = align_up(field_offset, record_alignment),
                .provisional_alignment = record_alignment,
                .children = children,
            };
        },
        .tuple => {
            const element_count = source.tuple_element_count() orelse return error.UnsupportedMarshalShape;
            if (element_count == 0) return error.UnsupportedMarshalShape;
            var children = try allocator.alloc(MarshalNode, element_count);
            var initialized: usize = 0;
            errdefer {
                for (children[0..initialized]) |child| deinit_node(allocator, child);
                allocator.free(children);
            }

            var tuple_offset: u32 = 0;
            var tuple_alignment: u32 = 1;
            while (initialized < element_count) : (initialized += 1) {
                const element = source.tuple_element_at(initialized) orelse return error.UnsupportedMarshalShape;
                const element_alignment = try canonical_alignment(element);
                tuple_alignment = @max(tuple_alignment, element_alignment);
                const aligned_offset = align_up(tuple_offset, element_alignment);
                children[initialized] = try build_node(allocator, element, aligned_offset);
                tuple_offset = aligned_offset + children[initialized].provisional_size;
            }
            return .{
                .kind = .tuple,
                .canonical_shape = .aggregate,
                .provisional_offset = offset,
                .provisional_size = align_up(tuple_offset, tuple_alignment),
                .provisional_alignment = tuple_alignment,
                .children = children,
            };
        },
        .option => try build_variant_node(allocator, source, .option),
        .result => try build_variant_node(allocator, source, .result),
        .variant => try build_variant_node(allocator, source, .variant),
        .resource => error.ResourceBoundaryUnsupported,
        .unit => error.UnsupportedMarshalShape,
    };
}

fn assign_tuple_record_type_names(allocator: std.mem.Allocator, root: *MarshalNode) !void {
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);
    try assign_tuple_record_type_names_at(allocator, root, &path);
    var variant_id: usize = 0;
    const root_prefix = switch (root.kind) {
        .record => "record",
        .tuple => "tuple",
        .list => "list",
        .map => "map",
        else => "aggregate",
    };
    try assign_variant_payload_aggregate_names(allocator, root, root_prefix, &variant_id);
}

fn assign_tuple_record_type_names_at(
    allocator: std.mem.Allocator,
    node: *MarshalNode,
    path: *std.ArrayList(usize),
) !void {
    if (node.kind != .tuple and node.kind != .record) return;
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, index);
        switch (child.kind) {
            .tuple => try assign_tuple_record_type_names_at(allocator, child, path),
            .record => {
                if (node.kind == .tuple) {
                    if (child.record_type_name) |name| allocator.free(name);
                    child.record_type_name = try tuple_record_type_name(allocator, path.items);
                }
                try assign_tuple_record_type_names_at(allocator, child, path);
            },
            else => {},
        }
        _ = path.pop();
    }
}

fn assign_variant_payload_aggregate_names(
    allocator: std.mem.Allocator,
    node: *MarshalNode,
    root_prefix: []const u8,
    variant_id: *usize,
) anyerror!void {
    switch (node.kind) {
        .tuple, .record, .list, .map => {
            for (node.children, 0..) |*child, index| {
                switch (child.kind) {
                    .tuple, .record, .list, .map => try assign_variant_payload_aggregate_names(allocator, child, root_prefix, variant_id),
                    .option, .result, .variant => try assign_variant_payload_aggregate_names(allocator, child, root_prefix, variant_id),
                    else => {},
                }
                _ = index;
            }
        },
        .option, .result, .variant => {
            const id = variant_id.*;
            variant_id.* += 1;
            for (node.variant_cases) |case| {
                const child_index = case.payload_child orelse continue;
                if (child_index >= node.children.len) return error.MeasuredChildCountMismatch;
                const child = &node.children[child_index];
                if (child.kind == .tuple or child.kind == .record) {
                    try assign_variant_payload_aggregate_name(allocator, child, root_prefix, id, &.{}, variant_id);
                } else {
                    try assign_variant_payload_aggregate_names(allocator, child, root_prefix, variant_id);
                }
            }
        },
        else => {},
    }
}

fn assign_variant_payload_aggregate_name(
    allocator: std.mem.Allocator,
    node: *MarshalNode,
    root_prefix: []const u8,
    variant_id: usize,
    path: []const usize,
    next_variant_id: *usize,
) anyerror!void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    var name = try std.fmt.allocPrint(allocator, "{s}_variant_payload_{d}", .{ root_prefix, variant_id });
    errdefer allocator.free(name);
    for (path) |index| {
        const suffix = try std.fmt.allocPrint(allocator, "_{d}", .{index});
        defer allocator.free(suffix);
        const old_name = name;
        name = try std.fmt.allocPrint(allocator, "{s}{s}", .{ old_name, suffix });
        allocator.free(old_name);
    }
    if (node.aggregate_type_name) |old_name| allocator.free(old_name);
    node.aggregate_type_name = name;
    errdefer node.aggregate_type_name = null;

    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .tuple, .record => {
                var child_path = try allocator.alloc(usize, path.len + 1);
                defer allocator.free(child_path);
                @memcpy(child_path[0..path.len], path);
                child_path[path.len] = index;
                try assign_variant_payload_aggregate_name(allocator, child, root_prefix, variant_id, child_path, next_variant_id);
            },
            .option, .result, .variant => try assign_variant_payload_aggregate_names(allocator, child, root_prefix, next_variant_id),
            .list, .map => try assign_variant_payload_aggregate_names(allocator, child, root_prefix, next_variant_id),
            else => {},
        }
    }
}

fn tuple_record_type_name(allocator: std.mem.Allocator, path: []const usize) ![]u8 {
    if (path.len == 0) return error.InvalidTupleRecordPath;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "tuple");
    for (path) |index| try append_tuple_path_index(allocator, &out, index);
    try out.appendSlice(allocator, "_record");
    return out.toOwnedSlice(allocator);
}

fn append_tuple_path_index(allocator: std.mem.Allocator, out: *std.ArrayList(u8), index: usize) !void {
    const segment = try std.fmt.allocPrint(allocator, "_{d}", .{index});
    defer allocator.free(segment);
    try out.appendSlice(allocator, segment);
}

fn build_variant_node(
    allocator: std.mem.Allocator,
    source: *const wit_types.AbiType,
    kind: NodeKind,
) anyerror!MarshalNode {
    const case_count = switch (kind) {
        .option => 2,
        .result => 2,
        .variant => source.variant_case_count() orelse return error.UnsupportedMarshalShape,
        else => return error.UnsupportedMarshalShape,
    };
    var cases = try allocator.alloc(VariantCase, case_count);
    var children = try allocator.alloc(MarshalNode, payload_count(source, kind));
    var initialized_cases: usize = 0;
    var initialized_children: usize = 0;
    errdefer {
        for (children[0..initialized_children]) |child| deinit_node(allocator, child);
        allocator.free(children);
        for (cases[0..initialized_cases]) |*case| allocator.free(case.name);
        allocator.free(cases);
    }

    for (0..case_count) |index| {
        const source_case = variant_case(source, kind, index) orelse return error.UnsupportedMarshalShape;
        const payload_child = if (source_case.payload != null) blk: {
            const child_index = initialized_children;
            children[child_index] = try build_node(allocator, source_case.payload.?, 4);
            initialized_children += 1;
            break :blk @as(?usize, child_index);
        } else null;
        cases[index] = .{
            .name = try allocator.dupe(u8, source_case.name),
            .tag = source_case.tag,
            .payload_child = payload_child,
        };
        initialized_cases += 1;
    }

    return .{
        .kind = kind,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = variant_provisional_size(children),
        .provisional_alignment = 4,
        .children = children,
        .variant_cases = cases,
    };
}

fn payload_count(source: *const wit_types.AbiType, kind: NodeKind) usize {
    return switch (kind) {
        .option => if (source.option_value() != null) 1 else 0,
        .result => @as(usize, @intFromBool(source.result_ok() != null)) + @as(usize, @intFromBool(source.result_err() != null)),
        .variant => blk: {
            var count: usize = 0;
            for (0..source.variant_case_count().?) |index| {
                if (source.variant_case_at(index).?.payload != null) count += 1;
            }
            break :blk count;
        },
        else => 0,
    };
}

fn variant_case(source: *const wit_types.AbiType, kind: NodeKind, index: usize) ?wit_types.VariantCaseRef {
    return switch (kind) {
        .option => if (index == 0)
            .{ .tag = 0, .name = "none", .payload = null }
        else if (index == 1)
            .{ .tag = 1, .name = "some", .payload = source.option_value() }
        else
            null,
        .result => if (index == 0)
            .{ .tag = 0, .name = "ok", .payload = source.result_ok() }
        else if (index == 1)
            .{ .tag = 1, .name = "err", .payload = source.result_err() }
        else
            null,
        .variant => source.variant_case_at(index),
        else => null,
    };
}

fn variant_provisional_size(children: []const MarshalNode) u32 {
    var size: u32 = 4;
    for (children) |child| size = @max(size, align_up(4, child.provisional_alignment) + child.provisional_size);
    return size;
}

fn bind_measured_node(
    allocator: std.mem.Allocator,
    node: *MarshalNode,
    source: *const wit_types.AbiType,
    measured: MeasuredNode,
    placement_offset: ?u32,
) anyerror!void {
    switch (measured.layout) {
        .scalar => |facts| {
            var layout = try wit_layout.LayoutPlan.scalar(allocator, source, facts);
            defer layout.deinit();
            if (measured.children.len != 0) return error.MeasuredChildCountMismatch;
            node.measured = .{
                .offset = placement_offset orelse facts.offset,
                .byte_size = facts.byte_size,
                .alignment = facts.alignment,
                .core_type = facts.core_type,
                .slot_indirect = measured.slot_indirect,
                .indirect = null,
            };
        },
        .text => |facts| {
            var layout = try wit_layout.TextLayoutPlan.init(allocator, source, facts);
            defer layout.deinit();
            if (measured.children.len != 0) return error.MeasuredChildCountMismatch;
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = facts.byte_size,
                .alignment = facts.alignment,
                .pointer_offset = facts.pointer_offset,
                .length_offset = facts.length_offset,
                .slot_indirect = measured.slot_indirect,
                .indirect = null,
            };
        },
        .list => |facts| {
            if (source.kind() != .list) return error.MeasuredKindMismatch;
            var layout = try wit_layout.ListLayoutPlan.init_generic(allocator, source, facts);
            defer layout.deinit();
            if (measured.children.len != 1) return error.MeasuredChildCountMismatch;
            const element = source.list_element() orelse return error.UnsupportedMeasuredShape;
            try bind_measured_list_element(allocator, &node.children[0], element, measured.children[0], facts.ticket_offset);
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = 8,
                .alignment = 4,
                .element_stride = facts.element_stride,
                .element_byte_size = facts.element_byte_size,
                .element_alignment = facts.element_alignment,
                .capacity = facts.capacity,
                .pointer_offset = facts.pointer_offset,
                .length_offset = facts.length_offset,
                .slot_indirect = measured.slot_indirect,
                .indirect = null,
            };
        },
        .byte_list => |facts| {
            var layout = try wit_layout.ByteListLayoutPlan.init(allocator, source, facts);
            defer layout.deinit();
            if (measured.children.len != 0) return error.MeasuredChildCountMismatch;
            if (node.children.len != 1) return error.MeasuredChildCountMismatch;
            node.children[0].measured = .{
                .offset = 0,
                .byte_size = facts.element_byte_size,
                .alignment = facts.element_alignment,
            };
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = 8,
                .alignment = 4,
                .element_stride = facts.element_stride,
                .element_byte_size = facts.element_byte_size,
                .element_alignment = facts.element_alignment,
                .capacity = facts.capacity,
                .pointer_offset = facts.pointer_offset,
                .length_offset = facts.length_offset,
                .slot_indirect = measured.slot_indirect,
                .indirect = null,
            };
        },
        .map => |facts| {
            if (source.kind() != .map) return error.MeasuredKindMismatch;
            var layout = try wit_layout.MapLayoutPlan.init(allocator, source, facts);
            defer layout.deinit();
            if (measured.children.len != 2 or node.children.len != 2) return error.MeasuredChildCountMismatch;
            const key = source.map_key() orelse return error.UnsupportedMeasuredShape;
            const value = source.map_value() orelse return error.UnsupportedMeasuredShape;
            var value_measured = measured.children[1];
            value_measured.slot_indirect = facts.value.indirect;
            var key_measured = measured.children[0];
            key_measured.slot_indirect = facts.key.indirect;
            try bind_measured_node(allocator, &node.children[0], key, key_measured, facts.key.offset);
            try bind_measured_node(allocator, &node.children[1], value, value_measured, facts.value.offset);
            const key_facts = node.children[0].measured orelse return error.MeasuredChildMissing;
            const value_facts = node.children[1].measured orelse return error.MeasuredChildMissing;
            if (key_facts.byte_size != facts.key.byte_size or key_facts.alignment != facts.key.alignment or
                value_facts.byte_size != facts.value.byte_size or value_facts.alignment != facts.value.alignment)
            {
                return error.MeasuredFieldMismatch;
            }
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = 8,
                .alignment = 4,
                .element_stride = facts.element_stride,
                .element_byte_size = facts.element_byte_size,
                .element_alignment = facts.element_alignment,
                .capacity = facts.capacity,
                .pointer_offset = facts.pointer_offset,
                .length_offset = facts.length_offset,
                .map_key_offset = facts.key.offset,
                .map_value_offset = facts.value.offset,
                .map_pair_byte_size = facts.element_byte_size,
                .map_pair_alignment = facts.element_alignment,
                .slot_indirect = measured.slot_indirect,
                .indirect = null,
            };
        },
        .record => |facts| {
            if (source.kind() != .record) return error.MeasuredKindMismatch;
            var layout = try wit_layout.LayoutPlan.record(allocator, source, facts);
            defer layout.deinit();
            const field_count = source.record_field_count() orelse return error.UnsupportedMeasuredShape;
            if (facts.fields.len != field_count or measured.children.len != field_count) {
                return error.MeasuredChildCountMismatch;
            }
            for (facts.fields, 0..) |field, index| {
                const source_field = source.record_field_at(index) orelse return error.UnsupportedMeasuredShape;
                if (!std.mem.eql(u8, source_field.name, field.name)) return error.MeasuredFieldMismatch;
                var child_measured = measured.children[index];
                child_measured.slot_indirect = field.indirect;
                try bind_measured_node(allocator, &node.children[index], source_field.value, child_measured, field.offset);
                const child_facts = node.children[index].measured orelse return error.MeasuredChildMissing;
                if (child_facts.byte_size != field.byte_size or child_facts.alignment != field.alignment) {
                    return error.MeasuredFieldMismatch;
                }
            }
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = facts.byte_size,
                .alignment = facts.alignment,
                .slot_indirect = measured.slot_indirect,
                .indirect = facts.indirect,
            };
        },
        .tuple => |facts| {
            if (source.kind() != .tuple) return error.MeasuredKindMismatch;
            var layout = try wit_layout.LayoutPlan.tuple(allocator, source, facts);
            defer layout.deinit();
            const element_count = source.tuple_element_count() orelse return error.UnsupportedMeasuredShape;
            if (measured.children.len != element_count or node.children.len != element_count) {
                return error.MeasuredChildCountMismatch;
            }
            for (0..element_count) |index| {
                const source_child = source.tuple_element_at(index) orelse return error.UnsupportedMeasuredShape;
                const field = facts.fields[index];
                var child_measured = measured.children[index];
                child_measured.slot_indirect = field.indirect;
                try bind_measured_node(allocator, &node.children[index], source_child, child_measured, field.offset);
                const child_facts = node.children[index].measured orelse return error.MeasuredChildMissing;
                if (child_facts.byte_size != field.byte_size or child_facts.alignment != field.alignment) {
                    return error.MeasuredFieldMismatch;
                }
            }
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = facts.byte_size,
                .alignment = facts.alignment,
                .slot_indirect = measured.slot_indirect,
                .indirect = facts.indirect,
            };
        },
        .variant => |facts| {
            if (source.kind() != .option and source.kind() != .result and source.kind() != .variant) {
                return error.MeasuredKindMismatch;
            }
            var layout = try wit_layout.LayoutPlan.variant(allocator, source, facts);
            defer layout.deinit();
            if (facts.cases.len != node.variant_cases.len or measured.children.len != node.children.len) {
                return error.MeasuredChildCountMismatch;
            }
            node.variant_tag_offset = std.math.add(u32, placement_offset orelse 0, facts.tag_offset) catch return error.OffsetOverflow;
            for (facts.cases, 0..) |measured_case, index| {
                const source_case = variant_case(source, node.kind, index) orelse return error.UnsupportedMeasuredShape;
                const node_case = &node.variant_cases[index];
                if (!std.mem.eql(u8, source_case.name, measured_case.name) or source_case.tag != measured_case.tag) {
                    return error.MeasuredFieldMismatch;
                }
                if ((source_case.payload != null) != measured_case.payload_required or
                    (measured_case.payload != null) != (node_case.payload_child != null))
                {
                    return error.MeasuredChildCountMismatch;
                }
                if (measured_case.payload) |payload| {
                    const child_index = node_case.payload_child orelse return error.MeasuredChildMissing;
                    const payload_offset = std.math.add(u32, placement_offset orelse 0, payload.offset) catch return error.OffsetOverflow;
                    try bind_measured_node(allocator, &node.children[child_index], source_case.payload.?, measured.children[child_index], payload_offset);
                    const child_facts = node.children[child_index].measured orelse return error.MeasuredChildMissing;
                    if (child_facts.byte_size != payload.byte_size or child_facts.alignment != payload.alignment) {
                        return error.MeasuredFieldMismatch;
                    }
                    node_case.payload_offset = payload_offset;
                    node_case.payload_byte_size = payload.byte_size;
                    node_case.payload_alignment = payload.alignment;
                    node_case.payload_core_type = payload.core_type;
                }
            }
            node.measured = .{
                .offset = placement_offset orelse 0,
                .byte_size = facts.byte_size,
                .alignment = facts.alignment,
                .slot_indirect = measured.slot_indirect,
                .indirect = facts.indirect,
            };
        },
    }
}

fn bind_measured_list_element(
    allocator: std.mem.Allocator,
    node: *MarshalNode,
    source: *const wit_types.AbiType,
    measured: MeasuredNode,
    placement_offset: u32,
) anyerror!void {
    if (source.kind() == .text or source.kind() == .list or source.kind() == .map or source.kind() == .tuple or source.kind() == .record or
        source.kind() == .option or source.kind() == .result or source.kind() == .variant)
    {
        try bind_measured_node(allocator, node, source, measured, 0);
        const facts = node.measured orelse return error.MeasuredChildMissing;
        if (facts.offset != 0) return error.MeasuredFieldMismatch;
        return;
    }
    if (source.kind() != .scalar or measured.children.len != 0) return error.UnsupportedMeasuredShape;
    const facts = switch (measured.layout) {
        .scalar => |value| value,
        else => return error.MeasuredKindMismatch,
    };
    const expected = wit_layout.scalar_list_element_measurement(source.scalar_kind() orelse return error.UnsupportedMeasuredShape);
    if (facts.byte_size != expected.byte_size or facts.alignment != expected.alignment or
        facts.core_type != expected.core_type or facts.offset != 0)
    {
        return error.MeasuredFieldMismatch;
    }
    node.measured = .{
        .offset = placement_offset,
        .byte_size = facts.byte_size,
        .alignment = facts.alignment,
        .core_type = facts.core_type,
    };
}

fn scalar_node(source: *const wit_types.AbiType, offset: u32) !MarshalNode {
    const scalar = source.scalar_kind() orelse return error.UnsupportedMarshalShape;
    const wide = switch (scalar) {
        .u64, .i64, .f64 => true,
        else => false,
    };
    return .{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .scalar_kind = scalar,
        .provisional_offset = offset,
        .provisional_size = if (wide) 8 else 4,
        .provisional_alignment = if (wide) 8 else 4,
        .children = &.{},
    };
}

fn canonical_alignment(source: *const wit_types.AbiType) !u32 {
    return switch (source.kind()) {
        .scalar => (try scalar_node(source, 0)).provisional_alignment,
        .text, .list, .map => 4,
        .record => {
            const field_count = source.record_field_count() orelse return error.UnsupportedMarshalShape;
            var alignment: u32 = 1;
            var index: usize = 0;
            while (index < field_count) : (index += 1) {
                const field = source.record_field_at(index) orelse return error.UnsupportedMarshalShape;
                alignment = @max(alignment, try canonical_alignment(field.value));
            }
            return alignment;
        },
        .tuple => {
            const element_count = source.tuple_element_count() orelse return error.UnsupportedMarshalShape;
            if (element_count == 0) return error.UnsupportedMarshalShape;
            var alignment: u32 = 1;
            for (0..element_count) |index| {
                const element = source.tuple_element_at(index) orelse return error.UnsupportedMarshalShape;
                alignment = @max(alignment, try canonical_alignment(element));
            }
            return alignment;
        },
        .option, .result, .variant => 4,
        .resource => error.ResourceBoundaryUnsupported,
        .unit => error.UnsupportedMarshalShape,
    };
}

fn align_up(value: u32, alignment: u32) u32 {
    if (alignment <= 1) return value;
    const remainder = value % alignment;
    return if (remainder == 0) value else value + (alignment - remainder);
}

fn deinit_node(allocator: std.mem.Allocator, node: MarshalNode) void {
    for (node.children) |child| deinit_node(allocator, child);
    if (node.children.len != 0) allocator.free(node.children);
    if (node.record_type_name) |name| allocator.free(name);
    if (node.aggregate_type_name) |name| allocator.free(name);
    for (node.variant_cases) |*case| allocator.free(case.name);
    if (node.variant_cases.len != 0) allocator.free(node.variant_cases);
}

test "marshal plan represents map as a pair-list node" {
    var key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var value = wit_types.AbiType.text(std.testing.allocator);
    defer value.deinit();
    var source = try wit_types.AbiType.map(std.testing.allocator, &key, &value);
    defer source.deinit();

    const plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-map@1.0.0",
        .world = "probe",
        .member = "api.lookup",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:4444444444444444444444444444444444444444444444444444444444444444",
    }, &source, .lower);
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.map, plan.root.kind);
    try std.testing.expectEqual(CanonicalShape.ptr_len, plan.root.canonical_shape);
    try std.testing.expectEqual(@as(usize, 2), plan.root.children.len);
    try std.testing.expectEqual(NodeKind.scalar, plan.root.children[0].kind);
    try std.testing.expectEqual(NodeKind.text, plan.root.children[1].kind);
    try std.testing.expectEqualStrings("map", plan.abi.arguments[0].source_type);
    try std.testing.expectEqualStrings("(i32,i32)", plan.abi.arguments[0].canonical_type);
}

test "marshal plan builds option and result variant nodes" {
    var value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var optional = try wit_types.AbiType.option(std.testing.allocator, &value);
    defer optional.deinit();
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var result = try wit_types.AbiType.result(std.testing.allocator, &text, &value);
    defer result.deinit();

    const option_plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-option@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:5555555555555555555555555555555555555555555555555555555555555555",
    }, &optional, .lower);
    defer deinit_sync_value_plan(std.testing.allocator, option_plan);
    try std.testing.expectEqual(NodeKind.option, option_plan.root.kind);
    try std.testing.expectEqual(@as(usize, 1), option_plan.root.children.len);
    try std.testing.expectEqual(@as(usize, 2), option_plan.root.variant_cases.len);
    try std.testing.expectEqual(@as(?usize, null), option_plan.root.variant_cases[0].payload_child);
    try std.testing.expectEqual(@as(?usize, 0), option_plan.root.variant_cases[1].payload_child);

    const result_plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-result@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:6666666666666666666666666666666666666666666666666666666666666666",
    }, &result, .lower);
    defer deinit_sync_value_plan(std.testing.allocator, result_plan);
    try std.testing.expectEqual(NodeKind.result, result_plan.root.kind);
    try std.testing.expectEqual(@as(usize, 2), result_plan.root.children.len);
    try std.testing.expectEqual(@as(?usize, 0), result_plan.root.variant_cases[0].payload_child);
    try std.testing.expectEqual(@as(?usize, 1), result_plan.root.variant_cases[1].payload_child);
    try std.testing.expectEqual(NodeKind.text, result_plan.root.children[0].kind);
    try std.testing.expectEqual(NodeKind.scalar, result_plan.root.children[1].kind);
}

test "marshal plan binds measured variant payload children" {
    var value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var optional = try wit_types.AbiType.option(std.testing.allocator, &value);
    defer optional.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-option-measured@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:7777777777777777777777777777777777777777777777777777777777777777",
    }, &optional, .lift, .{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &.{
                .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
                .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            },
        } },
        .children = &.{.{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } }},
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);
    try std.testing.expectEqual(NodeKind.option, plan.root.kind);
    try std.testing.expectEqual(@as(u32, 0), plan.root.variant_tag_offset);
    try std.testing.expectEqual(@as(?u32, 4), plan.root.variant_cases[1].payload_offset);
    try std.testing.expectEqual(@as(?u32, 4), plan.root.children[0].measured.?.offset);
}

test "marshal plan rejects variant measurement drift and unsupported payloads" {
    var value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var optional = try wit_types.AbiType.option(std.testing.allocator, &value);
    defer optional.deinit();

    const drift = build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-option-drift@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:8888888888888888888888888888888888888888888888888888888888888888",
    }, &optional, .lift, .{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &.{
                .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
                .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            },
        } },
        .children = &.{.{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } }},
    });
    try std.testing.expectError(error.MissingPayloadMetadata, drift);

    const invalid_offset = build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-option-offset@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:9999999999999999999999999999999999999999999999999999999999999999",
    }, &optional, .lift, .{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &.{
                .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
                .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 2, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            },
        } },
        .children = &.{.{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } }},
    });
    try std.testing.expectError(error.MisalignedOffset, invalid_offset);

    var resource = try wit_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer resource.deinit();
    var resource_option = try wit_types.AbiType.option(std.testing.allocator, &resource);
    defer resource_option.deinit();
    try std.testing.expectError(
        error.ResourceBoundaryUnsupported,
        build_sync_value_plan(std.testing.allocator, .{
            .package = "demo:marshal-resource-option@1.0.0",
            .world = "probe",
            .member = "api.read",
            .revision = "wit-resolver-v1",
            .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
        }, &resource_option, .lower),
    );
}

test "marshal plan flattens a scalar tuple for canonical lower" {
    var u32_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_value.deinit();
    var i64_value = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer i64_value.deinit();
    var f32_value = wit_types.AbiType.scalar(std.testing.allocator, .f32);
    defer f32_value.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{
        &u32_value,
        &i64_value,
        &f32_value,
    });
    defer source.deinit();

    const plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-tuple@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    }, &source, .lower);
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.tuple, plan.root.kind);
    try std.testing.expectEqual(@as(usize, 3), plan.root.children.len);
    try std.testing.expectEqualStrings("tuple", plan.abi.arguments[0].source_type);
    try std.testing.expectEqualStrings("(i32,i64,f32)", plan.abi.arguments[0].canonical_type);
    try std.testing.expectEqualSlices(component_abi.CanonicalWord, &.{ .i32, .i64, .f32 }, plan.canonical_signature.parameters);
    try std.testing.expectEqual(@as(usize, 0), plan.canonical_signature.results.len);
}

test "marshal plan flattens nested scalar tuples for canonical lift" {
    var u32_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_value.deinit();
    var i64_value = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer i64_value.deinit();
    var f64_value = wit_types.AbiType.scalar(std.testing.allocator, .f64);
    defer f64_value.deinit();
    var inner = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &i64_value, &f64_value });
    defer inner.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &u32_value, &inner });
    defer source.deinit();

    const plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-nested-tuple@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
    }, &source, .lift);
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.tuple, plan.root.kind);
    try std.testing.expectEqual(NodeKind.tuple, plan.root.children[1].kind);
    try std.testing.expectEqualStrings("tuple", plan.abi.results[0].source_type);
    try std.testing.expectEqualStrings("(i32,i64,f64)", plan.abi.results[0].canonical_type);
    try std.testing.expectEqualSlices(component_abi.CanonicalWord, &.{ .i32, .i64, .f64 }, plan.canonical_signature.results);
    try std.testing.expectEqual(@as(usize, 0), plan.canonical_signature.parameters.len);
}

test "marshal plan binds measured scalar tuple offsets and alignment" {
    var u32_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_value.deinit();
    var i64_value = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer i64_value.deinit();
    var f32_value = wit_types.AbiType.scalar(std.testing.allocator, .f32);
    defer f32_value.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &u32_value, &i64_value, &f32_value });
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-measured@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    }, &source, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 8, .byte_size = 8, .alignment = 8 },
                .{ .offset = 16, .byte_size = 4, .alignment = 4 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .f32 } } },
        },
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(@as(u32, 24), plan.root.measured.?.byte_size);
    try std.testing.expectEqual(@as(u32, 8), plan.root.measured.?.alignment);
    try std.testing.expectEqual(@as(u32, 8), plan.root.children[1].measured.?.offset);
    try std.testing.expectEqual(@as(u32, 16), plan.root.children[2].measured.?.offset);
}

test "marshal plan binds nested scalar tuple measurements" {
    var u32_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_value.deinit();
    var i64_value = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer i64_value.deinit();
    var f64_value = wit_types.AbiType.scalar(std.testing.allocator, .f64);
    defer f64_value.deinit();
    var inner = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &i64_value, &f64_value });
    defer inner.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &u32_value, &inner });
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-nested-tuple-measured@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    }, &source, .lift, .{
        .layout = .{ .tuple = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 8, .byte_size = 16, .alignment = 8 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{
                .layout = .{ .tuple = .{
                    .byte_size = 16,
                    .alignment = 8,
                    .fields = &.{
                        .{ .offset = 0, .byte_size = 8, .alignment = 8 },
                        .{ .offset = 8, .byte_size = 8, .alignment = 8 },
                    },
                } },
                .children = &.{
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .f64 } } },
                },
            },
        },
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(@as(u32, 8), plan.root.children[1].measured.?.offset);
    try std.testing.expectEqual(@as(u32, 8), plan.root.children[1].children[1].measured.?.offset);
}

test "marshal plan propagates tuple field indirect metadata before padded sibling" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-indirect@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    }, &source, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .indirect = .{
                        .core_words = &.{ .i32, .i64 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    },
                },
                .{ .offset = 8, .byte_size = 8, .alignment = 8, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expect(plan.root.children[0].measured.?.slot_indirect != null);
    try std.testing.expectEqual(@as(u32, 8), plan.root.children[1].measured.?.offset);
    try std.testing.expectEqualSlices(component_abi.CanonicalWord, &.{ .i32, .i64, .i64 }, plan.canonical_signature.parameters);
    try std.testing.expectEqual(@as(usize, 1), plan.recursive.?.linear_assets.len);
}

test "marshal plan rejects measured scalar tuple offset drift" {
    var u32_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_value.deinit();
    var i64_value = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer i64_value.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &u32_value, &i64_value });
    defer source.deinit();

    try std.testing.expectError(error.MisalignedOffset, build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-drift@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff",
    }, &source, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 4, .byte_size = 8, .alignment = 8 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    }));
}

test "marshal plan admits a tuple with a scalar byte list child" {
    var count = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var byte = wit_types.AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var bytes = try wit_types.AbiType.list(std.testing.allocator, &byte);
    defer bytes.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &count, &bytes });
    defer source.deinit();

    const plan = try build_sync_value_plan(std.testing.allocator, .{
        .package = "demo:marshal-tuple-list@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    }, &source, .lower);
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.tuple, plan.root.kind);
    try std.testing.expectEqual(NodeKind.list, plan.root.children[1].kind);
    try std.testing.expectEqualSlices(component_abi.CanonicalWord, &.{ .i32, .i32, .i32 }, plan.canonical_signature.parameters);
    try std.testing.expectEqualStrings("(i32,(i32,i32))", plan.abi.arguments[0].canonical_type);
}

test "marshal plan binds a tuple byte list child from measured facts" {
    var count = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var byte = wit_types.AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var bytes = try wit_types.AbiType.list(std.testing.allocator, &byte);
    defer bytes.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &count, &bytes });
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-list-measured@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:2222222222222222222222222222222222222222222222222222222222222222",
    }, &source, .lower, .{
        .layout = .{ .tuple = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 4, .byte_size = 8, .alignment = 4 },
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
                .capacity = 8,
                .accepted_lengths = &.{ 0, 8 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(@as(u32, 4), plan.root.children[1].measured.?.offset);
    try std.testing.expectEqual(@as(?u32, 0), plan.root.children[1].measured.?.pointer_offset);
    try std.testing.expectEqual(@as(?u32, 4), plan.root.children[1].measured.?.length_offset);
}

test "marshal plan binds measured text children in a list" {
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &text);
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-text-plan@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:2323232323232323232323232323232323232323232323232323232323232323",
    }, &source, .lower, .{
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
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.list, plan.root.kind);
    try std.testing.expectEqual(NodeKind.text, plan.root.children[0].kind);
    try std.testing.expectEqual(@as(?u32, 0), plan.root.children[0].measured.?.pointer_offset);
    try std.testing.expectEqual(@as(?u32, 4), plan.root.children[0].measured.?.length_offset);
}

test "marshal plan admits a list of scalar tuples" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i32);
    defer second.deinit();
    var element = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer element.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &element);
    defer source.deinit();

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-tuple-plan@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3636363636363636363636363636363636363636363636363636363636363636",
    }, &source, .lower, .{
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
        }},
    });
    defer deinit_sync_value_plan(std.testing.allocator, plan);
    try std.testing.expectEqual(NodeKind.list, plan.root.kind);
    try std.testing.expectEqual(NodeKind.tuple, plan.root.children[0].kind);
    try std.testing.expectEqual(@as(usize, 2), plan.root.children[0].children.len);
}

test "marshal plan admits a list of scalar options" {
    var payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer payload.deinit();
    var option = try wit_types.AbiType.option(std.testing.allocator, &payload);
    defer option.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &option);
    defer source.deinit();

    const measured = MeasuredNode{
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
    };

    const plan = try build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-option@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
    }, &source, .lower, measured);
    defer deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(NodeKind.list, plan.root.kind);
    try std.testing.expectEqual(NodeKind.option, plan.root.children[0].kind);
}
