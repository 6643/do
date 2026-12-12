const std = @import("std");
const emitter = @import("codegen_component_producer_emitter.zig");
const facts = @import("codegen_component_producer_facts.zig");
const fragments = @import("codegen_component_producer_fragments.zig");
const lexer = @import("lexer.zig");
const mapping_probe = @import("codegen_component_producer_mapping_probe.zig");
const producer = @import("codegen_component_owned_record_stream_producer.zig");
const producer_plan = @import("codegen_component_producer_plan.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const state_ir = @import("codegen_component_producer_state_ir.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const value_plan = @import("codegen_component_value_plan.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");

const direct_template: []const u8 = @embedFile("owned_record_stream_producer_template.wat");

const emitter_source: []const u8 = @embedFile("codegen_component_producer_emitter.zig");

const exact_source =
    \\make_ticket = @host_func("do:g6-2-owned-record-producer/source@0.1.0", "make-ticket", (u32) -> Ticket)
    \\consume = @host_async_func("do:g6-2-owned-record-producer@0.1.0", "consume-via-stream", (StreamWriter<ResourceEntry>) -> Result<nil, ProducerError>)
    \\Ticket = @wasi_resource("do:g6-2-owned-record-producer/source/ticket", { .id i64 })
    \\ResourceEntry { .ticket Ticket }
    \\ProducerError error = Io | Pipe | InvalidMode
    \\produce(mode u32) -> Result<nil, ProducerError> {
    \\    return Ok()
    \\}
    \\start() {}
;

const payload_start: u32 = 4086;
const lifecycle_start: u32 = 4491;
const metadata_start: u32 = 6364;
const suffix_start: u32 = 15517;
const direct_markers = [_][]const u8{
    "[producer-record-byte-size] 4",
    "[producer-record-ticket-offset] 0",
    "[producer-stream-capacity] 1",
    "[producer-ticket-seed] 111",
    "[producer-record-transfer]",
    "[producer-resource-drop-exactly-once]",
    "[producer-child-before-parent-cleanup]",
};
const direct_fragments = [_]fragments.Fragment{
    .{ .name = "direct-prefix", .kind = .prefix, .span = .{ .start = 0, .end = payload_start }, .required_markers = &.{}, .order = 0 },
    .{ .name = "direct-payload", .kind = .payload, .span = .{ .start = payload_start, .end = lifecycle_start }, .required_markers = &direct_markers, .order = 1 },
    .{ .name = "direct-lifecycle", .kind = .lifecycle, .span = .{ .start = lifecycle_start, .end = metadata_start }, .required_markers = &.{}, .order = 2 },
    .{ .name = "direct-metadata", .kind = .metadata, .span = .{ .start = metadata_start, .end = suffix_start }, .required_markers = &.{}, .order = 3 },
    .{ .name = "direct-suffix", .kind = .suffix, .span = .{ .start = suffix_start, .end = direct_template.len }, .required_markers = &.{}, .order = 4 },
};

const option_resource_cases = [_]wit_abi_layout.VariantCaseMeasurement{
    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
    .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
};
const option_resource_children = [_]marshal_types.MeasuredNode{
    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
};
const option_resource_measured = marshal_types.MeasuredNode{
    .layout = .{ .variant = .{ .tag_offset = 0, .payload_offset = 4, .byte_size = 8, .alignment = 4, .cases = &option_resource_cases } },
    .children = &option_resource_children,
};
const option_resource_path = [_][]const u8{"some"};
const option_resource_guards = [_]producer_contract.VariantOwnershipGuard{
    .{ .variant_path = &.{}, .case_name = "some", .tag = 1 },
};

const OptionResourceFixture = struct {
    source: wit_abi_types.AbiType,
    plan: value_plan.ValuePlan,
    leaves: [1]producer_contract.OwnershipLeaf,

    fn init(allocator: std.mem.Allocator, schema_hash: []const u8) !OptionResourceFixture {
        var ticket = try wit_abi_types.AbiType.resource(allocator, "ticket", .own);
        defer ticket.deinit();
        var source = try wit_abi_types.AbiType.option(allocator, &ticket);
        errdefer source.deinit();
        var plan = try value_plan.build(allocator, .{
            .package = "do:test-producer@0.1.0",
            .world = "producer",
            .member = "consume-via-stream",
            .revision = "variant-ownership-guard-test",
            .schema_hash = schema_hash,
        }, &source, .lower, option_resource_measured);
        errdefer plan.deinit();
        return .{
            .source = source,
            .plan = plan,
            .leaves = .{.{
                .path = &option_resource_path,
                .resource = "ticket",
                .handle_offset = 4,
                .drop_import = "drop",
                .bit = 0,
                .variant_guards = &option_resource_guards,
            }},
        };
    }

    fn with_contract(self: *OptionResourceFixture, base: producer_contract.ProducerContract) producer_contract.ProducerContract {
        var guarded = base;
        self.leaves[0].drop_import = "[resource-drop]ticket";
        guarded.payload = .{ .measured = .{
            .source_type = &self.source,
            .measured = option_resource_measured,
            .value_plan = &self.plan,
            .list_allocations = &.{},
        } };
        guarded.ownership.leaves = self.leaves[0..];
        guarded.ownership.parents = &.{};
        return guarded;
    }

    fn deinit(self: *OptionResourceFixture) void {
        self.plan.deinit();
        self.source.deinit();
    }
};

const PlanContext = struct {
    registry: p3_async_manifest.Registry,
    tokens: []lexer.Token,
    plan: producer.OwnedRecordStreamProducerPlan,

    fn init() !PlanContext {
        var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
        errdefer registry.deinit(std.testing.allocator);
        const tokens = try lexer.tokenize(std.testing.allocator, exact_source);
        errdefer std.testing.allocator.free(tokens);
        const plan = try producer.OwnedRecordStreamProducerPlan.analyze(tokens, registry);
        return .{ .registry = registry, .tokens = tokens, .plan = plan };
    }

    fn deinit(self: *PlanContext) void {
        std.testing.allocator.free(self.tokens);
        self.registry.deinit(std.testing.allocator);
    }
};

fn pilot_input(plan: producer.OwnedRecordStreamProducerPlan) emitter.PilotInput {
    const measured = mapping_probe.fact_for_route("owned-record-direct") orelse unreachable;
    var frame_facts: facts.RouteFrameFacts = measured.*;
    frame_facts.descriptor_id = plan.contract.descriptor_id;
    return .{
        .facts = .{
            .route_id = measured.route_id,
            .descriptor_id = plan.contract.descriptor_id,
            .contract = plan.contract,
            .frame_facts = frame_facts,
            .fragments = &direct_fragments,
            .golden_wat = direct_template,
        },
        .canonical_wit_hash = plan.contract.descriptor_hash orelse "",
        .template_wat = direct_template,
    };
}

fn contract_input(plan: producer.OwnedRecordStreamProducerPlan) emitter.ContractEmitInput {
    const input = pilot_input(plan);
    return .{
        .route_id = input.facts.route_id,
        .descriptor_id = input.facts.descriptor_id,
        .contract = input.facts.contract,
        .frame_facts = input.facts.frame_facts,
        .fragments = input.facts.fragments,
        .template_wat = input.template_wat,
        .canonical_wit_hash = input.canonical_wit_hash,
    };
}

const GenericProducerContext = struct {
    source: []u8,
    registry: p3_async_manifest.Registry,
    tokens: []lexer.Token,
    plan: producer_plan.ProducerPlan,

    fn init(path: []const u8) !GenericProducerContext {
        const source = try std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(1024 * 1024));
        errdefer std.testing.allocator.free(source);
        var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
        errdefer registry.deinit(std.testing.allocator);
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        errdefer std.testing.allocator.free(tokens);
        const plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
        return .{ .source = source, .registry = registry, .tokens = tokens, .plan = plan };
    }

    fn deinit(self: *GenericProducerContext) void {
        self.plan.deinit();
        std.testing.allocator.free(self.tokens);
        self.registry.deinit(std.testing.allocator);
        std.testing.allocator.free(self.source);
    }
};

