const std = @import("std");
const marshal = @import("codegen_component_marshal_plan.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_types = @import("wit_abi_types.zig");
const wit_layout = @import("wit_abi_layout.zig");

fn descriptor() value_plan.DescriptorIdentity {
    return .{
        .package = "demo:generic-value-plan@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    };
}

test "recursive value plan records nested list map tuple text offsets" {
    var u32_type = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_type.deinit();
    var u64_type = wit_types.AbiType.scalar(std.testing.allocator, .u64);
    defer u64_type.deinit();
    var text_type = wit_types.AbiType.text(std.testing.allocator);
    defer text_type.deinit();
    var tuple_type = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &u64_type, &text_type });
    defer tuple_type.deinit();
    var map_type = try wit_types.AbiType.map(std.testing.allocator, &u32_type, &tuple_type);
    defer map_type.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &map_type);
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 32,
            .element_stride = 32,
            .element_alignment = 8,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .map = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 32,
                .element_stride = 32,
                .element_alignment = 8,
                .key = .{ .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .value = .{ .offset = 8, .byte_size = 24, .alignment = 8, .indirect = null },
                .capacity = 2,
                .accepted_lengths = &.{ 0, 2 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{
                    .layout = .{ .tuple = .{
                        .byte_size = 24,
                        .alignment = 8,
                        .fields = &.{
                            .{ .offset = 0, .byte_size = 8, .alignment = 8 },
                            .{ .offset = 8, .byte_size = 8, .alignment = 4 },
                        },
                    } },
                    .children = &.{
                        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
                        .{ .layout = .{ .text = .{ .pointer_offset = 0, .length_offset = 4, .byte_size = 8, .alignment = 4, .allocation = .cabi_realloc, .free = .cabi_realloc } } },
                    },
                },
            },
        }},
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 6), plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 3), plan.linear_assets.len);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[0].byte_size);
    try std.testing.expectEqual(value_plan.LinearAssetKind.text, plan.linear_assets[0].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.map, plan.linear_assets[1].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, plan.linear_assets[2].kind);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[1].element_byte_size.?);
    try std.testing.expectEqual(@as(u32, 8), plan.linear_assets[1].element_alignment.?);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[1].element_stride.?);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[2].element_byte_size.?);
    try std.testing.expectEqual(@as(u32, 8), plan.linear_assets[2].element_alignment.?);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[3].offset);
    try std.testing.expectEqual(@as(u32, 16), plan.nodes[5].offset);
    try std.testing.expect(plan.nodes[3].storage_domain != plan.nodes[0].storage_domain);
    try std.testing.expectEqual(@as(usize, 0), plan.resources.len);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i32 }, plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 3), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, plan.linear_assets[plan.cleanup_ledger.entries[0].index].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.map, plan.linear_assets[plan.cleanup_ledger.entries[1].index].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.text, plan.linear_assets[plan.cleanup_ledger.entries[2].index].kind);
}

test "recursive value plan records padded indirect aggregate asset" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{ .name = "first", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "second", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = null },
            },
            .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 1), plan.linear_assets.len);
    try std.testing.expectEqual(value_plan.LinearAssetKind.indirect, plan.linear_assets[0].kind);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[2].offset);
    try std.testing.expectEqual(@as(u32, 1), plan.nodes[1].storage_domain);
    try std.testing.expectEqual(@as(u32, 1), plan.nodes[2].storage_domain);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{.i32}, plan.canonical_words);
}

test "cleanup ledger reverses sibling asset construction order" {
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &text, &text });
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .tuple = .{
            .byte_size = 16,
            .alignment = 4,
            .fields = &.{
                .{ .offset = 0, .byte_size = 8, .alignment = 4 },
                .{ .offset = 8, .byte_size = 8, .alignment = 4 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .text = .{ .pointer_offset = 0, .length_offset = 4, .byte_size = 8, .alignment = 4, .allocation = .cabi_realloc, .free = .cabi_realloc } } },
            .{ .layout = .{ .text = .{ .pointer_offset = 0, .length_offset = 4, .byte_size = 8, .alignment = 4, .allocation = .cabi_realloc, .free = .cabi_realloc } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 2), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqual(@as(u32, 2), plan.cleanup_ledger.entries[0].node_index);
    try std.testing.expectEqual(@as(u32, 1), plan.cleanup_ledger.entries[1].node_index);
    try std.testing.expectEqualSlices(u32, &.{1}, plan.linear_assets[plan.cleanup_ledger.entries[0].index].path);
    try std.testing.expectEqualSlices(u32, &.{0}, plan.linear_assets[plan.cleanup_ledger.entries[1].index].path);
}

test "cleanup ledger reverses mixed text and resource construction order" {
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var resource = try wit_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer resource.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "message", .value = &text },
        .{ .name = "ticket", .value = &resource },
    });
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "message", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "ticket", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .text = .{ .pointer_offset = 0, .length_offset = 4, .byte_size = 8, .alignment = 4, .allocation = .cabi_realloc, .free = .cabi_realloc } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 1), plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 1), plan.resources.len);
    try std.testing.expectEqual(value_plan.CleanupEntryKind.resource, plan.cleanup_ledger.entries[0].kind);
    try std.testing.expectEqual(value_plan.CleanupEntryKind.linear, plan.cleanup_ledger.entries[1].kind);
    try std.testing.expectEqualSlices(u32, &.{1}, plan.resources[plan.cleanup_ledger.entries[0].index].path);
    try std.testing.expectEqualSlices(u32, &.{0}, plan.linear_assets[plan.cleanup_ledger.entries[1].index].path);
}

