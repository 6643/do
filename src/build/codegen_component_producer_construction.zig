const std = @import("std");
const lexer = @import("lexer.zig");
const manifest = @import("p3_async_manifest.zig");
const producer_plan = @import("codegen_component_producer_plan.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const abi_types = @import("wit_abi_types.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const codegen_constants = @import("codegen_constants.zig");

pub const ConstructionError = error{InvalidOutputConstruction};
const ValidationError = ConstructionError || std.mem.Allocator.Error;

pub fn validate(plan: *const producer_plan.ProducerPlan) ValidationError!void {
    const construction = plan.output_construction orelse return error.InvalidOutputConstruction;
    producer_contract.validate_contract(plan.contract) catch return error.InvalidOutputConstruction;
    const payload = switch (plan.contract.payload) {
        .measured => |measured| measured,
        else => return error.InvalidOutputConstruction,
    };

    var scratch = std.heap.ArenaAllocator.init(plan.owner_allocator);
    defer scratch.deinit();
    const allocator = scratch.allocator();
    var state = ValidationState{
        .allocator = allocator,
        .plan = plan,
    };
    var path: [64][]const u8 = undefined;
    switch (construction) {
        .stream_sequence => |sequence| {
            const batch_policy = switch (plan.contract.input) {
                .batch => |policy| policy,
                else => return error.InvalidOutputConstruction,
            };
            if (sequence.writes.len != batch_policy.lengths.len) return error.InvalidOutputConstruction;
            for (sequence.writes, 0..) |write, batch_index| {
                const list = switch (write.*) {
                    .list => |value| value,
                    else => return error.InvalidOutputConstruction,
                };
                const list_length = try validate_list_length(
                    plan,
                    plan.contract.input,
                    list.length,
                    (find_list_allocation(plan.contract, &.{}) orelse return error.InvalidOutputConstruction).max_items,
                    plan.entry_parameters,
                );
                if (list_length != batch_policy.lengths[batch_index]) return error.InvalidOutputConstruction;
                try validate_node(
                    &state,
                    write.*,
                    payload.source_type,
                    payload.measured,
                    path[0..0],
                    null,
                    true,
                    0,
                );
            }
        },
        else => {
            if (plan.contract.input == .batch) return error.InvalidOutputConstruction;
            try validate_node(
                &state,
                construction,
                payload.source_type,
                payload.measured,
                path[0..0],
                null,
                true,
                0,
            );
        },
    }
    try validate_source_invocation(&state);
}

pub fn emit_wat(allocator: std.mem.Allocator, plan: *const producer_plan.ProducerPlan) anyerror![]u8 {
    try validate(plan);
    const construction = plan.output_construction orelse return error.InvalidOutputConstruction;
    const payload = switch (plan.contract.payload) {
        .measured => |measured| measured,
        else => return error.InvalidOutputConstruction,
    };
    const list_count = try count_list_nodes(construction, 0);
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const temporary_allocator = scratch.allocator();

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    const out = &writer.writer;
    try out.writeAll("  (func $construct-payload (param $payload i32) (param $batch i32)");
    for (plan.entry_parameters, 0..) |parameter, index| {
        try out.print(" (param $input-{d} {s})", .{ index, parameter.core_type });
    }
    try out.writeAll(" (param $frame i32) (result i32)\n");
    if (plan.source_binding) |source| {
        if (source.core_results.len == 1) {
            try out.print("    (local $output-source-result {s})\n", .{source.core_results[0]});
        }
    }
    try out.writeAll("    (local $tracked-resource-value i32)\n");
    for (0..list_count) |index| {
        try out.print("    (local $output-list-ptr-{d} i32)\n", .{index});
        try out.print("    (local $output-list-length-{d} i32)\n", .{index});
        try out.print("    (local $output-index-{d} i32)\n", .{index});
    }
    for (payload.list_allocations, 0..) |_, index| {
        try out.print("    (local $tracked-list-ptr-{d} i32)\n", .{index});
        try out.print("    (local $tracked-list-length-{d} i32)\n", .{index});
        try out.print("    (local $tracked-list-index-{d} i32)\n", .{index});
        try out.print("    (local $tracked-list-element-{d} i32)\n", .{index});
    }
    switch (construction) {
        .stream_sequence => |sequence| {
            var list_id: usize = 0;
            for (sequence.writes, 0..) |write, batch_index| {
                try out.print("    (local.get $batch)\n    (i32.const {d})\n    i32.eq\n    if\n", .{batch_index});
                try emit_one_payload_construction(
                    temporary_allocator,
                    plan,
                    write.*,
                    payload.source_type,
                    payload.measured,
                    payload.value_plan.nodes[0].byte_size,
                    list_id,
                    out,
                );
                list_id += try count_list_nodes(write.*, 0);
                try out.writeAll("      (i32.const 0)\n      return\n    end\n");
            }
            try out.writeAll("    (i32.const -1))\n");
        },
        else => {
            try out.writeAll("    (local.get $batch)\n    i32.eqz\n    if\n");
            try emit_one_payload_construction(
                temporary_allocator,
                plan,
                construction,
                payload.source_type,
                payload.measured,
                payload.value_plan.nodes[0].byte_size,
                0,
                out,
            );
            try out.writeAll("      (i32.const 0)\n      return\n    end\n    (i32.const -1))\n");
        },
    }
    return writer.toOwnedSlice();
}

fn emit_one_payload_construction(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    construction: manifest.ProducerOutputNode,
    source_type: *const abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    payload_size: u32,
    first_list_id: usize,
    out: *std.Io.Writer,
) anyerror!void {
    const tracker_offset = try tracker_data_offset(plan);
    try out.print(
        "      (local.get $frame)\n      (i32.const {d})\n      i32.add\n      (local.get $frame)\n      (i32.const {d})\n      i32.add\n      i32.store\n      (local.get $frame)\n      (i32.const {d})\n      i32.add\n      (i32.const 0)\n      i32.store\n",
        .{
            codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_POINTER_OFFSET,
            tracker_offset,
            codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
        },
    );
    try out.writeAll("      call $host-result-allocation-begin\n");
    try out.print(
        "      (local.get $payload)\n      (i32.const 0)\n      (i32.const {d})\n      memory.fill\n",
        .{payload_size},
    );
    var emitter = ConstructionWatEmitter{
        .allocator = allocator,
        .plan = plan,
        .out = out,
        .next_list_id = first_list_id,
    };
    try emitter.emit_preallocation(construction, source_type, measured, &.{}, .{}, 0);
    emitter.next_list_id = first_list_id;
    try emitter.emit_values(construction, source_type, measured, &.{}, .{}, null, 0);
    try out.print(
        "      call $host-result-allocation-commit\n      (local.get $frame)\n      (i32.const {d})\n      i32.add\n      (i32.const 0)\n      i32.store\n      (local.get $frame)\n      (i32.const {d})\n      i32.add\n      (i32.const 0)\n      i32.store\n",
        .{
            codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_POINTER_OFFSET,
            codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
        },
    );
}

pub fn tracker_data_offset(plan: *const producer_plan.ProducerPlan) ConstructionError!u32 {
    if (plan.contract.ownership.leaves.len == 0) return 64;
    const payload = switch (plan.contract.payload) {
        .measured => |measured| measured,
        else => return error.InvalidOutputConstruction,
    };
    if (payload.value_plan.nodes.len == 0) return error.InvalidOutputConstruction;
    const write_count: usize = switch (plan.output_construction orelse return error.InvalidOutputConstruction) {
        .stream_sequence => |sequence| sequence.writes.len,
        else => 1,
    };
    if (write_count == 0 or write_count > 3) return error.InvalidOutputConstruction;
    const payload_slots = std.math.mul(u32, payload.value_plan.nodes[0].byte_size, @intCast(write_count)) catch
        return error.InvalidOutputConstruction;
    const end = std.math.add(u32, 64, payload_slots) catch return error.InvalidOutputConstruction;
    const rounded = std.math.add(u32, end, 3) catch return error.InvalidOutputConstruction;
    return rounded & ~@as(u32, 3);
}

const OutputAddress = struct {
    list_id: ?usize = null,
    tracked_base_local: ?usize = null,
    element_stride: u32 = 0,
    offset: u32 = 0,

    fn add(self: OutputAddress, offset: u32) !OutputAddress {
        return .{
            .list_id = self.list_id,
            .tracked_base_local = self.tracked_base_local,
            .element_stride = self.element_stride,
            .offset = try std.math.add(u32, self.offset, offset),
        };
    }

    fn list_element(list_id: usize, element_stride: u32) OutputAddress {
        return .{ .list_id = list_id, .element_stride = element_stride };
    }

    fn tracked_element(list_id: usize) OutputAddress {
        return .{ .tracked_base_local = list_id };
    }
};

const ConstructionWatEmitter = struct {
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    out: *std.Io.Writer,
    next_list_id: usize = 0,
    next_tracked_list_id: usize = 0,

    fn emit_preallocation(
        self: *ConstructionWatEmitter,
        output: manifest.ProducerOutputNode,
        abi: *const abi_types.AbiType,
        measured: marshal_types.MeasuredNode,
        path: []const []const u8,
        address: OutputAddress,
        depth: usize,
    ) anyerror!void {
        if (depth > 64) return error.InvalidOutputConstruction;
        switch (output) {
            .source_call, .scalar => {},
            .stream_sequence => return error.InvalidOutputConstruction,
            .record => |fields| {
                if (abi.shape != .record or measured.layout != .record) return error.InvalidOutputConstruction;
                for (fields) |field| {
                    const abi_index = record_abi_index(abi, field.name) orelse return error.InvalidOutputConstruction;
                    const abi_field = abi.record_field_at(abi_index) orelse return error.InvalidOutputConstruction;
                    const measured_index = record_field_index(measured.layout.record.fields, field.name) orelse
                        return error.InvalidOutputConstruction;
                    const child_path = try append_path(self.allocator, path, field.name);
                    try self.emit_preallocation(
                        field.value.*,
                        abi_field.value,
                        measured.children[measured_index],
                        child_path,
                        try address.add(measured.layout.record.fields[measured_index].offset),
                        depth + 1,
                    );
                }
            },
            .tuple => |elements| {
                if (abi.shape != .tuple or measured.layout != .tuple or elements.len != measured.children.len) {
                    return error.InvalidOutputConstruction;
                }
                for (elements, 0..) |element, index| {
                    const child_type = abi.tuple_element_at(index) orelse return error.InvalidOutputConstruction;
                    const child_name = try std.fmt.allocPrint(self.allocator, "{d}", .{index});
                    const child_path = try append_path(self.allocator, path, child_name);
                    try self.emit_preallocation(
                        element.*,
                        child_type,
                        measured.children[index],
                        child_path,
                        try address.add(measured.layout.tuple.fields[index].offset),
                        depth + 1,
                    );
                }
            },
            .variant => |variant| {
                if (measured.layout != .variant) return error.InvalidOutputConstruction;
                const source_case = find_abi_variant_case(abi, variant.case_name) orelse return error.InvalidOutputConstruction;
                const case_index = measured_variant_case_index(measured.layout.variant.cases, source_case.name, source_case.tag) orelse
                    return error.InvalidOutputConstruction;
                if (source_case.payload) |payload_type| {
                    const payload_ordinal = payload_ordinal_before(measured.layout.variant.cases, case_index);
                    const payload = measured.layout.variant.cases[case_index].payload orelse return error.InvalidOutputConstruction;
                    const case_path = try append_path(self.allocator, path, variant.case_name);
                    try self.emit_preallocation(
                        variant.payload.?.*,
                        payload_type,
                        measured.children[payload_ordinal],
                        case_path,
                        try address.add(payload.offset),
                        depth + 1,
                    );
                }
            },
            .list => |list| {
                if (abi.shape != .list or measured.layout != .list or measured.children.len != 1) {
                    return error.InvalidOutputConstruction;
                }
                const list_id = self.next_list_id;
                self.next_list_id += 1;
                const allocation = find_list_allocation(self.plan.contract, path) orelse return error.InvalidOutputConstruction;
                const maximum = try validate_list_length(
                    self.plan,
                    self.plan.contract.input,
                    list.length,
                    allocation.max_items,
                    self.plan.entry_parameters,
                );
                try self.emit_list_length(list.length, list_id);
                try self.out.print(
                    "    (local.get $output-list-length-{d})\n    (i32.const {d})\n    i32.gt_u\n    if\n      call $host-result-allocation-rollback\n      (local.get $payload)\n      (i32.const 0)\n      (i32.const {d})\n      memory.fill\n      (i32.const -1)\n      return\n    end\n",
                    .{ list_id, maximum, try root_payload_size(self.plan) },
                );
                try self.out.print(
                    "    (local.get $output-list-length-{d})\n    i32.eqz\n    if\n      (i32.const 0)\n      local.set $output-list-ptr-{d}\n    else\n      (i32.const 0)\n      (i32.const 0)\n      (i32.const {d})\n      (local.get $output-list-length-{d})\n      (i32.const {d})\n      i32.mul\n      call $cabi-realloc\n      local.tee $output-list-ptr-{d}\n      i32.eqz\n      if\n        call $host-result-allocation-rollback\n        (local.get $payload)\n        (i32.const 0)\n        (i32.const {d})\n        memory.fill\n        (i32.const -1)\n        return\n      end\n    end\n",
                    .{ list_id, list_id, allocation.element_alignment, list_id, allocation.element_stride, list_id, try root_payload_size(self.plan) },
                );
                try self.emit_address(address);
                try self.out.print("    (local.get $output-list-ptr-{d})\n    i32.store offset={d}\n", .{
                    list_id,
                    measured.layout.list.pointer_offset,
                });
                try self.emit_address(address);
                try self.out.print("    (local.get $output-list-length-{d})\n    i32.store offset={d}\n", .{
                    list_id,
                    measured.layout.list.length_offset,
                });

                try self.emit_loop_start("preallocate", list_id);
                const child_path = try append_path(self.allocator, path, "element");
                const element_type = abi.list_element() orelse return error.InvalidOutputConstruction;
                try self.emit_preallocation(
                    list.element.*,
                    element_type,
                    measured.children[0],
                    child_path,
                    .list_element(list_id, allocation.element_stride),
                    depth + 1,
                );
                try self.emit_loop_end("preallocate", list_id);
            },
        }
    }

    fn emit_values(
        self: *ConstructionWatEmitter,
        output: manifest.ProducerOutputNode,
        abi: *const abi_types.AbiType,
        measured: marshal_types.MeasuredNode,
        path: []const []const u8,
        address: OutputAddress,
        current_index: ?usize,
        depth: usize,
    ) anyerror!void {
        if (depth > 64) return error.InvalidOutputConstruction;
        switch (output) {
            .source_call => |call| try self.emit_source_call(call, abi, measured, address, current_index),
            .stream_sequence => return error.InvalidOutputConstruction,
            .scalar => |expression| try self.emit_scalar(expression, abi, measured, address, current_index),
            .record => |fields| {
                if (abi.shape != .record or measured.layout != .record) return error.InvalidOutputConstruction;
                for (fields) |field| {
                    const abi_index = record_abi_index(abi, field.name) orelse return error.InvalidOutputConstruction;
                    const abi_field = abi.record_field_at(abi_index) orelse return error.InvalidOutputConstruction;
                    const measured_index = record_field_index(measured.layout.record.fields, field.name) orelse
                        return error.InvalidOutputConstruction;
                    const child_path = try append_path(self.allocator, path, field.name);
                    try self.emit_values(
                        field.value.*,
                        abi_field.value,
                        measured.children[measured_index],
                        child_path,
                        try address.add(measured.layout.record.fields[measured_index].offset),
                        current_index,
                        depth + 1,
                    );
                }
            },
            .tuple => |elements| {
                if (abi.shape != .tuple or measured.layout != .tuple or elements.len != measured.children.len) {
                    return error.InvalidOutputConstruction;
                }
                for (elements, 0..) |element, index| {
                    const child_type = abi.tuple_element_at(index) orelse return error.InvalidOutputConstruction;
                    const child_name = try std.fmt.allocPrint(self.allocator, "{d}", .{index});
                    const child_path = try append_path(self.allocator, path, child_name);
                    try self.emit_values(
                        element.*,
                        child_type,
                        measured.children[index],
                        child_path,
                        try address.add(measured.layout.tuple.fields[index].offset),
                        current_index,
                        depth + 1,
                    );
                }
            },
            .variant => |variant| {
                if (measured.layout != .variant) return error.InvalidOutputConstruction;
                const source_case = find_abi_variant_case(abi, variant.case_name) orelse return error.InvalidOutputConstruction;
                const case_index = measured_variant_case_index(measured.layout.variant.cases, source_case.name, source_case.tag) orelse
                    return error.InvalidOutputConstruction;
                try self.emit_address(address);
                try self.out.print("    (i32.const {d})\n    i32.store offset={d}\n", .{
                    source_case.tag,
                    measured.layout.variant.tag_offset,
                });
                if (source_case.payload) |payload_type| {
                    const payload_ordinal = payload_ordinal_before(measured.layout.variant.cases, case_index);
                    const payload = measured.layout.variant.cases[case_index].payload orelse return error.InvalidOutputConstruction;
                    const case_path = try append_path(self.allocator, path, variant.case_name);
                    try self.emit_values(
                        variant.payload.?.*,
                        payload_type,
                        measured.children[payload_ordinal],
                        case_path,
                        try address.add(payload.offset),
                        current_index,
                        depth + 1,
                    );
                }
            },
            .list => |list| {
                if (abi.shape != .list or measured.layout != .list or measured.children.len != 1) {
                    return error.InvalidOutputConstruction;
                }
                const list_id = self.next_list_id;
                self.next_list_id += 1;
                const allocation = find_list_allocation(self.plan.contract, path) orelse return error.InvalidOutputConstruction;
                try self.emit_address(address);
                try self.out.print("    i32.load offset={d}\n    local.set $output-list-ptr-{d}\n", .{
                    measured.layout.list.pointer_offset,
                    list_id,
                });
                try self.emit_address(address);
                try self.out.print("    i32.load offset={d}\n    local.set $output-list-length-{d}\n", .{
                    measured.layout.list.length_offset,
                    list_id,
                });
                try self.emit_loop_start("construct", list_id);
                const element_type = abi.list_element() orelse return error.InvalidOutputConstruction;
                const child_path = try append_path(self.allocator, path, "element");
                try self.emit_values(
                    list.element.*,
                    element_type,
                    measured.children[0],
                    child_path,
                    .list_element(list_id, allocation.element_stride),
                    list_id,
                    depth + 1,
                );
                try self.emit_loop_end("construct", list_id);
            },
        }
    }

    fn emit_source_call(
        self: *ConstructionWatEmitter,
        call: manifest.ProducerOutputSourceCall,
        abi: *const abi_types.AbiType,
        measured: marshal_types.MeasuredNode,
        address: OutputAddress,
        current_index: ?usize,
    ) anyerror!void {
        const source = self.plan.source_binding orelse return error.InvalidOutputConstruction;
        for (call.arguments) |argument| try self.emit_expression(argument, current_index, 0);
        if (source.core_results.len == 0) try self.emit_address(address);
        try self.out.writeAll("    call $producer-source\n");
        if (source.core_results.len != 0) {
            if (source.core_results.len != 1 or measured.layout != .scalar) return error.InvalidOutputConstruction;
            if (abi.shape != .resource and abi.shape != .scalar) return error.InvalidOutputConstruction;
            const scalar = measured.layout.scalar;
            if (!std.mem.eql(u8, source.core_results[0], @tagName(scalar.core_type))) return error.InvalidOutputConstruction;
            try self.out.writeAll("    local.set $output-source-result\n");
            try self.emit_address(address);
            try self.out.writeAll("    (local.get $output-source-result)\n");
            try self.out.print("    {s}\n", .{store_instruction(scalar.core_type, scalar.byte_size) orelse return error.InvalidOutputConstruction});
        }
        if (try contains_owned_resource(abi, 0)) {
            if (abi.shape == .resource) {
                if (source.core_results.len == 1) {
                    try self.emit_track_resource_result(abi, "(local.get $output-source-result)");
                } else {
                    try self.emit_address(address);
                    try self.out.writeAll("    i32.load\n    local.set $tracked-resource-value\n");
                    try self.emit_track_resource_result(abi, "(local.get $tracked-resource-value)");
                }
            } else {
                try self.emit_track_resource_subtree(abi, measured, address, 0);
            }
        }
    }

    fn contains_owned_resource(abi: *const abi_types.AbiType, depth: usize) anyerror!bool {
        if (depth > 64) return error.InvalidOutputConstruction;
        return switch (abi.shape) {
            .resource => |resource| resource.mode == .own,
            .record => blk: {
                for (0..abi.record_field_count().?) |index| {
                    const field = abi.record_field_at(index) orelse return error.InvalidOutputConstruction;
                    if (try contains_owned_resource(field.value, depth + 1)) break :blk true;
                }
                break :blk false;
            },
            .tuple => blk: {
                for (0..abi.tuple_element_count().?) |index| {
                    const element = abi.tuple_element_at(index) orelse return error.InvalidOutputConstruction;
                    if (try contains_owned_resource(element, depth + 1)) break :blk true;
                }
                break :blk false;
            },
            .option => |payload| try contains_owned_resource(payload, depth + 1),
            .result => |result| (if (result.ok) |ok| try contains_owned_resource(ok, depth + 1) else false) or
                (if (result.err) |err| try contains_owned_resource(err, depth + 1) else false),
            .variant => blk: {
                for (0..abi.variant_case_count().?) |index| {
                    const case = abi.variant_case_at(index) orelse return error.InvalidOutputConstruction;
                    if (if (case.payload) |payload| try contains_owned_resource(payload, depth + 1) else false) break :blk true;
                }
                break :blk false;
            },
            .list => |element| try contains_owned_resource(element, depth + 1),
            .map => |map| (try contains_owned_resource(map.key, depth + 1)) or
                (try contains_owned_resource(map.value, depth + 1)),
            else => false,
        };
    }

    fn emit_track_resource_result(
        self: *ConstructionWatEmitter,
        abi: *const abi_types.AbiType,
        value: []const u8,
    ) anyerror!void {
        const resource_name = abi.resource_name() orelse return error.InvalidOutputConstruction;
        const resource_index = try resource_drop_index(self.plan, resource_name);
        try self.out.print(
            "    (local.get $frame)\n    i32.load offset={d}\n    (local.get $frame)\n    i32.load offset={d}\n    (i32.const 8)\n    i32.mul\n    i32.add\n    (i32.const {d})\n    i32.store\n",
            .{
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_POINTER_OFFSET,
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
                resource_index,
            },
        );
        try self.out.print(
            "    (local.get $frame)\n    i32.load offset={d}\n    (local.get $frame)\n    i32.load offset={d}\n    (i32.const 8)\n    i32.mul\n    i32.add\n    (i32.const 4)\n    i32.add\n    {s}\n    i32.store\n    (local.get $frame)\n    (i32.const {d})\n    i32.add\n    (local.get $frame)\n    i32.load offset={d}\n    (i32.const 1)\n    i32.add\n    i32.store\n",
            .{
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_POINTER_OFFSET,
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
                value,
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
                codegen_constants.PRODUCER_CONSTRUCTION_TRACKER_COUNT_OFFSET,
            },
        );
    }

    fn emit_track_resource_subtree(
        self: *ConstructionWatEmitter,
        abi: *const abi_types.AbiType,
        measured: marshal_types.MeasuredNode,
        address: OutputAddress,
        depth: usize,
    ) anyerror!void {
        if (depth > 64) return error.InvalidOutputConstruction;
        switch (abi.shape) {
            .resource => |resource| {
                if (resource.mode != .own or measured.layout != .scalar or measured.layout.scalar.core_type != .i32) {
                    return error.InvalidOutputConstruction;
                }
                try self.emit_address(address);
                try self.out.writeAll("    i32.load\n    local.set $tracked-resource-value\n");
                try self.emit_track_resource_result(abi, "(local.get $tracked-resource-value)");
            },
            .record => {
                if (measured.layout != .record) return error.InvalidOutputConstruction;
                for (0..abi.record_field_count().?) |index| {
                    const field = abi.record_field_at(index) orelse return error.InvalidOutputConstruction;
                    if (!try contains_owned_resource(field.value, depth + 1)) continue;
                    const measured_index = record_field_index(measured.layout.record.fields, field.name) orelse
                        return error.InvalidOutputConstruction;
                    try self.emit_track_resource_subtree(
                        field.value,
                        measured.children[measured_index],
                        try address.add(measured.layout.record.fields[measured_index].offset),
                        depth + 1,
                    );
                }
            },
            .tuple => {
                if (measured.layout != .tuple) return error.InvalidOutputConstruction;
                for (0..abi.tuple_element_count().?) |index| {
                    const element = abi.tuple_element_at(index) orelse return error.InvalidOutputConstruction;
                    if (!try contains_owned_resource(element, depth + 1)) continue;
                    try self.emit_track_resource_subtree(
                        element,
                        measured.children[index],
                        try address.add(measured.layout.tuple.fields[index].offset),
                        depth + 1,
                    );
                }
            },
            .option => |payload| try self.emit_track_variant_payload(
                measured,
                address,
                .{ .tag = 1, .name = "some", .payload = payload },
                depth + 1,
            ),
            .result => |result| {
                if (result.ok) |ok| try self.emit_track_variant_payload(
                    measured,
                    address,
                    .{ .tag = 0, .name = "ok", .payload = ok },
                    depth + 1,
                );
                if (result.err) |err| try self.emit_track_variant_payload(
                    measured,
                    address,
                    .{ .tag = 1, .name = "err", .payload = err },
                    depth + 1,
                );
            },
            .variant => {
                for (0..abi.variant_case_count().?) |index| {
                    const case = abi.variant_case_at(index) orelse return error.InvalidOutputConstruction;
                    if (case.payload) |payload| try self.emit_track_variant_payload(
                        measured,
                        address,
                        .{ .tag = case.tag, .name = case.name, .payload = payload },
                        depth + 1,
                    );
                }
            },
            .list => |element| {
                if (!try contains_owned_resource(element, depth + 1)) return;
                if (measured.layout != .list or measured.children.len != 1) return error.InvalidOutputConstruction;
                const list_id = self.next_tracked_list_id;
                self.next_tracked_list_id += 1;
                const list = measured.layout.list;
                try self.emit_tracked_span_start(
                    address,
                    list.pointer_offset,
                    list.length_offset,
                    list.element_stride,
                    list.element_alignment,
                    list.capacity,
                    list_id,
                );
                try self.emit_tracked_span_loop(list_id, list.element_stride);
                try self.emit_track_resource_subtree(
                    element,
                    measured.children[0],
                    OutputAddress.tracked_element(list_id),
                    depth + 1,
                );
                try self.emit_tracked_span_end(list_id);
            },
            .map => |map| {
                const has_key_resource = try contains_owned_resource(map.key, depth + 1);
                const has_value_resource = try contains_owned_resource(map.value, depth + 1);
                if (!has_key_resource and !has_value_resource) return;
                if (measured.layout != .map or measured.children.len != 2) return error.InvalidOutputConstruction;
                const list_id = self.next_tracked_list_id;
                self.next_tracked_list_id += 1;
                const layout = measured.layout.map;
                try self.emit_tracked_span_start(
                    address,
                    layout.pointer_offset,
                    layout.length_offset,
                    layout.element_stride,
                    layout.element_alignment,
                    layout.capacity,
                    list_id,
                );
                try self.emit_tracked_span_loop(list_id, layout.element_stride);
                const element_address = OutputAddress.tracked_element(list_id);
                if (has_key_resource) try self.emit_track_resource_subtree(
                    map.key,
                    measured.children[0],
                    try element_address.add(layout.key.offset),
                    depth + 1,
                );
                if (has_value_resource) try self.emit_track_resource_subtree(
                    map.value,
                    measured.children[1],
                    try element_address.add(layout.value.offset),
                    depth + 1,
                );
                try self.emit_tracked_span_end(list_id);
            },
            else => {},
        }
    }

    fn emit_track_variant_payload(
        self: *ConstructionWatEmitter,
        measured: marshal_types.MeasuredNode,
        address: OutputAddress,
        case: abi_types.VariantCaseRef,
        depth: usize,
    ) anyerror!void {
        const payload_type = case.payload orelse return;
        if (!try contains_owned_resource(payload_type, depth + 1)) return;
        if (measured.layout != .variant) return error.InvalidOutputConstruction;
        const case_index = measured_variant_case_index(measured.layout.variant.cases, case.name, case.tag) orelse
            return error.InvalidOutputConstruction;
        const payload_ordinal = payload_ordinal_before(measured.layout.variant.cases, case_index);
        const payload = measured.layout.variant.cases[case_index].payload orelse return error.InvalidOutputConstruction;
        try self.emit_address(address);
        try self.out.print("    {s} offset={d}\n    (i32.const {d})\n    i32.eq\n    if\n", .{
            variant_tag_load_instruction(max_variant_tag(measured.layout.variant.cases)),
            measured.layout.variant.tag_offset,
            case.tag,
        });
        try self.emit_track_resource_subtree(
            payload_type,
            measured.children[payload_ordinal],
            try address.add(payload.offset),
            depth + 1,
        );
        try self.out.writeAll("    end\n");
    }

    fn emit_tracked_span_start(
        self: *ConstructionWatEmitter,
        address: OutputAddress,
        pointer_offset: u32,
        length_offset: u32,
        stride: u32,
        alignment: u32,
        capacity: u32,
        list_id: usize,
    ) anyerror!void {
        try self.emit_address(address);
        try self.out.print("    i32.load offset={d}\n    local.set $tracked-list-ptr-{d}\n", .{ pointer_offset, list_id });
        try self.emit_address(address);
        try self.out.print("    i32.load offset={d}\n    local.set $tracked-list-length-{d}\n", .{ length_offset, list_id });
        try self.out.print(
            "    (local.get $tracked-list-length-{d})\n    (i32.const {d})\n    i32.gt_u\n    if\n      (i32.const -1)\n      return\n    end\n    (local.get $tracked-list-length-{d})\n    i32.eqz\n    if\n    else\n      (local.get $tracked-list-ptr-{d})\n      i32.eqz\n      if\n        (i32.const -1)\n        return\n      end\n      (local.get $tracked-list-ptr-{d})\n      (local.get $tracked-list-length-{d})\n      (i32.const {d})\n      (i32.const {d})\n      call $payload-span-valid\n      i32.eqz\n      if\n        (i32.const -1)\n        return\n      end\n    end\n",
            .{ list_id, capacity, list_id, list_id, list_id, list_id, stride, alignment },
        );
    }

    fn emit_tracked_span_loop(self: *ConstructionWatEmitter, list_id: usize, stride: u32) anyerror!void {
        try self.out.print(
            "    (i32.const 0)\n    local.set $tracked-list-index-{d}\n    block $tracked-list-done-{d}\n      loop $tracked-list-next-{d}\n        (local.get $tracked-list-index-{d})\n        (local.get $tracked-list-length-{d})\n        i32.ge_u\n        br_if $tracked-list-done-{d}\n        (local.get $tracked-list-ptr-{d})\n        (local.get $tracked-list-index-{d})\n        (i32.const {d})\n        i32.mul\n        i32.add\n        local.set $tracked-list-element-{d}\n",
            .{ list_id, list_id, list_id, list_id, list_id, list_id, list_id, list_id, stride, list_id },
        );
    }

    fn emit_tracked_span_end(self: *ConstructionWatEmitter, list_id: usize) anyerror!void {
        try self.out.print(
            "        (local.get $tracked-list-index-{d})\n        (i32.const 1)\n        i32.add\n        local.set $tracked-list-index-{d}\n        br $tracked-list-next-{d}\n      end\n    end\n",
            .{ list_id, list_id, list_id },
        );
    }

    fn emit_scalar(
        self: *ConstructionWatEmitter,
        expression: manifest.ProducerOutputScalar,
        abi: *const abi_types.AbiType,
        measured: marshal_types.MeasuredNode,
        address: OutputAddress,
        current_index: ?usize,
    ) anyerror!void {
        if (abi.shape != .scalar or measured.layout != .scalar) return error.InvalidOutputConstruction;
        try self.emit_address(address);
        try self.emit_expression(expression, current_index, 0);
        const scalar = measured.layout.scalar;
        try self.out.print("    {s}\n", .{store_instruction(scalar.core_type, scalar.byte_size) orelse return error.InvalidOutputConstruction});
    }

    fn emit_list_length(self: *ConstructionWatEmitter, length: manifest.ProducerOutputLength, list_id: usize) anyerror!void {
        switch (length) {
            .fixed => |count| try self.out.print("    (i32.const {d})\n", .{count}),
            .parameter => |name| {
                const index = entry_parameter_index(self.plan, name) orelse return error.InvalidOutputConstruction;
                const policy = switch (self.plan.contract.input) {
                    .runtime_count => |value| value,
                    else => return error.InvalidOutputConstruction,
                };
                if (!entry_parameter_has_role(self.plan.entry_parameters, name, .count)) {
                    return error.InvalidOutputConstruction;
                }
                if (policy.control_modes.len == 0) {
                    try self.out.print("    (local.get $input-{d})\n", .{index});
                } else {
                    try self.out.print(
                        "    (local.get $input-{d})\n    local.set $output-list-length-{d}\n",
                        .{ index, list_id },
                    );
                    for (policy.control_modes) |mode| {
                        try self.out.print(
                            "    (local.get $input-{d})\n    (i32.const {d})\n    i32.eq\n    if\n      (i32.const {d})\n      local.set $output-list-length-{d}\n    end\n",
                            .{ index, mode, policy.maximum, list_id },
                        );
                    }
                    return;
                }
            },
            .batch_length => |index| {
                const batch = switch (self.plan.contract.input) {
                    .batch => |policy| policy,
                    else => return error.InvalidOutputConstruction,
                };
                if (index >= batch.lengths.len) return error.InvalidOutputConstruction;
                try self.out.print("    (i32.const {d})\n", .{batch.lengths[index]});
            },
            .expression => |expression| try self.emit_expression(expression, null, 0),
        }
        try self.out.print("    local.set $output-list-length-{d}\n", .{list_id});
    }

    fn emit_expression(
        self: *ConstructionWatEmitter,
        expression: manifest.ProducerOutputScalar,
        current_index: ?usize,
        depth: usize,
    ) anyerror!void {
        if (depth > 64) return error.InvalidOutputConstruction;
        switch (expression) {
            .literal => |literal| {
                if (std.mem.eql(u8, literal.core_type, "i32")) {
                    const signed: i32 = @bitCast(@as(u32, @intCast(literal.bits)));
                    try self.out.print("    (i32.const {d})\n", .{signed});
                } else if (std.mem.eql(u8, literal.core_type, "i64")) {
                    const signed: i64 = @bitCast(literal.bits);
                    try self.out.print("    (i64.const {d})\n", .{signed});
                } else if (std.mem.eql(u8, literal.core_type, "f32")) {
                    try self.out.print("    (i32.const {d})\n    f32.reinterpret_i32\n", .{@as(u32, @intCast(literal.bits))});
                } else if (std.mem.eql(u8, literal.core_type, "f64")) {
                    const signed: i64 = @bitCast(literal.bits);
                    try self.out.print("    (i64.const {d})\n    f64.reinterpret_i64\n", .{signed});
                } else return error.InvalidOutputConstruction;
            },
            .parameter => |name| {
                const index = entry_parameter_index(self.plan, name) orelse return error.InvalidOutputConstruction;
                try self.out.print("    (local.get $input-{d})\n", .{index});
            },
            .index => {
                const index = current_index orelse return error.InvalidOutputConstruction;
                try self.out.print("    (local.get $output-index-{d})\n", .{index});
            },
            .add, .multiply => |operation| {
                const core_type = try expression_core_type(self.plan, expression, current_index, 0);
                if (!std.mem.eql(u8, core_type, "i32") and !std.mem.eql(u8, core_type, "i64")) {
                    return error.InvalidOutputConstruction;
                }
                try self.emit_expression(operation.left.*, current_index, depth + 1);
                try self.emit_expression(operation.right.*, current_index, depth + 1);
                try self.out.print("    {s}.{s}\n", .{
                    core_type,
                    if (expression == .add) "add" else "mul",
                });
            },
            .conditional => |conditional| {
                const result_type = try expression_core_type(self.plan, expression, current_index, 0);
                const is_index = std.mem.eql(u8, conditional.parameter, "index");
                const parameter_index = if (is_index)
                    current_index orelse return error.InvalidOutputConstruction
                else
                    entry_parameter_index(self.plan, conditional.parameter) orelse return error.InvalidOutputConstruction;
                const parameter_type = if (is_index) "i32" else self.plan.entry_parameters[parameter_index].core_type;
                if (std.mem.eql(u8, parameter_type, "i32")) {
                    if (is_index) {
                        try self.out.print("    (local.get $output-index-{d})\n", .{parameter_index});
                    } else {
                        try self.out.print("    (local.get $input-{d})\n", .{parameter_index});
                    }
                    try self.out.print("    (i32.const {d})\n    i32.eq\n", .{@as(i32, @bitCast(@as(u32, @intCast(conditional.equals))))});
                } else if (std.mem.eql(u8, parameter_type, "i64")) {
                    try self.out.print("    (local.get $input-{d})\n    (i64.const {d})\n    i64.eq\n", .{
                        parameter_index,
                        @as(i64, @bitCast(conditional.equals)),
                    });
                } else return error.InvalidOutputConstruction;
                try self.out.print("    if (result {s})\n", .{result_type});
                try self.emit_expression(conditional.when_true.*, current_index, depth + 1);
                try self.out.writeAll("    else\n");
                try self.emit_expression(conditional.when_false.*, current_index, depth + 1);
                try self.out.writeAll("    end\n");
            },
        }
    }

    fn emit_address(self: *ConstructionWatEmitter, address: OutputAddress) anyerror!void {
        if (address.tracked_base_local) |list_id| {
            try self.out.print("    (local.get $tracked-list-element-{d})\n", .{list_id});
        } else if (address.list_id) |list_id| {
            try self.out.print("    (local.get $output-list-ptr-{d})\n", .{list_id});
            try self.out.print("    (local.get $output-index-{d})\n", .{list_id});
            try self.out.print("    (i32.const {d})\n    i32.mul\n    i32.add\n", .{address.element_stride});
        } else {
            try self.out.writeAll("    (local.get $payload)\n");
        }
        if (address.offset != 0) {
            try self.out.print("    (i32.const {d})\n    i32.add\n", .{address.offset});
        }
    }

    fn emit_loop_start(self: *ConstructionWatEmitter, prefix: []const u8, list_id: usize) anyerror!void {
        try self.out.print(
            "    (i32.const 0)\n    local.set $output-index-{d}\n    block $construct-{s}-done-{d}\n      loop $construct-{s}-next-{d}\n        (local.get $output-index-{d})\n        (local.get $output-list-length-{d})\n        i32.ge_u\n        br_if $construct-{s}-done-{d}\n",
            .{ list_id, prefix, list_id, prefix, list_id, list_id, list_id, prefix, list_id },
        );
    }

    fn emit_loop_end(self: *ConstructionWatEmitter, prefix: []const u8, list_id: usize) anyerror!void {
        try self.out.print(
            "        (local.get $output-index-{d})\n        (i32.const 1)\n        i32.add\n        local.set $output-index-{d}\n        br $construct-{s}-next-{d}\n      end\n    end\n",
            .{ list_id, list_id, prefix, list_id },
        );
    }
};

fn resource_drop_index(
    plan: *const producer_plan.ProducerPlan,
    resource_name: []const u8,
) ConstructionError!u32 {
    const payload = switch (plan.contract.payload) {
        .measured => |measured| measured,
        else => return error.InvalidOutputConstruction,
    };
    var unique_index: u32 = 0;
    for (payload.value_plan.resources, 0..) |resource, index| {
        for (payload.value_plan.resources[0..index]) |previous| {
            if (std.mem.eql(u8, previous.type_name, resource.type_name)) break;
        } else {
            if (std.mem.eql(u8, resource.type_name, resource_name)) return unique_index;
            unique_index = std.math.add(u32, unique_index, 1) catch return error.InvalidOutputConstruction;
        }
    }
    return error.InvalidOutputConstruction;
}

fn max_variant_tag(cases: []const wit_abi_layout.VariantCaseMeasurement) u32 {
    var maximum: u32 = 0;
    for (cases) |case| maximum = @max(maximum, case.tag);
    return maximum;
}

fn variant_tag_load_instruction(max_tag: u32) []const u8 {
    if (max_tag <= std.math.maxInt(u8)) return "i32.load8_u";
    if (max_tag <= std.math.maxInt(u16)) return "i32.load16_u";
    return "i32.load";
}

fn count_list_nodes(output: manifest.ProducerOutputNode, depth: usize) anyerror!usize {
    if (depth > 64) return error.InvalidOutputConstruction;
    return switch (output) {
        .source_call, .scalar => 0,
        .stream_sequence => |sequence| blk: {
            var count: usize = 0;
            for (sequence.writes) |write| count = try std.math.add(usize, count, try count_list_nodes(write.*, depth + 1));
            break :blk count;
        },
        .record => |fields| blk: {
            var count: usize = 0;
            for (fields) |field| count = try std.math.add(usize, count, try count_list_nodes(field.value.*, depth + 1));
            break :blk count;
        },
        .tuple => |elements| blk: {
            var count: usize = 0;
            for (elements) |element| count = try std.math.add(usize, count, try count_list_nodes(element.*, depth + 1));
            break :blk count;
        },
        .variant => |variant| if (variant.payload) |payload|
            try count_list_nodes(payload.*, depth + 1)
        else
            0,
        .list => |list| try std.math.add(usize, 1, try count_list_nodes(list.element.*, depth + 1)),
    };
}

fn root_payload_size(plan: *const producer_plan.ProducerPlan) anyerror!u32 {
    const payload = switch (plan.contract.payload) {
        .measured => |measured| measured,
        else => return error.InvalidOutputConstruction,
    };
    if (payload.value_plan.nodes.len == 0) return error.InvalidOutputConstruction;
    return payload.value_plan.nodes[0].byte_size;
}

fn record_abi_index(abi: *const abi_types.AbiType, name: []const u8) ?usize {
    const count = abi.record_field_count() orelse return null;
    for (0..count) |index| {
        const field = abi.record_field_at(index) orelse continue;
        if (std.mem.eql(u8, field.name, name)) return index;
    }
    return null;
}

fn entry_parameter_index(plan: *const producer_plan.ProducerPlan, name: []const u8) ?usize {
    for (plan.entry_parameters, 0..) |parameter, index| {
        if (std.mem.eql(u8, parameter.name, name)) return index;
    }
    return null;
}

fn expression_core_type(
    plan: *const producer_plan.ProducerPlan,
    expression: manifest.ProducerOutputScalar,
    current_index: ?usize,
    depth: usize,
) anyerror![]const u8 {
    if (depth > 64) return error.InvalidOutputConstruction;
    return switch (expression) {
        .literal => |literal| literal.core_type,
        .parameter => |name| blk: {
            const index = entry_parameter_index(plan, name) orelse return error.InvalidOutputConstruction;
            break :blk plan.entry_parameters[index].core_type;
        },
        .index => if (current_index != null) "i32" else error.InvalidOutputConstruction,
        .add, .multiply => |operation| blk: {
            const left = try expression_core_type(plan, operation.left.*, current_index, depth + 1);
            const right = try expression_core_type(plan, operation.right.*, current_index, depth + 1);
            if (!std.mem.eql(u8, left, right)) return error.InvalidOutputConstruction;
            break :blk left;
        },
        .conditional => |conditional| conditional_type: {
            const parameter_type = if (std.mem.eql(u8, conditional.parameter, "index")) index_type: {
                if (current_index == null) return error.InvalidOutputConstruction;
                break :index_type "i32";
            } else blk: {
                const parameter_index = entry_parameter_index(plan, conditional.parameter) orelse
                    return error.InvalidOutputConstruction;
                break :blk plan.entry_parameters[parameter_index].core_type;
            };
            if (!std.mem.eql(u8, parameter_type, "i32") and !std.mem.eql(u8, parameter_type, "i64")) {
                return error.InvalidOutputConstruction;
            }
            if (conditional.equals > (scalar_maximum(parameter_type) orelse return error.InvalidOutputConstruction)) {
                return error.InvalidOutputConstruction;
            }
            const when_true = try expression_core_type(plan, conditional.when_true.*, current_index, depth + 1);
            const when_false = try expression_core_type(plan, conditional.when_false.*, current_index, depth + 1);
            if (!std.mem.eql(u8, when_true, when_false)) return error.InvalidOutputConstruction;
            break :conditional_type when_true;
        },
    };
}

fn store_instruction(core_type: wit_abi_layout.CoreWord, byte_size: u32) ?[]const u8 {
    return switch (core_type) {
        .i32 => switch (byte_size) {
            1 => "i32.store8",
            2 => "i32.store16",
            4 => "i32.store",
            else => null,
        },
        .i64 => if (byte_size == 8) "i64.store" else null,
        .f32 => if (byte_size == 4) "f32.store" else null,
        .f64 => if (byte_size == 8) "f64.store" else null,
    };
}

const ValidationState = struct {
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    call_arguments: std.ArrayList(manifest.ProducerOutputScalar) = .empty,
    source_call_count: usize = 0,
};

fn validate_node(
    state: *ValidationState,
    output: manifest.ProducerOutputNode,
    abi: *const abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    path: []const []const u8,
    index_limit: ?u32,
    is_root: bool,
    depth: usize,
) ValidationError!void {
    if (depth > 64) return error.InvalidOutputConstruction;
    switch (output) {
        .source_call => |call| try validate_source_call(state, call, abi, path, index_limit, is_root),
        .scalar => |expression| {
            const target_type = scalar_core_type(abi) orelse return error.InvalidOutputConstruction;
            const expression_info = try validate_scalar_expression(state, expression, index_limit, depth + 1);
            if (!std.mem.eql(u8, target_type, expression_info.core_type)) return error.InvalidOutputConstruction;
            if (measured.layout != .scalar) return error.InvalidOutputConstruction;
        },
        .record => |fields| {
            if (abi.shape != .record or measured.layout != .record) return error.InvalidOutputConstruction;
            const abi_count = abi.record_field_count() orelse return error.InvalidOutputConstruction;
            if (fields.len != abi_count or measured.children.len != abi_count or measured.layout.record.fields.len != abi_count) {
                return error.InvalidOutputConstruction;
            }
            for (fields) |field| {
                var abi_index: ?usize = null;
                for (0..abi_count) |index| {
                    const actual = abi.record_field_at(index) orelse return error.InvalidOutputConstruction;
                    if (std.mem.eql(u8, actual.name, field.name)) {
                        abi_index = index;
                        break;
                    }
                }
                const index = abi_index orelse return error.InvalidOutputConstruction;
                const actual = abi.record_field_at(index) orelse return error.InvalidOutputConstruction;
                const measured_index = record_field_index(measured.layout.record.fields, field.name) orelse
                    return error.InvalidOutputConstruction;
                if (!std.mem.eql(u8, measured.layout.record.fields[measured_index].name, actual.name)) {
                    return error.InvalidOutputConstruction;
                }
                const child_path = try append_path(state.allocator, path, field.name);
                try validate_node(
                    state,
                    field.value.*,
                    actual.value,
                    measured.children[measured_index],
                    child_path,
                    index_limit,
                    false,
                    depth + 1,
                );
            }
        },
        .tuple => |elements| {
            if (abi.shape != .tuple or measured.layout != .tuple) return error.InvalidOutputConstruction;
            const count = abi.tuple_element_count() orelse return error.InvalidOutputConstruction;
            if (elements.len != count or measured.children.len != count or measured.layout.tuple.fields.len != count) {
                return error.InvalidOutputConstruction;
            }
            for (elements, 0..) |element, index| {
                const child_type = abi.tuple_element_at(index) orelse return error.InvalidOutputConstruction;
                const child_name = try std.fmt.allocPrint(state.allocator, "{d}", .{index});
                const child_path = try append_path(state.allocator, path, child_name);
                try validate_node(
                    state,
                    element.*,
                    child_type,
                    measured.children[index],
                    child_path,
                    index_limit,
                    false,
                    depth + 1,
                );
            }
        },
        .variant => |variant| try validate_variant(state, variant, abi, measured, path, index_limit, depth + 1),
        .list => |list| {
            if (abi.shape != .list or measured.layout != .list or measured.children.len != 1) {
                return error.InvalidOutputConstruction;
            }
            const element_type = abi.list_element() orelse return error.InvalidOutputConstruction;
            const allocation = find_list_allocation(state.plan.contract, path) orelse return error.InvalidOutputConstruction;
            const count_limit = try validate_list_length(
                state.plan,
                state.plan.contract.input,
                list.length,
                allocation.max_items,
                state.plan.entry_parameters,
            );
            const child_path = try append_path(state.allocator, path, "element");
            try validate_node(
                state,
                list.element.*,
                element_type,
                measured.children[0],
                child_path,
                count_limit,
                false,
                depth + 1,
            );
        },
        .stream_sequence => return error.InvalidOutputConstruction,
    }
}

fn validate_source_call(
    state: *ValidationState,
    call: manifest.ProducerOutputSourceCall,
    abi: *const abi_types.AbiType,
    path: []const []const u8,
    index_limit: ?u32,
    is_root: bool,
) ValidationError!void {
    const source = state.plan.source_binding orelse return error.InvalidOutputConstruction;
    if (!std.mem.eql(u8, call.result_type, state.plan.source_result_type)) return error.InvalidOutputConstruction;

    if (!is_root) {
        if (abi.shape != .resource or abi.resource_mode() != .own) return error.InvalidOutputConstruction;
        const resource_name = abi.resource_name() orelse return error.InvalidOutputConstruction;
        const expected = try producer_plan.do_type_for_resource_name(state.allocator, resource_name);
        if (!std.mem.eql(u8, expected, call.result_type) or !ownership_leaf_matches(state.plan.contract, path, resource_name)) {
            return error.InvalidOutputConstruction;
        }
    }

    const hidden_result_pointer = source.core_results.len == 0;
    const explicit_parameter_count = source.core_params.len -| @as(usize, if (hidden_result_pointer) 1 else 0);
    if (hidden_result_pointer and
        (source.core_params.len == 0 or !std.mem.eql(u8, source.core_params[source.core_params.len - 1], "i32"))) return error.InvalidOutputConstruction;
    if (call.arguments.len != explicit_parameter_count) return error.InvalidOutputConstruction;

    for (call.arguments, 0..) |argument, current_index| {
        const argument_info = try validate_scalar_expression(state, argument, index_limit, 0);
        const core_index = current_index;
        if (core_index >= source.core_params.len or
            !std.mem.eql(u8, argument_info.core_type, source.core_params[core_index])) return error.InvalidOutputConstruction;
        try state.call_arguments.append(state.allocator, argument);
    }
    state.source_call_count += 1;
}

fn validate_variant(
    state: *ValidationState,
    output: manifest.ProducerOutputVariant,
    abi: *const abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    path: []const []const u8,
    index_limit: ?u32,
    depth: usize,
) ValidationError!void {
    if (measured.layout != .variant) return error.InvalidOutputConstruction;
    const source_case = find_abi_variant_case(abi, output.case_name) orelse return error.InvalidOutputConstruction;
    const measured_case_index = measured_variant_case_index(measured.layout.variant.cases, output.case_name, source_case.tag) orelse
        return error.InvalidOutputConstruction;
    if ((source_case.payload == null) != (output.payload == null)) return error.InvalidOutputConstruction;
    const payload_type = source_case.payload orelse return;
    const measured_payload_ordinal = payload_ordinal_before(measured.layout.variant.cases, measured_case_index);
    if (measured_payload_ordinal >= measured.children.len) return error.InvalidOutputConstruction;
    const case_path = try append_path(state.allocator, path, output.case_name);
    try validate_node(
        state,
        output.payload.?.*,
        payload_type,
        measured.children[measured_payload_ordinal],
        case_path,
        index_limit,
        false,
        depth + 1,
    );
}

const AbiVariantCase = struct {
    tag: u32,
    name: []const u8,
    payload: ?*const abi_types.AbiType,
};

fn find_abi_variant_case(abi: *const abi_types.AbiType, wanted: []const u8) ?AbiVariantCase {
    switch (abi.shape) {
        .option => |payload| {
            if (std.mem.eql(u8, wanted, "none")) return .{ .tag = 0, .name = "none", .payload = null };
            if (std.mem.eql(u8, wanted, "some")) return .{ .tag = 1, .name = "some", .payload = payload };
        },
        .result => |result| {
            if (std.mem.eql(u8, wanted, "ok")) return .{ .tag = 0, .name = "ok", .payload = result.ok };
            if (std.mem.eql(u8, wanted, "err")) return .{ .tag = 1, .name = "err", .payload = result.err };
        },
        .variant => {
            for (0..abi.variant_case_count().?) |index| {
                const actual = abi.variant_case_at(index) orelse continue;
                if (std.mem.eql(u8, actual.name, wanted)) return .{ .tag = actual.tag, .name = actual.name, .payload = actual.payload };
            }
        },
        else => return null,
    }
    return null;
}

fn measured_variant_case_index(
    cases: []const wit_abi_layout.VariantCaseMeasurement,
    name: []const u8,
    tag: u32,
) ?usize {
    for (cases, 0..) |case, index| {
        if (case.tag == tag and std.mem.eql(u8, case.name, name)) return index;
    }
    return null;
}

fn payload_ordinal_before(cases: []const wit_abi_layout.VariantCaseMeasurement, target: usize) usize {
    var ordinal: usize = 0;
    for (cases[0..target]) |case| if (case.payload != null) {
        ordinal += 1;
    };
    return ordinal;
}

fn scalar_core_type(abi: *const abi_types.AbiType) ?[]const u8 {
    return switch (abi.shape) {
        .scalar => |scalar| switch (scalar) {
            .bool, .u8, .u16, .u32, .i8, .i16, .i32 => "i32",
            .u64, .i64 => "i64",
            .f32 => "f32",
            .f64 => "f64",
        },
        else => null,
    };
}

fn validate_scalar_expression(
    state: *ValidationState,
    expression: manifest.ProducerOutputScalar,
    index_limit: ?u32,
    depth: usize,
) ValidationError!ScalarInfo {
    if (depth > 64) return error.InvalidOutputConstruction;
    return switch (expression) {
        .literal => |literal| if (valid_literal(literal.core_type, literal.bits))
            .{ .core_type = literal.core_type, .maximum = literal.bits }
        else
            error.InvalidOutputConstruction,
        .parameter => |name| blk: {
            const core_type = entry_parameter_type(state.plan, name) orelse return error.InvalidOutputConstruction;
            break :blk .{
                .core_type = core_type,
                .maximum = scalar_maximum(core_type) orelse return error.InvalidOutputConstruction,
            };
        },
        .index => if (index_limit) |limit|
            .{ .core_type = "i32", .maximum = if (limit == 0) 0 else limit - 1 }
        else
            error.InvalidOutputConstruction,
        .add, .multiply => |operation| blk: {
            const left = try validate_scalar_expression(state, operation.left.*, index_limit, depth + 1);
            const right = try validate_scalar_expression(state, operation.right.*, index_limit, depth + 1);
            if (!std.mem.eql(u8, left.core_type, right.core_type) or
                (!std.mem.eql(u8, left.core_type, "i32") and !std.mem.eql(u8, left.core_type, "i64")))
            {
                return error.InvalidOutputConstruction;
            }
            const maximum = scalar_maximum(left.core_type) orelse return error.InvalidOutputConstruction;
            const expression_maximum = switch (expression) {
                .add => std.math.add(u64, left.maximum, right.maximum) catch return error.InvalidOutputConstruction,
                .multiply => std.math.mul(u64, left.maximum, right.maximum) catch return error.InvalidOutputConstruction,
                else => unreachable,
            };
            if (expression_maximum > maximum) return error.InvalidOutputConstruction;
            break :blk .{ .core_type = left.core_type, .maximum = expression_maximum };
        },
        .conditional => |conditional| conditional_info: {
            const parameter_info = if (std.mem.eql(u8, conditional.parameter, "index")) index_info: {
                const limit = index_limit orelse return error.InvalidOutputConstruction;
                break :index_info ScalarInfo{
                    .core_type = "i32",
                    .maximum = if (limit == 0) 0 else limit - 1,
                };
            } else blk: {
                const core_type = entry_parameter_type(state.plan, conditional.parameter) orelse
                    return error.InvalidOutputConstruction;
                break :blk ScalarInfo{
                    .core_type = core_type,
                    .maximum = scalar_maximum(core_type) orelse return error.InvalidOutputConstruction,
                };
            };
            const parameter_type = parameter_info.core_type;
            const parameter_maximum = parameter_info.maximum;
            if (conditional.equals > parameter_maximum) return error.InvalidOutputConstruction;
            if (!std.mem.eql(u8, parameter_type, "i32") and !std.mem.eql(u8, parameter_type, "i64")) {
                return error.InvalidOutputConstruction;
            }
            const when_true = try validate_scalar_expression(state, conditional.when_true.*, index_limit, depth + 1);
            const when_false = try validate_scalar_expression(state, conditional.when_false.*, index_limit, depth + 1);
            if (!std.mem.eql(u8, when_true.core_type, when_false.core_type)) return error.InvalidOutputConstruction;
            break :conditional_info .{ .core_type = when_true.core_type, .maximum = @max(when_true.maximum, when_false.maximum) };
        },
    };
}

const ScalarInfo = struct {
    core_type: []const u8,
    maximum: u64,
};

fn scalar_maximum(core_type: []const u8) ?u64 {
    if (std.mem.eql(u8, core_type, "i32") or std.mem.eql(u8, core_type, "f32")) return std.math.maxInt(u32);
    if (std.mem.eql(u8, core_type, "i64") or std.mem.eql(u8, core_type, "f64")) return std.math.maxInt(u64);
    return null;
}

fn valid_literal(core_type: []const u8, bits: u64) bool {
    if (std.mem.eql(u8, core_type, "i32")) return bits <= std.math.maxInt(u32);
    if (std.mem.eql(u8, core_type, "i64")) return true;
    if (std.mem.eql(u8, core_type, "f32")) return bits <= std.math.maxInt(u32);
    return std.mem.eql(u8, core_type, "f64");
}

fn entry_parameter_type(plan: *const producer_plan.ProducerPlan, name: []const u8) ?[]const u8 {
    for (plan.entry_parameters) |parameter| {
        if (std.mem.eql(u8, parameter.name, name)) return parameter.core_type;
    }
    return null;
}

fn validate_list_length(
    plan: *const producer_plan.ProducerPlan,
    input: producer_contract.ProducerInputPolicy,
    length: manifest.ProducerOutputLength,
    allocation_maximum: u32,
    entry_parameters: []const producer_plan.ProducerEntryParameter,
) ConstructionError!u32 {
    return switch (length) {
        .fixed => |count| if (count <= allocation_maximum) count else error.InvalidOutputConstruction,
        .parameter => |name| switch (input) {
            .runtime_count => |policy| if (entry_parameter_has_role(entry_parameters, name, .count) and
                policy.maximum <= allocation_maximum)
                policy.maximum
            else
                error.InvalidOutputConstruction,
            else => error.InvalidOutputConstruction,
        },
        .batch_length => |index| switch (input) {
            .batch => |policy| if (index < policy.lengths.len and policy.lengths[index] <= allocation_maximum)
                policy.lengths[index]
            else
                error.InvalidOutputConstruction,
            else => error.InvalidOutputConstruction,
        },
        .expression => |expression| blk: {
            var state = ValidationState{ .allocator = plan.owner_allocator, .plan = plan };
            const info = validate_scalar_expression(&state, expression, null, 0) catch
                return error.InvalidOutputConstruction;
            if (!std.mem.eql(u8, info.core_type, "i32") or info.maximum > allocation_maximum) {
                return error.InvalidOutputConstruction;
            }
            break :blk @intCast(info.maximum);
        },
    };
}

fn entry_parameter_has_role(
    parameters: []const producer_plan.ProducerEntryParameter,
    name: []const u8,
    role: manifest.ProducerEntryRole,
) bool {
    for (parameters) |parameter| {
        if (parameter.role == role and std.mem.eql(u8, parameter.name, name)) return true;
    }
    return false;
}

fn find_list_allocation(contract: producer_contract.ProducerContract, path: []const []const u8) ?producer_contract.PayloadListAllocation {
    const payload = switch (contract.payload) {
        .measured => |measured| measured,
        else => return null,
    };
    for (payload.list_allocations) |allocation| {
        if (same_path(allocation.path, path)) return allocation;
    }
    return null;
}

fn record_field_index(fields: anytype, name: []const u8) ?usize {
    for (fields, 0..) |field, index| if (std.mem.eql(u8, field.name, name)) return index;
    return null;
}

fn ownership_leaf_matches(contract: producer_contract.ProducerContract, path: []const []const u8, resource: []const u8) bool {
    for (contract.ownership.leaves) |leaf| {
        if (std.mem.eql(u8, leaf.resource, resource) and same_path(leaf.path, path)) return true;
    }
    return false;
}

fn append_path(
    allocator: std.mem.Allocator,
    path: []const []const u8,
    segment: []const u8,
) std.mem.Allocator.Error![]const []const u8 {
    const result = try allocator.alloc([]const u8, path.len + 1);
    @memcpy(result[0..path.len], path);
    result[path.len] = segment;
    return result;
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_part, right_part| {
        if (!std.mem.eql(u8, left_part, right_part)) return false;
    }
    return true;
}

fn validate_source_invocation(state: *ValidationState) ConstructionError!void {
    if (state.plan.source_binding == null) {
        if (state.source_call_count != 0 or state.plan.source_invocation != .none) return error.InvalidOutputConstruction;
        return;
    }
    if (state.source_call_count == 0) return error.InvalidOutputConstruction;
    const expected = switch (state.plan.source_invocation) {
        .none => return error.InvalidOutputConstruction,
        .descriptor_generated => |arguments| arguments,
        .guest_call => |arguments| arguments,
    };
    if (state.plan.source_invocation == .descriptor_generated) {
        // A descriptor-generated body carries only the admission-level source
        // policy.  The registered OutputConstruction tree owns the concrete
        // seed expression(s), which may be a literal, a parameter, or a
        // checked conditional derived from that policy.
        if (state.call_arguments.items.len == 0) return error.InvalidOutputConstruction;
        return;
    }
    if (expected.len != state.call_arguments.items.len) return error.InvalidOutputConstruction;
    for (expected, state.call_arguments.items) |invocation, expression| {
        if (!source_argument_matches(invocation, expression)) return error.InvalidOutputConstruction;
    }
}

fn source_argument_matches(
    invocation: producer_plan.SourceInvocationArgument,
    expression: manifest.ProducerOutputScalar,
) bool {
    return switch (invocation) {
        .constant => |value| switch (expression) {
            .literal => |literal| literal.bits == value,
            else => false,
        },
        .producer_parameter => |name| switch (expression) {
            .parameter => |actual| std.mem.eql(u8, name, actual),
            else => false,
        },
        .generated_index => switch (expression) {
            .index => true,
            else => false,
        },
    };
}

test "producer output construction validates recursive source and list trees" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const fixtures = [_][]const u8{
        "examples/p3-runtime/g6-2-scalar-list-producer.do",
        "examples/p3-runtime/g6-2-c-min-list-resource-producer.do",
        "examples/p3-runtime/g6-2-owned-record-list-producer.do",
        "examples/p3-runtime/g6-2-owned-record-nested-producer.do",
        "src/build/test/check/804_recursive_producer_option_resource.do",
        "examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do",
    };

    for (fixtures) |path| {
        const source = try read_source(path);
        defer std.testing.allocator.free(source);
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);
        var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
        defer plan.deinit();
        try validate(&plan);
    }
}