fn count_text(haystack: []const u8, needle: []const u8) usize {
    var count: usize = 0;
    var cursor: usize = 0;
    while (std.mem.indexOfPos(u8, haystack, cursor, needle)) |found| {
        count += 1;
        cursor = found + needle.len;
    }
    return count;
}

fn count_marker_comments(wat: []const u8, expected: []const u8) usize {
    var count: usize = 0;
    var lines = std.mem.splitScalar(u8, wat, '\n');
    while (lines.next()) |line| {
        const trimmed = std.mem.trimStart(u8, line, " \t");
        if (!std.mem.startsWith(u8, trimmed, ";;")) continue;
        const marker = std.mem.trimStart(u8, trimmed[2..], " \t");
        if (std.mem.eql(u8, marker, expected)) count += 1;
    }
    return count;
}

test "generic producer emitter derives frame facts from normalized contract" {
    const fixtures = [_][]const u8{
        "examples/p3-runtime/g6-2-scalar-list-producer.do",
        "examples/p3-runtime/g6-2-owned-record-list-producer.do",
        "examples/p3-runtime/g6-2-owned-record-nested-producer.do",
        "src/build/test/check/804_recursive_producer_option_resource.do",
        "examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do",
        "examples/p3-runtime/g6-2-batched-list-resource-producer.do",
    };

    for (fixtures) |path| {
        var context = try GenericProducerContext.init(path);
        defer context.deinit();

        const route = try facts.route_facts_from_contract(context.plan.arena.allocator(), context.plan.contract);
        const map = try state_ir.build_frame_map(.{
            .route_id = route.route_id,
            .descriptor_id = route.descriptor_id,
            .contract = context.plan.contract,
            .frame_facts = route,
        });
        const lifecycle = try state_ir.build_lifecycle_ir(context.plan.contract, map);
        try std.testing.expect(lifecycle.asset_count > 0);
        try std.testing.expectEqual(lifecycle.acquire_order[0], lifecycle.reverse_release[lifecycle.asset_count - 1]);
        try std.testing.expect(context.plan.output_construction != null);
        if (std.mem.endsWith(u8, path, "g6-2-scalar-list-producer.do")) {
            try std.testing.expectEqual(state_ir.AssetKind.list_backing, lifecycle.assets[0].kind);
        }

        const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
        defer std.testing.allocator.free(wat);
        try std.testing.expectEqual(@as(usize, 1), count_text(wat, "(func $validate-payload"));
        try std.testing.expectEqual(@as(usize, 1), count_text(wat, "(func $release-payload"));
        try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-complete-write-transfer]") != null);
        try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-pre-transfer-reverse-cleanup]") != null);
        if (std.mem.endsWith(u8, path, "g6-2-batched-list-resource-producer.do")) {
            try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-complete-write-transfer] groups=2") != null);
            try std.testing.expectEqual(@as(usize, 2), count_text(wat, "call $make-record"));
            try std.testing.expect(std.mem.indexOf(u8, wat, "i32.load offset=44") != null);
            try std.testing.expect(std.mem.indexOf(u8, wat, "[producer-batched-plan-layout] pointer=64 length=68 stride=4 ticket-offset=0 capacity=1 batches=2 lengths=2,1") != null);
        }
    }
}

