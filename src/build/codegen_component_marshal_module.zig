//! Bounded core-module assembly for measured synchronous marshal plans.
//!
//! This module owns only the core wrapper needed to validate a small
//! canonical-memory probe. It deliberately does not assemble a host runtime,
//! infer arbitrary WIT names, or expose GC references at the component ABI.
const std = @import("std");
const generated_text = @import("codegen_text.zig");
const component_abi = @import("codegen_component_abi_plan.zig");
const marshal = @import("codegen_component_marshal_plan.zig");
const marshal_wat = @import("codegen_component_marshal_wat.zig");
const marshal_ops = @import("codegen_component_marshal_ops.zig");
const marshal_walk = @import("codegen_component_marshal_walk.zig");
const runtime_gc_wat = @import("runtime_gc_wat.zig");
const wit_types = @import("wit_abi_types.zig");

pub const EmitConfig = struct {
    direction: marshal.Direction,
    function_name: []const u8 = "marshal",
    export_name: []const u8 = "marshal",
    input_local: []const u8 = "input",
    realloc_name: []const u8 = "cabi_realloc",
    canonical_call_name: []const u8 = "canonical_call",
    canonical_import_module: []const u8,
    canonical_import_name: []const u8,
    /// Fixed scalar argument used by the bounded WASI random-bytes lift.
    canonical_u64_arg: ?u64 = null,
    /// Optional probe instrumentation for counting temporary linear spans.
    emit_realloc_counters: bool = false,
    memory_min_pages: u32 = 1,
};

pub fn emit_sync_marshal_module(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
    config: EmitConfig,
) ![]u8 {
    var memory_plan = try marshal_ops.build_sync_memory_plan_with_allocator(allocator, plan);
    defer marshal_ops.deinit_memory_plan(&memory_plan);
    try validate_config(allocator, plan, config, &memory_plan);
    const uses_linear_memory = switch (memory_plan.copy_shape) {
        .scalar => false,
        .text_bytes, .list_elements, .list_text_elements, .list_list_elements, .list_map_elements, .list_tuple_elements, .list_record_elements, .list_variant_elements, .map_entries => true,
        .record_fields => memory_plan.direction == .lift or
            memory_plan.owned_operations.len != 0 or
            memory_plan.record_indirect != null or
            memory_plan.record_managed_text_lower or
            memory_plan.record_managed_scalar_list_lower or
            memory_plan.record_managed_scalar_list_pair_lower or
            memory_plan.record_managed_text_scalar_list_pair_lower or
            memory_plan.record_managed_text_byte_u32_list_lower or
            memory_plan.record_managed_mixed_scalar_list_lower,
        .tuple_fields => memory_plan.tuple_linear_lists.len != 0 or memory_plan.tuple_linear_maps.len != 0,
        .variant => marshal_ops.variant_contains_linear_payload(&plan.root),
    };
    const uses_realloc = switch (memory_plan.copy_shape) {
        .text_bytes, .list_elements, .list_text_elements, .list_list_elements, .list_map_elements, .list_tuple_elements, .list_record_elements, .list_variant_elements, .map_entries => true,
        .record_fields => memory_plan.record_indirect != null or
            memory_plan.owned_operations.len != 0 or
            memory_plan.record_managed_text_lower or
            memory_plan.record_managed_scalar_list_lower or
            memory_plan.record_managed_scalar_list_pair_lower or
            memory_plan.record_managed_text_scalar_list_pair_lower or
            memory_plan.record_managed_text_byte_u32_list_lower or
            memory_plan.record_managed_mixed_scalar_list_lower or
            (memory_plan.direction == .lift and
                (marshal_ops.record_contains_text(&plan.root) or marshal_ops.record_contains_list(&plan.root))),
        .scalar => false,
        .variant => marshal_ops.variant_contains_linear_payload(&plan.root),
        .tuple_fields => memory_plan.tuple_linear_lists.len != 0 or memory_plan.tuple_linear_maps.len != 0,
    };

    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "(module\n");
    if (uses_linear_memory) {
        try runtime_gc_wat.emit_u8_type(allocator, &out);
        try runtime_gc_wat.emit_text_type(allocator, &out);
        if (memory_plan.copy_shape == .list_text_elements) {
            try runtime_gc_wat.emit_managed_array_type(allocator, &out, "$do_list_text_array", "text", &.{});
        }
        if (memory_plan.copy_shape == .map_entries or
            (memory_plan.managed_scalar_list_field != null and
                memory_plan.managed_scalar_list_field.?.element_kind == .u32) or
            memory_plan.managed_scalar_list_pair_lower != null or
            memory_plan.managed_text_scalar_list_pair_lower != null or
            memory_plan.managed_text_byte_u32_list_lower != null or
            (memory_plan.direction == .lift and marshal_ops.record_contains_u32_list(&plan.root)))
        {
            try emit_u32_type_once(allocator, &out);
        }
        for (memory_plan.tuple_linear_lists) |list| {
            try emit_tuple_scalar_array_type_once(allocator, &out, list.scalar_kind);
        }
        for (memory_plan.tuple_linear_maps) |map| {
            try emit_tuple_scalar_array_type_once(allocator, &out, map.key_kind);
            try emit_tuple_scalar_array_type_once(allocator, &out, map.value_kind);
        }
        if (memory_plan.copy_shape == .tuple_fields) {
            const root_type_name = if (plan.root.kind == .tuple) "do_tuple" else "do_record";
            try emit_tuple_list_types(allocator, &out, &plan.root, memory_plan.tuple_linear_lists, root_type_name);
        }
        if (memory_plan.copy_shape == .variant and marshal_ops.variant_contains_u32_list(&plan.root)) {
            try emit_u32_type_once(allocator, &out);
        }
        if (memory_plan.element_scalar_kind) |kind| {
            try emit_tuple_scalar_array_type_once(allocator, &out, kind);
        }
        if (memory_plan.copy_shape == .map_entries) {
            const map_value_type = try map_gc_value_array_type(plan);
            if (std.mem.eql(u8, map_value_type, "$do_text_array")) {
                try runtime_gc_wat.emit_managed_array_type(allocator, &out, "$do_text_array", "text", &.{});
            }
            try runtime_gc_wat.emit_map_type_for_value(allocator, &out, map_value_type);
        }
    }
    if (memory_plan.copy_shape == .record_fields) {
        try emit_record_scalar_array_types(allocator, &out, &plan.root);
        if (memory_plan.record_root_result_area_lift and try node_contains_map(allocator, &plan.root)) {
            var map_path = std.ArrayList(usize).empty;
            defer map_path.deinit(allocator);
            try emit_tuple_map_types(allocator, &out, &plan.root, &map_path, "do_record");
            try emit_tuple_type(allocator, &out, plan);
        } else {
            try emit_record_type(allocator, &out, plan);
        }
    }
    if (memory_plan.copy_shape == .tuple_fields) {
        if (marshal_ops.node_contains_variant(&plan.root)) {
            try emit_variant_type(allocator, &out, plan);
        }
        var tuple_path = std.ArrayList(usize).empty;
        defer tuple_path.deinit(allocator);
        const root_type_name = if (plan.root.kind == .tuple) "do_tuple" else "do_record";
        try emit_tuple_map_types(allocator, &out, &plan.root, &tuple_path, root_type_name);
        try emit_tuple_type(allocator, &out, plan);
    }
    if (memory_plan.copy_shape == .list_tuple_elements or memory_plan.copy_shape == .list_record_elements or memory_plan.copy_shape == .list_map_elements or memory_plan.copy_shape == .list_list_elements) {
        try emit_list_aggregate_types(allocator, &out, plan);
    }
    if (memory_plan.copy_shape == .list_variant_elements) {
        try emit_variant_type(allocator, &out, plan);
        try emit_variant_payload_aggregate_types(allocator, &out, &plan.root);
        try out.appendSlice(allocator, "  (type $do_list_variant_array (array (mut (ref null $do_variant))))\n");
    }
    if (memory_plan.copy_shape == .variant) {
        try emit_variant_type(allocator, &out, plan);
    }
    try emit_canonical_import_type(allocator, &out, config.direction, &memory_plan, plan, config);
    if (uses_realloc) {
        try out.appendSlice(allocator, "  (type $cabi_realloc_type (func (param i32 i32 i32 i32) (result i32)))\n");
    }
    try generated_text.append_fmt(allocator, &out, "  (import \"{[canonical_import_module]s}\" \"{[canonical_import_name]s}\" (func ${[canonical_call_name]s} (type $canonical_{[direction]s})))\n", .{
        .canonical_import_module = config.canonical_import_module,
        .canonical_import_name = config.canonical_import_name,
        .canonical_call_name = config.canonical_call_name,
        .direction = direction_name(config.direction),
    });
    if (uses_linear_memory) {
        try generated_text.append_fmt(allocator, &out, "  (memory (export \"memory\") {[memory_min_pages]d})\n", .{ .memory_min_pages = config.memory_min_pages });
        if (uses_realloc) {
            const heap_start = try marshal_heap_start(plan);
            try generated_text.append_fmt(
                allocator,
                &out,
                "  (global $__marshal_heap (mut i32) (i32.const {[heap_start]d}))\n",
                .{ .heap_start = heap_start },
            );
            if (config.emit_realloc_counters) {
                try generated_text.append_block(allocator, &out, 2,
                    \\  (global $__alloc_count (mut i32) (i32.const 0))
                    \\  (global $__free_count (mut i32) (i32.const 0))
                    \\
                );
            }
            try emit_realloc(allocator, &out, config.realloc_name, config.emit_realloc_counters);
        }
    }

    const function_wat = try marshal_wat.emit_sync_marshal_function(allocator, plan, .{
        .function_name = config.function_name,
        .input_local = config.input_local,
        .realloc_name = config.realloc_name,
        .canonical_call_name = config.canonical_call_name,
        .canonical_u64_arg = config.canonical_u64_arg,
        .root_type_name = if (plan.root.kind == .tuple) "do_tuple" else "do_record",
    });
    defer allocator.free(function_wat);
    try out.appendSlice(allocator, function_wat);
    try generated_text.append_fmt(allocator, &out, "  (export \"{[export_name]s}\" (func ${[function_name]s}))\n", .{ .export_name = config.export_name, .function_name = config.function_name });
    try out.appendSlice(allocator, ")\n");
    return out.toOwnedSlice(allocator);
}

fn emit_u32_type_once(allocator: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    if (std.mem.indexOf(u8, out.items, "(type $do_u32 ") == null) {
        try runtime_gc_wat.emit_u32_type(allocator, out);
    }
}

fn emit_tuple_scalar_array_type_once(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    kind: wit_types.ScalarKind,
) !void {
    if (kind == .u8) return;
    const array_name = scalar_list_array_name(kind);
    if (std.mem.indexOf(u8, out.items, array_name) != null) return;
    try runtime_gc_wat.emit_scalar_array_type(allocator, out, array_name, scalar_list_element_name(kind));
}

fn emit_record_scalar_array_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
) !void {
    if (node.kind != .record and node.kind != .tuple) return error.UnsupportedMarshalShape;
    try emit_scalar_list_array_types(allocator, out, node);
}

fn emit_scalar_list_array_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root: *const marshal.MarshalNode,
) !void {
    var collector = ScalarListArrayTypeCollector{
        .allocator = allocator,
        .out = out,
    };
    try marshal_walk.walk(allocator, root, &collector, ScalarListArrayTypeCollector.visit);
}

const ScalarListArrayTypeCollector = struct {
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),

    fn visit(
        self: *ScalarListArrayTypeCollector,
        node: *const marshal.MarshalNode,
        path: []const usize,
    ) anyerror!void {
        _ = path;
        if (node.kind != .list) return;
        if (node.children.len != 1) return error.UnsupportedMarshalShape;

        const element = &node.children[0];
        if (element.kind != .scalar) return;
        try emit_tuple_scalar_array_type_once(
            self.allocator,
            self.out,
            element.scalar_kind orelse return error.UnsupportedMarshalShape,
        );
    }
};

fn scalar_list_array_name(kind: wit_types.ScalarKind) []const u8 {
    return switch (kind) {
        .bool => "$do_bool",
        .u8 => "$do_u8",
        .u16 => "$do_u16",
        .u32 => "$do_u32",
        .u64 => "$do_u64",
        .i32 => "$do_i32",
        .i64 => "$do_i64",
        .f32 => "$do_f32",
        .f64 => "$do_f64",
        .i8 => "$do_i8",
        .i16 => "$do_i16",
    };
}

fn scalar_list_element_name(kind: wit_types.ScalarKind) []const u8 {
    return switch (kind) {
        .bool => "bool",
        .u8 => "u8",
        .u16 => "u16",
        .u32 => "u32",
        .u64 => "u64",
        .i32 => "i32",
        .i64 => "i64",
        .f32 => "f32",
        .f64 => "f64",
        .i8 => "i8",
        .i16 => "i16",
    };
}

