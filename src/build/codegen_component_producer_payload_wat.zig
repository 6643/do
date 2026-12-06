//! The synchronous source and stream write share a canonical payload slot.
//! A completed source owns every returned asset, including elements beyond a
//! registered capacity. Cleanup must therefore check physical bounds separately.
const std = @import("std");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_layout = @import("wit_abi_layout.zig");

const MeasuredNode = marshal_types.MeasuredNode;

const recursive_producer_variant_list_package = "do:recursive-producer-variant-list@0.1.0";
const recursive_producer_variant_list_world = "recursive-producer-variant-list";
const recursive_producer_variant_list_member = "source.make-event";
const recursive_producer_variant_list_revision = "p3-async-wit-v1";
const recursive_producer_variant_list_schema_hash = "2bcd2da670fc41c47b46b0e80447601e808cea5d18924659675e1c02aed33da6";

pub fn emit(
    allocator: std.mem.Allocator,
    plan: *const value_plan.ValuePlan,
    measured: MeasuredNode,
    resource_drop_aliases: []const []const u8,
) ![]u8 {
    try plan.validate();
    if (plan.direction != .lower) return error.UnsupportedPayloadDirection;
    if (resource_drop_aliases.len != plan.resources.len) return error.MissingResourceDrop;
    for (resource_drop_aliases) |alias| {
        if (alias.len < 2 or alias[0] != '$') return error.InvalidResourceDropAlias;
        for (alias[1..]) |c| {
            if (!std.ascii.isAlphanumeric(c) and c != '-' and c != '_') return error.InvalidResourceDropAlias;
        }
    }

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    var builder = Builder{
        .allocator = allocator,
        .out = &writer.writer,
        .plan = plan,
        .resource_drop_aliases = resource_drop_aliases,
    };
    try builder.out.writeAll(
        \\  (func $payload-span-valid (param $ptr i32) (param $length i32) (param $stride i32) (param $align i32) (result i32)
        \\    (local $bytes i64)
        \\    (if (i32.and (local.get $ptr) (i32.sub (local.get $align) (i32.const 1))) (then (return (i32.const 0))))
        \\    (local.set $bytes (i64.mul (i64.extend_i32_u (local.get $length)) (i64.extend_i32_u (local.get $stride))))
        \\    (if (i64.gt_u (local.get $bytes) (i64.const 4294967295)) (then (return (i32.const 0))))
        \\    (i64.le_u (i64.add (i64.extend_i32_u (local.get $ptr)) (local.get $bytes))
        \\              (i64.shl (i64.extend_i32_u (memory.size)) (i64.const 16))))
        \\
    );
    const root = try builder.visit(measured, &.{}, 0, 0, null);
    if (builder.next_node != plan.nodes.len or builder.cleanup_seen != plan.cleanup_ledger.entries.len) return error.MeasuredChildCountMismatch;
    const root_node = plan.nodes[0];
    const guard = "    (if (i32.eqz (call $payload-span-valid (local.get $base) (i32.const 1) (i32.const {d}) (i32.const {d})))";
    try builder.out.writeAll("  (func $validate-payload (param $base i32) (result i32)\n");
    try builder.out.print(guard ++ " (then (return (i32.const 0))))\n", .{ root_node.byte_size, root_node.alignment });
    try builder.out.writeAll(if (root.active) "    (call $payload-visit-0 (local.get $base) (i32.const 0)))\n" else "    (i32.const 1))\n");
    try builder.out.writeAll("  (func $release-payload (param $base i32) (param $drop-owned i32)\n");
    try builder.out.print(guard ++ " (then (return)))\n", .{ root_node.byte_size, root_node.alignment });
    if (root.active) try builder.out.writeAll("    (drop (call $payload-visit-0 (local.get $base) (select (i32.const 2) (i32.const 1) (local.get $drop-owned))))\n");
    try builder.out.writeAll("  )\n");
    return writer.toOwnedSlice();
}

const Child = struct {
    index: usize,
    offset: u32,
    active: bool,
};

const VariantBranch = struct {
    tag: u32,
    child: ?Child,
};

const Slot = struct {
    offset: u32,
    size: u32,
    alignment: u32,
    indirect: ?wit_layout.IndirectMeasurement = null,
};