test "generic producer emitter closes the stream after a failed write" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-batched-list-resource-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $write-failure-or-close") != null);
    const write_record = std.mem.indexOf(u8, wat, "(func $write-record") orelse return error.TestUnexpectedResult;
    const write_end = std.mem.indexOfPos(u8, wat, write_record, "\n  )") orelse return error.TestUnexpectedResult;
    const write_body = wat[write_record..write_end];
    const failure_status = std.mem.lastIndexOf(u8, write_body, "i32.shr_u") orelse return error.TestUnexpectedResult;
    try std.testing.expect(std.mem.indexOfPos(u8, write_body, failure_status, "call $write-failure-or-close") != null);
    try std.testing.expect(std.mem.indexOfPos(u8, write_body, failure_status, "call $write-next-or-close") == null);
}

test "generic producer emitter renders descriptor cancellation phases" {
    const fixtures = [_]struct {
        path: []const u8,
        before_write_modes: []const []const u8,
        after_write_modes: []const []const u8,
        cancelled_result: []const u8,
    }{
        .{
            .path = "examples/p3-runtime/g6-2-batched-list-resource-producer.do",
            .before_write_modes = &.{"i32.const 4"},
            .after_write_modes = &.{"i32.const 5"},
            .cancelled_result = "i32.const 1",
        },
        .{
            .path = "examples/p3-runtime/g6-2-owned-record-list-producer.do",
            .before_write_modes = &.{ "i32.const 3", "i32.const 5" },
            .after_write_modes = &.{ "i32.const 4", "i32.const 6" },
            .cancelled_result = "i32.const 1",
        },
        .{
            .path = "examples/p3-runtime/g6-2-scalar-list-producer.do",
            .before_write_modes = &.{"i32.const 13"},
            .after_write_modes = &.{},
            .cancelled_result = "i32.const 0",
        },
    };

    for (fixtures) |fixture| {
        var context = try GenericProducerContext.init(fixture.path);
        defer context.deinit();

        const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
        defer std.testing.allocator.free(wat);

        const before_start = std.mem.indexOf(u8, wat, "(func $cancels-before-write") orelse return error.TestUnexpectedResult;
        const before_end = std.mem.indexOfPos(u8, wat, before_start, "\n  )") orelse return error.TestUnexpectedResult;
        const before_body = wat[before_start..before_end];
        for (fixture.before_write_modes) |mode| try std.testing.expect(std.mem.indexOf(u8, before_body, mode) != null);
        try std.testing.expectEqual(
            @max(@as(usize, 1), fixture.before_write_modes.len),
            count_text(before_body, "i32.const "),
        );

        const after_start = std.mem.indexOf(u8, wat, "(func $cancels-after-write") orelse return error.TestUnexpectedResult;
        const after_end = std.mem.indexOfPos(u8, wat, after_start, "\n  )") orelse return error.TestUnexpectedResult;
        const after_body = wat[after_start..after_end];
        for (fixture.after_write_modes) |mode| try std.testing.expect(std.mem.indexOf(u8, after_body, mode) != null);
        try std.testing.expectEqual(
            @max(@as(usize, 1), fixture.after_write_modes.len),
            count_text(after_body, "i32.const "),
        );
        const cancel_start = std.mem.indexOf(u8, wat, "(func $finish-cancelled") orelse return error.TestUnexpectedResult;
        const cancel_end = std.mem.indexOfPos(u8, wat, cancel_start, "\n  )") orelse return error.TestUnexpectedResult;
        try std.testing.expect(std.mem.indexOf(u8, wat[cancel_start..cancel_end], fixture.cancelled_result) != null);
    }
}