/// Emit only the canonical import and linear-memory support needed by a
/// marshal helper embedded in an existing GC module. The caller is
/// responsible for emitting the GC object types and the helper body itself.
/// This keeps the ordinary-call route on the same measured plan as the
/// standalone probe without nesting a second `(module ...)`.
pub fn emit_sync_marshal_gc_support(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
    config: EmitConfig,
) !void {
    try marshal.validate_sync_value_plan(plan);
    var memory_plan = try marshal_ops.build_sync_memory_plan_with_allocator(allocator, plan);
    defer marshal_ops.deinit_memory_plan(&memory_plan);
    try validate_config(allocator, plan, config, &memory_plan);
    const uses_linear_memory = switch (memory_plan.copy_shape) {
        .scalar => false,
        .text_bytes, .list_elements, .list_text_elements, .list_list_elements, .list_map_elements, .list_tuple_elements, .list_record_elements, .list_variant_elements, .map_entries => true,
        .record_fields => memory_plan.direction == .lift or
            memory_plan.owned_operations.len != 0 or
            memory_plan.record_indirect != null or
            memory_plan.record_managed_text_lower or
            memory_plan.record_managed_scalar_list_lower or
            memory_plan.record_managed_scalar_list_pair_lower or
            memory_plan.record_managed_text_scalar_list_pair_lower or
            memory_plan.record_managed_text_byte_u32_list_lower or
            memory_plan.record_managed_mixed_scalar_list_lower,
        .tuple_fields => memory_plan.tuple_linear_lists.len != 0 or memory_plan.tuple_linear_maps.len != 0,
        .variant => marshal_ops.variant_contains_linear_payload(&plan.root),
    };
    const uses_realloc = switch (memory_plan.copy_shape) {
        .text_bytes, .list_elements, .list_text_elements, .list_list_elements, .list_map_elements, .list_tuple_elements, .list_record_elements, .list_variant_elements, .map_entries => true,
        .record_fields => memory_plan.record_indirect != null or
            memory_plan.owned_operations.len != 0 or
            memory_plan.record_managed_text_lower or
            memory_plan.record_managed_scalar_list_lower or
            memory_plan.record_managed_scalar_list_pair_lower or
            memory_plan.record_managed_text_scalar_list_pair_lower or
            memory_plan.record_managed_text_byte_u32_list_lower or
            memory_plan.record_managed_mixed_scalar_list_lower or
            (memory_plan.direction == .lift and
                (marshal_ops.record_contains_text(&plan.root) or marshal_ops.record_contains_list(&plan.root))),
        .scalar => false,
        .variant => marshal_ops.variant_contains_linear_payload(&plan.root),
        .tuple_fields => memory_plan.tuple_linear_lists.len != 0 or memory_plan.tuple_linear_maps.len != 0,
    };

    try emit_canonical_import_type(allocator, out, config.direction, &memory_plan, plan, config);
    if (uses_realloc) {
        try out.appendSlice(allocator, "  (type $cabi_realloc_type (func (param i32 i32 i32 i32) (result i32)))\n");
    }
    try generated_text.append_fmt(allocator, out, "  (import \"{[canonical_import_module]s}\" \"{[canonical_import_name]s}\" (func ${[canonical_call_name]s} (type $canonical_{[direction]s})))\n", .{
        .canonical_import_module = config.canonical_import_module,
        .canonical_import_name = config.canonical_import_name,
        .canonical_call_name = config.canonical_call_name,
        .direction = direction_name(config.direction),
    });
    if (!uses_linear_memory) return;
    try generated_text.append_fmt(allocator, out, "  (memory (export \"memory\") {[memory_min_pages]d})\n", .{ .memory_min_pages = config.memory_min_pages });
    if (uses_realloc) {
        const heap_start = try marshal_heap_start(plan);
        try generated_text.append_fmt(
            allocator,
            out,
            "  (global $__marshal_heap (mut i32) (i32.const {[heap_start]d}))\n",
            .{ .heap_start = heap_start },
        );
        try emit_realloc(allocator, out, config.realloc_name, config.emit_realloc_counters);
    }
}

fn marshal_heap_start(plan: *const marshal.SyncValuePlan) !u32 {
    if (plan.direction != .lift) return 16;
    const root = plan.root.measured orelse return error.MeasuredRootMissing;
    const result_end = std.math.add(u32, root.offset, root.byte_size) catch return error.OffsetOverflow;
    const aligned_end = std.math.add(u32, result_end, 3) catch return error.OffsetOverflow;
    return @max(@as(u32, 16), aligned_end & ~@as(u32, 3));
}

fn map_gc_value_array_type(plan: *const marshal.SyncValuePlan) ![]const u8 {
    if (plan.root.kind != .map or plan.root.children.len != 2) return error.UnsupportedMarshalShape;
    const value = &plan.root.children[1];
    return switch (value.kind) {
        .scalar => if (value.scalar_kind == .u32) "$do_u32" else error.UnsupportedMarshalShape,
        .text => "$do_text_array",
        else => error.UnsupportedMarshalShape,
    };
}

fn validate_config(
    allocator: std.mem.Allocator,
    plan: *const marshal.SyncValuePlan,
    config: EmitConfig,
    memory_plan: *const marshal_ops.MemoryPlan,
) !void {
    if (config.memory_min_pages == 0) return error.InvalidMemorySize;
    if (plan.direction != config.direction) return error.DirectionMismatch;
    if (config.canonical_u64_arg != null and
        (config.direction != .lift or memory_plan.copy_shape != .list_elements or
            memory_plan.element_core_type != null))
    {
        return error.UnsupportedCanonicalExtraArgument;
    }
    for ([_][]const u8{
        config.function_name,
        config.export_name,
        config.input_local,
        config.realloc_name,
        config.canonical_call_name,
    }) |name| {
        if (!valid_wat_name(name)) return error.InvalidWatName;
    }
    if (!valid_import_text(config.canonical_import_module) or
        !valid_import_text(config.canonical_import_name))
    {
        return error.InvalidCanonicalImport;
    }

    const expected = try expected_canonical_import(allocator, plan.descriptor);
    defer allocator.free(expected.module);
    if (!std.mem.eql(u8, expected.module, config.canonical_import_module) or
        !std.mem.eql(u8, expected.name, config.canonical_import_name))
    {
        return error.CanonicalImportMismatch;
    }

    switch (config.direction) {
        .lower => {
            if (plan.abi.arguments.len != 1 or plan.abi.results.len != 0) return error.InvalidCanonicalArity;
        },
        .lift => {
            if (plan.abi.arguments.len != 0 or plan.abi.results.len != 1) return error.InvalidCanonicalArity;
        },
    }
}

pub const CanonicalImport = struct {
    module: []const u8,
    name: []const u8,
};

pub fn canonical_import_for_plan(
    allocator: std.mem.Allocator,
    descriptor: marshal.DescriptorIdentity,
) !CanonicalImport {
    return expected_canonical_import(allocator, descriptor);
}

fn expected_canonical_import(allocator: std.mem.Allocator, descriptor: marshal.DescriptorIdentity) !CanonicalImport {
    const package_at = std.mem.lastIndexOfScalar(u8, descriptor.package, '@') orelse return error.InvalidCanonicalImport;
    const member_dot = std.mem.indexOfScalar(u8, descriptor.member, '.') orelse return error.InvalidCanonicalImport;
    if (package_at == 0 or member_dot == 0 or member_dot + 1 >= descriptor.member.len) {
        return error.InvalidCanonicalImport;
    }
    if (std.mem.indexOfScalarPos(u8, descriptor.member, member_dot + 1, '.') != null) {
        return error.InvalidCanonicalImport;
    }

    return .{
        .module = try std.fmt.allocPrint(allocator, "{[package]s}/{[interface]s}{[suffix]s}", .{
            .package = descriptor.package[0..package_at],
            .interface = descriptor.member[0..member_dot],
            .suffix = descriptor.package[package_at..],
        }),
        .name = descriptor.member[member_dot + 1 ..],
    };
}

fn emit_canonical_import_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    direction: marshal.Direction,
    memory_plan: *const marshal_ops.MemoryPlan,
    plan: *const marshal.SyncValuePlan,
    config: EmitConfig,
) !void {
    if (plan.root.kind == .option or plan.root.kind == .result or plan.root.kind == .variant) {
        return emit_variant_import_type(allocator, out, direction, &plan.canonical_signature);
    }
    if (memory_plan.copy_shape == .scalar) {
        const core_type = memory_plan.scalar_core_type orelse return error.MeasuredScalarCoreTypeMissing;
        const core_name = switch (core_type) {
            .i32 => "i32",
            .i64 => "i64",
            .f32 => "f32",
            .f64 => "f64",
        };
        switch (direction) {
            .lower => try generated_text.append_fmt(
                allocator,
                out,
                "  (type $canonical_lower (func (param {[core_name]s})))\n",
                .{ .core_name = core_name },
            ),
            .lift => try generated_text.append_fmt(
                allocator,
                out,
                "  (type $canonical_lift (func (result {[core_name]s})))\n",
                .{ .core_name = core_name },
            ),
        }
        return;
    }
    switch (memory_plan.copy_shape) {
        .tuple_fields => try emit_variant_import_type(allocator, out, direction, &plan.canonical_signature),
        .record_fields => switch (direction) {
            .lower => try emit_record_lower_import_type(allocator, out, plan),
            .lift => if (memory_plan.owned_operations.len != 0)
                try emit_variant_import_type(allocator, out, .lift, &plan.canonical_signature)
            else
                try out.appendSlice(allocator, "  (type $canonical_lift (func (param i32)))\n"),
        },
        else => switch (direction) {
            .lower => try out.appendSlice(allocator, "  (type $canonical_lower (func (param i32 i32)))\n"),
            .lift => if (config.canonical_u64_arg != null)
                try out.appendSlice(allocator, "  (type $canonical_lift (func (param i64 i32)))\n")
            else
                try out.appendSlice(allocator, "  (type $canonical_lift (func (param i32)))\n"),
        },
        .variant => return error.UnsupportedMarshalShape,
    }
}

fn emit_variant_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
) !void {
    _ = plan;
    try out.appendSlice(
        allocator,
        "  (type $do_variant_i32 (struct (field $value i32)))\n" ++
            "  (type $do_variant_i64 (struct (field $value i64)))\n" ++
            "  (type $do_variant_f32 (struct (field $value f32)))\n" ++
            "  (type $do_variant_f64 (struct (field $value f64)))\n" ++
            "  (type $do_variant (struct (field $tag i32) (field $payload (ref null any))))\n",
    );
}

fn variant_payload_type(plan: *const marshal.SyncValuePlan) []const u8 {
    for (plan.root.variant_cases) |case| {
        if (case.payload_child) |child_index| {
            const child = &plan.root.children[child_index];
            return switch (child.kind) {
                .scalar => switch (child.measured.?.core_type orelse .i32) {
                    .i32 => "i32",
                    .i64 => "i64",
                    .f32 => "f32",
                    .f64 => "f64",
                },
                .text => "(ref null $do_text)",
                .list => if (child.children.len == 1 and child.children[0].scalar_kind == .u32)
                    "(ref null $do_u32)"
                else
                    "(ref null $do_u8)",
                .option, .result, .variant => "(ref null $do_variant)",
                else => "i32",
            };
        }
    }
    return "i32";
}

fn emit_variant_import_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    direction: marshal.Direction,
    signature: *const component_abi.CanonicalSignature,
) !void {
    const words = if (direction == .lower) signature.parameters else signature.results;
    const name = if (direction == .lower) "$canonical_lower" else "$canonical_lift";
    try generated_text.append_fmt(allocator, out, "  (type {[name]s} (func", .{ .name = name });
    if (signature.parameters.len != 0) {
        try out.appendSlice(allocator, " (param");
        for (signature.parameters) |word| try append_canonical_word(allocator, out, word);
        try out.appendSlice(allocator, ")");
    }
    if (signature.results.len != 0) {
        try out.appendSlice(allocator, " (result");
        for (words) |word| try append_canonical_word(allocator, out, word);
        try out.appendSlice(allocator, ")");
    }
    try out.appendSlice(allocator, "))\n");
}

fn append_canonical_word(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    word: component_abi.CanonicalWord,
) !void {
    try out.append(allocator, ' ');
    try out.appendSlice(allocator, switch (word) {
        .i32 => "i32",
        .i64 => "i64",
        .f32 => "f32",
        .f64 => "f64",
    });
}

fn emit_record_lower_import_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
) !void {
    try emit_variant_import_type(allocator, out, .lower, &plan.canonical_signature);
}

fn append_record_lower_core_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
) !void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;
    for (node.children) |*child| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                const core_name = switch (core_type) {
                    .i32 => " i32",
                    .i64 => " i64",
                    .f32 => " f32",
                    .f64 => " f64",
                };
                try out.appendSlice(allocator, core_name);
            },
            .record => try append_record_lower_core_types(allocator, out, child),
            .tuple => return error.UnsupportedMarshalShape,
            .text => try out.appendSlice(allocator, " i32 i32"),
            .list => try out.appendSlice(allocator, " i32 i32"),
            .map => return error.UnsupportedMarshalShape,
            .option, .result, .variant => return error.UnsupportedMarshalShape,
        }
    }
}

fn emit_record_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
) !void {
    if (plan.root.kind != .record or plan.root.children.len == 0) return error.UnsupportedMarshalShape;
    try emit_record_type_recursive(allocator, out, &plan.root, true);
}

fn emit_record_type_recursive(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    is_root: bool,
) !void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;
    var emitter = RecordTypeEmitter{
        .allocator = allocator,
        .out = out,
        .tree_root = node,
        .root_is_module_type = is_root,
    };
    try marshal_walk.walk_postorder(allocator, node, &emitter, RecordTypeEmitter.visit);
}

const RecordTypeEmitter = struct {
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tree_root: *const marshal.MarshalNode,
    root_is_module_type: bool,

    fn visit(
        self: *RecordTypeEmitter,
        node: *const marshal.MarshalNode,
        path: []const usize,
    ) anyerror!void {
        if (node.kind != .record or !record_type_path_is_nested_record(self.tree_root, path)) return;
        try emit_record_type_node(
            self.allocator,
            self.out,
            node,
            self.root_is_module_type and path.len == 0,
        );
    }
};

