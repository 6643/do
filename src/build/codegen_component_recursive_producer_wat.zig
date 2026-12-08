//! A registered synchronous source writes its result directly into the stream
//! element slot. Only the canonical backing spans remain guest-owned after
//! a completed write.
const std = @import("std");
const contracts = @import("codegen_component_producer_contract.zig");
const types = @import("codegen_component_marshal_types.zig");
const values = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const payload_wat = @import("codegen_component_producer_payload_wat.zig");

const template = @embedFile("recursive_producer_template.wat");
const payload_offset = 64;

pub fn emit(
    allocator: std.mem.Allocator,
    package: []const u8,
    source_member: []const u8,
    argument: ?u32,
    plan: *const values.ValuePlan,
    measured: types.MeasuredNode,
    ownership: contracts.OwnershipTransferPlan,
) ![]u8 {
    try plan.validate();
    if (plan.direction != .lower or !std.mem.eql(u8, package, plan.descriptor.package) or
        !ownership.complete_write_required or !ownership.pre_transfer_reverse_order or
        plan.resources.len != ownership.leaves.len) return error.InvalidProducerContract;
    const version = std.mem.lastIndexOfScalar(u8, package, '@') orelse return error.InvalidProducerContract;
    if (version == 0 or version + 1 == package.len) return error.InvalidProducerContract;
    for (package) |c| {
        if (!std.ascii.isAlphanumeric(c) and std.mem.indexOfScalar(u8, ":-.@+", c) == null)
            return error.InvalidProducerContract;
    }

    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const temp = scratch.allocator();
    const aliases = try temp.alloc([]const u8, plan.resources.len);
    var imports: std.Io.Writer.Allocating = .init(temp);
    for (plan.resources, aliases, 0..) |resource, *alias, resource_index| {
        const leaf = measured_ownership(resource, measured, ownership) orelse return error.InvalidProducerContract;
        const expected_drop = try std.fmt.allocPrint(temp, "[resource-drop]{s}", .{resource.type_name});
        if (resource.mode != .own or !std.mem.eql(u8, expected_drop, leaf.drop_import) or
            leaf.handle_offset != plan.nodes[resource.node_index].offset)
            return error.InvalidProducerContract;
        for (resource.type_name) |c|
            if (!std.ascii.isAlphanumeric(c) and c != '-') return error.InvalidProducerContract;

        var existing_alias: ?[]const u8 = null;
        for (plan.resources[0..resource_index], aliases[0..resource_index]) |previous_resource, previous_alias| {
            if (!std.mem.eql(u8, resource.type_name, previous_resource.type_name)) continue;
            const previous_leaf = measured_ownership(previous_resource, measured, ownership) orelse
                return error.InvalidProducerContract;
            if (!std.mem.eql(u8, leaf.resource, previous_leaf.resource) or
                !std.mem.eql(u8, leaf.drop_import, previous_leaf.drop_import)) continue;
            existing_alias = previous_alias;
            break;
        }
        if (existing_alias) |previous_alias| {
            alias.* = previous_alias;
            continue;
        }

        alias.* = try std.fmt.allocPrint(temp, "${s}-drop", .{resource.type_name});
        try imports.writer.print("  (import \"{s}/types@{s}\" \"{s}\" (func {s} (type $resource-drop)))\n", .{ package[0..version], package[version + 1 ..], leaf.drop_import, alias.* });
    }

    const helpers = try payload_wat.emit(temp, plan, measured, aliases);
    const root = plan.nodes[0];
    if (root.offset != 0 or root.alignment > 8 or root.byte_size == 0)
        return error.InvalidProducerLayout;
    const frame_size = @max(128, try std.math.add(u32, payload_offset, root.byte_size));
    const arg = if (argument) |n| try std.fmt.allocPrint(temp, "i32.const {d}", .{n}) else "local.get $mode";
    var receive: std.Io.Writer.Allocating = .init(temp);
    var signature: []const u8 = "(param i32 i32)";
    switch (plan.canonical_words.len) {
        0 => return error.InvalidProducerLayout,
        1 => {
            const word = plan.canonical_words[0];
            const leaf = plan.nodes[plan.nodes.len - 1];
            if (leaf.kind != .scalar and leaf.kind != .resource) return error.InvalidProducerLayout;
            const store = switch (word) {
                .i32 => switch (leaf.byte_size) {
                    1 => "i32.store8",
                    2 => "i32.store16",
                    4 => "i32.store",
                    else => return error.InvalidProducerLayout,
                },
                .i64 => "i64.store",
                .f32 => "f32.store",
                .f64 => "f64.store",
            };
            signature = try std.fmt.allocPrint(temp, "(param i32) (result {s})", .{@tagName(word)});
            try receive.writer.print("    local.get $frame\n    {s}\n    call $make-entry\n    {s} offset={d}", .{
                arg, store, try std.math.add(u32, payload_offset, leaf.offset),
            });
        },
        else => try receive.writer.print("    {s}\n    local.get $frame\n    i32.const 64\n    i32.add\n    call $make-entry", .{arg}),
    }

    const frame_size_text = try std.fmt.allocPrint(temp, "{d}", .{frame_size});
    const size_text = try std.fmt.allocPrint(temp, "{d}", .{root.byte_size});
    const alignment_text = try std.fmt.allocPrint(temp, "{d}", .{root.alignment});
    const nodes_text = try std.fmt.allocPrint(temp, "{d}", .{plan.nodes.len});
    var rendered = try allocator.dupe(u8, template);
    errdefer allocator.free(rendered);
    const replacements = [_]struct { marker: []const u8, value: []const u8 }{
        .{ .marker = "@SOURCE_MEMBER@", .value = source_member },
        .{ .marker = "@SOURCE_SIGNATURE@", .value = signature },
        .{ .marker = "@RESOURCE_IMPORTS@", .value = imports.written() },
        .{ .marker = "@PACKAGE@", .value = package[0..version] },
        .{ .marker = "@VERSION@", .value = package[version + 1 ..] },
        .{ .marker = "@FRAME_SIZE@", .value = frame_size_text },
        .{ .marker = "@SIZE@", .value = size_text },
        .{ .marker = "@ALIGNMENT@", .value = alignment_text },
        .{ .marker = "@FIELD_MARKERS@", .value = try list_record_markers(temp, measured) },
        .{ .marker = "@NODES@", .value = nodes_text },
        .{ .marker = "@HELPERS@", .value = helpers },
        .{ .marker = "@RECEIVE@", .value = receive.written() },
    };
    for (replacements) |replacement| {
        if (std.mem.indexOf(u8, rendered, replacement.marker) == null) return error.InvalidProducerTemplate;
        const next = std.mem.replaceOwned(u8, allocator, rendered, replacement.marker, replacement.value) catch
            return error.InvalidProducerTemplate;
        allocator.free(rendered);
        rendered = next;
    }
    return rendered;
}