test "generic producer emitter rejects invalid mode before constructing payload" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);
    const guard = std.mem.indexOf(u8, wat,
        \\(local.get $mode)
        \\    (i32.const 255)
        \\    (i32.eq)
        \\    if
        \\      (i32.const -1)
        \\      return
        \\    end
    );
    const construct = std.mem.indexOf(u8, wat, "call $construct-payload");
    try std.testing.expect(guard != null);
    try std.testing.expect(construct != null);
    try std.testing.expect(guard.? < construct.?);
}

test "generic producer emitter keeps parameter seeds out of write index frame slot" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-pair-parameterized-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $entry-1)\n    i32.store offset=44") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $entry-2)\n    i32.store offset=48") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $input-1)\n    call $producer-source") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $input-2)\n    call $producer-source") != null);
}

test "generic producer emitter uses nested record construction literal" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(i32.const 111)\n    call $producer-source") != null);
}

test "generic producer emitter applies descriptor sink error overrides" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-mixed-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $mode-error-code (param $mode i32) (result i32)\n    (local.get $mode)\n    (i32.const 2)\n    (i32.eq)\n    if (result i32)\n      (i32.const 0)") != null);
}

test "generic producer emitter preserves canonical marker multiplicity" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer context.deinit();

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [producer-record-ticket-offset] 0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [producer-ticket-seed] 111") != null);
    try std.testing.expectEqual(@as(usize, 2), count_text(wat, ";; [producer-record-transfer]"));
}

test "generic producer emitter derives ticket seed marker from output construction" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer context.deinit();

    const claimed_markers = [_][]const u8{"[producer-ticket-seed] 999"};
    context.plan.canonical_markers = &claimed_markers;
    const arguments = [_]p3_async_manifest.ProducerOutputScalar{
        .{ .literal = .{ .core_type = "i32", .bits = 333 } },
    };
    const source_call = p3_async_manifest.ProducerOutputNode{ .source_call = .{
        .result_type = "Ticket",
        .arguments = &arguments,
    } };
    const fields = [_]p3_async_manifest.ProducerOutputField{.{ .name = "ticket", .value = &source_call }};
    context.plan.output_construction = .{ .record = &fields };

    const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [producer-ticket-seed] 333") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [producer-ticket-seed] 111") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [producer-ticket-seed] 999") == null);
}

