const std = @import("std");
const lexer = @import("lexer.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const producer_payload_wat = @import("codegen_component_producer_payload_wat.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const recursive_producer = @import("codegen_component_recursive_producer.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_types = @import("wit_abi_types.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");

const PayloadFixture = struct {
    source_type: wit_abi_types.AbiType,
    plan: value_plan.ValuePlan,

    fn deinit(self: *PayloadFixture) void {
        self.plan.deinit();
        self.source_type.deinit();
    }
};

const RecursiveVariantListFixture = struct {
    registry: p3_async_manifest.Registry,
    plan: recursive_producer.RecursiveProducerPlan,

    fn deinit(self: *RecursiveVariantListFixture, allocator: std.mem.Allocator) void {
        self.plan.deinit();
        self.registry.deinit(allocator);
    }
};

fn make_recursive_variant_list_fixture(allocator: std.mem.Allocator) !RecursiveVariantListFixture {
    const source = @embedFile("test/check/806_recursive_producer_variant_list.do");
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    errdefer registry.deinit(allocator);
    const plan = try recursive_producer.analyze(allocator, tokens, registry);
    return .{ .registry = registry, .plan = plan };
}

fn expect_payload_emit_error(
    allocator: std.mem.Allocator,
    plan: *const value_plan.ValuePlan,
    measured: marshal_types.MeasuredNode,
    resource_drop_aliases: []const []const u8,
    expected: anyerror,
) !void {
    const emitted = producer_payload_wat.emit(allocator, plan, measured, resource_drop_aliases);
    if (emitted) |wat| {
        allocator.free(wat);
        return error.TestExpectedError;
    } else |err| {
        try std.testing.expectEqual(expected, err);
    }
}

fn make_fixture(allocator: std.mem.Allocator) !PayloadFixture {
    var id = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer id.deinit();
    var first_ticket = try wit_abi_types.AbiType.resource(allocator, "first-ticket", .own);
    defer first_ticket.deinit();
    var second_ticket = try wit_abi_types.AbiType.resource(allocator, "second-ticket", .own);
    defer second_ticket.deinit();
    var entry = try wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "id", .value = &id },
        .{ .name = "first-ticket", .value = &first_ticket },
        .{ .name = "second-ticket", .value = &second_ticket },
    });
    defer entry.deinit();
    var entries = try wit_abi_types.AbiType.list(allocator, &entry);
    defer entries.deinit();
    var source_type = try wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "entries", .value = &entries },
    });
    errdefer source_type.deinit();

    const id_measurement = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const ticket_measurement = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 4,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const second_ticket_measurement = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 8,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const entry_measurement = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "id", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "first-ticket", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "second-ticket", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{ id_measurement, ticket_measurement, second_ticket_measurement },
    };
    const entries_measurement = marshal_types.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 12,
            .element_stride = 12,
            .element_alignment = 4,
            .ticket_offset = 4,
            .capacity = 3,
            .accepted_lengths = &.{ 0, 1, 2, 3 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{entry_measurement},
    };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
        } },
        .children = &.{entries_measurement},
    };
    const plan = try value_plan.build(allocator, .{
        .package = "demo:producer-payload@1.0.0",
        .world = "producer-payload",
        .member = "source.make-entry",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-payload-v1",
    }, &source_type, .lower, measured);
    return .{ .source_type = source_type, .plan = plan };
}

test "producer payload WAT validates nested list records and releases canonical spans safely" {
    const allocator = std.testing.allocator;
    var fixture = try make_fixture(allocator);
    defer fixture.deinit();

    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "entries", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
        } },
        .children = &.{.{
            .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 12,
                .element_stride = 12,
                .element_alignment = 4,
                .ticket_offset = 4,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &.{.{
                .layout = .{ .record = .{
                    .byte_size = 12,
                    .alignment = 4,
                    .fields = &.{
                        .{ .name = "id", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                        .{ .name = "first-ticket", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
                        .{ .name = "second-ticket", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null },
                    },
                } },
                .children = &.{
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    .{ .layout = .{ .scalar = .{ .offset = 8, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                },
            }},
        }},
    };
    var malformed = measured;
    malformed.children = &.{};
    try std.testing.expectError(
        error.MeasuredChildCountMismatch,
        producer_payload_wat.emit(allocator, &fixture.plan, malformed, &.{ "$payload-resource-drop-0", "$payload-resource-drop-1" }),
    );
    try std.testing.expectError(
        error.MissingResourceDrop,
        producer_payload_wat.emit(allocator, &fixture.plan, measured, &.{"$payload-resource-drop-0"}),
    );
    const wat = try producer_payload_wat.emit(
        allocator,
        &fixture.plan,
        measured,
        &.{ "$payload-resource-drop-0", "$payload-resource-drop-1" },
    );
    defer allocator.free(wat);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (type $realloc-type (func (param i32 i32 i32 i32) (result i32)))
        \\  (type $drop-type (func (param i32)))
        \\  (memory (export "memory") 1)
        \\  (global $drop-count (mut i32) (i32.const 0))
        \\  (global $drop-first (mut i32) (i32.const 0))
        \\  (global $drop-second (mut i32) (i32.const 0))
        \\  (global $last-drop (mut i32) (i32.const 0))
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (type $realloc-type) (param $old i32) (param $size i32) (param $align i32) (param $new-size i32) (result i32)
        \\    local.get $old
        \\    if
        \\      global.get $free-count
        \\      i32.const 1
        \\      i32.add
        \\      global.set $free-count
        \\    end
        \\    i32.const 0
        \\  )
        \\  (func $payload-resource-drop-0 (type $drop-type) (param $handle i32)
        \\    local.get $handle
        \\    global.set $drop-first
        \\    i32.const 1
        \\    global.set $last-drop
        \\    global.get $drop-count
        \\    i32.const 1
        \\    i32.add
        \\    global.set $drop-count
        \\  )
        \\  (func $payload-resource-drop-1 (type $drop-type) (param $handle i32)
        \\    local.get $handle
        \\    global.set $drop-second
        \\    i32.const 2
        \\    global.set $last-drop
        \\    global.get $drop-count
        \\    i32.const 1
        \\    i32.add
        \\    global.set $drop-count
        \\  )
        \\  {s}
        \\  (func (export "_start")
        \\    ;; 1 item with an owned resource
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 1 i32.store
        \\    i32.const 200 i32.const 17 i32.store
        \\    i32.const 204 i32.const 91 i32.store
        \\    i32.const 208 i32.const 92 i32.store
        \\    i32.const 212 i32.const 18 i32.store
        \\    i32.const 216 i32.const 93 i32.store
        \\    i32.const 220 i32.const 94 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $drop-count i32.eqz if else unreachable end
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    ;; Empty alignment sentinels are skipped regardless of their pointer.
        \\    i32.const 100 i32.const 248 i32.store
        \\    i32.const 104 i32.const 0 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    ;; Null empty collections skip realloc entirely.
        \\    i32.const 100 i32.const 0 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    ;; Runtime validation enforces capacity, while cleanup uses actual length.
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 4 i32.store
        \\    i32.const 236 i32.const 29 i32.store
        \\    i32.const 240 i32.const 92 i32.store
        \\    i32.const 100 call $validate-payload i32.eqz if else unreachable end
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    ;; Invalid physical spans do not visit children or call realloc.
        \\    i32.const 100 i32.const -4 i32.store
        \\    i32.const 104 i32.const 1 i32.store
        \\    i32.const 100 call $validate-payload i32.eqz if else unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    global.get $drop-count if unreachable end
        \\    ;; An untransferred payload drops nested resources in reverse field order.
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 2 i32.store
        \\    i32.const 200 i32.const 17 i32.store
        \\    i32.const 204 i32.const 91 i32.store
        \\    i32.const 208 i32.const 92 i32.store
        \\    i32.const 212 i32.const 18 i32.store
        \\    i32.const 216 i32.const 93 i32.store
        \\    i32.const 220 i32.const 94 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $drop-count i32.const 4 i32.ne if unreachable end
        \\    global.get $drop-first i32.const 91 i32.ne if unreachable end
        \\    global.get $drop-second i32.const 92 i32.ne if unreachable end
        \\    global.get $last-drop i32.const 1 i32.ne if unreachable end
        \\    global.get $free-count i32.const 3 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $drop-count i32.const 4 i32.ne if unreachable end
        \\    global.get $free-count i32.const 3 i32.ne if unreachable end
        \\  )
        \\)
    , .{wat});
    defer allocator.free(module);

    try parse_and_run_module(allocator, module, "payload");
}