// Ownership paths use source field names. ValuePlan paths use child indices.
fn measured_ownership(
    resource: values.ResourceLeaf,
    root: types.MeasuredNode,
    ownership: contracts.OwnershipTransferPlan,
) ?contracts.OwnershipLeaf {
    if (resource.mode != .own) return null;
    for (ownership.leaves) |leaf| {
        if (!std.mem.eql(u8, resource.type_name, leaf.resource) or leaf.path.len != resource.path.len) continue;
        var node = root;
        var guard_index: usize = 0;
        for (resource.path, leaf.path, 0..) |index, name, path_index| {
            var child_index: usize = @intCast(index);
            switch (node.layout) {
                .record => |record| {
                    if (index >= record.fields.len or !std.mem.eql(u8, record.fields[index].name, name)) break;
                },
                .tuple => {
                    if ((std.fmt.parseInt(u32, name, 10) catch break) != index) break;
                },
                .list => {
                    if (index != 0 or !std.mem.eql(u8, name, "element")) break;
                },
                .map => {
                    if (index >= 2 or !std.mem.eql(u8, name, if (index == 0) "key" else "value")) break;
                },
                .variant => |variant| {
                    child_index = variant_payload_child_index(
                        variant,
                        node.children.len,
                        index,
                        name,
                        leaf.path[0..path_index],
                        leaf.variant_guards,
                        &guard_index,
                    ) orelse break;
                },
                else => break,
            }
            if (child_index >= node.children.len) break;
            node = node.children[child_index];
        } else {
            if (guard_index != leaf.variant_guards.len) continue;
            const scalar = switch (node.layout) {
                .scalar => |facts| facts,
                else => continue,
            };
            if (scalar.core_type != .i32 or scalar.byte_size != 4 or scalar.alignment != 4) continue;
            return leaf;
        }
    }
    return null;
}