test "recursive value plan preserves nonempty descriptor hash spellings" {
    var source = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer source.deinit();
    var non_digest_descriptor = descriptor();
    non_digest_descriptor.schema_hash = "sha256:probe-v1";

    var plan = try value_plan.build(std.testing.allocator, non_digest_descriptor, &source, .lower, .{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    });
    defer plan.deinit();
    try std.testing.expectEqualStrings("sha256:probe-v1", plan.descriptor.schema_hash);
}

test "recursive value plan owns descriptor spellings" {
    const package = try std.testing.allocator.dupe(u8, "demo:owned-plan@1.0.0");
    defer std.testing.allocator.free(package);
    const world = try std.testing.allocator.dupe(u8, "probe");
    defer std.testing.allocator.free(world);
    const member = try std.testing.allocator.dupe(u8, "api.exchange");
    defer std.testing.allocator.free(member);
    const revision = try std.testing.allocator.dupe(u8, "wit-resolver-v1");
    defer std.testing.allocator.free(revision);
    const schema_hash = try std.testing.allocator.dupe(u8, "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb");
    defer std.testing.allocator.free(schema_hash);

    var source = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer source.deinit();
    const input = value_plan.DescriptorIdentity{
        .package = package,
        .world = world,
        .member = member,
        .revision = revision,
        .schema_hash = schema_hash,
    };
    var plan = try value_plan.build(std.testing.allocator, input, &source, .lower, .{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    });
    defer plan.deinit();

    @memset(package, 'x');
    @memset(world, 'x');
    @memset(member, 'x');
    @memset(revision, 'x');
    @memset(schema_hash, 'x');

    try std.testing.expectEqualStrings("demo:owned-plan@1.0.0", plan.descriptor.package);
    try std.testing.expectEqualStrings("probe", plan.descriptor.world);
    try std.testing.expectEqualStrings("api.exchange", plan.descriptor.member);
    try std.testing.expectEqualStrings("wit-resolver-v1", plan.descriptor.revision);
    try std.testing.expectEqualStrings("sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb", plan.descriptor.schema_hash);
}

test "recursive value plan accepts external list descriptor offsets" {
    var byte = wit_types.AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var source = try wit_types.AbiType.list(std.testing.allocator, &byte);
    defer source.deinit();

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lift, .{
        .layout = .{ .byte_list = .{
            .pointer_offset = 64,
            .length_offset = 68,
            .element_byte_size = 1,
            .element_stride = 1,
            .element_alignment = 1,
            .capacity = 4,
            .accepted_lengths = &.{ 0, 1, 4 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
    });
    defer plan.deinit();
    try std.testing.expectEqual(@as(u32, 64), plan.linear_assets[0].pointer_offset.?);
    try std.testing.expectEqual(@as(u32, 68), plan.linear_assets[0].length_offset.?);
}

test "recursive value plan records owned resource leaf" {
    var resource = try wit_types.AbiType.resource(std.testing.allocator, "ticket", .own);
    defer resource.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "ticket", .value = &resource },
    });
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "ticket", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null }},
        } },
        .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 1), plan.resources.len);
    try std.testing.expectEqual(wit_types.ResourceMode.own, plan.resources[0].mode);
    try std.testing.expectEqualSlices(u32, &.{0}, plan.resources[0].path);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{.i32}, plan.canonical_words);
}

test "measured synchronous plan owns the recursive value plan" {
    var source = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer source.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, descriptor(), &source, .lower, .{
        .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expect(plan.recursive != null);
    try std.testing.expectEqual(@as(usize, 1), plan.recursive.?.nodes.len);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{.i32}, plan.recursive.?.canonical_words);
}