fn record_type_path_is_nested_record(root: *const marshal.MarshalNode, path: []const usize) bool {
    var parent = root;
    for (path) |index| {
        if (parent.kind != .record or index >= parent.children.len) return false;
        parent = &parent.children[index];
    }
    return parent.kind == .record;
}

fn emit_record_type_node(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    is_root: bool,
) anyerror!void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;

    if (is_root) {
        try out.appendSlice(allocator, "  (type $do_record (struct");
    } else {
        const name = node.record_type_name orelse return error.UnsupportedMarshalShape;
        if (!valid_wat_name(name)) return error.InvalidWatName;
        try append_fmt(allocator, out, "  (type $do_{[name]s} (struct", .{ .name = name });
    }
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                const core_name = switch (core_type) {
                    .i32 => "i32",
                    .i64 => "i64",
                    .f32 => "f32",
                    .f64 => "f64",
                };
                try append_fmt(allocator, out, " (field $field{[index]d} {[core_name]s})", .{ .index = index, .core_name = core_name });
            },
            .record => {
                const name = child.record_type_name orelse return error.UnsupportedMarshalShape;
                if (!valid_wat_name(name)) return error.InvalidWatName;
                try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_{[name]s}))", .{ .index = index, .name = name });
            },
            .tuple => return error.UnsupportedMarshalShape,
            .text => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_text))", .{ .index = index }),
            .list => {
                if (child.children.len != 1 or child.children[0].kind != .scalar) {
                    return error.UnsupportedMarshalShape;
                }
                try append_fmt(allocator, out, " (field $field{[index]d} (ref null {[array_name]s}))", .{
                    .index = index,
                    .array_name = scalar_list_array_name(child.children[0].scalar_kind orelse return error.UnsupportedMarshalShape),
                });
            },
            .map => return error.UnsupportedMarshalShape,
            .option, .result, .variant => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_variant))", .{ .index = index }),
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn emit_tuple_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
) !void {
    try emit_variant_payload_aggregate_types(allocator, out, &plan.root);
    if (plan.root.kind == .record) {
        if (plan.root.children.len == 0) return error.UnsupportedMarshalShape;
        return emit_record_aggregate_types(allocator, out, &plan.root);
    }
    if (plan.root.kind != .tuple or plan.root.children.len == 0) return error.UnsupportedMarshalShape;
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);
    try emit_tuple_record_types(allocator, out, &plan.root);
    try emit_tuple_type_recursive(allocator, out, &plan.root, &path);
}

fn emit_variant_payload_aggregate_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
) anyerror!void {
    switch (node.kind) {
        .tuple, .record, .list, .map => {
            for (node.children) |*child| {
                switch (child.kind) {
                    .tuple, .record, .list, .map, .option, .result, .variant => try emit_variant_payload_aggregate_types(allocator, out, child),
                    else => {},
                }
            }
            if (node.aggregate_type_name) |name| {
                if (!valid_wat_name(name)) return error.InvalidWatName;
                try append_fmt(allocator, out, "  (type $do_{[name]s} (struct", .{ .name = name });
                for (node.children, 0..) |*child, index| {
                    switch (child.kind) {
                        .scalar => {
                            const facts = child.measured orelse return error.MeasuredChildMissing;
                            const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                            try append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                                .index = index,
                                .core_type = switch (core_type) {
                                    .i32 => "i32",
                                    .i64 => "i64",
                                    .f32 => "f32",
                                    .f64 => "f64",
                                },
                            });
                        },
                        .tuple, .record => {
                            const child_name = child.aggregate_type_name orelse return error.UnsupportedMarshalShape;
                            if (!valid_wat_name(child_name)) return error.InvalidWatName;
                            try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_{[name]s}))", .{ .index = index, .name = child_name });
                        },
                        .option, .result, .variant => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_variant))", .{ .index = index }),
                        else => return error.UnsupportedMarshalShape,
                    }
                }
                try out.appendSlice(allocator, "))\n");
            }
        },
        .option, .result, .variant => {
            for (node.variant_cases) |case| {
                if (case.payload_child) |child_index| {
                    if (child_index >= node.children.len) return error.MeasuredChildCountMismatch;
                    try emit_variant_payload_aggregate_types(allocator, out, &node.children[child_index]);
                }
            }
        },
        else => {},
    }
}

fn emit_tuple_map_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    root_type_name: []const u8,
) !void {
    if (node.kind != .tuple and node.kind != .record) return;
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, index);
        switch (child.kind) {
            .tuple, .record => try emit_tuple_map_types(allocator, out, child, path, root_type_name),
            .map => try emit_aggregate_map_types(allocator, out, child, path, root_type_name),
            else => {},
        }
        _ = path.pop();
    }
}

fn emit_aggregate_map_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    root_type_name: []const u8,
) anyerror!void {
    if (node.kind != .map or node.children.len != 2 or node.children[0].kind != .scalar) {
        return error.UnsupportedMarshalShape;
    }
    var map_name_buffer = std.ArrayList(u8).empty;
    defer map_name_buffer.deinit(allocator);
    try append_aggregate_map_type_name(allocator, &map_name_buffer, root_type_name, path.items);
    if (std.mem.indexOf(u8, out.items, map_name_buffer.items) != null) return;
    const map_name = try allocator.dupe(u8, map_name_buffer.items);
    defer allocator.free(map_name);
    const keys_name = try std.fmt.allocPrint(allocator, "{s}_keys", .{map_name});
    defer allocator.free(keys_name);
    const values_name = try std.fmt.allocPrint(allocator, "{s}_values", .{map_name});
    defer allocator.free(values_name);

    const key_kind = node.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
    const value = &node.children[1];
    var value_type_name: []u8 = &.{};
    defer if (value_type_name.len != 0) allocator.free(value_type_name);
    switch (value.kind) {
        .scalar => {},
        .map => {
            try path.append(allocator, 1);
            defer _ = path.pop();
            try emit_aggregate_map_types(allocator, out, value, path, root_type_name);
            var nested_name_buffer = std.ArrayList(u8).empty;
            defer nested_name_buffer.deinit(allocator);
            try append_aggregate_map_type_name(allocator, &nested_name_buffer, root_type_name, path.items);
            value_type_name = try allocator.dupe(u8, nested_name_buffer.items);
        },
        else => return error.UnsupportedMarshalShape,
    }

    try generated_text.append_fmt(allocator, out, "  (type {[keys]s} (array (mut {[key]s})))\n", .{
        .keys = keys_name,
        .key = scalar_wasm_type(key_kind),
    });
    if (value.kind == .map) {
        try generated_text.append_fmt(allocator, out, "  (type {[values]s} (array (mut (ref null {[value]s}))))\n", .{
            .values = values_name,
            .value = value_type_name,
        });
    } else {
        const value_kind = value.scalar_kind orelse return error.UnsupportedMarshalShape;
        try generated_text.append_fmt(allocator, out, "  (type {[values]s} (array (mut {[value]s})))\n", .{
            .values = values_name,
            .value = scalar_wasm_type(value_kind),
        });
    }
    try generated_text.append_fmt(allocator, out, "  (type {[map]s} (struct (field $len i32) (field $keys (ref null {[keys]s})) (field $values (ref null {[values]s}))))\n", .{
        .map = map_name,
        .keys = keys_name,
        .values = values_name,
    });
}

fn append_tuple_map_type_name(allocator: std.mem.Allocator, out: *std.ArrayList(u8), path: []const usize) !void {
    try append_aggregate_map_type_name(allocator, out, "do_tuple", path);
}

fn append_aggregate_map_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root_type_name: []const u8,
    path: []const usize,
) !void {
    try out.append(allocator, '$');
    try out.appendSlice(allocator, root_type_name);
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_map");
}

fn append_aggregate_list_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root_type_name: []const u8,
    path: anytype,
) !void {
    try out.append(allocator, '$');
    try out.appendSlice(allocator, root_type_name);
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_list_array");
}

fn emit_tuple_list_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root: *const marshal.MarshalNode,
    lists: []const marshal_ops.TupleLinearList,
    root_type_name: []const u8,
) !void {
    for (lists) |list| {
        if (list.element_shape != .tuple) continue;
        const list_node = aggregate_node_at_path(root, list.path) orelse return error.UnsupportedMarshalShape;
        if (list_node.kind != .list or list_node.children.len != 1 or list_node.children[0].kind != .tuple) return error.UnsupportedMarshalShape;
        var path = std.ArrayList(usize).empty;
        defer path.deinit(allocator);
        try emit_aggregate_list_tuple_type_recursive(allocator, out, &list_node.children[0], list.path, &path, root_type_name);
        try out.appendSlice(allocator, "  (type ");
        try append_aggregate_list_type_name(allocator, out, root_type_name, list.path);
        try out.appendSlice(allocator, " (array (mut (ref null ");
        try append_aggregate_list_element_type_name(allocator, out, root_type_name, list.path, &.{});
        try out.appendSlice(allocator, "))))\n");
    }
}

fn emit_aggregate_list_tuple_type_recursive(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    list_path: []const u32,
    tuple_path: *std.ArrayList(usize),
    root_type_name: []const u8,
) anyerror!void {
    if (node.kind != .tuple or node.children.len == 0) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, index| {
        if (child.kind != .tuple) continue;
        try tuple_path.append(allocator, index);
        try emit_aggregate_list_tuple_type_recursive(allocator, out, child, list_path, tuple_path, root_type_name);
        _ = tuple_path.pop();
    }

    try out.appendSlice(allocator, "  (type ");
    try append_aggregate_list_element_type_name(allocator, out, root_type_name, list_path, tuple_path.items);
    try out.appendSlice(allocator, " (struct");
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                try generated_text.append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                    .index = index,
                    .core_type = switch (core_type) {
                        .i32 => "i32",
                        .i64 => "i64",
                        .f32 => "f32",
                        .f64 => "f64",
                    },
                });
            },
            .tuple => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try tuple_path.append(allocator, index);
                try append_aggregate_list_element_type_name(allocator, out, root_type_name, list_path, tuple_path.items);
                _ = tuple_path.pop();
                try out.appendSlice(allocator, "))");
            },
            else => return error.UnsupportedMarshalShape,
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn append_aggregate_list_element_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root_type_name: []const u8,
    list_path: []const u32,
    tuple_path: []const usize,
) !void {
    try out.append(allocator, '$');
    try out.appendSlice(allocator, root_type_name);
    for (list_path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_list_element");
    for (tuple_path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
}

fn aggregate_node_at_path(root: *const marshal.MarshalNode, path: []const u32) ?*const marshal.MarshalNode {
    var node = root;
    for (path) |index| {
        if ((node.kind != .tuple and node.kind != .record) or index >= node.children.len) return null;
        node = &node.children[index];
    }
    return node;
}

fn node_contains_map(allocator: std.mem.Allocator, root: *const marshal.MarshalNode) !bool {
    var contains_map = false;
    try marshal_walk.walk(allocator, root, &contains_map, mark_map_node);
    return contains_map;
}

fn mark_map_node(contains_map: *bool, node: *const marshal.MarshalNode, path: []const usize) !void {
    _ = path;
    contains_map.* = contains_map.* or node.kind == .map;
}

fn scalar_wasm_type(kind: wit_types.ScalarKind) []const u8 {
    return switch (kind) {
        .u64, .i64 => "i64",
        .u8, .i8 => "i8",
        .u16, .i16 => "i16",
        .f32 => "f32",
        .f64 => "f64",
        else => "i32",
    };
}

fn emit_tuple_record_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
) !void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    if (node.kind == .record) {
        try emit_record_type_recursive(allocator, out, node, false);
        return;
    }
    for (node.children) |*child| {
        switch (child.kind) {
            .record, .tuple => try emit_tuple_record_types(allocator, out, child),
            else => {},
        }
    }
}

fn emit_record_aggregate_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    root: *const marshal.MarshalNode,
) !void {
    if (root.kind != .record or root.children.len == 0) return error.UnsupportedMarshalShape;
    var emitter = RecordAggregateTypeEmitter{
        .allocator = allocator,
        .out = out,
        .tree_root = root,
    };
    try marshal_walk.walk_postorder(allocator, root, &emitter, RecordAggregateTypeEmitter.visit);
}

const RecordAggregateTypeEmitter = struct {
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tree_root: *const marshal.MarshalNode,

    fn visit(
        self: *RecordAggregateTypeEmitter,
        node: *const marshal.MarshalNode,
        path: []const usize,
    ) anyerror!void {
        if (!is_record_tuple_aggregate_path(self.tree_root, path)) return;
        switch (node.kind) {
            .record => try emit_record_aggregate_type_node(
                self.allocator,
                self.out,
                node,
                path,
                path.len == 0,
            ),
            .tuple => try emit_record_tuple_type_node(self.allocator, self.out, node, path),
            else => {},
        }
    }
};

fn is_record_tuple_aggregate_path(root: *const marshal.MarshalNode, path: []const usize) bool {
    var parent = root;
    for (path) |index| {
        if ((parent.kind != .record and parent.kind != .tuple) or index >= parent.children.len) return false;
        parent = &parent.children[index];
    }
    return parent.kind == .record or parent.kind == .tuple;
}

