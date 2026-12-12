const std = @import("std");
const shape = @import("codegen_component_async_shape.zig");
const async_codegen = @import("codegen_component_async.zig");
const lexer = @import("lexer.zig");

const producer_fixture_paths = [_][]const u8{
    "examples/p3-runtime/g6-2-owned-record-producer.do",
    "examples/p3-runtime/g6-2-owned-record-mixed-producer.do",
    "examples/p3-runtime/g6-2-owned-record-pair-producer.do",
    "examples/p3-runtime/g6-2-owned-record-triple-producer.do",
    "examples/p3-runtime/g6-2-owned-record-nested-producer.do",
    "examples/p3-runtime/g6-2-owned-record-pair-parameterized-producer.do",
    "examples/p3-runtime/g6-2-owned-record-list-producer.do",
    "examples/p3-runtime/g6-2-owned-record-two-list-producer.do",
    "examples/p3-runtime/g6-2-c-min-list-resource-producer.do",
    "examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do",
    "examples/p3-runtime/g6-2-batched-list-resource-producer.do",
    "examples/p3-runtime/g6-2-scalar-list-producer.do",
    "src/build/test/check/797_recursive_producer.do",
    "src/build/test/check/800_recursive_producer_list_entry.do",
    "src/build/test/check/798_recursive_producer_scalar.do",
    "src/build/test/check/801_recursive_producer_option_u32.do",
    "src/build/test/check/802_recursive_producer_option_text.do",
    "src/build/test/check/803_recursive_producer_option_list.do",
    "src/build/test/check/804_recursive_producer_option_resource.do",
    "src/build/test/check/799_recursive_producer_tuple_list.do",
};

fn read_producer_fixture(path: []const u8) anyerror![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        path,
        std.testing.allocator,
        .limited(1024 * 1024),
    );
}

test "all registered producer shapes select generic producer target" {
    for (producer_fixture_paths, 0..) |path, index| {
        const source = try read_producer_fixture(path);
        defer std.testing.allocator.free(source);
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);

        const target = try async_codegen.target_for_tokens(std.testing.allocator, tokens);
        if (!std.mem.eql(u8, @tagName(target), "producer_stream")) {
            std.debug.print("fixture[{d}] {s} selected target {s}\n", .{ index, path, @tagName(target) });
            return error.TestUnexpectedResult;
        }
    }
}

test "non-producer stream-reader target stays on current path" {
    const source =
        \\probe_read = @host_func("do:stream-probe@0.1.0", "read-via-stream", () -> Tuple<Stream<u8>, Future<Result<nil, ProbeError>>>)
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    const target = try async_codegen.target_for_tokens(std.testing.allocator, tokens);
    try std.testing.expectEqualStrings("stream_reader", @tagName(target));
}

fn expect_layout(
    actual: shape.BoundedAsyncShape,
    mode: shape.BoundedAsyncMode,
    size: u32,
    argument_offset: ?u32,
) !void {
    try std.testing.expectEqual(mode, actual.mode);
    try std.testing.expectEqual(@as(u32, 4), actual.frame.alignment);
    try std.testing.expectEqual(@as(u32, 0), actual.frame.waitable_set_offset);
    try std.testing.expectEqual(@as(u32, 4), actual.frame.active_subtask_offset);
    try std.testing.expectEqual(@as(u32, 8), actual.frame.phase_offset);
    try std.testing.expectEqual(size, actual.frame.size);
    try std.testing.expectEqual(argument_offset, actual.frame.u32_argument_offset);
    try actual.validate();
}

fn expect_actions(
    actual: []const shape.BoundedCleanupAction,
    expected: []const shape.BoundedCleanupAction,
) !void {
    try std.testing.expectEqual(expected.len, actual.len);
    for (expected, 0..) |action, index| {
        try std.testing.expectEqual(action, actual[index]);
    }
}

test "bounded child unit shape reserves the 16-byte root frame" {
    const actual = try shape.child_shape(false);
    try expect_layout(actual, .child, 16, null);
    try expect_actions(actual.cleanup.normal, &.{
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .clear_root_context,
        .free_root_frame,
        .root_task_return,
    });
    try expect_actions(actual.cleanup.phase_transition, &.{});
    try expect_actions(actual.cleanup.cancelled, &.{});
}