test "generic producer emitter derives every canonical marker from producer facts" {
    const fixtures = [_][]const u8{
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
        "examples/p3-runtime/g6-2-scalar-list-producer.do",
        "examples/p3-runtime/g6-2-batched-list-resource-producer.do",
        "src/build/test/check/797_recursive_producer.do",
        "src/build/test/check/800_recursive_producer_list_entry.do",
        "src/build/test/check/798_recursive_producer_scalar.do",
        "src/build/test/check/801_recursive_producer_option_u32.do",
        "src/build/test/check/802_recursive_producer_option_text.do",
        "src/build/test/check/803_recursive_producer_option_list.do",
        "src/build/test/check/804_recursive_producer_option_resource.do",
        "src/build/test/check/799_recursive_producer_tuple_list.do",
    };

    for (fixtures) |path| {
        var context = try GenericProducerContext.init(path);
        defer context.deinit();

        const wat = try emitter.emit_producer_wat(std.testing.allocator, &context.plan);
        defer std.testing.allocator.free(wat);

        for (context.plan.canonical_markers, 0..) |marker, marker_index| {
            var required_count: usize = 0;
            for (context.plan.canonical_markers[0 .. marker_index + 1]) |candidate| {
                if (std.mem.eql(u8, candidate, marker)) required_count += 1;
            }
            try std.testing.expect(count_marker_comments(wat, marker) >= required_count);
        }
    }
}

test "generic producer emitter rejects source result type drift in output construction" {
    var context = try GenericProducerContext.init("src/build/test/check/804_recursive_producer_option_resource.do");
    defer context.deinit();

    context.plan.source_result_type = "u32|nil";
    try std.testing.expectError(
        error.InvalidProducerPlan,
        emitter.emit_producer_wat(std.testing.allocator, &context.plan),
    );
}

test "generic producer emitter rejects malformed contract before WAT" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer context.deinit();

    var bad_leaf = context.plan.contract.ownership.leaves[0];
    bad_leaf.path = &.{"wrong"};
    const bad_leaves = [_]producer_contract.OwnershipLeaf{bad_leaf};
    context.plan.contract.ownership.leaves = &bad_leaves;
    try std.testing.expectError(
        error.InvalidProducerPlan,
        emitter.emit_producer_wat(std.testing.allocator, &context.plan),
    );
}

test "generic producer WIT emitter uses owned registered identity" {
    var context = try GenericProducerContext.init("src/build/test/check/804_recursive_producer_option_resource.do");
    defer context.deinit();

    try std.testing.expectEqualStrings("Result<nil,error-code>", context.plan.sink_result_type);
    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, context.plan.wit.package) != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, context.plan.wit.world) != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, context.plan.wit.interface) != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, context.plan.wit.operation) != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, context.plan.wit.parameter) != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "make-ticket: func(seed: u32) -> option<own<ticket>>;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "stream<option<own<ticket>>>") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "enum error-code { io, pipe, invalid-mode }") != null);
}

test "generic producer WIT emitter preserves canonical singleton root record formatting" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-producer.do");
    defer context.deinit();

    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "record resource-entry { ticket: own<ticket> }") != null);
}

test "generic producer WIT emitter preserves parameterized source and entry signatures" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-pair-parameterized-producer.do");
    defer context.deinit();

    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "make-ticket: func(seed: u32) -> own<ticket>;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "    right-seed: u32\n  ) -> result<_, error-code>;") != null);
}

test "generic producer WIT emitter uses source declaration arity for composite results" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-list-producer.do");
    defer context.deinit();

    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "make-entry: func(seed: u32) -> list-entry;") != null);
}

test "generic producer WIT emitter keeps nested singleton record declarations multiline" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer context.deinit();

    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "record outer {\n    inner: inner,\n  }") != null);
}