fn emit_record_aggregate_type_node(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: []const usize,
    is_root: bool,
) anyerror!void {
    if (node.kind != .record or node.children.len == 0) return error.UnsupportedMarshalShape;

    var child_path = std.ArrayList(usize).empty;
    defer child_path.deinit(allocator);
    try child_path.appendSlice(allocator, path);

    if (is_root) {
        try out.appendSlice(allocator, "  (type $do_record (struct");
    } else {
        const name = node.record_type_name orelse return error.UnsupportedMarshalShape;
        if (!valid_wat_name(name)) return error.InvalidWatName;
        try append_fmt(allocator, out, "  (type $do_{[name]s} (struct", .{ .name = name });
    }
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                try append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                    .index = index,
                    .core_type = switch (core_type) {
                        .i32 => "i32",
                        .i64 => "i64",
                        .f32 => "f32",
                        .f64 => "f64",
                    },
                });
            },
            .record => {
                const name = child.record_type_name orelse return error.UnsupportedMarshalShape;
                if (!valid_wat_name(name)) return error.InvalidWatName;
                try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_{[name]s}))", .{ .index = index, .name = name });
            },
            .text => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_text))", .{ .index = index }),
            .tuple => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                try append_record_tuple_type_name(allocator, out, child_path.items);
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .list => {
                if (child.children.len != 1) return error.UnsupportedMarshalShape;
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                if (child.children[0].kind == .tuple) {
                    try append_aggregate_list_type_name(allocator, out, "do_record", child_path.items);
                } else {
                    const scalar_kind = child.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
                    try out.appendSlice(allocator, scalar_list_array_name(scalar_kind));
                }
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .map => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                try append_aggregate_map_type_name(allocator, out, "do_record", child_path.items);
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .option, .result, .variant => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_variant))", .{ .index = index }),
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn emit_record_tuple_type_node(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: []const usize,
) anyerror!void {
    if (node.kind != .tuple or node.children.len == 0 or path.len == 0) return error.UnsupportedMarshalShape;

    var child_path = std.ArrayList(usize).empty;
    defer child_path.deinit(allocator);
    try child_path.appendSlice(allocator, path);

    try out.appendSlice(allocator, "  (type ");
    try append_record_tuple_type_name(allocator, out, path);
    try out.appendSlice(allocator, " (struct");
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                try generated_text.append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                    .index = index,
                    .core_type = switch (core_type) {
                        .i32 => "i32",
                        .i64 => "i64",
                        .f32 => "f32",
                        .f64 => "f64",
                    },
                });
            },
            .tuple => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                try append_record_tuple_type_name(allocator, out, child_path.items);
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .record => {
                const name = child.record_type_name orelse return error.UnsupportedMarshalShape;
                if (!valid_wat_name(name)) return error.InvalidWatName;
                try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_{[name]s}))", .{ .index = index, .name = name });
            },
            .list => {
                if (child.children.len != 1) return error.UnsupportedMarshalShape;
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                if (child.children[0].kind == .tuple) {
                    try append_aggregate_list_type_name(allocator, out, "do_record", child_path.items);
                } else {
                    const scalar_kind = child.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
                    try out.appendSlice(allocator, scalar_list_array_name(scalar_kind));
                }
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .map => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try child_path.append(allocator, index);
                try append_aggregate_map_type_name(allocator, out, "do_record", child_path.items);
                _ = child_path.pop();
                try out.appendSlice(allocator, "))");
            },
            .option, .result, .variant => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_variant))", .{ .index = index }),
            else => return error.UnsupportedMarshalShape,
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn append_record_tuple_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    path: []const usize,
) !void {
    try out.appendSlice(allocator, "$do_record");
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
}

fn emit_list_aggregate_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    plan: *const marshal.SyncValuePlan,
) !void {
    if (plan.root.kind != .list or plan.root.children.len != 1) return error.UnsupportedMarshalShape;
    const element = &plan.root.children[0];
    if (element.kind == .list) {
        const prefix = "do_list_list";
        var path = std.ArrayList(usize).empty;
        defer path.deinit(allocator);
        try path.append(allocator, 0);
        const nested_array = try emit_list_aggregate_list_array_type(allocator, out, element, path.items, prefix, prefix);
        defer allocator.free(nested_array);
        try generated_text.append_fmt(allocator, out, "  (type $do_list_list_array (array (mut (ref null {[element]s}))))\n", .{ .element = nested_array });
        return;
    }
    if (element.kind == .map) {
        const prefix = "do_list_map";
        var path = std.ArrayList(usize).empty;
        defer path.deinit(allocator);
        try path.append(allocator, 0);
        try emit_list_aggregate_map_type(allocator, out, element, &path, prefix);
        var map_name = std.ArrayList(u8).empty;
        defer map_name.deinit(allocator);
        try append_list_aggregate_map_type_name(allocator, &map_name, prefix, path.items);
        try generated_text.append_fmt(allocator, out, "  (type $do_list_map_array (array (mut (ref null {[map]s}))))\n", .{
            .map = map_name.items,
        });
        return;
    }
    if ((element.kind != .tuple and element.kind != .record) or element.children.len == 0) return error.UnsupportedMarshalShape;
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);
    var absolute_path = std.ArrayList(usize).empty;
    defer absolute_path.deinit(allocator);
    const prefix = if (element.kind == .tuple) "do_list_tuple" else "do_list_record";
    try emit_list_aggregate_scalar_array_types(allocator, out, element);
    try emit_list_aggregate_map_types(allocator, out, element, &path, prefix);
    try emit_list_aggregate_type_recursive(allocator, out, element, &path, &absolute_path, element.kind == .record, prefix, prefix);
    try generated_text.append_fmt(allocator, out, "  (type ${[prefix]s}_array (array (mut (ref null ${[prefix]s}_element))))\n", .{ .prefix = prefix });
}

fn emit_list_aggregate_scalar_array_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
) anyerror!void {
    try emit_scalar_list_array_types(allocator, out, node);
}

fn emit_list_aggregate_map_types(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    prefix: []const u8,
) anyerror!void {
    if (node.kind != .tuple and node.kind != .record) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, index| {
        try path.append(allocator, index);
        switch (child.kind) {
            .tuple, .record => try emit_list_aggregate_map_types(allocator, out, child, path, prefix),
            .map => try emit_list_aggregate_map_type(allocator, out, child, path, prefix),
            .list => {},
            else => {},
        }
        _ = path.pop();
    }
}

fn emit_list_aggregate_map_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    prefix: []const u8,
) anyerror!void {
    if (node.kind != .map or node.children.len != 2 or
        (node.children[0].kind != .scalar and node.children[0].kind != .text))
    {
        return error.UnsupportedMarshalShape;
    }
    const key = &node.children[0];
    const value = &node.children[1];
    const key_wasm_type = switch (key.kind) {
        .scalar => blk: {
            try emit_tuple_scalar_array_type_once(allocator, out, key.scalar_kind orelse return error.UnsupportedMarshalShape);
            break :blk scalar_wasm_type(key.scalar_kind.?);
        },
        .text => "(ref null $do_text)",
        else => return error.UnsupportedMarshalShape,
    };
    var map_name_buffer = std.ArrayList(u8).empty;
    defer map_name_buffer.deinit(allocator);
    try append_list_aggregate_map_type_name(allocator, &map_name_buffer, prefix, path.items);
    if (std.mem.indexOf(u8, out.items, map_name_buffer.items) != null) return;

    const map_name = try allocator.dupe(u8, map_name_buffer.items);
    defer allocator.free(map_name);
    const keys_name = try std.fmt.allocPrint(allocator, "{s}_keys", .{map_name});
    defer allocator.free(keys_name);
    const values_name = try std.fmt.allocPrint(allocator, "{s}_values", .{map_name});
    defer allocator.free(values_name);
    var value_array_type: []u8 = &.{};
    var value_array_element_type: []u8 = &.{};
    var value_map_type: []u8 = &.{};
    defer if (value_array_type.len != 0) allocator.free(value_array_type);
    defer if (value_array_element_type.len != 0) allocator.free(value_array_element_type);
    defer if (value_map_type.len != 0) allocator.free(value_map_type);
    const value_wasm_type = switch (value.kind) {
        .scalar => blk: {
            const value_kind = value.scalar_kind orelse return error.UnsupportedMarshalShape;
            try emit_tuple_scalar_array_type_once(allocator, out, value_kind);
            break :blk scalar_wasm_type(value_kind);
        },
        .text => "(ref null $do_text)",
        .list => blk: {
            if (value.children.len != 1) return error.UnsupportedMarshalShape;
            if (value.children[0].kind == .scalar) {
                const scalar_kind = value.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
                try emit_tuple_scalar_array_type_once(allocator, out, scalar_kind);
                break :blk scalar_list_array_name(scalar_kind);
            }
            if (value.children[0].kind == .map) {
                var nested_prefix_buffer = std.ArrayList(u8).empty;
                defer nested_prefix_buffer.deinit(allocator);
                try append_list_aggregate_nested_list_prefix(allocator, &nested_prefix_buffer, prefix, path.items);
                const nested_prefix = nested_prefix_buffer.items;
                var nested_map_path = std.ArrayList(usize).empty;
                defer nested_map_path.deinit(allocator);
                try emit_list_aggregate_map_type(allocator, out, &value.children[0], &nested_map_path, nested_prefix);
                value_array_element_type = try std.fmt.allocPrint(allocator, "${s}_element_map", .{nested_prefix});
                value_array_type = try std.fmt.allocPrint(allocator, "${s}_array", .{nested_prefix});
                if (!has_wat_type_declaration(out.items, value_array_type)) {
                    try generated_text.append_fmt(allocator, out, "  (type {[array]s} (array (mut (ref null {[element]s}))))\n", .{
                        .array = value_array_type,
                        .element = value_array_element_type,
                    });
                }
                break :blk value_array_type;
            }
            if (value.children[0].kind != .tuple and value.children[0].kind != .record) return error.UnsupportedMarshalShape;
            var nested_prefix_buffer = std.ArrayList(u8).empty;
            defer nested_prefix_buffer.deinit(allocator);
            try append_list_aggregate_nested_list_prefix(allocator, &nested_prefix_buffer, prefix, path.items);
            const nested_prefix = nested_prefix_buffer.items;
            var nested_path = std.ArrayList(usize).empty;
            defer nested_path.deinit(allocator);
            var absolute_path = std.ArrayList(usize).empty;
            defer absolute_path.deinit(allocator);
            try absolute_path.appendSlice(allocator, path.items);
            try absolute_path.append(allocator, 1);
            try absolute_path.append(allocator, 0);
            var nested_map_path = std.ArrayList(usize).empty;
            defer nested_map_path.deinit(allocator);
            try emit_list_aggregate_map_types(allocator, out, &value.children[0], &nested_map_path, nested_prefix);
            try emit_list_aggregate_type_recursive(
                allocator,
                out,
                &value.children[0],
                &nested_path,
                &absolute_path,
                value.children[0].kind == .record,
                nested_prefix,
                nested_prefix,
            );
            value_array_element_type = try std.fmt.allocPrint(allocator, "${s}_element", .{nested_prefix});
            value_array_type = try std.fmt.allocPrint(allocator, "${s}_array", .{nested_prefix});
            if (std.mem.indexOf(u8, out.items, value_array_type) == null) {
                try generated_text.append_fmt(allocator, out, "  (type {[array]s} (array (mut (ref null {[element]s}))))\n", .{
                    .array = value_array_type,
                    .element = value_array_element_type,
                });
            }
            break :blk value_array_type;
        },
        .map => blk: {
            if (value.children.len != 2 or
                (value.children[0].kind != .scalar and value.children[0].kind != .text))
            {
                return error.UnsupportedMarshalShape;
            }
            try path.append(allocator, 1);
            defer _ = path.pop();
            try emit_list_aggregate_map_type(allocator, out, value, path, prefix);
            var nested_map_name_buffer = std.ArrayList(u8).empty;
            defer nested_map_name_buffer.deinit(allocator);
            try append_list_aggregate_map_type_name(allocator, &nested_map_name_buffer, prefix, path.items);
            value_map_type = try allocator.dupe(u8, nested_map_name_buffer.items);
            break :blk value_map_type;
        },
        .record, .tuple => blk: {
            var value_prefix = std.ArrayList(u8).empty;
            defer value_prefix.deinit(allocator);
            try append_list_aggregate_map_value_prefix(allocator, &value_prefix, prefix, path.items);
            var value_path = std.ArrayList(usize).empty;
            defer value_path.deinit(allocator);
            try emit_list_aggregate_map_types(allocator, out, value, &value_path, value_prefix.items);
            var nested_path = std.ArrayList(usize).empty;
            defer nested_path.deinit(allocator);
            var absolute_path = std.ArrayList(usize).empty;
            defer absolute_path.deinit(allocator);
            try absolute_path.appendSlice(allocator, path.items);
            try absolute_path.append(allocator, 1);
            try emit_list_aggregate_type_recursive(
                allocator,
                out,
                value,
                &nested_path,
                &absolute_path,
                value.kind == .record,
                value_prefix.items,
                prefix,
            );
            value_array_element_type = try std.fmt.allocPrint(allocator, "${s}_element", .{value_prefix.items});
            break :blk value_array_element_type;
        },
        else => return error.UnsupportedMarshalShape,
    };
    try generated_text.append_fmt(allocator, out, "  (type {[keys]s} (array (mut {[key]s})))\n", .{
        .keys = keys_name,
        .key = key_wasm_type,
    });
    if (value.kind == .list or value.kind == .record or value.kind == .tuple) {
        try generated_text.append_fmt(allocator, out, "  (type {[values]s} (array (mut (ref null {[value_array]s}))))\n", .{
            .values = values_name,
            .value_array = value_wasm_type,
        });
    } else if (value.kind == .map) {
        try generated_text.append_fmt(allocator, out, "  (type {[values]s} (array (mut (ref null {[value_map]s}))))\n", .{
            .values = values_name,
            .value_map = value_wasm_type,
        });
    } else {
        try generated_text.append_fmt(allocator, out, "  (type {[values]s} (array (mut {[value]s})))\n", .{
            .values = values_name,
            .value = value_wasm_type,
        });
    }
    try generated_text.append_fmt(allocator, out, "  (type {[map]s} (struct (field $len i32) (field $keys (ref null {[keys]s})) (field $values (ref null {[values]s}))))\n", .{
        .map = map_name,
        .keys = keys_name,
        .values = values_name,
    });
}

