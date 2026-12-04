const std = @import("std");
const marshal = @import("codegen_component_marshal_plan.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_types = @import("wit_abi_types.zig");
const wit_layout = @import("wit_abi_layout.zig");
const component_resources = @import("codegen_component_resource_plan.zig");

fn descriptor() value_plan.DescriptorIdentity {
    return .{
        .package = "demo:generic-value-plan@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    };
}

fn build_nested_response_resource_plan(
    allocator: std.mem.Allocator,
    payload: *const value_plan.ValuePlan,
) !component_resources.ResourcePlan {
    return component_resources.build_resource_plan_from_value_plan(
        allocator,
        payload,
        &.{.{ .path = &.{ 0, 0 }, .direction = .own_out, .drop_authority = true }},
        .drop_owned,
    );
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
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, plan.linear_assets[0].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.text, plan.linear_assets[1].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.map, plan.linear_assets[2].kind);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[2].element_byte_size.?);
    try std.testing.expectEqual(@as(u32, 8), plan.linear_assets[2].element_alignment.?);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[2].element_stride.?);
    try std.testing.expectEqual(@as(u32, 32), plan.linear_assets[0].element_byte_size.?);
    try std.testing.expectEqual(@as(u32, 8), plan.linear_assets[0].element_alignment.?);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[3].offset);
    try std.testing.expectEqual(@as(u32, 16), plan.nodes[5].offset);
    try std.testing.expect(plan.nodes[3].storage_domain != plan.nodes[0].storage_domain);
    try std.testing.expectEqual(@as(usize, 0), plan.resources.len);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i32 }, plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 3), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqual(value_plan.LinearAssetKind.text, plan.linear_assets[plan.cleanup_ledger.entries[0].index].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.map, plan.linear_assets[plan.cleanup_ledger.entries[1].index].kind);
    try std.testing.expectEqual(value_plan.LinearAssetKind.list, plan.linear_assets[plan.cleanup_ledger.entries[2].index].kind);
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

test "recursive value plan records field indirect slot before a later padded scalar" {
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
                .{
                    .name = "first",
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc },
                },
                .{ .name = "second", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = null },
            },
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
    try std.testing.expectEqualSlices(u32, &.{0}, plan.linear_assets[0].path);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64 }, plan.canonical_words);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[2].offset);
}

test "recursive value plan preserves every canonical word in a field indirect slot" {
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
                .{
                    .name = "first",
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .indirect = .{
                        .core_words = &.{ .i32, .i64 },
                        .allocation = .cabi_realloc,
                        .free = .cabi_realloc,
                    },
                },
                .{ .name = "second", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64, .i64 }, plan.canonical_words);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64 }, plan.nodes[1].canonical_words);
}

test "recursive value plan records map key and value indirect slots" {
    var key = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var value = wit_types.AbiType.scalar(std.testing.allocator, .u64);
    defer value.deinit();
    var source = try wit_types.AbiType.map(std.testing.allocator, &key, &value);
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 16,
            .element_stride = 16,
            .element_alignment = 8,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 2 },
            .key = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc },
            },
            .value = .{
                .offset = 8,
                .byte_size = 8,
                .alignment = 8,
                .indirect = .{ .core_words = &.{.i64}, .allocation = .cabi_realloc, .free = .cabi_realloc },
            },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expect(plan.nodes[1].slot_indirect != null);
    try std.testing.expect(plan.nodes[2].slot_indirect != null);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{.i32}, plan.nodes[1].canonical_words);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{.i64}, plan.nodes[2].canonical_words);
    try std.testing.expectEqual(@as(usize, 3), plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 3), plan.cleanup_ledger.entries.len);
}

test "recursive value plan keeps slot and node indirect metadata together" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var nested = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer nested.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "nested", .value = &nested },
    });
    defer source.deinit();

    const slot_indirect = wit_layout.IndirectMeasurement{
        .core_words = &.{ .i32, .i64 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const node_indirect = wit_layout.IndirectMeasurement{
        .core_words = &.{.f64},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{.{ .name = "nested", .offset = 0, .byte_size = 16, .alignment = 8, .indirect = slot_indirect }},
            .indirect = null,
        } },
        .children = &.{.{
            .layout = .{ .tuple = .{
                .byte_size = 16,
                .alignment = 8,
                .fields = &.{
                    .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                    .{ .offset = 8, .byte_size = 8, .alignment = 8 },
                },
                .indirect = node_indirect,
            } },
            .children = &.{
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            },
        }},
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 2), plan.linear_assets.len);
    try std.testing.expect(plan.nodes[1].slot_indirect != null);
    try std.testing.expect(plan.nodes[1].indirect != null);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64 }, plan.nodes[1].canonical_words);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64 }, plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 2), plan.cleanup_ledger.entries.len);
}

test "recursive value plan propagates tuple field indirect metadata before padded sibling" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var source = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer source.deinit();

    const measured = marshal.MeasuredNode{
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
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lower, measured);
    defer plan.deinit();

    try std.testing.expect(plan.nodes[1].slot_indirect != null);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64 }, plan.nodes[1].canonical_words);
    try std.testing.expectEqual(@as(u32, 8), plan.nodes[2].offset);
    try std.testing.expectEqual(@as(usize, 1), plan.linear_assets.len);
    try std.testing.expectEqual(@as(usize, 1), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i64, .i64 }, plan.canonical_words);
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