test "generic producer WIT emitter renders identifiers without output construction" {
    var context = try GenericProducerContext.init("examples/p3-runtime/g6-2-owned-record-triple-producer.do");
    defer context.deinit();

    context.plan.output_construction = null;
    const wit = try emitter.emit_producer_component_wit(std.testing.allocator, &context.plan);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "left-seed: u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "middle-seed: u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "right-seed: u32") != null);
}

test "producer shared emitter has no route template ownership" {
    try std.testing.expect(std.mem.indexOf(u8, emitter_source, "owned_record_stream_producer_template.wat") == null);
    try std.testing.expect(std.mem.indexOf(u8, emitter_source, "@embedFile") == null);
}

test "shared contract emitter accepts direct route facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    const input = contract_input(plan);
    const shared_wat = try emitter.emit_contract_wat(std.testing.allocator, input);
    defer std.testing.allocator.free(shared_wat);
    try std.testing.expectEqualSlices(u8, direct_template, shared_wat);
}

test "producer shared emitter rejects variant ownership guard" {
    var context = try PlanContext.init();
    defer context.deinit();
    const schema_hash = context.plan.contract.descriptor_hash orelse return error.TestUnexpectedResult;
    var fixture = try OptionResourceFixture.init(std.testing.allocator, schema_hash);
    defer fixture.deinit();
    var input = contract_input(context.plan);
    input.contract = fixture.with_contract(input.contract);

    try producer_contract.validate_contract(input.contract);
    _ = try state_ir.build_frame_map(.{
        .route_id = input.route_id,
        .descriptor_id = input.descriptor_id,
        .contract = input.contract,
        .frame_facts = input.frame_facts,
    });

    const wat = emitter.emit_contract_wat(std.testing.allocator, input) catch |err| {
        try std.testing.expectEqual(error.InvalidLifecycle, err);
        return;
    };
    std.testing.allocator.free(wat);
    return error.TestUnexpectedResult;
}

test "shared contract emitter rejects descriptor/hash mismatch" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = contract_input(plan);
    input.canonical_wit_hash = "wrong-hash";
    try std.testing.expectError(error.InvalidHash, emitter.emit_contract_wat(std.testing.allocator, input));
}

test "shared contract emitter rejects lifecycle map mismatch" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = contract_input(plan);
    input.frame_facts.frame_size = 64;
    try std.testing.expectError(error.InvalidMap, emitter.emit_contract_wat(std.testing.allocator, input));
}

test "shared contract emitter rejects unowned fragment marker" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var changed_fragments = direct_fragments;
    changed_fragments[1].required_markers = &.{"[unknown-marker]"};
    var input = contract_input(plan);
    input.fragments = &changed_fragments;
    try std.testing.expectError(error.InvalidFragments, emitter.emit_contract_wat(std.testing.allocator, input));
}

test "pilot wrapper preserves direct byte parity" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    const old_wat = try producer.emit_component_wat(std.testing.allocator, plan);
    defer std.testing.allocator.free(old_wat);
    const pilot_wat = try producer.emit_component_wat_pilot(std.testing.allocator, plan);
    defer std.testing.allocator.free(pilot_wat);
    try std.testing.expectEqualSlices(u8, old_wat, pilot_wat);
}