test "producer output construction allocates list spans before resource calls" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);

    const allocation = std.mem.indexOf(u8, wat, "call $cabi-realloc") orelse return error.TestUnexpectedResult;
    const source_call = std.mem.indexOf(u8, wat, "call $producer-source") orelse return error.TestUnexpectedResult;
    try std.testing.expect(allocation < source_call);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $input-0)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local.get $output-index-0)") != null);
}

test "producer output construction clears rolled-back spans before returning" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);

    var cursor: usize = 0;
    var rollback_count: usize = 0;
    while (std.mem.indexOfPos(u8, wat, cursor, "call $host-result-allocation-rollback")) |rollback| {
        const clear = std.mem.indexOfPos(u8, wat, rollback, "memory.fill") orelse return error.TestUnexpectedResult;
        const failure_return = std.mem.indexOfPos(u8, wat, clear, "(i32.const -1)") orelse return error.TestUnexpectedResult;
        try std.testing.expect(rollback < clear and clear < failure_return);
        rollback_count += 1;
        cursor = failure_return + 1;
    }
    try std.testing.expectEqual(@as(usize, 2), rollback_count);
}

test "producer output construction captures scalar source result before emitting destination address" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);
    const source_call = std.mem.indexOf(u8, wat, "call $producer-source") orelse return error.TestUnexpectedResult;
    const result_capture = std.mem.indexOfPos(u8, wat, source_call, "local.set $output-source-result");
    try std.testing.expect(result_capture != null);
    const result_address = std.mem.indexOfPos(u8, wat, result_capture.?, "(local.get $output-list-ptr-0)") orelse
        return error.TestUnexpectedResult;
    try std.testing.expect(result_capture.? < result_address);
    const result_value = std.mem.indexOfPos(u8, wat, result_address, "(local.get $output-source-result)");
    try std.testing.expect(result_value != null);
    const destination_store = std.mem.indexOfPos(u8, wat, result_value.?, "i32.store\n") orelse
        return error.TestUnexpectedResult;
    try std.testing.expect(result_address < result_value.? and result_value.? < destination_store);
}