test "cleanup ledger releases nested list assets before their parents" {
    var u32_type = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer u32_type.deinit();
    var inner_list_type = try wit_types.AbiType.list(std.testing.allocator, &u32_type);
    defer inner_list_type.deinit();
    var outer_list_type = try wit_types.AbiType.list(std.testing.allocator, &inner_list_type);
    defer outer_list_type.deinit();
    var source = try wit_types.AbiType.record(std.testing.allocator, &.{.{ .name = "values", .value = &outer_list_type }});
    defer source.deinit();

    const scalar = marshal.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const inner_list = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 4,
            .element_stride = 4,
            .element_alignment = 4,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{scalar},
    };
    const outer_list = marshal.MeasuredNode{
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
        .children = &.{inner_list},
    };
    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "values", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
        } },
        .children = &.{outer_list},
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lift, measured);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 2), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0 }, plan.linear_assets[plan.cleanup_ledger.entries[0].index].path);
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

test "recursive value plan records nested async Result resource payload" {
    var response = try wit_types.AbiType.resource(std.testing.allocator, "response", .own);
    defer response.deinit();
    var response_record = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "response", .value = &response },
    });
    defer response_record.deinit();
    var error_code = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer error_code.deinit();
    var source = try wit_types.AbiType.result(std.testing.allocator, &response_record, &error_code);
    defer source.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &.{
                .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
                .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            },
        } },
        .children = &.{
            .{
                .layout = .{ .record = .{
                    .byte_size = 4,
                    .alignment = 4,
                    .fields = &.{.{ .name = "response", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null }},
                } },
                .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }},
            },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };

    var plan = try value_plan.build(std.testing.allocator, descriptor(), &source, .lift, measured);
    defer plan.deinit();

    try std.testing.expectEqual(@as(usize, 4), plan.nodes.len);
    try std.testing.expectEqual(@as(usize, 1), plan.resources.len);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0 }, plan.resources[0].path);
    try std.testing.expect(@hasField(@TypeOf(plan.resources[0]), "type_name"));
    if (@hasField(@TypeOf(plan.resources[0]), "type_name")) {
        try std.testing.expectEqualStrings("response", plan.resources[0].type_name);
    }
    try std.testing.expect(@hasDecl(component_resources, "build_resource_plan_from_value_plan"));
    if (@hasDecl(component_resources, "build_resource_plan_from_value_plan")) {
        var resource_plan = try build_nested_response_resource_plan(std.testing.allocator, &plan);
        defer component_resources.deinit_resource_plan(std.testing.allocator, resource_plan);

        try std.testing.expectEqual(@as(usize, 1), resource_plan.transfers.len);
        try std.testing.expectEqualStrings("response", resource_plan.transfers[0].type_name);
        try std.testing.expectEqualSlices(u32, &.{ 0, 0 }, resource_plan.transfers[0].path);
        try std.testing.expectEqual(component_resources.TransferDirection.own_out, resource_plan.transfers[0].direction);
        try std.testing.expectEqual(component_resources.TerminalAction.drop_owned, resource_plan.terminal_action);
        try std.testing.expectEqual(component_resources.TerminalState.pending, resource_plan.terminal_state);
        try component_resources.claim_terminal(&resource_plan, .completed);
        try std.testing.expectEqual(component_resources.TerminalState.completed, resource_plan.terminal_state);
        try std.testing.expectError(
            error.TerminalAlreadyDecided,
            component_resources.claim_terminal(&resource_plan, .failed),
        );

        var failed_plan = try build_nested_response_resource_plan(std.testing.allocator, &plan);
        defer component_resources.deinit_resource_plan(std.testing.allocator, failed_plan);
        try component_resources.claim_terminal(&failed_plan, .failed);
        try std.testing.expectEqual(component_resources.TerminalState.failed, failed_plan.terminal_state);
        try std.testing.expectError(
            error.TerminalAlreadyDecided,
            component_resources.claim_terminal(&failed_plan, .completed),
        );

        var cancelled_plan = try build_nested_response_resource_plan(std.testing.allocator, &plan);
        defer component_resources.deinit_resource_plan(std.testing.allocator, cancelled_plan);
        try component_resources.claim_terminal(&cancelled_plan, .cancelled);
        try std.testing.expectEqual(component_resources.TerminalState.cancelled, cancelled_plan.terminal_state);
        try std.testing.expectError(
            error.TerminalAlreadyDecided,
            component_resources.claim_terminal(&cancelled_plan, .early_drop),
        );

        var early_dropped_plan = try build_nested_response_resource_plan(std.testing.allocator, &plan);
        defer component_resources.deinit_resource_plan(std.testing.allocator, early_dropped_plan);
        try component_resources.claim_terminal(&early_dropped_plan, .early_drop);
        try std.testing.expectEqual(component_resources.TerminalState.early_dropped, early_dropped_plan.terminal_state);
        try std.testing.expectError(
            error.TerminalAlreadyDecided,
            component_resources.claim_terminal(&early_dropped_plan, .cancelled),
        );
    }
    try std.testing.expectEqual(@as(usize, 0), plan.linear_assets.len);
    try std.testing.expectEqualSlices(wit_layout.CoreWord, &.{ .i32, .i32 }, plan.canonical_words);
    try std.testing.expectEqual(@as(usize, 1), plan.cleanup_ledger.entries.len);
    try std.testing.expectEqual(value_plan.CleanupEntryKind.resource, plan.cleanup_ledger.entries[0].kind);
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