fn variant_payload_child_index(
    variant: wit_abi_layout.VariantMeasurement,
    measured_child_count: usize,
    source_case_index: u32,
    case_name: []const u8,
    variant_path: []const []const u8,
    guards: []const contracts.VariantOwnershipGuard,
    guard_index: *usize,
) ?usize {
    const case_index: usize = @intCast(source_case_index);
    if (case_index >= variant.cases.len or guard_index.* >= guards.len) return null;
    const guard = guards[guard_index.*];
    const source_case = variant.cases[case_index];
    if (!same_path(guard.variant_path, variant_path) or
        !std.mem.eql(u8, guard.case_name, case_name) or
        !std.mem.eql(u8, source_case.name, case_name) or
        guard.tag != source_case.tag or source_case.payload == null) return null;

    var child_index: usize = 0;
    for (variant.cases[0..case_index]) |case| {
        if (case.payload != null) child_index += 1;
    }
    if (child_index >= measured_child_count) return null;
    var total_payload_children: usize = child_index + 1;
    for (variant.cases[case_index + 1 ..]) |case| {
        if (case.payload != null) total_payload_children += 1;
    }
    if (total_payload_children != measured_child_count) return null;

    guard_index.* += 1;
    return child_index;
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_part, right_part| {
        if (!std.mem.eql(u8, left_part, right_part)) return false;
    }
    return true;
}

// Retain the layout annotations inspected by the list-record ABI probe.
fn list_record_markers(allocator: std.mem.Allocator, root: types.MeasuredNode) ![]const u8 {
    if (root.layout != .record or root.children.len != 2 or root.children[0].layout != .list or
        root.children[1].layout != .scalar) return "";
    const fields = root.layout.record.fields;
    if (!std.mem.eql(u8, fields[0].name, "values") or !std.mem.eql(u8, fields[1].name, "ticket")) return "";
    const list = root.children[0].layout.list;
    return std.fmt.allocPrint(allocator,
        \\  ;; [producer-record-values-pointer-offset] {d}
        \\  ;; [producer-record-values-length-offset] {d}
        \\  ;; [producer-record-ticket-offset] {d}
        \\  ;; [producer-list-stride] {d}
        \\  ;; [producer-list-capacity] {d}
    , .{ fields[0].offset + list.pointer_offset, fields[0].offset + list.length_offset, fields[1].offset, list.element_stride, list.capacity });
}

test "recursive producer measured variant ownership maps source indices to compact payload children" {
    const cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "count", .tag = 2, .payload_required = true, .payload = .{ .offset = 8, .byte_size = 8, .alignment = 8, .core_type = .f64 } },
        .{ .name = "spacer", .tag = 4, .payload_required = false, .payload = null },
        .{ .name = "ticket", .tag = 7, .payload_required = true, .payload = .{ .offset = 8, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const children = [_]types.MeasuredNode{
        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .f64 } } },
        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
    };
    const measured = types.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 8,
            .byte_size = 16,
            .alignment = 8,
            .cases = &cases,
        } },
        .children = &children,
    };

    var resource_path = [_]u32{3};
    var ticket_name = [_]u8{ 't', 'i', 'c', 'k', 'e', 't' };
    const resource = values.ResourceLeaf{
        .node_index = 1,
        .path = resource_path[0..],
        .type_name = ticket_name[0..],
        .mode = .own,
    };
    const ownership_path = [_][]const u8{"ticket"};
    const guards = [_]contracts.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "ticket", .tag = 7 },
    };
    const leaves = [_]contracts.OwnershipLeaf{
        .{
            .path = &ownership_path,
            .resource = "ticket",
            .handle_offset = 8,
            .drop_import = "[resource-drop]ticket",
            .bit = 0,
            .variant_guards = &guards,
        },
    };
    const ownership = contracts.OwnershipTransferPlan{ .leaves = &leaves, .parents = &.{} };

    const leaf = measured_ownership(resource, measured, ownership) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("ticket", leaf.path[0]);
    try std.testing.expectEqualStrings("ticket", leaf.variant_guards[0].case_name);
    try std.testing.expectEqual(@as(u32, 7), leaf.variant_guards[0].tag);
    try std.testing.expectEqual(@as(u32, 8), leaf.handle_offset);

    const wrong_tag = [_]contracts.VariantOwnershipGuard{
        .{ .variant_path = &.{}, .case_name = "ticket", .tag = 3 },
    };
    var wrong_leaf = leaves[0];
    wrong_leaf.variant_guards = &wrong_tag;
    const wrong_leaves = [_]contracts.OwnershipLeaf{wrong_leaf};
    const wrong_ownership = contracts.OwnershipTransferPlan{ .leaves = &wrong_leaves, .parents = &.{} };
    try std.testing.expect(measured_ownership(resource, measured, wrong_ownership) == null);
}