test "producer payload WAT traverses a recursive map value" {
    const allocator = std.testing.allocator;
    var key = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer key.deinit();
    var amount = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer amount.deinit();
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();
    var map_value = try wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "amount", .value = &amount },
        .{ .name = "ticket", .value = &ticket },
    });
    defer map_value.deinit();
    var map = try wit_abi_types.AbiType.map(allocator, &key, &map_value);
    defer map.deinit();
    var source = try wit_abi_types.AbiType.record(allocator, &.{.{ .name = "mapping", .value = &map }});
    defer source.deinit();

    const key_node = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const amount_node = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const ticket_node = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 4,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const value_node = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .name = "amount", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "ticket", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{ amount_node, ticket_node },
    };
    const map_node = marshal_types.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 12,
            .element_stride = 12,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 8, .alignment = 4 },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{ key_node, value_node },
    };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "mapping", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
        } },
        .children = &.{map_node},
    };
    var plan = try value_plan.build(allocator, .{
        .package = "demo:producer-map-value@1.0.0",
        .world = "producer-map-value",
        .member = "source.map-value",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-map-value-v1",
    }, &source, .lower, measured);
    defer plan.deinit();
    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{"$payload-resource-drop-0"});
    defer allocator.free(wat);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $drop-count (mut i32) (i32.const 0))
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param i32 i32 i32) (result i32)
        \\    local.get $old
        \\    if
        \\      global.get $free-count i32.const 1 i32.add global.set $free-count
        \\    end
        \\    i32.const 0)
        \\  (func $payload-resource-drop-0 (param $handle i32)
        \\    global.get $drop-count i32.const 1 i32.add global.set $drop-count)
        \\  {s}
        \\  (func (export "_start")
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 1 i32.store
        \\    i32.const 200 i32.const 7 i32.store
        \\    i32.const 204 i32.const 19 i32.store
        \\    i32.const 208 i32.const 73 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "map-payload");
}

test "producer payload WAT lowers measured indirect aggregate slots" {
    const allocator = std.testing.allocator;
    var left = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer left.deinit();
    var right = wit_abi_types.AbiType.scalar(allocator, .u64);
    defer right.deinit();
    var source = try wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "left", .value = &left },
        .{ .name = "right", .value = &right },
    });
    defer source.deinit();

    const indirect = wit_abi_layout.IndirectMeasurement{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc };
    const indirect_i32 = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const indirect_i64 = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } },
    };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{ .name = "left", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = indirect },
                .{ .name = "right", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = indirect },
            },
        } },
        .children = &.{ indirect_i32, indirect_i64 },
    };
    var plan = try value_plan.build(allocator, .{
        .package = "demo:producer-indirect-record@1.0.0",
        .world = "producer-indirect-record",
        .member = "source.indirect-record",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-indirect-record-v1",
    }, &source, .lower, measured);
    defer plan.deinit();

    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{});
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "func $payload-visit-1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "func $payload-visit-2") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "payload-span-valid (local.get $ptr) (i32.const 1) (i32.const 8) (i32.const 8)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $cabi-realloc (local.get $ptr) (i32.const 8) (i32.const 8) (i32.const 0)") != null);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $first-free (mut i32) (i32.const 0))
        \\  (global $last-free (mut i32) (i32.const 0))
        \\  (global $first-size (mut i32) (i32.const 0))
        \\  (global $first-align (mut i32) (i32.const 0))
        \\  (global $last-size (mut i32) (i32.const 0))
        \\  (global $last-align (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $size i32) (param $align i32) (param i32) (result i32)
        \\    local.get $old
        \\    if
        \\      global.get $free-count i32.eqz
        \\      if local.get $old global.set $first-free local.get $size global.set $first-size local.get $align global.set $first-align end
        \\      local.get $old global.set $last-free
        \\      local.get $size global.set $last-size
        \\      local.get $align global.set $last-align
        \\      global.get $free-count i32.const 1 i32.add global.set $free-count
        \\    end
        \\    i32.const 0)
        \\  {s}
        \\  (func (export "_start")
        \\    i32.const 104 i32.const 200 i32.store
        \\    i32.const 112 i32.const 208 i32.store
        \\    i32.const 200 i32.const 17 i32.store
        \\    i32.const 208 i64.const 123456789 i64.store
        \\    i32.const 104 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 104 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    global.get $first-free i32.const 208 i32.ne if unreachable end
        \\    global.get $last-free i32.const 200 i32.ne if unreachable end
        \\    global.get $first-size i32.const 8 i32.ne if unreachable end
        \\    global.get $first-align i32.const 8 i32.ne if unreachable end
        \\    global.get $last-size i32.const 4 i32.ne if unreachable end
        \\    global.get $last-align i32.const 4 i32.ne if unreachable end
        \\    i32.const 104 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    i32.const 104 i32.const 65536 i32.store
        \\    i32.const 112 i32.const 216 i32.store
        \\    i32.const 216 i64.const 9 i64.store
        \\    i32.const 104 call $validate-payload i32.const 0 i32.ne if unreachable end
        \\    i32.const 104 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 3 i32.ne if unreachable end
        \\    global.get $last-free i32.const 216 i32.ne if unreachable end
        \\    i32.const 104 i32.load i32.eqz i32.eqz if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "indirect-sibling-payload");
}