fn append_list_aggregate_map_value_prefix(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    prefix: []const u8,
    path: []const usize,
) !void {
    try out.appendSlice(allocator, prefix);
    try out.appendSlice(allocator, "_element");
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_map_values_value");
}

fn emit_list_aggregate_type_recursive(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
    absolute_path: *std.ArrayList(usize),
    record_root: bool,
    type_prefix: []const u8,
    map_type_prefix: []const u8,
) anyerror!void {
    if ((node.kind != .tuple and node.kind != .record) or node.children.len == 0) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, index| {
        if (child.kind == .tuple or child.kind == .record) {
            try path.append(allocator, index);
            try absolute_path.append(allocator, index);
            try emit_list_aggregate_type_recursive(
                allocator,
                out,
                child,
                path,
                absolute_path,
                record_root,
                type_prefix,
                map_type_prefix,
            );
            _ = absolute_path.pop();
            _ = path.pop();
        } else if (child.kind == .list and child.children.len == 1 and
            (child.children[0].kind == .record or child.children[0].kind == .tuple or
                child.children[0].kind == .list or child.children[0].kind == .map))
        {
            try path.append(allocator, index);
            try absolute_path.append(allocator, index);
            const array_type = try emit_list_aggregate_list_array_type(
                allocator,
                out,
                child,
                absolute_path.items,
                type_prefix,
                map_type_prefix,
            );
            allocator.free(array_type);
            _ = absolute_path.pop();
            _ = path.pop();
        }
    }
    const prefix = type_prefix;
    try generated_text.append_fmt(allocator, out, "  (type ${[prefix]s}_element", .{ .prefix = prefix });
    for (path.items) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, " (struct");
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                try generated_text.append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                    .index = index,
                    .core_type = switch (core_type) {
                        .i32 => "i32",
                        .i64 => "i64",
                        .f32 => "f32",
                        .f64 => "f64",
                    },
                });
            },
            .tuple, .record => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try path.append(allocator, index);
                try append_list_aggregate_type_name(allocator, out, prefix, path.items);
                _ = path.pop();
                try out.appendSlice(allocator, "))");
            },
            .map => {
                if (child.children.len != 2) return error.UnsupportedMarshalShape;
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try path.append(allocator, index);
                try append_list_aggregate_map_type_name(allocator, out, prefix, path.items);
                _ = path.pop();
                try out.appendSlice(allocator, "))");
            },
            .text => try generated_text.append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_text))", .{ .index = index }),
            .list => {
                try path.append(allocator, index);
                try absolute_path.append(allocator, index);
                const array_type = try emit_list_aggregate_list_array_type(
                    allocator,
                    out,
                    child,
                    absolute_path.items,
                    type_prefix,
                    map_type_prefix,
                );
                defer allocator.free(array_type);
                _ = absolute_path.pop();
                _ = path.pop();
                try generated_text.append_fmt(allocator, out, " (field $field{[index]d} (ref null {[array]s}))", .{
                    .index = index,
                    .array = array_type,
                });
            },
            else => return error.UnsupportedMarshalShape,
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn emit_list_aggregate_list_array_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: []const usize,
    type_prefix: []const u8,
    map_type_prefix: []const u8,
) ![]u8 {
    if (node.kind != .list or node.children.len != 1) return error.UnsupportedMarshalShape;
    const element = &node.children[0];
    if (element.kind == .scalar) {
        const scalar_kind = element.scalar_kind orelse return error.UnsupportedMarshalShape;
        try emit_tuple_scalar_array_type_once(allocator, out, scalar_kind);
        return allocator.dupe(u8, scalar_list_array_name(scalar_kind));
    }
    if (element.kind == .record or element.kind == .tuple) {
        var array_name = std.ArrayList(u8).empty;
        defer array_name.deinit(allocator);
        try array_name.appendSlice(allocator, "$do_list_nested_array");
        for (path) |index| try generated_text.append_fmt(allocator, &array_name, "_{[index]d}", .{ .index = index });
        if (has_wat_type_declaration(out.items, array_name.items)) return allocator.dupe(u8, array_name.items);
        var element_path = std.ArrayList(usize).empty;
        defer element_path.deinit(allocator);
        try element_path.appendSlice(allocator, path);
        try element_path.append(allocator, 0);
        var type_path = std.ArrayList(usize).empty;
        defer type_path.deinit(allocator);
        try type_path.appendSlice(allocator, element_path.items);
        var absolute_path = std.ArrayList(usize).empty;
        defer absolute_path.deinit(allocator);
        try absolute_path.appendSlice(allocator, element_path.items);
        try emit_list_aggregate_type_recursive(
            allocator,
            out,
            element,
            &type_path,
            &absolute_path,
            element.kind == .record,
            type_prefix,
            map_type_prefix,
        );

        var element_name = std.ArrayList(u8).empty;
        defer element_name.deinit(allocator);
        try append_list_aggregate_type_name(allocator, &element_name, type_prefix, element_path.items);
        try generated_text.append_fmt(allocator, out, "  (type ${[array]s} (array (mut (ref null {[element]s}))))\n", .{
            .array = array_name.items[1..],
            .element = element_name.items,
        });
        return allocator.dupe(u8, array_name.items);
    }
    if (element.kind == .map) {
        var map_path = std.ArrayList(usize).empty;
        defer map_path.deinit(allocator);
        try map_path.appendSlice(allocator, path);
        try map_path.append(allocator, 0);
        try emit_list_aggregate_map_type(allocator, out, element, &map_path, map_type_prefix);

        var element_name = std.ArrayList(u8).empty;
        defer element_name.deinit(allocator);
        try append_list_aggregate_map_type_name(allocator, &element_name, map_type_prefix, map_path.items);

        var array_name = std.ArrayList(u8).empty;
        defer array_name.deinit(allocator);
        try array_name.appendSlice(allocator, "$do_list_nested_array");
        for (path) |index| try generated_text.append_fmt(allocator, &array_name, "_{[index]d}", .{ .index = index });
        if (!has_wat_type_declaration(out.items, array_name.items)) {
            try generated_text.append_fmt(allocator, out, "  (type ${[array]s} (array (mut (ref null {[element]s}))))\n", .{
                .array = array_name.items[1..],
                .element = element_name.items,
            });
        }
        return allocator.dupe(u8, array_name.items);
    }
    if (element.kind != .list) return error.UnsupportedMarshalShape;

    var element_path = std.ArrayList(usize).empty;
    defer element_path.deinit(allocator);
    try element_path.appendSlice(allocator, path);
    try element_path.append(allocator, 0);
    const element_array = try emit_list_aggregate_list_array_type(
        allocator,
        out,
        element,
        element_path.items,
        type_prefix,
        map_type_prefix,
    );
    defer allocator.free(element_array);

    var array_name = std.ArrayList(u8).empty;
    defer array_name.deinit(allocator);
    try array_name.appendSlice(allocator, "$do_list_nested_array");
    for (path) |index| try generated_text.append_fmt(allocator, &array_name, "_{[index]d}", .{ .index = index });
    if (!has_wat_type_declaration(out.items, array_name.items)) {
        try generated_text.append_fmt(allocator, out, "  (type ${[array]s} (array (mut (ref null ${[element]s}))))\n", .{
            .array = array_name.items[1..],
            .element = element_array[1..],
        });
    }
    return allocator.dupe(u8, array_name.items);
}

fn has_wat_type_declaration(wat: []const u8, type_name: []const u8) bool {
    var search_start: usize = 0;
    while (std.mem.indexOfPos(u8, wat, search_start, "(type ")) |declaration_start| {
        const name_start = declaration_start + "(type ".len;
        const name_end = std.math.add(usize, name_start, type_name.len) catch return false;
        if (name_end < wat.len and
            std.mem.eql(u8, wat[name_start..name_end], type_name) and
            wat[name_end] == ' ')
        {
            return true;
        }
        search_start = name_start;
    }
    return false;
}

fn append_list_aggregate_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    prefix: []const u8,
    path: []const usize,
) !void {
    try generated_text.append_fmt(allocator, out, "${[prefix]s}_element", .{ .prefix = prefix });
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
}

fn append_list_aggregate_map_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    prefix: []const u8,
    path: []const usize,
) !void {
    try out.append(allocator, '$');
    try out.appendSlice(allocator, prefix);
    try out.appendSlice(allocator, "_element");
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_map");
}

fn append_list_aggregate_nested_list_prefix(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    prefix: []const u8,
    path: []const usize,
) !void {
    try out.appendSlice(allocator, prefix);
    try out.appendSlice(allocator, "_element");
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
    try out.appendSlice(allocator, "_map_values_list");
}

fn emit_tuple_type_recursive(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    node: *const marshal.MarshalNode,
    path: *std.ArrayList(usize),
) !void {
    if (node.kind != .tuple or node.children.len == 0) return error.UnsupportedMarshalShape;
    for (node.children, 0..) |*child, index| {
        if (child.kind == .tuple) {
            try path.append(allocator, index);
            try emit_tuple_type_recursive(allocator, out, child, path);
            _ = path.pop();
        }
    }

    try out.appendSlice(allocator, "  (type ");
    try append_tuple_type_name(allocator, out, path.items);
    try out.appendSlice(allocator, " (struct");
    for (node.children, 0..) |*child, index| {
        switch (child.kind) {
            .scalar => {
                const facts = child.measured orelse return error.MeasuredChildMissing;
                const core_type = facts.core_type orelse return error.MeasuredScalarCoreTypeMissing;
                try generated_text.append_fmt(allocator, out, " (field $field{[index]d} {[core_type]s})", .{
                    .index = index,
                    .core_type = switch (core_type) {
                        .i32 => "i32",
                        .i64 => "i64",
                        .f32 => "f32",
                        .f64 => "f64",
                    },
                });
            },
            .tuple => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try path.append(allocator, index);
                try append_tuple_type_name(allocator, out, path.items);
                _ = path.pop();
                try out.appendSlice(allocator, "))");
            },
            .record => {
                const name = child.record_type_name orelse return error.UnsupportedMarshalShape;
                if (!valid_wat_name(name)) return error.InvalidWatName;
                try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_{[name]s}))", .{ .index = index, .name = name });
            },
            .list => {
                if (child.children.len != 1) return error.UnsupportedMarshalShape;
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try path.append(allocator, index);
                if (child.children[0].kind == .tuple) {
                    try append_aggregate_list_type_name(allocator, out, "do_tuple", path.items);
                } else {
                    const scalar_kind = child.children[0].scalar_kind orelse return error.UnsupportedMarshalShape;
                    try out.appendSlice(allocator, scalar_list_array_name(scalar_kind));
                }
                _ = path.pop();
                try out.appendSlice(allocator, "))");
            },
            .map => {
                try out.appendSlice(allocator, " (field ");
                try generated_text.append_fmt(allocator, out, "$field{[index]d} (ref null ", .{ .index = index });
                try path.append(allocator, index);
                try append_tuple_map_type_name(allocator, out, path.items);
                _ = path.pop();
                try out.appendSlice(allocator, "))");
            },
            .option, .result, .variant => try append_fmt(allocator, out, " (field $field{[index]d} (ref null $do_variant))", .{ .index = index }),
            else => return error.UnsupportedMarshalShape,
        }
    }
    try out.appendSlice(allocator, "))\n");
}

fn append_tuple_type_name(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    path: []const usize,
) !void {
    try out.appendSlice(allocator, "$do_tuple");
    for (path) |index| try generated_text.append_fmt(allocator, out, "_{[index]d}", .{ .index = index });
}

fn emit_realloc(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    name: []const u8,
    emit_counters: bool,
) !void {
    const allocation_counter = if (emit_counters)
        \\      global.get $__alloc_count
        \\      i32.const 1
        \\      i32.add
        \\      global.set $__alloc_count
        \\
    else
        "";
    const free_counter = if (emit_counters)
        \\      global.get $__free_count
        \\      i32.const 1
        \\      i32.add
        \\      global.set $__free_count
        \\
    else
        "";
    try generated_text.append_fmt_block(allocator, out, 2,
        \\  (func ${[name]s} (type $cabi_realloc_type)
        \\    (param $old i32)
        \\    (param $old_size i32)
        \\    (param $align i32)
        \\    (param $size i32)
        \\    (result i32)
        \\    (local $ptr i32)
        \\    local.get $old
        \\    i32.eqz
        \\    if (result i32)
        \\{[allocation_counter]s}      global.get $__marshal_heap
        \\      local.get $align
        \\      i32.const 1
        \\      i32.sub
        \\      i32.add
        \\      local.get $align
        \\      i32.const 1
        \\      i32.sub
        \\      i32.const -1
        \\      i32.xor
        \\      i32.and
        \\      local.tee $ptr
        \\      local.get $size
        \\      i32.add
        \\      global.set $__marshal_heap
        \\      local.get $ptr
        \\    else
        \\{[free_counter]s}      i32.const 0
        \\    end)
        \\  (export "cabi_realloc" (func ${[export_name]s}))
        \\
    , .{
        .name = name,
        .allocation_counter = allocation_counter,
        .free_counter = free_counter,
        .export_name = name,
    });
}