test "producer output construction passes indirect result pointer after source arguments" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-owned-record-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);

    const clear = std.mem.indexOf(u8, wat, "memory.fill\n") orelse return error.TestUnexpectedResult;
    const source_call = std.mem.indexOfPos(u8, wat, clear, "call $producer-source") orelse return error.TestUnexpectedResult;
    const construction = wat[clear..source_call];
    const source_argument = std.mem.indexOf(u8, construction, "(local.get $input-0)") orelse return error.TestUnexpectedResult;
    const result_pointer = std.mem.indexOf(u8, construction, "(local.get $payload)") orelse return error.TestUnexpectedResult;
    try std.testing.expect(source_argument < result_pointer);
}

test "producer output construction rejects source result type drift" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("src/build/test/check/804_recursive_producer_option_resource.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    plan.source_result_type = "u32|nil";
    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects runtime list count beyond allocation" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-c-min-dynamic-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var input = plan.contract.input.runtime_count;
    input.maximum = 4;
    plan.contract.input = .{ .runtime_count = input };
    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction maps registered count control modes to maximum list length" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);
    for ([_]u32{ 10, 11, 12, 13, 14 }) |mode| {
        const mapping = try std.fmt.allocPrint(
            std.testing.allocator,
            "(local.get $input-0)\n    (i32.const {d})\n    i32.eq\n    if\n      (i32.const 3)\n      local.set $output-list-length-0",
            .{mode},
        );
        defer std.testing.allocator.free(mapping);
        try std.testing.expect(std.mem.indexOf(u8, wat, mapping) != null);
    }
}