test "producer payload WAT lowers a padded map pair with indirect fields" {
    const allocator = std.testing.allocator;
    var key = wit_abi_types.AbiType.scalar(allocator, .u64);
    defer key.deinit();
    var value = wit_abi_types.AbiType.scalar(allocator, .u64);
    defer value.deinit();
    var source = try wit_abi_types.AbiType.map(allocator, &key, &value);
    defer source.deinit();

    const indirect = wit_abi_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const scalar = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } },
    };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 24,
            .element_stride = 32,
            .element_alignment = 8,
            .key = .{ .offset = 0, .byte_size = 8, .alignment = 8, .indirect = indirect },
            .value = .{ .offset = 16, .byte_size = 8, .alignment = 8, .indirect = indirect },
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{ scalar, scalar },
    };
    var plan = try value_plan.build(allocator, .{
        .package = "demo:producer-indirect-map@1.0.0",
        .world = "producer-indirect-map",
        .member = "source.indirect-map",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-indirect-map-v1",
    }, &source, .lower, measured);
    defer plan.deinit();

    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{});
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.mul (local.get $i) (i32.const 32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 16") != null);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $first-free (mut i32) (i32.const 0))
        \\  (global $last-free (mut i32) (i32.const 0))
        \\  (global $last-size (mut i32) (i32.const 0))
        \\  (global $last-align (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $size i32) (param $align i32) (param i32) (result i32)
        \\    local.get $old
        \\    if
        \\      global.get $free-count i32.eqz
        \\      if local.get $old global.set $first-free end
        \\      local.get $old global.set $last-free
        \\      local.get $size global.set $last-size
        \\      local.get $align global.set $last-align
        \\      global.get $free-count i32.const 1 i32.add global.set $free-count
        \\    end
        \\    i32.const 0)
        \\  {s}
        \\  (func (export "_start")
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 2 i32.store
        \\    i32.const 200 i32.const 240 i32.store
        \\    i32.const 216 i32.const 272 i32.store
        \\    i32.const 232 i32.const 288 i32.store
        \\    i32.const 248 i32.const 320 i32.store
        \\    i32.const 240 i64.const 11 i64.store
        \\    i32.const 272 i64.const 12 i64.store
        \\    i32.const 288 i64.const 21 i64.store
        \\    i32.const 320 i64.const 22 i64.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 5 i32.ne if unreachable end
        \\    global.get $first-free i32.const 320 i32.ne if unreachable end
        \\    global.get $last-free i32.const 200 i32.ne if unreachable end
        \\    global.get $last-size i32.const 64 i32.ne if unreachable end
        \\    global.get $last-align i32.const 8 i32.ne if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "indirect-padded-map");
}

test "producer payload WAT rejects malformed indirect metadata" {
    const allocator = std.testing.allocator;
    var value = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer value.deinit();
    var source = try wit_abi_types.AbiType.record(allocator, &.{.{ .name = "value", .value = &value }});
    defer source.deinit();

    const indirect = wit_abi_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const scalar = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .slot_indirect = indirect,
    };
    const descriptor = marshal_types.DescriptorIdentity{
        .package = "demo:producer-malformed-indirect@1.0.0",
        .world = "producer-malformed-indirect",
        .member = "source.malformed-indirect",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-malformed-indirect-v1",
    };

    const bad_pointer = wit_abi_layout.IndirectMeasurement{
        .core_words = &.{.i64},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const bad_pointer_measurement = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "value", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = bad_pointer }},
        } },
        .children = &.{.{
            .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            .slot_indirect = bad_pointer,
        }},
    };
    var bad_pointer_plan = try value_plan.build(allocator, descriptor, &source, .lower, bad_pointer_measurement);
    defer bad_pointer_plan.deinit();
    try std.testing.expectError(
        error.InvalidPayloadAsset,
        producer_payload_wat.emit(allocator, &bad_pointer_plan, bad_pointer_measurement, &.{}),
    );

    const out_of_bounds_measurement = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "value", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = indirect }},
        } },
        .children = &.{scalar},
    };
    var out_of_bounds_plan = try value_plan.build(allocator, descriptor, &source, .lower, out_of_bounds_measurement);
    defer out_of_bounds_plan.deinit();
    try std.testing.expectError(
        error.InvalidPayloadSlot,
        producer_payload_wat.emit(allocator, &out_of_bounds_plan, out_of_bounds_measurement, &.{}),
    );

    const drifted_child = marshal_types.MeasuredNode{
        .layout = scalar.layout,
        .slot_indirect = .{ .core_words = &.{.i32}, .allocation = .none, .free = .cabi_realloc },
    };
    const drifted_measurement = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 4,
            .alignment = 4,
            .fields = &.{.{ .name = "value", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = indirect }},
        } },
        .children = &.{drifted_child},
    };
    var drifted_plan = try value_plan.build(allocator, descriptor, &source, .lower, drifted_measurement);
    defer drifted_plan.deinit();
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &drifted_plan, drifted_measurement, &.{}),
    );
}

test "producer payload WAT cleans an indirect list before its backing allocation" {
    const allocator = std.testing.allocator;
    var element = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer element.deinit();
    var items = try wit_abi_types.AbiType.list(allocator, &element);
    defer items.deinit();
    var source = try wit_abi_types.AbiType.record(allocator, &.{.{ .name = "items", .value = &items }});
    defer source.deinit();

    const indirect = wit_abi_layout.IndirectMeasurement{
        .core_words = &.{.i32},
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    };
    const scalar = marshal_types.MeasuredNode{
        .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const indirect_list = marshal_types.MeasuredNode{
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
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "items", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = indirect }},
        } },
        .children = &.{indirect_list},
    };
    var plan = try value_plan.build(allocator, .{
        .package = "demo:producer-indirect-list@1.0.0",
        .world = "producer-indirect-list",
        .member = "source.indirect-list",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-indirect-list-v1",
    }, &source, .lower, measured);
    defer plan.deinit();

    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{});
    defer allocator.free(wat);
    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $first-free (mut i32) (i32.const 0))
        \\  (global $last-free (mut i32) (i32.const 0))
        \\  (global $last-size (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $size i32) (param $align i32) (param i32) (result i32)
        \\    local.get $old
        \\    if
        \\      global.get $free-count i32.eqz if local.get $old global.set $first-free end
        \\      local.get $old global.set $last-free
        \\      local.get $size global.set $last-size
        \\      global.get $free-count i32.const 1 i32.add global.set $free-count
        \\    end
        \\    i32.const 0)
        \\  {s}
        \\  (func (export "_start")
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 200 i32.const 300 i32.store
        \\    i32.const 204 i32.const 2 i32.store
        \\    i32.const 300 i32.const 7 i32.store
        \\    i32.const 304 i32.const 9 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    global.get $first-free i32.const 300 i32.ne if unreachable end
        \\    global.get $last-free i32.const 200 i32.ne if unreachable end
        \\    global.get $last-size i32.const 8 i32.ne if unreachable end
        \\    i32.const 100 i32.const 400 i32.store
        \\    i32.const 400 i32.const 0 i32.store
        \\    i32.const 404 i32.const 0 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 3 i32.ne if unreachable end
        \\    global.get $last-free i32.const 400 i32.ne if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "indirect-list-payload");
}