test "producer shared emitter pilot rejects a wrong route id" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    input.facts.route_id = "other-route";
    try std.testing.expectError(error.InvalidIdentity, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects a descriptor mismatch" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    input.facts.descriptor_id = "other-descriptor";
    try std.testing.expectError(error.InvalidIdentity, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects an empty or mismatched hash" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    input.canonical_wit_hash = "";
    try std.testing.expectError(error.InvalidHash, emitter.emit_pilot_wat(std.testing.allocator, input));
    input.canonical_wit_hash = "wrong-hash";
    try std.testing.expectError(error.InvalidHash, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects mutated frame facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    input.facts.frame_facts.frame_size = 64;
    try std.testing.expectError(error.InvalidAdmission, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects invalid lifecycle and fragment tables" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    input.facts.frame_facts.lifecycle = &.{};
    try std.testing.expectError(error.InvalidAdmission, emitter.emit_pilot_wat(std.testing.allocator, input));

    input = pilot_input(plan);
    input.facts.fragments = &.{};
    try std.testing.expectError(error.InvalidFragments, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects changed golden bytes" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    var changed = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(changed);
    changed[0] = 'X';
    input.facts.golden_wat = changed;
    try std.testing.expectError(error.ByteParityMismatch, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects ARC runtime markers" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    var changed = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(changed);
    std.mem.copyForwards(u8, changed[0..6], "__arc_");
    input.template_wat = changed;
    try std.testing.expectError(error.ArcRuntimeMarker, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects a canonical boundary GC reference" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var input = pilot_input(plan);
    var changed = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(changed);
    std.mem.copyForwards(u8, changed[0..9], "(ref null");
    input.template_wat = changed;
    try std.testing.expectError(error.CanonicalGcReference, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects GC opcodes and types but ignores plain text" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    const gc_tokens = [_][]const u8{
        "ref.null",
        "i31ref",
        "i31.new",
        "i31.get_s",
        "i31.get_u",
        "ref.i31",
        "ref.cast",
        "ref.is_null",
        "(ref null $ticket)",
        "struct.new",
        "struct.get_s",
        "struct.get_u",
        "array.new",
        "array.new_fixed",
        "array.new_data",
        "array.new_elem",
        "array.init_data",
        "array.init_elem",
        "array.fill",
        "array.get_s",
        "array.get_u",
        "call_ref",
        "return_call_ref",
        "br_on_cast",
    };
    for (gc_tokens) |token| {
        var changed = try std.testing.allocator.dupe(u8, direct_template);
        defer std.testing.allocator.free(changed);
        std.mem.copyForwards(u8, changed[0..token.len], token);
        changed[token.len] = '\n';
        var input = pilot_input(plan);
        input.template_wat = changed;
        try std.testing.expectError(error.CanonicalGcReference, emitter.emit_pilot_wat(std.testing.allocator, input));
    }

    var plain_text = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(plain_text);
    const comment = ";; ref.null is ordinary text\n";
    std.mem.copyForwards(u8, plain_text[0..comment.len], comment);
    var input = pilot_input(plan);
    input.facts.golden_wat = plain_text;
    try std.testing.expectError(error.ByteParityMismatch, emitter.emit_pilot_wat(std.testing.allocator, input));

    var plain_token = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(plain_token);
    const ordinary = "pref.null;; ordinary text\n";
    std.mem.copyForwards(u8, plain_token[0..ordinary.len], ordinary);
    input = pilot_input(plan);
    input.facts.golden_wat = plain_token;
    try std.testing.expectError(error.ByteParityMismatch, emitter.emit_pilot_wat(std.testing.allocator, input));

    var lone_semicolon = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(lone_semicolon);
    const ordinary_semicolon = "plain;text\n";
    std.mem.copyForwards(u8, lone_semicolon[0..ordinary_semicolon.len], ordinary_semicolon);
    input = pilot_input(plan);
    input.facts.golden_wat = lone_semicolon;
    try std.testing.expectError(error.ByteParityMismatch, emitter.emit_pilot_wat(std.testing.allocator, input));

    var adjacent = try std.testing.allocator.dupe(u8, direct_template);
    defer std.testing.allocator.free(adjacent);
    const adjacent_token = "ref.null;; ordinary text\n";
    std.mem.copyForwards(u8, adjacent[0..adjacent_token.len], adjacent_token);
    input = pilot_input(plan);
    input.template_wat = adjacent;
    try std.testing.expectError(error.CanonicalGcReference, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot adapter rejects non-direct source and sink shapes" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;
    var changed = plan;
    changed.contract.source.import_name = "other";
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.contract.sink.member = "other";
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));
}

test "producer shared emitter pilot adapter rejects mutated measured plan facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    const plan = context.plan;

    var changed = plan;
    changed.descriptor.wit.world = "other";
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.layout.alignment = 8;
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.producer.stream_capacity = 2;
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.producer.terminal = "other";
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.contract.terminal.close_action = "other";
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    var source_fields = [_]p3_async_manifest.RecordSourceField{changed.layout.source_fields[0]};
    source_fields[0].storage = &.{"other"};
    changed.layout.source_fields = &source_fields;
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    var leaves = [_]@TypeOf(changed.contract.ownership.leaves[0]){changed.contract.ownership.leaves[0]};
    leaves[0].absence_sentinel = 1;
    changed.contract.ownership.leaves = &leaves;
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    var mode_input = switch (changed.contract.input) {
        .runtime_mode => |policy| policy,
        else => return error.TestUnexpectedResult,
    };
    mode_input.parameter = "other";
    changed.contract.input = .{ .runtime_mode = mode_input };
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.descriptor.canonical.record_list_layout = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_stride = 4,
        .max_items = 1,
    };
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    changed.descriptor.canonical.parameterized_owned_record_pair_producer = .{
        .source_module = "source",
        .source_import_name = "make-ticket",
        .source_core_params = &.{"i32"},
        .source_core_results = &.{"i32"},
        .resource_drop_import = "drop",
        .stream_capacity = 1,
        .terminal = "task-return",
        .runtime_mode_param = "u32",
        .left_seed_param = "i32",
        .right_seed_param = "i32",
        .producer_core_params = &.{"i32"},
        .producer_core_results = &.{"i32"},
    };
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));

    changed = plan;
    var mutated_layout = changed.layout;
    mutated_layout.alignment = 8;
    changed.descriptor.canonical.record_layout = mutated_layout;
    changed.layout = mutated_layout;
    changed.contract.payload = .{ .record = mutated_layout };
    try std.testing.expectError(error.InvalidAdmission, producer.emit_component_wat_pilot(std.testing.allocator, changed));
}

test "producer shared emitter pilot adapter owns direct facts independently of the probe" {
    const adapter_facts = producer.pilot_route_facts();
    var measured = (mapping_probe.fact_for_route("owned-record-direct") orelse unreachable).*;
    measured.descriptor_id = facts.direct_descriptor_id;
    try std.testing.expect(facts.route_facts_equal(measured, adapter_facts));
}

test "producer shared emitter pilot rejects drifted measured marker facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    var input = pilot_input(context.plan);
    input.facts.frame_facts.markers = &.{};
    try std.testing.expectError(error.InvalidAdmission, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects drifted measured binding facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    var input = pilot_input(context.plan);
    const changed = [_]facts.CanonicalBinding{.{ .name = "ticket", .canonical_offset = 0, .payload_size = 4, .frame_offset = 60, .width = 4 }};
    input.facts.frame_facts.bindings = &changed;
    try std.testing.expectError(error.InvalidAdmission, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects drifted measured lifecycle facts" {
    var context = try PlanContext.init();
    defer context.deinit();
    var input = pilot_input(context.plan);
    const changed = [_]facts.LifecycleAnchor{.{
        .name = "record-lifecycle",
        .required_text = &.{ "(func $release-guest-record", "(func $transfer-record" },
        .ordered_anchors = &.{ "(func $release-guest-record", "(func $transfer-record" },
    }};
    input.facts.frame_facts.lifecycle = &changed;
    try std.testing.expectError(error.InvalidAdmission, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot rejects a forged direct descriptor hash" {
    var context = try PlanContext.init();
    defer context.deinit();
    var input = pilot_input(context.plan);
    input.facts.contract.descriptor_hash = "forged-hash";
    input.canonical_wit_hash = "forged-hash";
    try std.testing.expectError(error.InvalidHash, emitter.emit_pilot_wat(std.testing.allocator, input));
}

test "producer shared emitter pilot uses lifecycle IR during fragment assembly" {
    var context = try PlanContext.init();
    defer context.deinit();
    const input = pilot_input(context.plan);
    const map = try state_ir.build_frame_map(.{
        .route_id = input.facts.route_id,
        .descriptor_id = input.facts.descriptor_id,
        .contract = input.facts.contract,
        .frame_facts = input.facts.frame_facts,
    });
    var lifecycle = try state_ir.build_lifecycle_ir(input.facts.contract, map);
    lifecycle.transfer_count = 0;
    try std.testing.expectError(error.LifecycleMismatch, fragments.assemble_with_lifecycle(std.testing.allocator, direct_template, &direct_fragments, lifecycle));
}

test "producer shared emitter pilot preserves allocator exhaustion" {
    var context = try PlanContext.init();
    defer context.deinit();
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, emitter.emit_pilot_wat(failing.allocator(), pilot_input(context.plan)));
}