fn direction_name(direction: marshal.Direction) []const u8 {
    return switch (direction) {
        .lower => "lower",
        .lift => "lift",
    };
}

fn valid_wat_name(name: []const u8) bool {
    if (name.len == 0) return false;
    for (name) |ch| {
        if (!(std.ascii.isAlphanumeric(ch) or ch == '_' or ch == '-' or ch == '.')) return false;
    }
    return true;
}

fn valid_import_text(value: []const u8) bool {
    if (value.len == 0) return false;
    for (value) |ch| {
        if (std.ascii.isControl(ch) or ch == '"' or ch == '\\') return false;
    }
    return true;
}

fn append_fmt(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    comptime format: []const u8,
    args: anytype,
) !void {
    try generated_text.append_fmt(allocator, out, format, args);
}

test "marshal module wrapper rejects descriptor import drift" {
    var value = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    }, &value, .lower, .{ .layout = .{ .text = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectError(error.CanonicalImportMismatch, emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal/wrong@1.0.0",
        .canonical_import_name = "send",
    }));
}

test "marshal module wrapper can instrument realloc counters" {
    var value = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:1111111111111111111111111111111111111111111111111111111111111111",
    }, &value, .lower, .{ .layout = .{ .text = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal/api@1.0.0",
        .canonical_import_name = "send",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(global $__alloc_count (mut i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(global $__free_count (mut i32)") != null);
}

test "marshal module wrapper accepts a measured u32 list shape" {
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:2222222222222222222222222222222222222222222222222222222222222222",
    }, &value, .lower, .{ .layout = .{ .list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 4,
        .element_stride = 4,
        .element_alignment = 4,
        .ticket_offset = 0,
        .capacity = 4,
        .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } }, .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal/api@1.0.0",
        .canonical_import_name = "send",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
}

test "marshal module wrapper declares typed u32 list GC array" {
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:7777777777777777777777777777777777777777777777777777777777777777",
    }, &value, .lower, .{ .layout = .{ .list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 4,
        .element_stride = 4,
        .element_alignment = 4,
        .ticket_offset = 0,
        .capacity = 4,
        .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } }, .children = &.{.{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal/api@1.0.0",
        .canonical_import_name = "send",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_u32") != null);
}

test "marshal module wrapper uses an indirect result area for u32 list lift" {
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.receive",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:8888888888888888888888888888888888888888888888888888888888888888",
    }, &value, .lift, .{ .layout = .{ .list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 4,
        .element_stride = 4,
        .element_alignment = 4,
        .ticket_offset = 0,
        .capacity = 4,
        .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } }, .children = &.{.{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lift,
        .canonical_import_module = "demo:marshal/api@1.0.0",
        .canonical_import_name = "receive",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lift (func (param i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $__result_area") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 4") != null);
}

test "marshal module wrapper assembles scalar map lower and lift types" {
    var key = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer key.deinit();
    var value = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value.deinit();
    var map = try @import("wit_abi_types.zig").AbiType.map(std.testing.allocator, &key, &value);
    defer map.deinit();

    const lower_plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-map@1.0.0",
        .world = "probe",
        .member = "api.lookup",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &map, .lower, .{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            .capacity = 4,
            .accepted_lengths = &.{ 0, 1, 4 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, lower_plan);
    const lower_wat = try emit_sync_marshal_module(std.testing.allocator, &lower_plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-map/api@1.0.0",
        .canonical_import_name = "lookup",
    });
    defer std.testing.allocator.free(lower_wat);
    try std.testing.expect(std.mem.indexOf(u8, lower_wat, "(type $do_map") != null);
    try std.testing.expect(std.mem.indexOf(u8, lower_wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, lower_wat, "(type $canonical_lower (func (param i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, lower_wat, "(param $input (ref null $do_map))") != null);

    const lift_plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-map@1.0.0",
        .world = "probe",
        .member = "api.lookup",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    }, &map, .lift, .{
        .layout = .{ .map = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 8,
            .element_stride = 8,
            .element_alignment = 4,
            .key = .{ .offset = 0, .byte_size = 4, .alignment = 4 },
            .value = .{ .offset = 4, .byte_size = 4, .alignment = 4 },
            .capacity = 4,
            .accepted_lengths = &.{ 0, 1, 4 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, lift_plan);
    const lift_wat = try emit_sync_marshal_module(std.testing.allocator, &lift_plan, .{
        .direction = .lift,
        .canonical_import_module = "demo:marshal-map/api@1.0.0",
        .canonical_import_name = "lookup",
    });
    defer std.testing.allocator.free(lift_wat);
    try std.testing.expect(std.mem.indexOf(u8, lift_wat, "(type $do_map") != null);
    try std.testing.expect(std.mem.indexOf(u8, lift_wat, "(type $canonical_lift (func (param i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, lift_wat, "(result (ref null $do_map))") != null);
}

test "marshal module wrapper declares scalar record lift type" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "count", .value = &count },
    });
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:5555555555555555555555555555555555555555555555555555555555555555",
    }, &value, .lift, .{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "count", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lift,
        .canonical_import_module = "demo:marshal-record/api@1.0.0",
        .canonical_import_name = "read",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_record (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lift (func (param i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_record") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $cabi_realloc") == null);
}

test "marshal module wrapper declares scalar record lower flat type" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var count = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer count.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "count", .value = &count },
    });
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:6666666666666666666666666666666666666666666666666666666666666666",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 8,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "count", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record/api@1.0.0",
        .canonical_import_name = "write",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-record/api@1.0.0\" \"write\" (func $canonical_call (type $canonical_lower)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $marshal (param $input (ref null $do_record))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(export \"marshal\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory ") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "cabi_realloc") == null);
}

test "marshal module wrapper declares bounded record byte-list lower ABI" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var byte = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &byte);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-byte-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:byte-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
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
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-byte-list-lower/api@1.0.0",
        .canonical_import_name = "write",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-record-byte-list-lower/api@1.0.0\" \"write\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $cabi_realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(global $__alloc_count (mut i32)") != null);
}

test "marshal module wrapper declares mixed scalar-list lower linear support" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-scalar-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-scalar-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-mixed-scalar-list-lower/api@1.0.0",
        .canonical_import_name = "write",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $cabi_realloc") != null);
}

test "marshal module wrapper declares bounded record u32-list lower ABI" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer element.deinit();
    var payload = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &element);
    defer payload.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "payload", .value = &payload },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-u32-list-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:u32-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 12,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "payload", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{
                .layout = .{ .list = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = 4,
                    .element_stride = 4,
                    .element_alignment = 4,
                    .ticket_offset = 0,
                    .capacity = 3,
                    .accepted_lengths = &.{ 0, 1, 2, 3 },
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = &.{.{ .layout = .{ .scalar = .{
                    .offset = 0,
                    .byte_size = 4,
                    .alignment = 4,
                    .core_type = .i32,
                } } }},
            },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-u32-list-lower/api@1.0.0",
        .canonical_import_name = "write",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_record (struct (field $field0 i32) (field $field1 (ref null $do_u32))))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.store") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "global.get $__marshal_heap\n" ++
        "      local.get $align\n" ++
        "      i32.const 1\n" ++
        "      i32.sub\n" ++
        "      i32.add\n" ++
        "      local.get $align\n" ++
        "      i32.const 1\n" ++
        "      i32.sub\n" ++
        "      i32.const -1\n" ++
        "      i32.xor\n" ++
        "      i32.and\n" ++
        "      local.tee $ptr\n" ++
        "      local.get $size\n" ++
        "      i32.add\n" ++
        "      global.set $__marshal_heap\n" ++
        "      local.get $ptr") != null);
}

test "marshal module wrapper declares bounded record two u32-list lower support" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var first_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer first_element.deinit();
    var first = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &first_element);
    defer first.deinit();
    var second_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer second_element.deinit();
    var second = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &second_element);
    defer second.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-two-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:two-u32-list-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 20,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "first", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "second", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
            .{ .layout = .{ .list = .{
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
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-two-u32-lists-lower/api@1.0.0",
        .canonical_import_name = "write",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $cabi_realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32 i32 i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-record-two-u32-lists-lower/api@1.0.0\" \"write\"") != null);

    var support = std.ArrayList(u8).empty;
    defer support.deinit(std.testing.allocator);
    try emit_sync_marshal_gc_support(std.testing.allocator, &support, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-two-u32-lists-lower/api@1.0.0",
        .canonical_import_name = "write",
    });
    try std.testing.expect(std.mem.indexOf(u8, support.items, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, support.items, "(func $cabi_realloc") != null);
}

test "marshal module wrapper declares bounded record text and two u32-list lower support" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var first_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer first_element.deinit();
    var first = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &first_element);
    defer first.deinit();
    var second_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer second_element.deinit();
    var second = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &second_element);
    defer second.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-text-two-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-text-two-u32-lists-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 28,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "first", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "second", .offset = 20, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
            .{ .layout = .{ .list = .{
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
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-mixed-text-two-u32-lists-lower/api@1.0.0",
        .canonical_import_name = "write",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32 i32 i32 i32 i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-record-mixed-text-two-u32-lists-lower/api@1.0.0\" \"write\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "block $__text_two_lists_cleanup") != null);
}

test "marshal module wrapper declares bounded record text byte/u32-list lower support" {
    var code = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer code.deinit();
    var label = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer label.deinit();
    var byte_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer byte_element.deinit();
    var bytes = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &byte_element);
    defer bytes.deinit();
    var value_element = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u32);
    defer value_element.deinit();
    var values = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &value_element);
    defer values.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.record(std.testing.allocator, &.{
        .{ .name = "code", .value = &code },
        .{ .name = "label", .value = &label },
        .{ .name = "bytes", .value = &bytes },
        .{ .name = "values", .value = &values },
    });
    defer value.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-mixed-text-byte-u32-lists-lower@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wasm-tools-1.255.0",
        .schema_hash = "sha256:mixed-text-byte-u32-lists-record-lower-v1",
    }, &value, .lower, .{
        .layout = .{ .record = .{
            .byte_size = 28,
            .alignment = 4,
            .fields = &.{
                .{ .name = "code", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "label", .offset = 4, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "bytes", .offset = 12, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "values", .offset = 20, .byte_size = 8, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .text = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .byte_list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 1,
                .element_stride = 1,
                .element_alignment = 1,
                .capacity = 4,
                .accepted_lengths = &.{ 0, 1, 2, 3, 4 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } } },
            .{ .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 2, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } }, .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }} },
        },
    });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-mixed-text-byte-u32-lists-lower/api@1.0.0",
        .canonical_import_name = "write",
        .emit_realloc_counters = true,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $cabi_realloc") != null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "array.get_s $do_u8"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, wat, "array.get $do_u32"));
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i32 i32 i32 i32 i32 i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-record-mixed-text-byte-u32-lists-lower/api@1.0.0\" \"write\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "block $__text_two_lists_cleanup") != null);

    var support = std.ArrayList(u8).empty;
    defer support.deinit(std.testing.allocator);
    try emit_sync_marshal_gc_support(std.testing.allocator, &support, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-mixed-text-byte-u32-lists-lower/api@1.0.0",
        .canonical_import_name = "write",
    });
    try std.testing.expect(std.mem.indexOf(u8, support.items, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, support.items, "(func $cabi_realloc") != null);
}

test "marshal module wrapper rejects GC references at the canonical boundary" {
    var value = @import("wit_abi_types.zig").AbiType.text(std.testing.allocator);
    defer value.deinit();
    var plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3333333333333333333333333333333333333333333333333333333333333333",
    }, &value, .lower, .{ .layout = .{ .text = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);
    plan.root.contains_gc_reference = true;

    try std.testing.expectError(error.GcReferenceCannotCrossCanonicalAbi, emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal/api@1.0.0",
        .canonical_import_name = "send",
    }));
}

test "WASI random list<u8> canonical import keeps the versioned WIT identity" {
    const canonical = try canonical_import_for_plan(std.testing.allocator, .{
        .package = "wasi:random@0.3.0-rc-2025-09-16",
        .world = "imports",
        .member = "random.get-random-bytes",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    });
    defer std.testing.allocator.free(canonical.module);

    try std.testing.expectEqualStrings("wasi:random/random@0.3.0-rc-2025-09-16", canonical.module);
    try std.testing.expectEqualStrings("get-random-bytes", canonical.name);
}

test "WASI random list<u8> lift passes a bounded u64 length to the canonical import" {
    var byte = @import("wit_abi_types.zig").AbiType.scalar(std.testing.allocator, .u8);
    defer byte.deinit();
    var value = try @import("wit_abi_types.zig").AbiType.list(std.testing.allocator, &byte);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "wasi:random@0.3.0-rc-2025-09-16",
        .world = "imports",
        .member = "random.get-random-bytes",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &value, .lift, .{ .layout = .{ .byte_list = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_byte_size = 1,
        .element_stride = 1,
        .element_alignment = 1,
        .capacity = 16,
        .accepted_lengths = &.{ 0, 1, 16 },
        .allocation = .cabi_realloc,
        .free = .cabi_realloc,
    } } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lift,
        .canonical_import_module = "wasi:random/random@0.3.0-rc-2025-09-16",
        .canonical_import_name = "get-random-bytes",
        .canonical_u64_arg = 16,
    });
    defer std.testing.allocator.free(wat);

    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lift (func (param i64 i32)))") != null);
    const arg = std.mem.indexOf(u8, wat, "i64.const 16") orelse return error.TestExpectedEqual;
    const result_area = std.mem.indexOf(u8, wat, "local.get $__result_area") orelse return error.TestExpectedEqual;
    try std.testing.expect(arg < result_area);
}