test "producer payload WAT releases nested list tuples child before parent" {
    const allocator = std.testing.allocator;
    var first = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer first.deinit();
    var second = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer second.deinit();
    var tuple = try wit_abi_types.AbiType.tuple(allocator, &.{ &first, &second });
    defer tuple.deinit();
    var inner_list = try wit_abi_types.AbiType.list(allocator, &tuple);
    defer inner_list.deinit();
    var outer_list = try wit_abi_types.AbiType.list(allocator, &inner_list);
    defer outer_list.deinit();
    var source = try wit_abi_types.AbiType.record(allocator, &.{.{ .name = "groups", .value = &outer_list }});
    defer source.deinit();

    const scalar = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const tuple_node = marshal_types.MeasuredNode{
        .layout = .{ .tuple = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            },
        } },
        .children = &.{ scalar, scalar },
    };
    const inner_list_node = marshal_types.MeasuredNode{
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
        .children = &.{tuple_node},
    };
    const outer_list_node = marshal_types.MeasuredNode{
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
        .children = &.{inner_list_node},
    };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{.{ .name = "groups", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null }},
        } },
        .children = &.{outer_list_node},
    };
    var plan = try value_plan.build(allocator, .{
        .package = "demo:producer-nested-list-tuple@1.0.0",
        .world = "producer-nested-list-tuple",
        .member = "source.nested-list-tuple",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:producer-nested-list-tuple-v1",
    }, &source, .lower, measured);
    defer plan.deinit();
    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{});
    defer allocator.free(wat);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $first-freed (mut i32) (i32.const 0))
        \\  (global $last-freed (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $size i32) (param i32 i32) (result i32)
        \\    local.get $old
        \\    if
        \\      local.get $old global.set $last-freed
        \\      global.get $free-count
        \\      if else local.get $old global.set $first-freed end
        \\      global.get $free-count i32.const 1 i32.add global.set $free-count
        \\    end
        \\    i32.const 0)
        \\  {s}
        \\  (func (export "_start")
        \\    i32.const 100 i32.const 200 i32.store
        \\    i32.const 104 i32.const 1 i32.store
        \\    i32.const 200 i32.const 300 i32.store
        \\    i32.const 204 i32.const 1 i32.store
        \\    i32.const 300 i32.const 11 i32.store
        \\    i32.const 304 i32.const 22 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 2 i32.ne if unreachable end
        \\    global.get $first-freed i32.const 300 i32.ne if unreachable end
        \\    global.get $last-freed i32.const 200 i32.ne if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "nested-list-tuple");
}

test "recursive producer releases partial payload allocations before terminal failure" {
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, @embedFile("test/check/797_recursive_producer.do"));
    defer allocator.free(tokens);

    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var plan = try recursive_producer.analyze(allocator, tokens, registry);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 2), plan.value_plan.linear_assets.len);

    const production_wat = try recursive_producer.emit_component_wat_for_tokens(allocator, tokens);
    defer allocator.free(production_wat);
    const failed_memory_grow = std.mem.indexOf(
        u8,
        production_wat,
        "memory.grow\n        i32.const -1\n        i32.eq\n        if",
    ) orelse return error.TestUnexpectedResult;
    const failure_block = production_wat[failed_memory_grow..];
    const rollback = std.mem.indexOf(u8, failure_block, "call $host-result-allocation-rollback") orelse
        return error.TestUnexpectedResult;
    const trap = std.mem.indexOf(u8, failure_block, "unreachable") orelse return error.TestUnexpectedResult;
    try std.testing.expect(rollback < trap);

    const payload_wat = try producer_payload_wat.emit(
        allocator,
        &plan.value_plan,
        plan.measured,
        &.{"$ticket-drop"},
    );
    defer allocator.free(payload_wat);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $allocation-count (mut i32) (i32.const 0))
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $free-order (mut i32) (i32.const 0))
        \\  (global $unexpected-free-count (mut i32) (i32.const 0))
        \\  (global $first-pointer (mut i32) (i32.const 0))
        \\  (global $second-pointer (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $old-size i32) (param $align i32) (param $size i32) (result i32)
        \\    (local $ptr i32)
        \\    local.get $size
        \\    i32.eqz
        \\    if
        \\      local.get $old
        \\      global.get $second-pointer
        \\      i32.eq
        \\      if
        \\        global.get $free-order
        \\        i32.const 10
        \\        i32.mul
        \\        i32.const 2
        \\        i32.add
        \\        global.set $free-order
        \\      else
        \\        local.get $old
        \\        global.get $first-pointer
        \\        i32.eq
        \\        if
        \\          global.get $free-order
        \\          i32.const 10
        \\          i32.mul
        \\          i32.const 1
        \\          i32.add
        \\          global.set $free-order
        \\        else
        \\          global.get $unexpected-free-count
        \\          i32.const 1
        \\          i32.add
        \\          global.set $unexpected-free-count
        \\        end
        \\      end
        \\      global.get $free-count
        \\      i32.const 1
        \\      i32.add
        \\      global.set $free-count
        \\      i32.const 0
        \\      return
        \\    end
        \\    global.get $allocation-count
        \\    i32.const 1
        \\    i32.add
        \\    global.set $allocation-count
        \\    global.get $allocation-count
        \\    i32.const 1
        \\    i32.eq
        \\    if (result i32)
        \\      i32.const 256
        \\    else
        \\      global.get $allocation-count
        \\      i32.const 2
        \\      i32.eq
        \\      if (result i32)
        \\        i32.const 512
        \\      else
        \\        memory.size
        \\        i32.const 65536
        \\        i32.mul
        \\      end
        \\    end
        \\    local.set $ptr
        \\    global.get $allocation-count
        \\    i32.const 1
        \\    i32.eq
        \\    if
        \\      local.get $ptr
        \\      global.set $first-pointer
        \\    end
        \\    global.get $allocation-count
        \\    i32.const 2
        \\    i32.eq
        \\    if
        \\      local.get $ptr
        \\      global.set $second-pointer
        \\    end
        \\    local.get $ptr
        \\  )
        \\  (func $allocate (param $size i32) (result i32)
        \\    i32.const 0
        \\    i32.const 0
        \\    i32.const 4
        \\    local.get $size
        \\    call $cabi-realloc)
        \\  (func $ticket-drop (param $handle i32)
        \\    local.get $handle
        \\    drop)
        \\  {s}
        \\  (func $trace (export "trace") (result i32)
        \\    (local $map i32) (local $first-list i32) (local $failed-list i32) (local $validation-failed i32)
        \\    i32.const 32
        \\    call $allocate
        \\    local.set $map
        \\    i32.const 8
        \\    call $allocate
        \\    local.set $first-list
        \\    i32.const 4
        \\    call $allocate
        \\    local.set $failed-list
        \\    i32.const 100
        \\    local.get $map
        \\    i32.store offset=0
        \\    i32.const 100
        \\    i32.const 2
        \\    i32.store offset=4
        \\    i32.const 100
        \\    i32.const 77
        \\    i32.store offset=8
        \\    local.get $map
        \\    i32.const 7
        \\    i32.store offset=0
        \\    local.get $map
        \\    i32.const 10
        \\    i32.store offset=4
        \\    local.get $map
        \\    local.get $first-list
        \\    i32.store offset=8
        \\    local.get $map
        \\    i32.const 2
        \\    i32.store offset=12
        \\    local.get $map
        \\    i32.const 8
        \\    i32.store offset=16
        \\    local.get $map
        \\    i32.const 20
        \\    i32.store offset=20
        \\    local.get $map
        \\    local.get $failed-list
        \\    i32.store offset=24
        \\    local.get $map
        \\    i32.const 1
        \\    i32.store offset=28
        \\    i32.const 100
        \\    call $validate-payload
        \\    i32.eqz
        \\    local.set $validation-failed
        \\    i32.const 100
        \\    i32.const 1
        \\    call $release-payload
        \\    local.get $validation-failed
        \\    global.get $allocation-count
        \\    i32.const 3
        \\    i32.eq
        \\    i32.and
        \\    global.get $free-count
        \\    i32.const 2
        \\    i32.eq
        \\    i32.and
        \\    global.get $free-order
        \\    i32.const 21
        \\    i32.eq
        \\    i32.and
        \\    global.get $unexpected-free-count
        \\    i32.eqz
        \\    i32.and)
        \\  (func (export "trap-after-cleanup")
        \\    call $trace
        \\    drop
        \\    unreachable)
        \\)
    , .{payload_wat});
    defer allocator.free(module);

    try parse_and_run_partial_failure_module(allocator, module, "recursive-producer-partial-failure");
}