test "producer output construction rejects source-call Core signature drift" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("src/build/test/check/804_recursive_producer_option_resource.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var call = switch (plan.output_construction.?) {
        .source_call => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const arguments = [_]manifest.ProducerOutputScalar{
        .{ .literal = .{ .core_type = "i64", .bits = 3 } },
    };
    call.arguments = &arguments;
    plan.output_construction = .{ .source_call = call };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects ABI field-name drift" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const original_fields = switch (plan.output_construction.?) {
        .record => |fields| fields,
        else => return error.TestUnexpectedResult,
    };
    const fields = [_]manifest.ProducerOutputField{
        .{ .name = "unknown", .value = original_fields[0].value },
    };
    plan.output_construction = .{ .record = &fields };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects a variant missing its required payload" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("src/build/test/check/804_recursive_producer_option_resource.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    plan.output_construction = .{ .variant = .{ .case_name = "some", .payload = null } };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction validates an explicit scalar variant arm" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("src/build/test/check/801_recursive_producer_option_u32.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const some_payload = manifest.ProducerOutputNode{ .scalar = .{ .literal = .{ .core_type = "i32", .bits = 17 } } };
    plan.output_construction = .{ .variant = .{ .case_name = "some", .payload = &some_payload } };
    plan.source_binding = null;
    plan.source_invocation = .none;
    try validate(&plan);
}

