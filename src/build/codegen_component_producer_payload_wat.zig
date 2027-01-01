//! The synchronous source and stream write share a canonical payload slot.
//! A completed source owns every returned asset, including elements beyond a
//! registered capacity. Cleanup must therefore check physical bounds separately.
const std = @import("std");
const manifest = @import("p3_async_manifest.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_layout = @import("wit_abi_layout.zig");

const MeasuredNode = marshal_types.MeasuredNode;

pub fn emit(
    allocator: std.mem.Allocator,
    plan: *const value_plan.ValuePlan,
    measured: MeasuredNode,
    resource_drop_aliases: []const []const u8,
) ![]u8 {
    try plan.validate();
    if (plan.direction != .lower) return error.UnsupportedPayloadDirection;
    if (resource_drop_aliases.len != plan.resources.len) return error.MissingResourceDrop;
    if (manifest.recursive_producer_variant_wit(plan.descriptor.package) != null and
        !manifest.fixed_recursive_producer_variant_layout_matches(plan.descriptor.package, measured))
        return error.UnsupportedPayloadLayout;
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

const VariantCaseChild = struct {
    source_case_index: usize,
    payload: wit_layout.PayloadMeasurement,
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
                if (expected == .list and expected_slot_indirect == null and
                    !std.mem.eql(wit_layout.CoreWord, node.canonical_words, &.{ .i32, .i32 }))
                    return error.InvalidPayloadSlot;
                try check_node_storage(node, 8, 4);
                break :blk switch (expected) {
                    .list => 1,
                    .map => 2,
                    .text => 0,
                    else => unreachable,
                };
            },
            .variant => |facts| blk: {
                if (node.kind != .option and node.kind != .result and node.kind != .variant) return error.MeasuredKindMismatch;
                if (facts.indirect != null or
                    ((node.kind == .option or node.kind == .result) and facts.cases.len != 2)) return error.UnsupportedPayloadLayout;
                const payload_count = try variant_payload_count(facts);
                try check_node_storage(node, facts.byte_size, facts.alignment);
                break :blk payload_count;
            },
        };
        const implicit_byte = measured.layout == .byte_list and measured.children.len == 0;
        if (!implicit_byte and measured.children.len != count) return error.MeasuredChildCountMismatch;

        var variant_children: []?Child = &.{};
        if (measured.layout == .variant) {
            variant_children = try self.allocator.alloc(?Child, measured.layout.variant.cases.len);
            @memset(variant_children, null);
        }
        defer if (variant_children.len != 0) self.allocator.free(variant_children);

        var children: std.ArrayList(Child) = .empty;
        defer children.deinit(self.allocator);
        for (0..count) |i| {
            var child_ordinal = i;
            const slot = if (measured.layout == .variant) blk: {
                const variant_child = variant_payload_case_at(measured.layout.variant.cases, i) orelse
                    return error.MeasuredChildCountMismatch;
                child_ordinal = variant_child.source_case_index;
                break :blk Slot{
                    .offset = variant_child.payload.offset,
                    .size = variant_child.payload.byte_size,
                    .alignment = variant_child.payload.alignment,
                };
            } else try child_slot(measured.layout, i);
            const sequence = node.kind == .list or node.kind == .map;
            const child_offset = if (sequence) slot.offset else try std.math.add(u32, node.offset, slot.offset);
            const child_measure = if (implicit_byte) MeasuredNode{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 1, .alignment = 1, .core_type = .i32 } } } else measured.children[i];
            var child = try self.visit(child_measure, node.path, child_ordinal, child_offset, slot.indirect);
            const child_node = self.plan.nodes[child.index];
            if (measured.layout == .variant and child_measure.layout == .scalar) {
                const payload = measured.layout.variant.cases[child_ordinal].payload orelse
                    return error.MeasuredChildCountMismatch;
                if (payload.core_type != child_measure.layout.scalar.core_type) return error.UnsupportedPayloadLayout;
            }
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
            if (measured.layout != .variant) {
                for (0..i) |previous_index| {
                    const previous = try child_slot(measured.layout, previous_index);
                    const overlaps = @as(u64, slot.offset) < @as(u64, previous.offset) + previous.size and
                        @as(u64, previous.offset) < @as(u64, slot.offset) + slot.size;
                    if (overlaps) return error.InvalidPayloadSlot;
                }
            }
            if (measured.layout == .map and i == 0 and child_node.kind != .text and child_node.kind != .scalar) return error.UnsupportedPayloadLayout;
            child.offset = slot.offset;
            if (measured.layout == .variant) variant_children[child_ordinal] = child;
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

        const is_variant = node.kind == .option or node.kind == .result or node.kind == .variant;
        const body_active = measured_linear_span != null or resource_alias != null or children.items.len != 0 or is_variant;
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
            } else if (measured.layout == .variant) {
                try self.emit_variant(index, measured.layout.variant, variant_children);
            } else {
                try self.emit_record_children(index, body_name, children.items);
            }
        }
        if (indirect_asset != null) try self.emit_indirect(index, node);

        const active = needs_body;
        return .{ .index = index, .offset = 0, .active = active };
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

    fn emit_variant(
        self: *Builder,
        index: usize,
        facts: wit_layout.VariantMeasurement,
        case_children: []const ?Child,
    ) !void {
        if (case_children.len != facts.cases.len) return error.MeasuredChildCountMismatch;
        const fixed_root_variant = index == 0 and
            manifest.recursive_producer_variant_wit(self.plan.descriptor.package) != null;
        var max_tag: u32 = 0;
        for (facts.cases) |case| max_tag = @max(max_tag, case.tag);
        try self.out.print(
            \\  (func $payload-visit-{d} (param $base i32) (param $op i32) (result i32)
            \\    (local $tag i32)
            \\    (local.set $tag ({s} offset={d} (local.get $base)))
        , .{ index, variant_tag_load_instruction(max_tag), facts.tag_offset });
        for (facts.cases, case_children) |case, maybe_child| {
            try self.out.print("    (if (i32.eq (local.get $tag) (i32.const {d})) (then\n", .{case.tag});
            if (case.payload) |payload| {
                const child = maybe_child orelse return error.MeasuredChildCountMismatch;
                if (child.active) {
                    const active_child = [_]Child{child};
                    try self.emit_children(&active_child, "$base");
                } else if (self.plan.nodes[child.index].kind == .scalar) {
                    const load = try variant_scalar_load_instruction(payload.core_type, payload.byte_size);
                    try self.out.print(
                        "      (if (i32.eqz (local.get $op)) (then (drop ({s} offset={d} (local.get $base)))))\n",
                        .{ load, payload.offset },
                    );
                }
            } else if (maybe_child != null) {
                return error.MeasuredChildCountMismatch;
            }
            if (fixed_root_variant) {
                try self.out.print(
                    \\      (if (i32.eq (local.get $op) (i32.const 2)) (then
                    \\        (i32.store8 offset={d} (local.get $base) (i32.const 255))))
                    \\
                , .{facts.tag_offset});
            }
            try self.out.writeAll("      (return (i32.const 1))))\n");
        }
        if (fixed_root_variant) {
            try self.out.writeAll("    (i32.ne (local.get $op) (i32.const 0)))\n");
        } else {
            try self.out.writeAll("    unreachable\n  )\n");
        }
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

fn variant_payload_count(facts: wit_layout.VariantMeasurement) !usize {
    if (facts.cases.len == 0 or !std.math.isPowerOfTwo(facts.alignment) or
        facts.byte_size == 0 or facts.byte_size % facts.alignment != 0 or facts.payload_offset > facts.byte_size or
        facts.tag_offset % @min(facts.alignment, 4) != 0 or
        @as(u64, facts.tag_offset) + 4 > facts.byte_size) return error.UnsupportedPayloadLayout;

    const tag_end = @as(u64, facts.tag_offset) + 4;
    var payload_count: usize = 0;
    for (facts.cases, 0..) |case, case_index| {
        if (case.name.len == 0 or case.payload_required != (case.payload != null)) return error.UnsupportedPayloadLayout;
        for (facts.cases[0..case_index]) |previous| {
            if (previous.tag == case.tag or std.mem.eql(u8, previous.name, case.name)) return error.UnsupportedPayloadLayout;
        }
        if (case.payload) |payload| {
            if (payload.byte_size == 0 or !std.math.isPowerOfTwo(payload.alignment) or
                payload.offset % payload.alignment != 0 or payload.offset < facts.payload_offset or
                @as(u64, payload.offset) + payload.byte_size > facts.byte_size) return error.UnsupportedPayloadLayout;
            const payload_end = @as(u64, payload.offset) + payload.byte_size;
            if (@as(u64, payload.offset) < tag_end and @as(u64, facts.tag_offset) < payload_end) return error.UnsupportedPayloadLayout;
            payload_count += 1;
        }
    }
    return payload_count;
}

fn variant_payload_case_at(cases: []const wit_layout.VariantCaseMeasurement, payload_ordinal: usize) ?VariantCaseChild {
    var current_payload_ordinal: usize = 0;
    for (cases, 0..) |case, source_case_index| {
        const payload = case.payload orelse continue;
        if (current_payload_ordinal == payload_ordinal) return .{ .source_case_index = source_case_index, .payload = payload };
        current_payload_ordinal += 1;
    }
    return null;
}

fn variant_tag_load_instruction(max_tag: u32) []const u8 {
    if (max_tag <= 0xff) return "i32.load8_u";
    if (max_tag <= 0xffff) return "i32.load16_u";
    return "i32.load";
}

fn variant_scalar_load_instruction(core_type: wit_layout.CoreWord, byte_size: u32) ![]const u8 {
    return switch (core_type) {
        .i32 => switch (byte_size) {
            1 => "i32.load8_u",
            2 => "i32.load16_u",
            4 => "i32.load",
            else => error.UnsupportedPayloadLayout,
        },
        .i64 => if (byte_size == 8) "i64.load" else error.UnsupportedPayloadLayout,
        .f32 => if (byte_size == 4) "f32.load" else error.UnsupportedPayloadLayout,
        .f64 => if (byte_size == 8) "f64.load" else error.UnsupportedPayloadLayout,
    };
}

fn check_node_storage(node: value_plan.LayoutNode, size: u32, alignment: u32) !void {
    if (node.byte_size != size or node.alignment != alignment or size == 0 or size % alignment != 0) return error.UnsupportedPayloadLayout;
}

fn option_u32_layout_matches(node: value_plan.LayoutNode, facts: wit_layout.VariantMeasurement) bool {
    if (node.kind != .option or node.byte_size != 8 or node.alignment != 4 or
        facts.tag_offset != 0 or facts.payload_offset != 4 or facts.byte_size != 8 or facts.alignment != 4 or
        facts.indirect != null or facts.cases.len != 2) return false;

    const none = facts.cases[0];
    const some = facts.cases[1];
    const payload = some.payload orelse return false;
    const expected_words = [_]wit_layout.CoreWord{ .i32, .i32 };

    return std.mem.eql(u8, none.name, "none") and none.tag == 0 and !none.payload_required and none.payload == null and
        std.mem.eql(u8, some.name, "some") and some.tag == 1 and some.payload_required and
        payload.offset == 4 and payload.byte_size == 4 and payload.alignment == 4 and payload.core_type == .i32 and
        std.mem.eql(wit_layout.CoreWord, node.canonical_words, &expected_words);
}

fn option_text_layout_matches(
    plan: *const value_plan.ValuePlan,
    node: value_plan.LayoutNode,
    measured: MeasuredNode,
    facts: wit_layout.VariantMeasurement,
) bool {
    if (node.kind != .option or node.offset != 0 or node.byte_size != 12 or node.alignment != 4 or
        node.slot_indirect != null or node.indirect != null or facts.tag_offset != 0 or
        facts.payload_offset != 4 or facts.byte_size != 12 or facts.alignment != 4 or
        facts.indirect != null or facts.cases.len != 2 or measured.slot_indirect != null or
        measured.children.len != 1 or plan.nodes.len != 2)
    {
        return false;
    }

    const none = facts.cases[0];
    const some = facts.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required)
    {
        return false;
    }
    const payload = some.payload orelse return false;
    const root_words = [_]wit_layout.CoreWord{ .i32, .i32, .i32 };
    const child_words = [_]wit_layout.CoreWord{ .i32, .i32 };
    const child = plan.nodes[1];
    if (payload.offset != 4 or payload.byte_size != 8 or payload.alignment != 4 or payload.core_type != .i32 or
        !std.mem.eql(wit_layout.CoreWord, node.canonical_words, &root_words) or
        child.kind != .text or child.offset != 4 or child.byte_size != 8 or child.alignment != 4 or
        child.slot_indirect != null or child.indirect != null or
        !std.mem.eql(wit_layout.CoreWord, child.canonical_words, &child_words))
    {
        return false;
    }

    const text_node = measured.children[0];
    if (text_node.slot_indirect != null or text_node.children.len != 0) return false;
    const text = switch (text_node.layout) {
        .text => |layout| layout,
        else => return false,
    };
    return text.pointer_offset == 0 and text.length_offset == 4 and text.byte_size == 8 and
        text.alignment == 4 and text.allocation == .cabi_realloc and text.free == .cabi_realloc;
}

fn option_list_layout_matches(
    plan: *const value_plan.ValuePlan,
    node: value_plan.LayoutNode,
    measured: MeasuredNode,
    facts: wit_layout.VariantMeasurement,
) bool {
    if (node.kind != .option or node.offset != 0 or node.byte_size != 12 or node.alignment != 4 or
        node.slot_indirect != null or node.indirect != null or facts.tag_offset != 0 or
        facts.payload_offset != 4 or facts.byte_size != 12 or facts.alignment != 4 or
        facts.indirect != null or facts.cases.len != 2 or measured.slot_indirect != null or
        measured.children.len != 1 or plan.nodes.len != 3 or plan.linear_assets.len != 1 or
        plan.resources.len != 0 or plan.cleanup_ledger.entries.len != 1)
    {
        return false;
    }

    const none = facts.cases[0];
    const some = facts.cases[1];
    if (!std.mem.eql(u8, none.name, "none") or none.tag != 0 or none.payload_required or none.payload != null or
        !std.mem.eql(u8, some.name, "some") or some.tag != 1 or !some.payload_required)
    {
        return false;
    }
    const payload = some.payload orelse return false;
    const root_words = [_]wit_layout.CoreWord{ .i32, .i32, .i32 };
    const list_words = [_]wit_layout.CoreWord{ .i32, .i32 };
    const element_words = [_]wit_layout.CoreWord{.i32};
    const list_plan = plan.nodes[1];
    const element_plan = plan.nodes[2];
    if (payload.offset != 4 or payload.byte_size != 8 or payload.alignment != 4 or payload.core_type != .i32 or
        !std.mem.eql(wit_layout.CoreWord, node.canonical_words, &root_words) or
        list_plan.kind != .list or list_plan.offset != 4 or list_plan.byte_size != 8 or list_plan.alignment != 4 or
        list_plan.slot_indirect != null or list_plan.indirect != null or
        !std.mem.eql(wit_layout.CoreWord, list_plan.canonical_words, &list_words) or
        element_plan.kind != .scalar or element_plan.offset != 0 or element_plan.byte_size != 4 or element_plan.alignment != 4 or
        element_plan.slot_indirect != null or element_plan.indirect != null or
        !std.mem.eql(wit_layout.CoreWord, element_plan.canonical_words, &element_words))
    {
        return false;
    }

    const list_node = measured.children[0];
    if (list_node.slot_indirect != null or list_node.children.len != 1) return false;
    const list = switch (list_node.layout) {
        .list => |layout| layout,
        else => return false,
    };
    const expected_lengths = [_]u32{ 0, 1, 2, 3 };
    if (list.pointer_offset != 0 or list.length_offset != 4 or list.element_byte_size != 4 or
        list.element_stride != 4 or list.element_alignment != 4 or list.ticket_offset != 0 or
        list.capacity != 3 or !std.mem.eql(u32, list.accepted_lengths, &expected_lengths) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc)
    {
        return false;
    }

    const element_node = list_node.children[0];
    if (element_node.slot_indirect != null or element_node.children.len != 0) return false;
    const element = switch (element_node.layout) {
        .scalar => |layout| layout,
        else => return false,
    };
    const asset = plan.linear_assets[0];
    const pointer_offset = asset.pointer_offset orelse return false;
    const length_offset = asset.length_offset orelse return false;
    const element_byte_size = asset.element_byte_size orelse return false;
    const element_stride = asset.element_stride orelse return false;
    const element_alignment = asset.element_alignment orelse return false;
    const cleanup = plan.cleanup_ledger.entries[0];

    return element.offset == 0 and element.byte_size == 4 and element.alignment == 4 and element.core_type == .i32 and
        asset.kind == .list and asset.storage_domain == list_plan.storage_domain and
        std.mem.eql(u32, asset.path, list_plan.path) and pointer_offset == 0 and length_offset == 4 and
        element_byte_size == 4 and element_stride == 4 and element_alignment == 4 and
        asset.allocation == .cabi_realloc and asset.free == .cabi_realloc and
        cleanup.kind == .linear and cleanup.index == 0 and cleanup.node_index == 1;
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
        .variant => |facts| blk: {
            if (i != 0 or facts.cases.len != 2) return error.UnsupportedPayloadLayout;
            const payload = facts.cases[1].payload orelse return error.UnsupportedPayloadLayout;
            break :blk .{ .offset = payload.offset, .size = payload.byte_size, .alignment = payload.alignment };
        },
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