fn parse_and_run_module(allocator: std.mem.Allocator, module: []const u8, name: []const u8) !void {
    var temp_dir = std.testing.tmpDir(.{});
    defer temp_dir.cleanup();
    const root = try temp_dir.dir.realPathFileAlloc(std.testing.io, ".", allocator);
    defer allocator.free(root.ptr[0 .. root.len + 1]);
    const wat_name = try std.fmt.allocPrint(allocator, "{s}.wat", .{name});
    defer allocator.free(wat_name);
    const wasm_name = try std.fmt.allocPrint(allocator, "{s}.wasm", .{name});
    defer allocator.free(wasm_name);
    const wat_path = try std.fs.path.join(allocator, &.{ root, wat_name });
    defer allocator.free(wat_path);
    const wasm_path = try std.fs.path.join(allocator, &.{ root, wasm_name });
    defer allocator.free(wasm_path);
    try temp_dir.dir.writeFile(std.testing.io, .{ .sub_path = wat_name, .data = module });
    const parsed = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasm-tools", "parse", wat_path, "-o", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(parsed.stdout);
    defer allocator.free(parsed.stderr);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, parsed.term);
    const executed = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasmtime", "run", "--invoke", "_start", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(executed.stdout);
    defer allocator.free(executed.stderr);
    switch (executed.term) {
        .exited => |code| if (code != 0) {
            std.debug.print("wasmtime failed for {s}: {s}\n", .{ name, executed.stderr });
        },
        else => std.debug.print("wasmtime terminated for {s}: {s}\n", .{ name, executed.stderr }),
    }
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, executed.term);
}

fn parse_and_run_partial_failure_module(allocator: std.mem.Allocator, module: []const u8, name: []const u8) !void {
    var temp_dir = std.testing.tmpDir(.{});
    defer temp_dir.cleanup();
    const root = try temp_dir.dir.realPathFileAlloc(std.testing.io, ".", allocator);
    defer allocator.free(root.ptr[0 .. root.len + 1]);
    const wat_name = try std.fmt.allocPrint(allocator, "{s}.wat", .{name});
    defer allocator.free(wat_name);
    const wasm_name = try std.fmt.allocPrint(allocator, "{s}.wasm", .{name});
    defer allocator.free(wasm_name);
    const wat_path = try std.fs.path.join(allocator, &.{ root, wat_name });
    defer allocator.free(wat_path);
    const wasm_path = try std.fs.path.join(allocator, &.{ root, wasm_name });
    defer allocator.free(wasm_path);
    try temp_dir.dir.writeFile(std.testing.io, .{ .sub_path = wat_name, .data = module });

    const parsed = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasm-tools", "parse", wat_path, "-o", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(parsed.stdout);
    defer allocator.free(parsed.stderr);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, parsed.term);

    const trace = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasmtime", "run", "--invoke", "trace", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(trace.stdout);
    defer allocator.free(trace.stderr);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, trace.term);
    try std.testing.expectEqualStrings("1", std.mem.trim(u8, trace.stdout, " \t\r\n"));

    const trap = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasmtime", "run", "--invoke", "trap-after-cleanup", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(trap.stdout);
    defer allocator.free(trap.stderr);
    try std.testing.expect(switch (trap.term) {
        .exited => |code| code != 0,
        else => true,
    });
    try std.testing.expect(std.mem.indexOf(u8, trap.stderr, "unreachable") != null);
}

fn parse_and_expect_trap_module(
    allocator: std.mem.Allocator,
    module: []const u8,
    name: []const u8,
    entrypoint: []const u8,
) !void {
    var temp_dir = std.testing.tmpDir(.{});
    defer temp_dir.cleanup();
    const root = try temp_dir.dir.realPathFileAlloc(std.testing.io, ".", allocator);
    defer allocator.free(root.ptr[0 .. root.len + 1]);
    const wat_name = try std.fmt.allocPrint(allocator, "{s}.wat", .{name});
    defer allocator.free(wat_name);
    const wasm_name = try std.fmt.allocPrint(allocator, "{s}.wasm", .{name});
    defer allocator.free(wasm_name);
    const wat_path = try std.fs.path.join(allocator, &.{ root, wat_name });
    defer allocator.free(wat_path);
    const wasm_path = try std.fs.path.join(allocator, &.{ root, wasm_name });
    defer allocator.free(wasm_path);
    try temp_dir.dir.writeFile(std.testing.io, .{ .sub_path = wat_name, .data = module });

    const parsed = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasm-tools", "parse", wat_path, "-o", wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(parsed.stdout);
    defer allocator.free(parsed.stderr);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, parsed.term);

    const trapped = try std.process.run(allocator, std.testing.io, .{
        .argv = &.{ "wasmtime", "run", "--invoke", entrypoint, wasm_path },
        .stderr_limit = .limited(4096),
    });
    defer allocator.free(trapped.stdout);
    defer allocator.free(trapped.stderr);
    try std.testing.expect(switch (trapped.term) {
        .exited => |code| code != 0,
        else => true,
    });
    try std.testing.expect(std.mem.indexOf(u8, trapped.stderr, "unreachable") != null);
}

fn emit_tag_only_variant(allocator: std.mem.Allocator, tag: u32) ![]u8 {
    var source = try wit_abi_types.AbiType.variant(allocator, &.{.{ .tag = tag, .name = "only", .payload = null }});
    defer source.deinit();
    const cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "only", .tag = tag, .payload_required = false, .payload = null },
    };
    const measured = marshal_types.MeasuredNode{ .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 4,
        .alignment = 4,
        .cases = &cases,
    } } };
    var plan = try value_plan.build(allocator, .{
        .package = "do:test-variant-tag-width@0.1.0",
        .world = "producer",
        .member = "source.make-value",
        .revision = "variant-tag-width-test",
        .schema_hash = "sha256:variant-tag-width-test",
    }, &source, .lower, measured);
    defer plan.deinit();
    return producer_payload_wat.emit(allocator, &plan, measured, &.{});
}