test "producer output construction rejects a list without a matching element constructor" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var list = switch (plan.output_construction.?) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const no_fields: [0]manifest.ProducerOutputField = .{};
    const invalid_element = manifest.ProducerOutputNode{ .record = &no_fields };
    list.element = &invalid_element;
    plan.output_construction = .{ .list = list };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects list length from an unrelated entry parameter" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var list = switch (plan.output_construction.?) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    list.length = .{ .parameter = "mode" };
    plan.output_construction = .{ .list = list };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects a resource path outside normalized ownership" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-owned-record-nested-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    if (plan.contract.ownership.leaves.len != 1) return error.TestUnexpectedResult;
    var leaf = plan.contract.ownership.leaves[0];
    const wrong_path = [_][]const u8{ "inner", "other" };
    leaf.path = &wrong_path;
    const leaves = [_]producer_contract.OwnershipLeaf{leaf};
    plan.contract.ownership.leaves = &leaves;

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction rejects generated index arithmetic overflow" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var list = switch (plan.output_construction.?) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const index = manifest.ProducerOutputScalar{ .index = {} };
    const maximum = manifest.ProducerOutputScalar{ .literal = .{
        .core_type = "i32",
        .bits = std.math.maxInt(u32),
    } };
    const multiply = manifest.ProducerOutputScalar{ .multiply = .{
        .left = &index,
        .right = &maximum,
    } };
    const one = manifest.ProducerOutputScalar{ .literal = .{ .core_type = "i32", .bits = 1 } };
    const add = manifest.ProducerOutputScalar{ .add = .{
        .left = &one,
        .right = &multiply,
    } };
    const element = manifest.ProducerOutputNode{ .scalar = add };
    list.element = &element;
    plan.output_construction = .{ .list = list };

    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "producer output construction supports conditional scalar expressions" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const when_true = manifest.ProducerOutputScalar{ .literal = .{ .core_type = "i32", .bits = 7 } };
    const when_false = manifest.ProducerOutputScalar{ .literal = .{ .core_type = "i32", .bits = 8 } };
    const conditional = manifest.ProducerOutputScalar{ .conditional = .{
        .parameter = "count",
        .equals = 1,
        .when_true = &when_true,
        .when_false = &when_false,
    } };
    const element = manifest.ProducerOutputNode{ .scalar = conditional };
    var list = switch (plan.output_construction.?) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    list.element = &element;
    plan.output_construction = .{ .list = list };

    try validate(&plan);
    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.eq") != null);
}