test "marshal module derives flat option signature from measured variant" {
    var payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer payload.deinit();
    var value = try wit_types.AbiType.option(std.testing.allocator, &payload);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-option@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    }, &value, .lower, .{ .layout = .{ .variant = .{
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
    } }, .children = &.{.{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const signature = plan.canonical_signature;
    try std.testing.expectEqual(@as(usize, 2), signature.parameters.len);
    try std.testing.expectEqual(@as(usize, 0), signature.results.len);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[0]);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[1]);
    try std.testing.expectEqual(@as(u32, 0), signature.discriminant.?.offset);
    try std.testing.expectEqual(@as(usize, 2), signature.cases.len);
    try std.testing.expectEqual(@as(?u32, 4), signature.cases[1].payload.?.offset);
    try std.testing.expectEqual(@as(usize, 1), signature.cases[1].payload.?.core_words.len);

    var out = std.ArrayList(u8).empty;
    defer out.deinit(std.testing.allocator);
    const memory_plan = marshal_ops.MemoryPlan{
        .direction = .lower,
        .copy_shape = .scalar,
        .element_stride = 0,
        .scalar_core_type = .i32,
        .operations = &.{},
    };
    try emit_canonical_import_type(std.testing.allocator, &out, .lower, &memory_plan, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-option/api@1.0.0",
        .canonical_import_name = "send",
    });
    try std.testing.expectEqualStrings("  (type $canonical_lower (func (param i32 i32)))\n", out.items);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "(ref") == null);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-option/api@1.0.0",
        .canonical_import_name = "send",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_variant (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $payload (ref null any))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_variant_i32") != null);
}

test "marshal module derives indirect variant signature with lift result area" {
    var payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer payload.deinit();
    var value = try wit_types.AbiType.option(std.testing.allocator, &payload);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-option-indirect@1.0.0",
        .world = "probe",
        .member = "api.receive",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb",
    }, &value, .lift, .{ .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc },
        .cases = &.{
            .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
            .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{
                .offset = 4,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } },
        },
    } }, .children = &.{.{ .layout = .{ .scalar = .{
        .offset = 0,
        .byte_size = 4,
        .alignment = 4,
        .core_type = .i32,
    } } }} });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const signature = plan.canonical_signature;
    try std.testing.expect(signature.indirect);
    try std.testing.expectEqual(@as(usize, 1), signature.parameters.len);
    try std.testing.expectEqual(@as(usize, 0), signature.results.len);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[0]);
    try std.testing.expect(signature.result_area != null);
    try std.testing.expectEqual(@as(u32, 8), signature.result_area.?.byte_size);

    var out = std.ArrayList(u8).empty;
    defer out.deinit(std.testing.allocator);
    const memory_plan = marshal_ops.MemoryPlan{
        .direction = .lift,
        .copy_shape = .scalar,
        .element_stride = 0,
        .scalar_core_type = .i32,
        .operations = &.{},
    };
    try emit_canonical_import_type(std.testing.allocator, &out, .lift, &memory_plan, &plan, .{
        .direction = .lift,
        .canonical_import_module = "demo:marshal-option-indirect/api@1.0.0",
        .canonical_import_name = "receive",
    });
    try std.testing.expectEqualStrings("  (type $canonical_lift (func (param i32)))\n", out.items);
    try std.testing.expect(std.mem.indexOf(u8, out.items, "(ref") == null);
}

test "marshal module derives flat result signature from both payload cases" {
    var ok = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer ok.deinit();
    var err_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer err_value.deinit();
    var value = try wit_types.AbiType.result(std.testing.allocator, &ok, &err_value);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-result@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:dddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddddd",
    }, &value, .lower, .{ .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 8,
        .alignment = 4,
        .cases = &.{
            .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
            .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        },
    } }, .children = &.{
        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
    } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    try std.testing.expectEqual(@as(usize, 2), plan.canonical_signature.parameters.len);
    try std.testing.expectEqual(@as(usize, 0), plan.canonical_signature.results.len);
    try std.testing.expectEqual(@as(usize, 2), plan.canonical_signature.cases.len);
    try std.testing.expectEqual(@as(usize, 1), plan.canonical_signature.cases[0].payload.?.core_words.len);
    try std.testing.expectEqual(@as(usize, 1), plan.canonical_signature.cases[1].payload.?.core_words.len);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-result/api@1.0.0",
        .canonical_import_name = "send",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_variant (struct") != null);
}

test "marshal module declares variant type for text result payload" {
    var ok = wit_types.AbiType.text(std.testing.allocator);
    defer ok.deinit();
    var err_value = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer err_value.deinit();
    var value = try wit_types.AbiType.result(std.testing.allocator, &ok, &err_value);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-result-text@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:eeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeeee",
    }, &value, .lower, .{ .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 12,
        .alignment = 4,
        .cases = &.{
            .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
            .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        },
    } }, .children = &.{
        .{ .layout = .{ .text = .{ .pointer_offset = 0, .length_offset = 4, .byte_size = 8, .alignment = 4, .allocation = .cabi_realloc, .free = .cabi_realloc } } },
        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
    } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-result-text/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_variant (struct") != null);
}

test "marshal module derives nested variant payload words from measured child" {
    var inner_payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_payload.deinit();
    var inner = try wit_types.AbiType.option(std.testing.allocator, &inner_payload);
    defer inner.deinit();
    var text = wit_types.AbiType.text(std.testing.allocator);
    defer text.deinit();
    var value = try wit_types.AbiType.result(std.testing.allocator, &inner, &text);
    defer value.deinit();
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-nested@1.0.0",
        .world = "probe",
        .member = "api.send",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:cccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccccc",
    }, &value, .lower, .{ .layout = .{ .variant = .{
        .tag_offset = 0,
        .payload_offset = 4,
        .byte_size = 16,
        .alignment = 4,
        .cases = &.{
            .{ .name = "ok", .tag = 0, .payload_required = true, .payload = .{
                .offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .core_type = .i32,
            } },
            .{ .name = "err", .tag = 1, .payload_required = true, .payload = .{
                .offset = 4,
                .byte_size = 8,
                .alignment = 4,
                .core_type = .i32,
            } },
        },
    } }, .children = &.{
        .{ .layout = .{ .variant = .{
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
        } }, .children = &.{.{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } }} },
        .{ .layout = .{ .text = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .byte_size = 8,
            .alignment = 4,
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } } },
    } });
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const signature = plan.canonical_signature;
    try std.testing.expectEqual(@as(usize, 3), signature.parameters.len);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[0]);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[1]);
    try std.testing.expectEqual(component_abi.CanonicalWord.i32, signature.parameters[2]);
    try std.testing.expectEqual(@as(usize, 2), signature.cases[0].payload.?.core_words.len);
    try std.testing.expectEqual(@as(u32, 4), signature.cases[0].payload.?.offset);
}

test "marshal module declares scalar tuple types and flat canonical signature" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var value = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer value.deinit();
    const measured = marshal.MeasuredNode{
        .layout = .{ .tuple = .{
            .byte_size = 16,
            .alignment = 8,
            .fields = &.{
                .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                .{ .offset = 8, .byte_size = 8, .alignment = 8 },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
        },
    };
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-tuple-module@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3434343434343434343434343434343434343434343434343434343434343434",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-tuple-module/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_tuple (struct (field $field0 i32) (field $field1 i64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"demo:marshal-tuple-module/api@1.0.0\" \"exchange\"") != null);
}

test "marshal module declares list variant GC types" {
    var payload = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer payload.deinit();
    var option = try wit_types.AbiType.option(std.testing.allocator, &payload);
    defer option.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &option);
    defer value.deinit();
    const measured = marshal.MeasuredNode{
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
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-option-module@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:abababababababababababababababababababababababababababababababab",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-list-option-module/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_variant (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_variant_array (array (mut (ref null $do_variant))))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $input (ref null $do_list_variant_array))") != null);
}

test "marshal module declares list option tuple payload GC types" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var tuple = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &first, &second });
    defer tuple.deinit();
    var option = try wit_types.AbiType.option(std.testing.allocator, &tuple);
    defer option.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &option);
    defer value.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 24,
            .element_stride = 24,
            .element_alignment = 8,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .variant = .{
                .tag_offset = 0,
                .payload_offset = 8,
                .byte_size = 24,
                .alignment = 8,
                .cases = &.{
                    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
                    .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{
                        .offset = 8,
                        .byte_size = 16,
                        .alignment = 8,
                        .core_type = .i64,
                    } },
                },
            } },
            .children = &.{.{
                .layout = .{ .tuple = .{
                    .byte_size = 16,
                    .alignment = 8,
                    .fields = &.{
                        .{ .offset = 0, .byte_size = 4, .alignment = 4 },
                        .{ .offset = 8, .byte_size = 8, .alignment = 8 },
                    },
                } },
                .children = &.{
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
                },
            }},
        }},
    };

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-option-tuple-module@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:cdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcdcd",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-list-option-tuple-module/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_variant_payload_0 (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $field0 i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $field1 i64)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_variant_array (array (mut (ref null $do_variant))))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $input (ref null $do_list_variant_array))") != null);
}

test "marshal module names nested list option tuple payload types uniquely" {
    var inner_first = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer inner_first.deinit();
    var inner_second = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer inner_second.deinit();
    var inner = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &inner_first, &inner_second });
    defer inner.deinit();
    var outer_tail = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer outer_tail.deinit();
    var tuple = try wit_types.AbiType.tuple(std.testing.allocator, &.{ &inner, &outer_tail });
    defer tuple.deinit();
    var option = try wit_types.AbiType.option(std.testing.allocator, &tuple);
    defer option.deinit();
    var value = try wit_types.AbiType.list(std.testing.allocator, &option);
    defer value.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .list = .{
            .pointer_offset = 0,
            .length_offset = 4,
            .element_byte_size = 32,
            .element_stride = 32,
            .element_alignment = 8,
            .ticket_offset = 0,
            .capacity = 2,
            .accepted_lengths = &.{ 0, 1, 2 },
            .allocation = .cabi_realloc,
            .free = .cabi_realloc,
        } },
        .children = &.{.{
            .layout = .{ .variant = .{
                .tag_offset = 0,
                .payload_offset = 8,
                .byte_size = 32,
                .alignment = 8,
                .cases = &.{
                    .{ .name = "none", .tag = 0, .payload_required = false, .payload = null },
                    .{ .name = "some", .tag = 1, .payload_required = true, .payload = .{
                        .offset = 8,
                        .byte_size = 24,
                        .alignment = 8,
                        .core_type = .i64,
                    } },
                },
            } },
            .children = &.{.{
                .layout = .{ .tuple = .{
                    .byte_size = 24,
                    .alignment = 8,
                    .fields = &.{
                        .{ .offset = 0, .byte_size = 16, .alignment = 8 },
                        .{ .offset = 16, .byte_size = 4, .alignment = 4 },
                    },
                } },
                .children = &.{
                    .{ .layout = .{ .tuple = .{
                        .byte_size = 16,
                        .alignment = 8,
                        .fields = &.{
                            .{ .offset = 0, .byte_size = 8, .alignment = 8 },
                            .{ .offset = 8, .byte_size = 4, .alignment = 4 },
                        },
                    } }, .children = &.{
                        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
                        .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                    } },
                    .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
                },
            }},
        }},
    };

    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-list-option-nested-tuple-module@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:dededededededededededededededededededededededededededededededede",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-list-option-nested-tuple-module/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_variant_payload_0 (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_variant_payload_0_0 (struct") != null);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, wat, "(type $do_list_variant_payload_0 (struct"));
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, wat, "(type $do_list_variant_payload_0_0 (struct"));
}

test "marshal module declares linear support for multiple field indirect assets" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var third = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer third.deinit();
    var value = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
        .{ .name = "third", .value = &third },
    });
    defer value.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .name = "first", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = .{ .core_words = &.{ .i32, .i64 }, .allocation = .cabi_realloc, .free = .cabi_realloc } },
                .{ .name = "second", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = .{ .core_words = &.{.i64}, .allocation = .cabi_realloc, .free = .cabi_realloc } },
                .{ .name = "third", .offset = 16, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-field-indirect-module@1.0.0",
        .world = "probe",
        .member = "api.write",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3434343434343434343434343434343434343434343434343434343434343434",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-field-indirect-module/api@1.0.0",
        .canonical_import_name = "write",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(memory (export \"memory\")") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lower (func (param i32 i64 i64 i32)))") != null);
}

test "marshal module declares canonical results for multiple field indirect lift assets" {
    var first = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer first.deinit();
    var second = wit_types.AbiType.scalar(std.testing.allocator, .i64);
    defer second.deinit();
    var third = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer third.deinit();
    var value = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "first", .value = &first },
        .{ .name = "second", .value = &second },
        .{ .name = "third", .value = &third },
    });
    defer value.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .name = "first", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc } },
                .{ .name = "second", .offset = 8, .byte_size = 8, .alignment = 8, .indirect = .{ .core_words = &.{.i32}, .allocation = .cabi_realloc, .free = .cabi_realloc } },
                .{ .name = "third", .offset = 16, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } },
            .{ .layout = .{ .scalar = .{ .offset = 16, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-field-indirect-lift-module@1.0.0",
        .world = "probe",
        .member = "api.read",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3737373737373737373737373737373737373737373737373737373737373737",
    }, &value, .lift, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lift,
        .canonical_import_module = "demo:marshal-record-field-indirect-lift-module/api@1.0.0",
        .canonical_import_name = "read",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $canonical_lift (func (result i32 i32 i32)))") != null);
}