test "producer payload WAT dispatches only active nested variant payloads" {
    const allocator = std.testing.allocator;
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();
    var scalar = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer scalar.deinit();
    var nested = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "inner-empty", .payload = null },
        .{ .tag = 2, .name = "first-ticket", .payload = &ticket },
        .{ .tag = 4, .name = "inner-spacer", .payload = null },
        .{ .tag = 7, .name = "second-ticket", .payload = &ticket },
    });
    defer nested.deinit();
    var source = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "empty", .payload = null },
        .{ .tag = 1, .name = "nested", .payload = &nested },
        .{ .tag = 9, .name = "plain", .payload = &scalar },
    });
    defer source.deinit();

    const nested_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "inner-empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "first-ticket", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "inner-spacer", .tag = 4, .payload_required = false, .payload = null },
        .{ .name = "second-ticket", .tag = 7, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const handle = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } };
    const nested_measurement = marshal_types.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &nested_cases,
        } },
        .children = &.{ handle, handle },
    };
    const source_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "empty", .tag = 0, .payload_required = false, .payload = null },
        .{ .name = "nested", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
        .{ .name = "plain", .tag = 9, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const scalar_measurement = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 12,
            .alignment = 4,
            .cases = &source_cases,
        } },
        .children = &.{ nested_measurement, scalar_measurement },
    };
    var plan = try value_plan.build(allocator, .{
        .package = "do:test-variant-producer@0.1.0",
        .world = "producer",
        .member = "source.make-value",
        .revision = "variant-payload-test",
        .schema_hash = "sha256:variant-payload-test",
    }, &source, .lower, measured);
    defer plan.deinit();

    const aliases = [_][]const u8{ "$ticket-drop", "$ticket-drop" };
    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &aliases);
    defer allocator.free(wat);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "call $ticket-drop"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "i32.load8_u offset=0"));
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $payload-visit-4") == null);

    const duplicate_tag_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        nested_cases[0],
        nested_cases[1],
        nested_cases[2],
        .{ .name = "second-ticket", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    var duplicate_tag_nested = nested_measurement;
    var duplicate_tag_layout = duplicate_tag_nested.layout.variant;
    duplicate_tag_layout.cases = &duplicate_tag_cases;
    duplicate_tag_nested.layout = .{ .variant = duplicate_tag_layout };
    const duplicate_tag_children = [_]marshal_types.MeasuredNode{ duplicate_tag_nested, scalar_measurement };
    var duplicate_tag_measurement = measured;
    duplicate_tag_measurement.children = &duplicate_tag_children;
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &plan, duplicate_tag_measurement, &aliases),
    );

    const missing_required_payload_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        nested_cases[0],
        .{ .name = "first-ticket", .tag = 2, .payload_required = true, .payload = null },
        nested_cases[2],
        nested_cases[3],
    };
    var missing_required_payload_nested = nested_measurement;
    var missing_required_payload_layout = missing_required_payload_nested.layout.variant;
    missing_required_payload_layout.cases = &missing_required_payload_cases;
    missing_required_payload_nested.layout = .{ .variant = missing_required_payload_layout };
    const missing_payload_children = [_]marshal_types.MeasuredNode{ missing_required_payload_nested, scalar_measurement };
    var missing_payload_measurement = measured;
    missing_payload_measurement.children = &missing_payload_children;
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &plan, missing_payload_measurement, &aliases),
    );

    const mismatched_payload_core_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        source_cases[0],
        source_cases[1],
        .{ .name = "plain", .tag = 9, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .f32 } },
    };
    var mismatched_payload_core_measurement = measured;
    var mismatched_payload_core_layout = mismatched_payload_core_measurement.layout.variant;
    mismatched_payload_core_layout.cases = &mismatched_payload_core_cases;
    mismatched_payload_core_measurement.layout = .{ .variant = mismatched_payload_core_layout };
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &plan, mismatched_payload_core_measurement, &aliases),
    );

    const indirect = wit_abi_layout.IndirectMeasurement{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc };
    var indirect_root = measured;
    var indirect_root_layout = indirect_root.layout.variant;
    indirect_root_layout.indirect = indirect;
    indirect_root.layout = .{ .variant = indirect_root_layout };
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &plan, indirect_root, &aliases),
    );

    var indirect_nested = nested_measurement;
    var indirect_nested_layout = indirect_nested.layout.variant;
    indirect_nested_layout.indirect = indirect;
    indirect_nested.layout = .{ .variant = indirect_nested_layout };
    const indirect_children = [_]marshal_types.MeasuredNode{ indirect_nested, scalar_measurement };
    var indirect_payload = measured;
    indirect_payload.children = &indirect_children;
    try std.testing.expectError(
        error.UnsupportedPayloadLayout,
        producer_payload_wat.emit(allocator, &plan, indirect_payload, &aliases),
    );

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $drop-count (mut i32) (i32.const 0))
        \\  (global $drop-handle (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param i32 i32 i32 i32) (result i32) i32.const 0)
        \\  (func $ticket-drop (param $handle i32)
        \\    local.get $handle global.set $drop-handle
        \\    global.get $drop-count i32.const 1 i32.add global.set $drop-count)
        \\  {s}
        \\  (func (export "_start")
        \\    ;; Drop only the active first nested resource arm.
        \\    i32.const 100 i32.const 1 i32.store8
        \\    i32.const 104 i32.const 2 i32.store8
        \\    i32.const 108 i32.const 111 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 2 call $release-payload
        \\    global.get $drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $drop-handle i32.const 111 i32.ne if unreachable end
        \\    i32.const 108 i32.load i32.eqz if else unreachable end
        \\    ;; The second resource case shares the same payload span.
        \\    i32.const 100 i32.const 1 i32.store8
        \\    i32.const 104 i32.const 7 i32.store8
        \\    i32.const 108 i32.const 222 i32.store
        \\    i32.const 100 i32.const 2 call $release-payload
        \\    global.get $drop-count i32.const 2 i32.ne if unreachable end
        \\    global.get $drop-handle i32.const 222 i32.ne if unreachable end
        \\    i32.const 108 i32.load i32.eqz if else unreachable end
        \\    ;; Transferred resources are never dropped by the guest.
        \\    i32.const 100 i32.const 1 i32.store8
        \\    i32.const 104 i32.const 2 i32.store8
        \\    i32.const 108 i32.const 333 i32.store
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $drop-count i32.const 2 i32.ne if unreachable end
        \\    i32.const 108 i32.load i32.const 333 i32.ne if unreachable end
        \\    ;; Payloadless inner and outer cases leave stale handle bytes untouched.
        \\    i32.const 100 i32.const 1 i32.store8
        \\    i32.const 104 i32.const 4 i32.store8
        \\    i32.const 108 i32.const -1 i32.store
        \\    i32.const 100 i32.const 2 call $release-payload
        \\    global.get $drop-count i32.const 2 i32.ne if unreachable end
        \\    i32.const 100 i32.const 0 i32.store8
        \\    i32.const 104 i32.const -1 i32.store
        \\    i32.const 100 i32.const 2 call $release-payload
        \\    global.get $drop-count i32.const 2 i32.ne if unreachable end
        \\    ;; A payload arm without a cleanup action does not read a handle.
        \\    i32.const 100 i32.const 9 i32.store8
        \\    i32.const 104 i32.const -1 i32.store
        \\    i32.const 100 i32.const 2 call $release-payload
        \\    global.get $drop-count i32.const 2 i32.ne if unreachable end)
        \\  (func (export "invalid-root-tag")
        \\    i32.const 100 i32.const 2 i32.store8
        \\    i32.const 100 call $validate-payload drop)
        \\  (func (export "invalid-nested-tag")
        \\    i32.const 100 i32.const 1 i32.store8
        \\    i32.const 104 i32.const 5 i32.store8
        \\    i32.const 100 call $validate-payload drop)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "nested-variant-payload");
    try parse_and_expect_trap_module(allocator, module, "invalid-root-variant-tag", "invalid-root-tag");
    try parse_and_expect_trap_module(allocator, module, "invalid-nested-variant-tag", "invalid-nested-tag");
}