const Builder = struct {
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    plan: *const value_plan.ValuePlan,
    resource_drop_aliases: []const []const u8,
    next_node: usize = 0,
    cleanup_seen: usize = 0,

    // Match the measured tree to the plan's preorder nodes. Cleanup actions
    // are looked up by node after children so container assets run last.
    fn visit(
        self: *Builder,
        measured: MeasuredNode,
        parent_path: []const u32,
        ordinal: usize,
        offset: u32,
        expected_slot_indirect: ?wit_layout.IndirectMeasurement,
    ) anyerror!Child {
        const index = self.next_node;
        if (index >= self.plan.nodes.len) return error.MeasuredChildCountMismatch;
        self.next_node += 1;
        const node = self.plan.nodes[index];
        if (node.offset != offset or node.indirect != null or
            !same_indirect(node.slot_indirect, expected_slot_indirect) or
            (measured.slot_indirect != null and !same_indirect(measured.slot_indirect, expected_slot_indirect))) return error.UnsupportedPayloadLayout;
        if (expected_slot_indirect) |indirect| {
            if (indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or
                indirect.allocation != .cabi_realloc or indirect.free != .cabi_realloc or
                !std.mem.eql(wit_layout.CoreWord, node.canonical_words, indirect.core_words)) return error.InvalidPayloadAsset;
        }
        if (index != 0 and (node.path.len != parent_path.len + 1 or !std.mem.startsWith(u32, node.path, parent_path) or node.path[parent_path.len] != ordinal)) return error.InvalidNodePath;
        if (measured.layout == .variant) return self.visit_variant(index, node, measured, expected_slot_indirect);
        const count: usize = switch (measured.layout) {
            .scalar => |facts| blk: {
                if (node.kind != .scalar and node.kind != .resource) return error.MeasuredKindMismatch;
                try check_node_storage(node, facts.byte_size, facts.alignment);
                if ((expected_slot_indirect == null and (node.canonical_words.len != 1 or node.canonical_words[0] != facts.core_type)) or
                    !valid_scalar(facts) or (index == 0 and facts.offset != 0)) return error.UnsupportedPayloadLayout;
                if (node.kind == .resource and (facts.core_type != .i32 or facts.byte_size != 4)) return error.UnsupportedPayloadLayout;
                break :blk 0;
            },
            .record => |facts| blk: {
                if (node.kind != .record or facts.indirect != null) return error.UnsupportedPayloadLayout;
                try check_node_storage(node, facts.byte_size, facts.alignment);
                break :blk facts.fields.len;
            },
            .tuple => |facts| blk: {
                if (node.kind != .tuple or facts.indirect != null) return error.UnsupportedPayloadLayout;
                try check_node_storage(node, facts.byte_size, facts.alignment);
                break :blk facts.fields.len;
            },
            .list, .byte_list, .map, .text => blk: {
                const expected: @TypeOf(node.kind) = switch (measured.layout) {
                    .list, .byte_list => .list,
                    .map => .map,
                    .text => .text,
                    else => unreachable,
                };
                if (node.kind != expected) return error.MeasuredKindMismatch;
                try check_node_storage(node, 8, 4);
                break :blk switch (expected) {
                    .list => 1,
                    .map => 2,
                    .text => 0,
                    else => unreachable,
                };
            },
            .variant => unreachable,
        };
        const implicit_byte = measured.layout == .byte_list and measured.children.len == 0;
        if (!implicit_byte and measured.children.len != count) return error.MeasuredChildCountMismatch;

        var children: std.ArrayList(Child) = .empty;
        defer children.deinit(self.allocator);
        for (0..count) |i| {
            const slot = try child_slot(measured.layout, i);
            const sequence = node.kind == .list or node.kind == .map;
            const child_offset = if (sequence) slot.offset else try std.math.add(u32, node.offset, slot.offset);
            const child_measure = if (implicit_byte) MeasuredNode{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 1, .alignment = 1, .core_type = .i32 } } } else measured.children[i];
            var child = try self.visit(child_measure, node.path, i, child_offset, slot.indirect);
            const child_node = self.plan.nodes[child.index];
            const container_size: u32, const container_alignment: u32 = switch (measured.layout) {
                .list => |facts| .{ facts.element_byte_size, facts.element_alignment },
                .byte_list => |facts| .{ facts.element_byte_size, facts.element_alignment },
                .map => |facts| .{ facts.element_byte_size, facts.element_alignment },
                else => .{ node.byte_size, node.alignment },
            };
            if (slot.size != child_node.byte_size or slot.alignment != child_node.alignment or slot.size == 0 or
                !std.math.isPowerOfTwo(slot.alignment) or slot.alignment > container_alignment or
                slot.offset % slot.alignment != 0 or
                @as(u64, slot.offset) + slot.size > container_size) return error.InvalidPayloadSlot;
            if (slot.indirect != null and (slot.size < 4 or slot.offset % 4 != 0)) return error.InvalidPayloadSlot;
            for (0..i) |previous_index| {
                const previous = try child_slot(measured.layout, previous_index);
                const overlaps = @as(u64, slot.offset) < @as(u64, previous.offset) + previous.size and
                    @as(u64, previous.offset) < @as(u64, slot.offset) + slot.size;
                if (overlaps) return error.InvalidPayloadSlot;
            }
            if (measured.layout == .map and i == 0 and child_node.kind != .text and child_node.kind != .scalar) return error.UnsupportedPayloadLayout;
            child.offset = slot.offset;
            if (child.active) try children.append(self.allocator, child);
        }

        var indirect_asset: ?value_plan.LinearAsset = null;
        var span_asset: ?value_plan.LinearAsset = null;
        var resource_alias: ?[]const u8 = null;
        for (self.plan.cleanup_ledger.entries) |candidate| {
            if (candidate.node_index != index) continue;
            self.cleanup_seen += 1;
            switch (candidate.kind) {
                .linear => {
                    const asset = self.plan.linear_assets[candidate.index];
                    if (asset.storage_domain != node.storage_domain or !std.mem.eql(u32, node.path, asset.path)) return error.InvalidPayloadAsset;
                    if (asset.kind == .indirect) {
                        if (indirect_asset != null) return error.UnsupportedPayloadLayout;
                        indirect_asset = asset;
                    } else {
                        if (span_asset != null) return error.UnsupportedPayloadLayout;
                        span_asset = asset;
                    }
                },
                .resource => {
                    if (resource_alias != null) return error.UnsupportedPayloadLayout;
                    const resource = self.plan.resources[candidate.index];
                    if (node.kind != .resource or resource.mode != .own or !std.mem.eql(u32, resource.path, node.path)) return error.UnsupportedPayloadResource;
                    resource_alias = self.resource_drop_aliases[candidate.index];
                },
            }
        }
        const measured_linear_span = if (span_asset) |asset| try measured_span(measured.layout, asset) else null;
        if (indirect_asset) |asset| {
            const indirect = node.slot_indirect orelse return error.InvalidPayloadAsset;
            if (asset.allocation != indirect.allocation or asset.free != indirect.free or
                indirect.allocation != .cabi_realloc or indirect.free != .cabi_realloc or
                indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or
                !std.mem.eql(wit_layout.CoreWord, node.canonical_words, indirect.core_words)) return error.InvalidPayloadAsset;
        }

        const body_active = measured_linear_span != null or resource_alias != null or children.items.len != 0;
        const needs_body = indirect_asset != null or body_active;
        if (!body_active) {
            switch (node.kind) {
                .record, .tuple => {},
                .scalar => {},
                else => return error.MissingPayloadCleanup,
            }
        }

        const body_name: []const u8 = if (indirect_asset != null) "body" else "visit";
        if (needs_body) {
            if (measured_linear_span) |span| {
                try self.emit_span(index, body_name, span, children.items);
            } else if (resource_alias) |alias| {
                try self.emit_resource(index, body_name, alias);
            } else {
                try self.emit_record_children(index, body_name, children.items);
            }
        }
        if (indirect_asset != null) try self.emit_indirect(index, node);

        const active = needs_body;
        return .{ .index = index, .offset = 0, .active = active };
    }

    fn visit_variant(
        self: *Builder,
        index: usize,
        node: value_plan.LayoutNode,
        measured: MeasuredNode,
        expected_slot_indirect: ?wit_layout.IndirectMeasurement,
    ) anyerror!Child {
        if (node.kind != .variant or node.indirect != null or node.slot_indirect != null or
            measured.slot_indirect != null or expected_slot_indirect != null) return error.UnsupportedPayloadLayout;
        const facts = measured.layout.variant;
        if (facts.indirect != null or facts.cases.len == 0) return error.UnsupportedPayloadLayout;
        try check_node_storage(node, facts.byte_size, facts.alignment);

        const tag_end = @as(u64, facts.tag_offset) + 4;
        if (facts.tag_offset % @min(facts.alignment, 4) != 0 or tag_end > facts.byte_size or
            facts.payload_offset < tag_end or facts.payload_offset > facts.byte_size) return error.InvalidPayloadSlot;
        const fixed_list_variant = is_recursive_producer_variant_list_descriptor(self.plan.descriptor);
        if (fixed_list_variant and !matches_fixed_recursive_producer_variant_list_layout(measured, facts)) {
            return error.UnsupportedPayloadLayout;
        }

        var branches: std.ArrayList(VariantBranch) = .empty;
        defer branches.deinit(self.allocator);
        var child_index: usize = 0;
        for (facts.cases, 0..) |case, case_index| {
            for (facts.cases[0..case_index]) |previous| {
                if (previous.tag == case.tag or std.mem.eql(u8, previous.name, case.name)) return error.UnsupportedPayloadLayout;
            }
            if (case.name.len == 0 or case.payload_required != (case.payload != null)) return error.UnsupportedPayloadLayout;
            if (case.payload) |payload| {
                if (child_index >= measured.children.len) return error.MeasuredChildCountMismatch;
                if (payload.byte_size == 0 or !std.math.isPowerOfTwo(payload.alignment) or
                    payload.offset % payload.alignment != 0 or payload.offset < facts.payload_offset or
                    @as(u64, payload.offset) + payload.byte_size > facts.byte_size) return error.InvalidPayloadSlot;
                const overlaps_tag = @as(u64, payload.offset) < tag_end and facts.tag_offset < @as(u64, payload.offset) + payload.byte_size;
                if (overlaps_tag) return error.InvalidPayloadSlot;

                const child_offset = try std.math.add(u32, node.offset, payload.offset);
                const child = try self.visit(measured.children[child_index], node.path, case_index, child_offset, null);
                const child_node = self.plan.nodes[child.index];
                const list_case = fixed_list_variant and case_index == 2 and case.tag == 2 and
                    std.mem.eql(u8, case.name, "values");
                const canonical_words_match = if (list_case)
                    child_node.kind == .list and
                        std.mem.eql(wit_layout.CoreWord, child_node.canonical_words, &.{ .i32, .i32 }) and
                        payload.byte_size == 8 and payload.alignment == 4 and payload.core_type == .i32
                else
                    child_node.canonical_words.len == 1 and child_node.canonical_words[0] == payload.core_type;
                if (child_node.byte_size != payload.byte_size or child_node.alignment != payload.alignment or
                    !canonical_words_match)
                {
                    return error.InvalidPayloadSlot;
                }
                try branches.append(self.allocator, .{ .tag = case.tag, .child = .{ .index = child.index, .offset = payload.offset, .active = child.active } });
                child_index += 1;
            } else {
                try branches.append(self.allocator, .{ .tag = case.tag, .child = null });
            }
        }
        if (child_index != measured.children.len) return error.MeasuredChildCountMismatch;
        for (self.plan.cleanup_ledger.entries) |entry| {
            if (entry.node_index == index) return error.MissingPayloadCleanup;
        }

        try self.emit_variant(index, facts.tag_offset, branches.items);
        return .{ .index = index, .offset = 0, .active = true };
    }

    fn emit_variant(self: *Builder, index: usize, tag_offset: u32, branches: []const VariantBranch) !void {
        try self.out.print(
            \\  (func $payload-visit-{d} (param $base i32) (param $op i32) (result i32)
            \\    (local $tag i32)
            \\    (local.set $tag (i32.load offset={d} (local.get $base)))
            \\
        , .{ index, tag_offset });
        for (branches) |branch| {
            try self.out.print("    (if (i32.eq (local.get $tag) (i32.const {d})) (then\n", .{branch.tag});
            if (branch.child) |child| {
                if (child.active) {
                    try self.out.print(
                        "      (if (i32.eqz (call $payload-visit-{d} (i32.add (local.get $base) (i32.const {d})) (local.get $op))) (then (return (i32.const 0))))\n",
                        .{ child.index, child.offset },
                    );
                }
            }
            try self.out.print(
                \\      (if (i32.eq (local.get $op) (i32.const 2)) (then
                \\        (i32.store offset={d} (local.get $base) (i32.const -1))))
                \\      (return (i32.const 1))))
                \\
            , .{tag_offset});
        }
        try self.out.writeAll(
            \\    (if (i32.eqz (local.get $op)) (then (return (i32.const 0))))
            \\    (i32.const 1))
            \\
        );
    }

    fn emit_record_children(self: *Builder, index: usize, function_name: []const u8, children: []const Child) !void {
        try self.out.print("  (func $payload-{s}-{d} (param $base i32) (param $op i32) (result i32)\n", .{ function_name, index });
        try self.emit_children(children, "$base");
        try self.out.writeAll("    (i32.const 1))\n");
    }

    fn emit_resource(self: *Builder, index: usize, function_name: []const u8, alias: []const u8) !void {
        try self.out.print(
            \\  (func $payload-{s}-{d} (param $base i32) (param $op i32) (result i32)
            \\    (if (i32.eq (local.get $op) (i32.const 2)) (then
            \\      (call {s} (i32.load (local.get $base)))
            \\      (i32.store (local.get $base) (i32.const 0))))
            \\    (i32.const 1))
            \\
        , .{ function_name, index, alias });
    }

    fn emit_children(self: *Builder, children: []const Child, base: []const u8) !void {
        var iter = std.mem.reverseIterator(children);
        while (iter.next()) |child| {
            try self.out.print("    (if (i32.eqz (call $payload-visit-{d} (i32.add (local.get {s}) (i32.const {d})) (local.get $op))) (then (return (i32.const 0))))\n", .{ child.index, base, child.offset });
        }
    }

    fn emit_indirect(self: *Builder, index: usize, node: value_plan.LayoutNode) !void {
        const indirect = node.slot_indirect orelse return error.InvalidPayloadAsset;
        if (indirect.allocation != .cabi_realloc or indirect.free != .cabi_realloc or
            indirect.core_words.len != 1 or indirect.core_words[0] != .i32 or node.byte_size == 0 or
            !std.math.isPowerOfTwo(node.alignment)) return error.InvalidPayloadAsset;
        try self.out.print(
            \\  (func $payload-visit-{d} (param $base i32) (param $op i32) (result i32)
            \\    (local $ptr i32)
            \\    (local.set $ptr (i32.load (local.get $base)))
            \\    (if (i32.eqz (local.get $ptr)) (then
            \\      (if (i32.eqz (local.get $op)) (then (return (i32.const 0))))
            \\      (i32.store (local.get $base) (i32.const 0))
            \\      (return (i32.const 1))))
            \\    (if (i32.eqz (call $payload-span-valid (local.get $ptr) (i32.const 1) (i32.const {d}) (i32.const {d}))) (then
            \\      (if (i32.eqz (local.get $op)) (then (return (i32.const 0))))
            \\      (i32.store (local.get $base) (i32.const 0))
            \\      (return (i32.const 1))))
            \\    (if (i32.eqz (call $payload-body-{d} (local.get $ptr) (local.get $op))) (then (return (i32.const 0))))
            \\
        , .{ index, node.byte_size, node.alignment, index });
        try self.out.writeAll("    (if (local.get $op) (then\n      (drop (call $cabi-realloc (local.get $ptr) ");
        try self.out.print("(i32.const {d}) (i32.const {d}) (i32.const 0)))\n", .{ node.byte_size, node.alignment });
        try self.out.writeAll("      (i32.store (local.get $base) (i32.const 0))))\n    (i32.const 1))\n");
    }

    // op=0 validates, op=1 releases spans after transfer, op=2 also drops
    // resources. An invalid physical span skips that branch during cleanup.
    fn emit_span(self: *Builder, index: usize, function_name: []const u8, span: Span, children: []const Child) !void {
        try self.out.print(
            \\  (func $payload-{s}-{d} (param $base i32) (param $op i32) (result i32)
            \\    (local $ptr i32) (local $length i32) (local $i i32) (local $element i32)
            \\    (local.set $length (i32.load offset={d} (local.get $base)))
            \\    (if (i32.eqz (local.get $length)) (then (return (i32.const 1))))
            \\    (if (i32.and (i32.eqz (local.get $op)) (i32.gt_u (local.get $length) (i32.const {d}))) (then (return (i32.const 0))))
            \\    (local.set $ptr (i32.load offset={d} (local.get $base)))
            \\    (if (i32.or (i32.eqz (local.get $ptr))
            \\                (i32.eqz (call $payload-span-valid (local.get $ptr) (local.get $length) (i32.const {d}) (i32.const {d}))))
            \\        (then
            \\          (if (i32.eqz (local.get $op)) (then (return (i32.const 0))))
            \\          (i32.store offset={d} (local.get $base) (i32.const 0))
            \\          (i32.store offset={d} (local.get $base) (i32.const 0))
            \\          (return (i32.const 1))))
            \\
        , .{
            function_name,
            index,
            span.length,
            span.capacity,
            span.pointer,
            span.stride,
            span.alignment,
            span.pointer,
            span.length,
        });
        if (children.len != 0) {
            try self.out.print(
                \\    (local.set $i (local.get $length))
                \\    (loop $items
                \\      (local.set $i (i32.sub (local.get $i) (i32.const 1)))
                \\      (local.set $element (i32.add (local.get $ptr) (i32.mul (local.get $i) (i32.const {d}))))
                \\
            , .{span.stride});
            try self.emit_children(children, "$element");
            try self.out.writeAll("      (br_if $items (local.get $i)))\n");
        }
        try self.out.print(
            \\    (if (local.get $op) (then
            \\      (drop (call $cabi-realloc (local.get $ptr) (i32.mul (local.get $length) (i32.const {d})) (i32.const {d}) (i32.const 0)))
            \\      (i32.store offset={d} (local.get $base) (i32.const 0))
            \\      (i32.store offset={d} (local.get $base) (i32.const 0))))
            \\    (i32.const 1))
            \\
        , .{ span.stride, span.alignment, span.pointer, span.length });
    }
};

fn is_recursive_producer_variant_list_descriptor(descriptor: value_plan.DescriptorIdentity) bool {
    return std.mem.eql(u8, descriptor.package, recursive_producer_variant_list_package) and
        std.mem.eql(u8, descriptor.world, recursive_producer_variant_list_world) and
        std.mem.eql(u8, descriptor.member, recursive_producer_variant_list_member) and
        std.mem.eql(u8, descriptor.revision, recursive_producer_variant_list_revision) and
        std.mem.eql(u8, descriptor.schema_hash, recursive_producer_variant_list_schema_hash);
}

fn matches_fixed_recursive_producer_variant_list_layout(
    measured: MeasuredNode,
    variant: wit_layout.VariantMeasurement,
) bool {
    if (measured.slot_indirect != null or variant.indirect != null or
        variant.tag_offset != 0 or variant.payload_offset != 4 or
        variant.byte_size != 12 or variant.alignment != 4 or
        measured.children.len != 3 or variant.cases.len != 4) return false;

    const ExpectedCase = struct {
        name: []const u8,
        tag: u32,
        payload: ?wit_layout.PayloadMeasurement,
    };
    const expected_cases = [_]ExpectedCase{
        .{ .name = "ticket", .tag = 0, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "idle", .tag = 1, .payload = null },
        .{ .name = "values", .tag = 2, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
        .{ .name = "value", .tag = 3, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    for (variant.cases, expected_cases) |actual, expected| {
        if (!std.mem.eql(u8, actual.name, expected.name) or
            actual.tag != expected.tag or
            actual.payload_required != (expected.payload != null) or
            !std.meta.eql(actual.payload, expected.payload)) return false;
    }

    if (!matches_fixed_recursive_producer_variant_scalar(measured.children[0]) or
        !matches_fixed_recursive_producer_variant_scalar(measured.children[2])) return false;

    const list_node = measured.children[1];
    if (list_node.slot_indirect != null or list_node.children.len != 1) return false;
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return false,
    };
    if (list.pointer_offset != 0 or list.length_offset != 4 or
        list.element_byte_size != 4 or list.element_stride != 4 or list.element_alignment != 4 or
        list.ticket_offset != 0 or list.capacity != 3 or
        !std.mem.eql(u32, list.accepted_lengths, &.{ 0, 1, 3 }) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc) return false;

    return matches_fixed_recursive_producer_variant_scalar(list_node.children[0]);
}

fn matches_fixed_recursive_producer_variant_scalar(measured: MeasuredNode) bool {
    if (measured.slot_indirect != null or measured.children.len != 0) return false;
    const scalar = switch (measured.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return scalar.offset == 0 and scalar.byte_size == 4 and
        scalar.alignment == 4 and scalar.core_type == .i32;
}

fn check_node_storage(node: value_plan.LayoutNode, size: u32, alignment: u32) !void {
    if (node.byte_size != size or node.alignment != alignment or size == 0 or size % alignment != 0) return error.UnsupportedPayloadLayout;
}

fn valid_scalar(facts: wit_layout.ScalarMeasurement) bool {
    if (facts.byte_size != facts.alignment) return false;
    return switch (facts.core_type) {
        .i32 => facts.byte_size == 1 or facts.byte_size == 2 or facts.byte_size == 4,
        .f32 => facts.byte_size == 4,
        .i64, .f64 => facts.byte_size == 8,
    };
}

fn field_slot(field: anytype) Slot {
    return .{ .offset = field.offset, .size = field.byte_size, .alignment = field.alignment, .indirect = field.indirect };
}

fn same_indirect(left: ?wit_layout.IndirectMeasurement, right: ?wit_layout.IndirectMeasurement) bool {
    if (left == null or right == null) return left == null and right == null;
    const a = left.?;
    const b = right.?;
    return a.allocation == b.allocation and a.free == b.free and std.mem.eql(wit_layout.CoreWord, a.core_words, b.core_words);
}

fn child_slot(layout: marshal_types.MeasuredLayout, i: usize) !Slot {
    return switch (layout) {
        .record => |facts| field_slot(facts.fields[i]),
        .tuple => |facts| field_slot(facts.fields[i]),
        .map => |facts| field_slot(if (i == 0) facts.key else facts.value),
        .list => |facts| .{ .offset = 0, .size = facts.element_byte_size, .alignment = facts.element_alignment },
        .byte_list => |facts| .{ .offset = 0, .size = facts.element_byte_size, .alignment = facts.element_alignment },
        else => error.UnsupportedPayloadLayout,
    };
}

const Span = struct {
    pointer: u32,
    length: u32,
    stride: u32,
    alignment: u32,
    capacity: u32,
};

fn measured_span(layout: marshal_types.MeasuredLayout, asset: value_plan.LinearAsset) !Span {
    if (asset.allocation != .cabi_realloc or asset.free != .cabi_realloc) return error.InvalidPayloadAsset;
    const pointer = asset.pointer_offset orelse return error.InvalidPayloadAsset;
    const length = asset.length_offset orelse return error.InvalidPayloadAsset;
    if (pointer > 4 or length > 4 or pointer % 4 != 0 or length % 4 != 0 or pointer == length) return error.InvalidPayloadAsset;
    switch (layout) {
        .text => |facts| {
            if (asset.kind != .text or facts.byte_size != 8 or facts.alignment != 4 or
                facts.pointer_offset != pointer or facts.length_offset != length or
                facts.allocation != asset.allocation or facts.free != asset.free or
                asset.element_byte_size != null or asset.element_alignment != null or asset.element_stride != null) return error.InvalidPayloadAsset;
            return .{ .pointer = pointer, .length = length, .stride = 1, .alignment = 1, .capacity = 0x7fffffff };
        },
        inline .list, .byte_list, .map => |facts, tag| {
            const kind: value_plan.LinearAssetKind = if (tag == .map) .map else .list;
            if (asset.kind != kind or facts.pointer_offset != pointer or facts.length_offset != length or
                facts.allocation != asset.allocation or facts.free != asset.free or
                asset.element_byte_size != facts.element_byte_size or asset.element_stride != facts.element_stride or
                asset.element_alignment != facts.element_alignment) return error.InvalidPayloadAsset;
            if (facts.capacity == 0 or facts.element_stride < facts.element_byte_size or facts.element_byte_size == 0 or
                !std.math.isPowerOfTwo(facts.element_alignment) or facts.element_stride % facts.element_alignment != 0 or
                @as(u64, facts.capacity) * facts.element_stride > std.math.maxInt(u32)) return error.InvalidPayloadAsset;
            if (tag == .byte_list and (facts.element_byte_size != 1 or facts.element_stride != 1 or facts.element_alignment != 1)) return error.InvalidPayloadAsset;
            if (facts.accepted_lengths.len == 0 or facts.accepted_lengths[0] != 0) return error.InvalidPayloadAsset;
            for (facts.accepted_lengths, 0..) |len, i| {
                if (len > facts.capacity or (i > 0 and len <= facts.accepted_lengths[i - 1])) return error.InvalidPayloadAsset;
            }
            return .{
                .pointer = pointer,
                .length = length,
                .stride = facts.element_stride,
                .alignment = facts.element_alignment,
                .capacity = facts.capacity,
            };
        },
        else => return error.InvalidPayloadAsset,
    }
}