test "marshal module declares the scalar type for a generic record list" {
    var before = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer before.deinit();
    var item = wit_types.AbiType.scalar(std.testing.allocator, .u64);
    defer item.deinit();
    var items = try wit_types.AbiType.list(std.testing.allocator, &item);
    defer items.deinit();
    var after = wit_types.AbiType.scalar(std.testing.allocator, .u32);
    defer after.deinit();
    var value = try wit_types.AbiType.record(std.testing.allocator, &.{
        .{ .name = "before", .value = &before },
        .{ .name = "items", .value = &items },
        .{ .name = "after", .value = &after },
    });
    defer value.deinit();

    const measured = marshal.MeasuredNode{
        .layout = .{ .record = .{
            .byte_size = 24,
            .alignment = 8,
            .fields = &.{
                .{ .name = "before", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null },
                .{ .name = "items", .offset = 8, .byte_size = 8, .alignment = 4, .indirect = null },
                .{ .name = "after", .offset = 16, .byte_size = 4, .alignment = 4, .indirect = null },
            },
        } },
        .children = &.{
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
            .{
                .layout = .{ .list = .{
                    .pointer_offset = 0,
                    .length_offset = 4,
                    .element_byte_size = 8,
                    .element_stride = 8,
                    .element_alignment = 8,
                    .ticket_offset = 0,
                    .capacity = 2,
                    .accepted_lengths = &.{ 0, 1, 2 },
                    .allocation = .cabi_realloc,
                    .free = .cabi_realloc,
                } },
                .children = &.{.{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 8, .alignment = 8, .core_type = .i64 } } }},
            },
            .{ .layout = .{ .scalar = .{ .offset = 0, .byte_size = 4, .alignment = 4, .core_type = .i32 } } },
        },
    };
    const plan = try marshal.build_sync_value_plan_with_layout(std.testing.allocator, .{
        .package = "demo:marshal-record-generic-u64-list@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3838383838383838383838383838383838383838383838383838383838383838",
    }, &value, .lower, measured);
    defer marshal.deinit_sync_value_plan(std.testing.allocator, plan);

    const wat = try emit_sync_marshal_module(std.testing.allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-record-generic-u64-list/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u64 (array (mut i64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $field1 (ref null $do_u64))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i64.store") != null);
}

test "marshal module discovers scalar list types through nested aggregate nodes" {
    const scalar = marshal.MarshalNode{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .scalar_kind = .u32,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .children = &.{},
    };
    var scalar_list_children = [_]marshal.MarshalNode{scalar};
    const scalar_list = marshal.MarshalNode{
        .kind = .list,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &scalar_list_children,
    };
    var nested_record_children = [_]marshal.MarshalNode{scalar_list};
    const nested_record = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &nested_record_children,
    };
    var aggregate_list_children = [_]marshal.MarshalNode{nested_record};
    const aggregate_list = marshal.MarshalNode{
        .kind = .list,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &aggregate_list_children,
    };
    var root_children = [_]marshal.MarshalNode{ scalar_list, aggregate_list };
    const root = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 16,
        .provisional_alignment = 4,
        .children = &root_children,
    };
    var out = std.ArrayList(u8).empty;
    defer out.deinit(std.testing.allocator);

    try emit_record_scalar_array_types(std.testing.allocator, &out, &root);

    try std.testing.expectEqual(
        @as(usize, 1),
        std.mem.count(u8, out.items, "(type $do_u32 (array (mut i32)))"),
    );
}

test "marshal module emits nested record types before their parent" {
    const allocator = std.testing.allocator;
    const scalar = marshal.MarshalNode{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .scalar_kind = .u32,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .measured = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        },
        .children = &.{},
    };
    const nested_name = try allocator.dupe(u8, "child");
    defer allocator.free(nested_name);
    var nested_fields = [_]marshal.MarshalNode{scalar};
    const nested_record = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .record_type_name = nested_name,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .children = &nested_fields,
    };
    var root_fields = [_]marshal.MarshalNode{nested_record};
    const root = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &root_fields,
    };
    var out = std.ArrayList(u8).empty;
    defer out.deinit(allocator);

    try emit_record_type_recursive(allocator, &out, &root, true);

    const child_type = std.mem.indexOf(u8, out.items, "(type $do_child (struct") orelse return error.MissingChildRecordType;
    const root_type = std.mem.indexOf(u8, out.items, "(type $do_record (struct") orelse return error.MissingRootRecordType;
    try std.testing.expect(child_type < root_type);
}

test "marshal module emits record-root aggregate types in postorder" {
    const allocator = std.testing.allocator;
    const scalar = marshal.MarshalNode{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .scalar_kind = .u32,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .measured = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        },
        .children = &.{},
    };
    const nested_name = try allocator.dupe(u8, "inner");
    defer allocator.free(nested_name);
    var nested_fields = [_]marshal.MarshalNode{scalar};
    const nested_record = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .record_type_name = nested_name,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .children = &nested_fields,
    };
    var tuple_fields = [_]marshal.MarshalNode{nested_record};
    const tuple = marshal.MarshalNode{
        .kind = .tuple,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &tuple_fields,
    };
    var root_fields = [_]marshal.MarshalNode{tuple};
    const root = marshal.MarshalNode{
        .kind = .record,
        .canonical_shape = .aggregate,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &root_fields,
    };
    var out = std.ArrayList(u8).empty;
    defer out.deinit(allocator);

    try emit_record_aggregate_types(allocator, &out, &root);

    const nested_type = std.mem.indexOf(u8, out.items, "(type $do_inner (struct") orelse return error.MissingNestedRecordType;
    const tuple_type = std.mem.indexOf(u8, out.items, "(type $do_record_0 (struct") orelse return error.MissingNestedTupleType;
    const root_type = std.mem.indexOf(u8, out.items, "(type $do_record (struct") orelse return error.MissingRootRecordType;
    try std.testing.expect(nested_type < tuple_type);
    try std.testing.expect(tuple_type < root_type);
}

test "marshal module emits path-named types for a root list of scalar lists" {
    const allocator = std.testing.allocator;
    var scalar = wit_types.AbiType.scalar(allocator, .u32);
    defer scalar.deinit();
    var inner = try wit_types.AbiType.list(allocator, &scalar);
    defer inner.deinit();
    var source = try wit_types.AbiType.list(allocator, &inner);
    defer source.deinit();

    const plan = try marshal.build_sync_value_plan_with_layout(allocator, .{
        .package = "demo:marshal-root-list-list@1.0.0",
        .world = "probe",
        .member = "api.exchange",
        .revision = "wit-resolver-v1",
        .schema_hash = "sha256:3232323232323232323232323232323232323232323232323232323232323232",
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
        .children = &.{.{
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
            .children = &.{.{ .layout = .{ .scalar = .{
                .offset = 0,
                .byte_size = 4,
                .alignment = 4,
                .core_type = .i32,
            } } }},
        }},
    });
    defer marshal.deinit_sync_value_plan(allocator, plan);

    const module = try emit_sync_marshal_module(allocator, &plan, .{
        .direction = .lower,
        .canonical_import_module = "demo:marshal-root-list-list/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer allocator.free(module);
    try std.testing.expect(std.mem.indexOf(u8, module, "(type $do_u32 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, module, "(type $do_list_list_array (array (mut (ref null $do_u32))))") != null);
}

test "marshal module declares a text map key array" {
    const allocator = std.testing.allocator;
    const key = marshal.MarshalNode{
        .kind = .text,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &.{},
    };
    const value = marshal.MarshalNode{
        .kind = .scalar,
        .canonical_shape = .scalar,
        .scalar_kind = .u32,
        .provisional_offset = 0,
        .provisional_size = 4,
        .provisional_alignment = 4,
        .children = &.{},
    };
    var children = [_]marshal.MarshalNode{ key, value };
    const map = marshal.MarshalNode{
        .kind = .map,
        .canonical_shape = .ptr_len,
        .provisional_offset = 0,
        .provisional_size = 8,
        .provisional_alignment = 4,
        .children = &children,
    };
    var out = std.ArrayList(u8).empty;
    defer out.deinit(allocator);
    var path = std.ArrayList(usize).empty;
    defer path.deinit(allocator);

    try emit_list_aggregate_map_type(allocator, &out, &map, &path, "do_text_key");

    try std.testing.expect(std.mem.indexOf(u8, out.items, "(type $do_text_key_element_map_keys (array (mut (ref null $do_text))))") != null);
}

test "marshal module emits padded map-pair indirect lower and lift modules" {
    const allocator = std.testing.allocator;
    for ([_]marshal.Direction{ .lower, .lift }) |direction| {
        const plan = try marshal_ops.IndirectAggregateTestSupport.build_padded_map_value_plan(allocator, direction);
        defer marshal.deinit_sync_value_plan(allocator, plan);

        const module = try emit_sync_marshal_module(allocator, &plan, .{
            .direction = direction,
            .realloc_name = "padded_map_indirect_realloc",
            .canonical_import_module = "demo:marshal-map-indirect-value/api@1.0.0",
            .canonical_import_name = "exchange",
        });
        defer allocator.free(module);

        try std.testing.expect(std.mem.indexOf(u8, module, "call $padded_map_indirect_realloc") != null);
        try std.testing.expect(std.mem.indexOf(u8, module, "i32.const 24") != null);
        if (direction == .lower) {
            try std.testing.expect(std.mem.indexOf(u8, module, "i64.store") != null);
        } else {
            try std.testing.expect(std.mem.indexOf(u8, module, "i64.load") != null);
        }

        const module_name = if (direction == .lower)
            "do-map-indirect-value-lower.wat"
        else
            "do-map-indirect-value-lift.wat";
        var temp_dir = try std.Io.Dir.openDirAbsolute(std.testing.io, "/tmp", .{});
        defer temp_dir.close(std.testing.io);
        try temp_dir.writeFile(std.testing.io, .{ .sub_path = module_name, .data = module });
    }
}

test "marshal module lifts an indirect map value from a root result area" {
    const allocator = std.testing.allocator;
    const plan = try marshal_ops.IndirectAggregateTestSupport.build_result_area_map_indirect_value_plan(
        allocator,
        .lift,
    );
    defer marshal.deinit_sync_value_plan(allocator, plan);

    const module = try emit_sync_marshal_module(allocator, &plan, .{
        .direction = .lift,
        .realloc_name = "result_area_map_indirect_realloc",
        .canonical_import_module = "demo:marshal-result-area-map-indirect-value/api@1.0.0",
        .canonical_import_name = "exchange",
    });
    defer allocator.free(module);

    try std.testing.expect(std.mem.indexOf(u8, module, "i64.load") != null);
    try std.testing.expect(std.mem.indexOf(u8, module, "i32.const 24") != null);
    try std.testing.expect(std.mem.indexOf(u8, module, "i32.const 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, module, "call $result_area_map_indirect_realloc") != null);

    var temp_dir = try std.Io.Dir.openDirAbsolute(std.testing.io, "/tmp", .{});
    defer temp_dir.close(std.testing.io);
    try temp_dir.writeFile(std.testing.io, .{
        .sub_path = "do-root-result-area-map-indirect-module-lift.wat",
        .data = module,
    });
}

test "marshal module emits lower and lift modules for sibling indirect map pair fields" {
    const allocator = std.testing.allocator;
    for ([_]marshal.Direction{ .lower, .lift }) |direction| {
        const plan = try marshal_ops.IndirectAggregateTestSupport.build_padded_map_sibling_indirect_plan(
            allocator,
            direction,
        );
        defer marshal.deinit_sync_value_plan(allocator, plan);

        const module = try emit_sync_marshal_module(allocator, &plan, .{
            .direction = direction,
            .realloc_name = "sibling_map_indirect_realloc",
            .canonical_import_module = "demo:marshal-map-indirect-value/api@1.0.0",
            .canonical_import_name = "exchange",
        });
        defer allocator.free(module);

        try std.testing.expect(std.mem.indexOf(u8, module, "call $sibling_map_indirect_realloc") != null);
        try std.testing.expect(std.mem.indexOf(u8, module, "i32.const 24") != null);
        try std.testing.expect(std.mem.indexOf(u8, module, "i32.const 8") != null);
        if (direction == .lower) {
            try std.testing.expect(std.mem.indexOf(u8, module, "i32.store") != null);
            try std.testing.expect(std.mem.indexOf(u8, module, "i64.store") != null);
        } else {
            try std.testing.expect(std.mem.indexOf(u8, module, "i32.load") != null);
            try std.testing.expect(std.mem.indexOf(u8, module, "i64.load") != null);
        }

        var temp_dir = try std.Io.Dir.openDirAbsolute(std.testing.io, "/tmp", .{});
        defer temp_dir.close(std.testing.io);
        const module_name = if (direction == .lower)
            "do-map-sibling-indirect-module-lower.wat"
        else
            "do-map-sibling-indirect-module-lift.wat";
        try temp_dir.writeFile(std.testing.io, .{ .sub_path = module_name, .data = module });
    }
}