test "producer payload WAT chooses variant tag load width from maximum tag" {
    const allocator = std.testing.allocator;
    const narrow = try emit_tag_only_variant(allocator, 0xff);
    defer allocator.free(narrow);
    const medium = try emit_tag_only_variant(allocator, 0x100);
    defer allocator.free(medium);
    const wide = try emit_tag_only_variant(allocator, 0x10000);
    defer allocator.free(wide);

    try std.testing.expect(std.mem.indexOf(u8, narrow, "i32.load8_u offset=0") != null);
    try std.testing.expect(std.mem.indexOf(u8, medium, "i32.load16_u offset=0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wide, "i32.load offset=0") != null);
}

test "producer payload WAT permits variant payload overlap and rejects record overlap" {
    const allocator = std.testing.allocator;
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();

    var variant = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 1, .name = "first", .payload = &ticket },
        .{ .tag = 7, .name = "second", .payload = &ticket },
    });
    defer variant.deinit();
    const overlapping_variant_cases = [_]wit_abi_layout.VariantCaseMeasurement{
        .{ .name = "first", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "second", .tag = 7, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    const handle = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } };
    const variant_measurement = marshal_types.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &overlapping_variant_cases,
        } },
        .children = &.{ handle, handle },
    };
    var variant_plan = try value_plan.build(allocator, .{
        .package = "do:test-variant-overlap@0.1.0",
        .world = "producer",
        .member = "source.make-value",
        .revision = "variant-overlap-test",
        .schema_hash = "sha256:variant-overlap-test",
    }, &variant, .lower, variant_measurement);
    defer variant_plan.deinit();
    const variant_aliases = [_][]const u8{ "$ticket-drop", "$ticket-drop" };
    const variant_wat = try producer_payload_wat.emit(allocator, &variant_plan, variant_measurement, &variant_aliases);
    defer allocator.free(variant_wat);

    var first = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer first.deinit();
    var second = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer second.deinit();
    var record = try wit_abi_types.AbiType.record(allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer record.deinit();
    const record_fields = [_]wit_abi_layout.FieldMeasurement{
        .{ .name = "first", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
        .{ .name = "second", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
    };
    const record_measurement = marshal_types.MeasuredNode{
        .layout = .{ .record = .{ .byte_size = 8, .alignment = 4, .fields = &record_fields } },
        .children = &.{ handle, handle },
    };
    var record_plan = try value_plan.build(allocator, .{
        .package = "do:test-record-overlap@0.1.0",
        .world = "producer",
        .member = "source.make-value",
        .revision = "record-overlap-test",
        .schema_hash = "sha256:record-overlap-test",
    }, &record, .lower, record_measurement);
    defer record_plan.deinit();

    var overlapping_fields = record_fields;
    overlapping_fields[1].offset = 0;
    var overlapping_measurement = record_measurement;
    var overlapping_record = overlapping_measurement.layout.record;
    overlapping_record.fields = &overlapping_fields;
    overlapping_measurement.layout = .{ .record = overlapping_record };
    record_plan.nodes[2].offset = 0;
    try std.testing.expectError(
        error.InvalidPayloadSlot,
        producer_payload_wat.emit(allocator, &record_plan, overlapping_measurement, &variant_aliases),
    );
}

test "producer payload WAT validates and cleans only the active variant case" {
    const allocator = std.testing.allocator;
    var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
    defer ticket.deinit();
    var value = wit_abi_types.AbiType.scalar(allocator, .u32);
    defer value.deinit();
    var event = try wit_abi_types.AbiType.variant(allocator, &.{
        .{ .tag = 0, .name = "ticket", .payload = &ticket },
        .{ .tag = 1, .name = "idle", .payload = null },
        .{ .tag = 2, .name = "value", .payload = &value },
    });
    defer event.deinit();

    const ticket_payload = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 4,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const value_payload = marshal_types.MeasuredNode{ .layout = .{ .scalar = .{
        .offset = 4,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } };
    const measured = marshal_types.MeasuredNode{
        .layout = .{ .variant = .{
            .tag_offset = 0,
            .payload_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .cases = &.{
                .{ .name = "ticket", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
                .{ .name = "idle", .tag = 1, .payload_required = false, .payload = null },
                .{ .name = "value", .tag = 2, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            },
        } },
        .children = &.{ ticket_payload, value_payload },
    };
    var plan = try value_plan.build(allocator, .{
        .package = "do:recursive-producer-variant@0.1.0",
        .world = "recursive-producer-variant",
        .member = "source.make-event",
        .revision = "p3-async-wit-v1",
        .schema_hash = "sha256:recursive-producer-variant-v1",
    }, &event, .lower, measured);
    defer plan.deinit();

    const wat = try producer_payload_wat.emit(allocator, &plan, measured, &.{"$payload-ticket-drop"});
    defer allocator.free(wat);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $ticket-drop-count (mut i32) (i32.const 0))
        \\  (global $last-ticket-drop (mut i32) (i32.const 0))
        \\  (func $payload-ticket-drop (param $handle i32)
        \\    (global.set $last-ticket-drop (local.get $handle))
        \\    (global.set $ticket-drop-count (i32.add (global.get $ticket-drop-count) (i32.const 1))))
        \\  {s}
        \\  (func (export "_start")
        \\    ;; A ticket case transfers without dropping the owned handle.
        \\    i32.const 100 i32.const 0 i32.store
        \\    i32.const 104 i32.const 73 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 0 call $release-payload
        \\    global.get $ticket-drop-count i32.eqz if else unreachable end
        \\    i32.const 104 i32.load i32.const 73 i32.ne if unreachable end
        \\    ;; An untransferred ticket is dropped once, then the variant is inert.
        \\    i32.const 104 i32.const 77 i32.store
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $last-ticket-drop i32.const 77 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    ;; Payload-looking words in idle and value cases are not resources.
        \\    i32.const 100 i32.const 1 i32.store
        \\    i32.const 104 i32.const 81 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 2 i32.store
        \\    i32.const 104 i32.const 82 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    ;; Unknown tags fail validation and never call the ticket destructor.
        \\    i32.const 100 i32.const 99 i32.store
        \\    i32.const 104 i32.const 91 i32.store
        \\    i32.const 100 call $validate-payload i32.eqz if else unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\  )
        \\)
    , .{wat});
    defer allocator.free(module);

    try parse_and_run_module(allocator, module, "variant-payload");
}

test "toolchain recursive producer payload WAT validates and cleans the active variant list case" {
    const allocator = std.testing.allocator;
    var fixture = try make_recursive_variant_list_fixture(allocator);
    defer fixture.deinit(allocator);

    const wat = try producer_payload_wat.emit(
        allocator,
        &fixture.plan.value_plan,
        fixture.plan.measured,
        &.{"$payload-ticket-drop"},
    );
    defer allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(i32.const 2)) (then") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $payload-visit-2 (i32.add (local.get $base) (i32.const 4))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.set $length (i32.load offset=4 (local.get $base)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.set $ptr (i32.load offset=0 (local.get $base)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $cabi-realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $payload-ticket-drop") != null);

    const module = try std.fmt.allocPrint(allocator,
        \\(module
        \\  (memory 1)
        \\  (global $free-count (mut i32) (i32.const 0))
        \\  (global $last-free (mut i32) (i32.const 0))
        \\  (global $last-size (mut i32) (i32.const 0))
        \\  (global $ticket-drop-count (mut i32) (i32.const 0))
        \\  (global $last-ticket-drop (mut i32) (i32.const 0))
        \\  (func $cabi-realloc (param $old i32) (param $size i32) (param $align i32) (param $new-size i32) (result i32)
        \\    (if (local.get $old) (then
        \\      (global.set $free-count (i32.add (global.get $free-count) (i32.const 1)))
        \\      (global.set $last-free (local.get $old))
        \\      (global.set $last-size (local.get $size))))
        \\    (i32.const 0))
        \\  (func $payload-ticket-drop (param $handle i32)
        \\    (global.set $last-ticket-drop (local.get $handle))
        \\    (global.set $ticket-drop-count (i32.add (global.get $ticket-drop-count) (i32.const 1))))
        \\  {s}
        \\  (func (export "_start")
        \\    ;; Ticket cleanup runs only for tag 0.
        \\    i32.const 100 i32.const 0 i32.store
        \\    i32.const 104 i32.const 77 i32.store
        \\    i32.const 108 i32.const 1 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $last-ticket-drop i32.const 77 i32.ne if unreachable end
        \\    global.get $free-count i32.eqz if else unreachable end
        \\    ;; Idle ignores payload words that resemble a list slot.
        \\    i32.const 100 i32.const 1 i32.store
        \\    i32.const 104 i32.const 200 i32.store
        \\    i32.const 108 i32.const 1 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    global.get $free-count i32.eqz if else unreachable end
        \\    ;; An empty active list validates without a free.
        \\    i32.const 100 i32.const 2 i32.store
        \\    i32.const 104 i32.const 0 i32.store
        \\    i32.const 108 i32.const 0 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.eqz if else unreachable end
        \\    ;; A non-empty active list validates and releases its backing span once.
        \\    i32.const 100 i32.const 2 i32.store
        \\    i32.const 104 i32.const 200 i32.store
        \\    i32.const 108 i32.const 1 i32.store
        \\    i32.const 200 i32.const 33 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    global.get $last-free i32.const 200 i32.ne if unreachable end
        \\    global.get $last-size i32.const 4 i32.ne if unreachable end
        \\    i32.const 104 i32.load i32.eqz if else unreachable end
        \\    i32.const 108 i32.load i32.eqz if else unreachable end
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end
        \\    ;; Invalid list pointers fail validation and are not passed to realloc.
        \\    i32.const 100 i32.const 2 i32.store
        \\    i32.const 104 i32.const 0 i32.store
        \\    i32.const 108 i32.const 1 i32.store
        \\    i32.const 100 call $validate-payload i32.eqz if else unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    i32.const 104 i32.load i32.eqz if else unreachable end
        \\    i32.const 108 i32.load i32.eqz if else unreachable end
        \\    ;; Scalar value and unknown tags never release list or ticket payloads.
        \\    i32.const 100 i32.const 3 i32.store
        \\    i32.const 104 i32.const 201 i32.store
        \\    i32.const 108 i32.const 1 i32.store
        \\    i32.const 100 call $validate-payload i32.const 1 i32.ne if unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    i32.const 100 i32.const 99 i32.store
        \\    i32.const 100 call $validate-payload i32.eqz if else unreachable end
        \\    i32.const 100 i32.const 1 call $release-payload
        \\    global.get $free-count i32.const 1 i32.ne if unreachable end
        \\    global.get $ticket-drop-count i32.const 1 i32.ne if unreachable end)
        \\)
    , .{wat});
    defer allocator.free(module);
    try parse_and_run_module(allocator, module, "variant-list-payload");
}