test "producer output construction supports expression list lengths" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-scalar-list-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var list = switch (plan.output_construction.?) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    list.length = .{ .expression = .{ .literal = .{ .core_type = "i32", .bits = 2 } } };
    plan.output_construction = .{ .list = list };

    try validate(&plan);
    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $output-list-length-0") != null);
}

test "batched output construction rejects sequence and batch-length drift" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-batched-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    var sequence = switch (plan.output_construction.?) {
        .stream_sequence => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const original_writes = sequence.writes;
    sequence.writes = sequence.writes[0..1];
    plan.output_construction = .{ .stream_sequence = sequence };
    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));

    sequence = switch (plan.output_construction.?) {
        .stream_sequence => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const first_list = switch (original_writes[0].*) {
        .list => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const wrong_length = manifest.ProducerOutputNode{ .list = .{
        .length = .{ .fixed = 1 },
        .element = first_list.element,
    } };
    const writes = [_]*const manifest.ProducerOutputNode{ &wrong_length, original_writes[1] };
    sequence.writes = &writes;
    plan.output_construction = .{ .stream_sequence = sequence };
    try std.testing.expectError(error.InvalidOutputConstruction, validate(&plan));
}

test "batched output construction emits one constructor branch per stream write" {
    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const source = try read_source("examples/p3-runtime/g6-2-batched-list-resource-producer.do");
    defer std.testing.allocator.free(source);
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
    defer plan.deinit();

    const wat = try emit_wat(std.testing.allocator, &plan);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $batch i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(i32.const 0)\n    i32.eq\n    if") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(i32.const 1)\n    i32.eq\n    if") != null);
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "call $producer-source"));
}

test "all registered producer descriptors have validated output construction" {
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

    var registry = try manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    var unsupported: usize = 0;
    for (fixtures) |path| {
        const source = try read_source(path);
        defer std.testing.allocator.free(source);
        const tokens = try lexer.tokenize(std.testing.allocator, source);
        defer std.testing.allocator.free(tokens);
        var plan = try producer_plan.ProducerPlan.analyze(std.testing.allocator, tokens, registry);
        defer plan.deinit();

        validate(&plan) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                std.debug.print("producer fixture {s} has no valid output construction: {s}\n", .{ path, @errorName(err) });
                unsupported += 1;
            },
        };
    }

    try std.testing.expectEqual(@as(usize, 0), unsupported);
}

fn read_source(path: []const u8) ![]u8 {
    return std.Io.Dir.cwd().readFileAlloc(std.testing.io, path, std.testing.allocator, .limited(1024 * 1024));
}
