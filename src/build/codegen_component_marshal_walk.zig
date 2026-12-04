const std = @import("std");
const marshal = @import("codegen_component_marshal_plan.zig");

const ExpectedVisit = struct {
    kind: marshal.NodeKind,
    path: []const usize,
};

pub fn walk(
    allocator: std.mem.Allocator,
    root: *const marshal.MarshalNode,
    context: anytype,
    callback: anytype,
) !void {
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);
    try walk_node(allocator, root, &path, context, callback);
}

pub fn walk_postorder(
    allocator: std.mem.Allocator,
    root: *const marshal.MarshalNode,
    context: anytype,
    callback: anytype,
) !void {
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);
    try walk_node_postorder(allocator, root, &path, context, callback);
}

fn walk_node(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    context: anytype,
    callback: anytype,
) anyerror!void {
    try callback(context, node, path.items);
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, index);
        {
            defer _ = path.pop();
            try walk_node(allocator, child, path, context, callback);
        }
    }
}

fn walk_node_postorder(
    allocator: std.mem.Allocator,
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    context: anytype,
    callback: anytype,
) anyerror!void {
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, index);
        {
            defer _ = path.pop();
            try walk_node_postorder(allocator, child, path, context, callback);
        }
    }
    try callback(context, node, path.items);
}

const Collector = struct {
    expected: []const ExpectedVisit,
    index: usize = 0,

    fn visit(self: *Collector, node: *const marshal.MarshalNode, path: []const usize) !void {
        if (self.index >= self.expected.len) return error.TooManyVisits;
        const expected = self.expected[self.index];
        if (node.kind != expected.kind or !std.mem.eql(usize, path, expected.path)) {
            return error.VisitMismatch;
        }
        self.index += 1;
    }
};

test "walk visits each mixed measured node once in preorder and postorder with child paths" {
    const scalar = marshal.MarshalNode{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .children = &.{},
    };
    var tuple_children = [_]marshal.MarshalNode{scalar};
    const nested_tuple = marshal.MarshalNode{
        .kind = .tuple,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &tuple_children,
    };
    var map_children = [_]marshal.MarshalNode{ scalar, nested_tuple };
    const nested_map = marshal.MarshalNode{
        .kind = .map,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &map_children,
    };
    var list_children = [_]marshal.MarshalNode{nested_map};
    const nested_list = marshal.MarshalNode{
        .kind = .list,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &list_children,
    };
    var root_children = [_]marshal.MarshalNode{ nested_list, scalar };
    const root = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 24,
        .provisional_alignment = 4,
        .children = &root_children,
    };
    const expected = [_]ExpectedVisit{
        .{ .kind = .record, .path = &.{} },
        .{ .kind = .list, .path = &.{0} },
        .{ .kind = .map, .path = &.{ 0, 0 } },
        .{ .kind = .scalar, .path = &.{ 0, 0, 0 } },
        .{ .kind = .tuple, .path = &.{ 0, 0, 1 } },
        .{ .kind = .scalar, .path = &.{ 0, 0, 1, 0 } },
        .{ .kind = .scalar, .path = &.{1} },
    };
    var collector = Collector{ .expected = &expected };
    try walk(std.testing.allocator, &root, &collector, Collector.visit);
    try std.testing.expectEqual(expected.len, collector.index);

    const expected_postorder = [_]ExpectedVisit{
        .{ .kind = .scalar, .path = &.{ 0, 0, 0 } },
        .{ .kind = .scalar, .path = &.{ 0, 0, 1, 0 } },
        .{ .kind = .tuple, .path = &.{ 0, 0, 1 } },
        .{ .kind = .map, .path = &.{ 0, 0 } },
        .{ .kind = .list, .path = &.{0} },
        .{ .kind = .scalar, .path = &.{1} },
        .{ .kind = .record, .path = &.{} },
    };
    var postorder_collector = Collector{ .expected = &expected_postorder };
    try walk_postorder(
        std.testing.allocator,
        &root,
        &postorder_collector,
        Collector.visit,
    );
    try std.testing.expectEqual(expected_postorder.len, postorder_collector.index);
}