test "toolchain recursive producer payload WAT rejects a wrong variant list word count" {
    const allocator = std.testing.allocator;
    var fixture = try make_recursive_variant_list_fixture(allocator);
    defer fixture.deinit(allocator);

    const list_index = for (fixture.plan.value_plan.nodes, 0..) |node, index| {
        if (node.kind == .list) break index;
    } else return error.TestUnexpectedResult;
    const original_words = fixture.plan.value_plan.nodes[list_index].canonical_words;
    var wrong_words = [_]wit_abi_layout.CoreWord{.i32};
    fixture.plan.value_plan.nodes[list_index].canonical_words = &wrong_words;
    const result = expect_payload_emit_error(
        allocator,
        &fixture.plan.value_plan,
        fixture.plan.measured,
        &.{"$payload-ticket-drop"},
        error.InvalidPayloadSlot,
    );
    fixture.plan.value_plan.nodes[list_index].canonical_words = original_words;
    try result;
}

test "toolchain recursive producer payload WAT rejects drifted variant list slot offsets" {
    const allocator = std.testing.allocator;
    var fixture = try make_recursive_variant_list_fixture(allocator);
    defer fixture.deinit(allocator);

    const changed_children = try allocator.dupe(marshal_types.MeasuredNode, fixture.plan.measured.children);
    defer allocator.free(changed_children);
    var list_node = changed_children[1];
    var list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    list.pointer_offset = 4;
    list.length_offset = 0;
    list_node.layout = .{ .list = list };
    changed_children[1] = list_node;
    var changed_measured = fixture.plan.measured;
    changed_measured.children = changed_children;

    var changed_plan = try value_plan.build(
        allocator,
        fixture.plan.value_plan.descriptor,
        &fixture.plan.source_type,
        .lower,
        changed_measured,
    );
    defer changed_plan.deinit();
    try expect_payload_emit_error(
        allocator,
        &changed_plan,
        changed_measured,
        &.{"$payload-ticket-drop"},
        error.UnsupportedPayloadLayout,
    );
}