test "bounded child scalar shape reserves the u32 slot at plus twelve" {
    const actual = try shape.child_shape(true);
    try expect_layout(actual, .child, 20, 12);
}

test "bounded inline unit shape separates transition and terminal cleanup" {
    const actual = try shape.inline_shape(false);
    try expect_layout(actual, .inline_call, 16, null);
    try expect_actions(actual.cleanup.phase_transition, &.{
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .create_next_waitable_set,
        .start_next_child,
    });
    try expect_actions(actual.cleanup.cancelled, &.{
        .cancel_active_subtask,
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .clear_root_context,
        .free_root_frame,
        .root_task_cancel,
    });
}

test "bounded inline scalar shape keeps the u32 slot at plus twelve" {
    const actual = try shape.inline_shape(true);
    try expect_layout(actual, .inline_call, 20, 12);
}

test "bounded host scalar shape uses host cancellation cleanup" {
    const actual = try shape.host_scalar_shape();
    try expect_layout(actual, .host_scalar, 20, 12);
    try expect_actions(actual.cleanup.cancelled, &.{
        .cancel_active_subtask,
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .clear_root_context,
        .free_root_frame,
        .root_task_cancel,
    });
}

test "bounded shape rejects a scalar slot outside a 16-byte frame" {
    var actual = try shape.child_shape(false);
    actual.frame.u32_argument_offset = 12;
    try std.testing.expectError(error.InvalidFrameSize, actual.validate());
}

test "bounded shape rejects non-four-byte alignment" {
    var actual = try shape.child_shape(false);
    actual.frame.alignment = 8;
    try std.testing.expectError(error.InvalidFrameAlignment, actual.validate());
}

test "bounded shape rejects a non-common frame slot" {
    var actual = try shape.child_shape(false);
    actual.frame.waitable_set_offset = 4;
    try std.testing.expectError(error.InvalidFrameSlot, actual.validate());
}

test "bounded shape rejects duplicate terminal actions" {
    var actual = try shape.host_scalar_shape();
    const normal = [_]shape.BoundedCleanupAction{
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .clear_root_context,
        .free_root_frame,
        .root_task_return,
        .root_task_return,
    };
    actual.cleanup.normal = &normal;
    try std.testing.expectError(error.InvalidCleanupOrder, actual.validate());
}

test "bounded shape rejects a terminal action in resume" {
    var actual = try shape.inline_shape(false);
    const phase_transition = [_]shape.BoundedCleanupAction{.root_task_return};
    actual.cleanup.phase_transition = &phase_transition;
    try std.testing.expectError(error.InvalidCleanupOrder, actual.validate());
}

test "bounded shape rejects child transition actions in cancellation" {
    var actual = try shape.host_scalar_shape();
    const cancelled = [_]shape.BoundedCleanupAction{
        .cancel_active_subtask,
        .start_next_child,
        .root_task_cancel,
    };
    actual.cleanup.cancelled = &cancelled;
    try std.testing.expectError(error.InvalidCleanupOrder, actual.validate());
}

test "bounded shape rejects a non-inline resume sequence" {
    var actual = try shape.child_shape(false);
    const phase_transition = [_]shape.BoundedCleanupAction{.start_next_child};
    actual.cleanup.phase_transition = &phase_transition;
    try std.testing.expectError(error.InvalidCleanupOrder, actual.validate());
}

test "bounded host scalar shape rejects a unit frame" {
    var actual = try shape.host_scalar_shape();
    actual.frame.size = 16;
    actual.frame.u32_argument_offset = null;
    try std.testing.expectError(error.InvalidFrameSize, actual.validate());
}

test "bounded child shape rejects a non-empty cancellation sequence" {
    var actual = try shape.child_shape(false);
    const cancelled = [_]shape.BoundedCleanupAction{
        .cancel_active_subtask,
        .drop_active_subtask_if_owned,
        .drop_waitable_set,
        .clear_root_context,
        .free_root_frame,
        .root_task_cancel,
    };
    actual.cleanup.cancelled = &cancelled;
    try std.testing.expectError(error.InvalidCleanupOrder, actual.validate());
}
