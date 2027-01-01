const std = @import("std");
const facts = @import("codegen_component_producer_facts.zig");
const fragments = @import("codegen_component_producer_fragments.zig");
const producer_contract = @import("codegen_component_producer_contract.zig");
const state_ir = @import("codegen_component_producer_state_ir.zig");
const producer_plan = @import("codegen_component_producer_plan.zig");
const producer_payload_wat = @import("codegen_component_producer_payload_wat.zig");
const producer_construction = @import("codegen_component_producer_construction.zig");
const producer_stream_template = @import("codegen_component_producer_stream_template.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const manifest = @import("p3_async_manifest.zig");
const wit_abi_types = @import("wit_abi_types.zig");

pub const ProducerEmitError = error{ InvalidProducerPlan, OutOfMemory };

pub const PilotError = error{
    InvalidAdmission,
    InvalidIdentity,
    InvalidHash,
    InvalidMap,
    InvalidLifecycle,
    InvalidFragments,
    ByteParityMismatch,
    ArcRuntimeMarker,
    CanonicalGcReference,
    OutOfMemory,
};

pub const PilotFacts = struct {
    route_id: []const u8,
    descriptor_id: []const u8,
    contract: producer_contract.ProducerContract,
    frame_facts: facts.RouteFrameFacts,
    fragments: []const fragments.Fragment,
    golden_wat: []const u8,
};

pub const PilotInput = struct {
    facts: PilotFacts,
    canonical_wit_hash: []const u8,
    template_wat: []const u8,
};

pub const ContractEmitInput = struct {
    route_id: []const u8,
    descriptor_id: []const u8,
    contract: producer_contract.ProducerContract,
    frame_facts: facts.RouteFrameFacts,
    fragments: []const fragments.Fragment,
    template_wat: []const u8,
    canonical_wit_hash: []const u8,
};

pub fn emit_producer_wat(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    const temporary_allocator = scratch.allocator();

    try validate_producer_plan(plan);
    const route = facts.route_facts_from_contract(temporary_allocator, plan.contract) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
    const frame_map = state_ir.build_frame_map(.{
        .route_id = route.route_id,
        .descriptor_id = route.descriptor_id,
        .contract = plan.contract,
        .frame_facts = route,
    }) catch return error.InvalidProducerPlan;
    const lifecycle = state_ir.build_lifecycle_ir(plan.contract, frame_map) catch return error.InvalidProducerPlan;

    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    const root = payload.value_plan.nodes[0];
    const write_count = output_write_count(plan) orelse return error.InvalidProducerPlan;
    const tracker_offset = producer_construction.tracker_data_offset(plan) catch return error.InvalidProducerPlan;
    const tracker_area = for (route.frames) |frame| {
        if (frame.role == facts.FrameRole.construction_resource_tracker) break frame;
    } else null;
    if (plan.contract.ownership.leaves.len == 0) {
        if (tracker_area != null) return error.InvalidProducerPlan;
    } else {
        const area = tracker_area orelse return error.InvalidProducerPlan;
        if (area.offset != tracker_offset or area.width == 0 or area.width % 8 != 0 or
            @as(u64, area.offset) + area.width > route.frame_size)
        {
            return error.InvalidProducerPlan;
        }
    }
    if (lifecycle.group_count != write_count or write_count > 3 or
        64 + @as(u64, root.byte_size) * write_count > route.frame_size)
    {
        return error.InvalidProducerPlan;
    }
    const resource_aliases = try build_resource_drop_aliases(temporary_allocator, plan, payload.value_plan.resources);
    const resource_imports = try render_resource_imports(temporary_allocator, plan, resource_aliases);
    const partial_resource_drop_function = try render_partial_resource_drop_function(
        temporary_allocator,
        payload.value_plan.resources,
        resource_aliases,
    );
    const source_signature = try render_core_signature(temporary_allocator, plan.contract.source.core_params, plan.contract.source.core_results);
    const sink_signature = try render_core_signature(temporary_allocator, plan.sink_binding.core_params, plan.sink_binding.core_results);
    const stream_types = try render_stream_types(temporary_allocator, plan.stream);
    const entry_core_params = try render_entry_core_params(temporary_allocator, plan.entry_parameters);
    const source_import = try render_source_import(temporary_allocator, plan);
    const field_markers = try render_payload_markers(
        temporary_allocator,
        route,
        payload.value_plan,
        plan,
        lifecycle,
    );
    const payload_helpers = producer_payload_wat.emit(
        temporary_allocator,
        payload.value_plan,
        payload.measured,
        resource_aliases,
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
    const construction_helpers = producer_construction.emit_wat(temporary_allocator, plan) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
    const helpers = try join_text(temporary_allocator, payload_helpers, construction_helpers);
    const ownership_release = try render_ownership_release(temporary_allocator, plan, write_count, root.byte_size);
    const ownership_transfer = try render_ownership_transfer(temporary_allocator, plan, write_count, root.byte_size);
    const lifecycle_wrappers = try render_lifecycle_wrappers(temporary_allocator, lifecycle);
    const input_argument_params = try render_input_argument_params(temporary_allocator, plan.entry_parameters);
    const make_construction_arguments = try render_make_construction_arguments(temporary_allocator, plan.entry_parameters);
    const ownership_state = try render_guest_ownership_state(plan.contract.ownership.leaves.len);
    const entry_params = try render_entry_params(temporary_allocator, plan.entry_parameters);
    const control_mode = try render_control_mode(temporary_allocator, plan);
    const cancel_before_write = try render_cancel_modes(temporary_allocator, plan.cancellation.before_write_modes);
    const cancel_after_write = try render_cancel_modes(temporary_allocator, plan.cancellation.after_write_modes);
    const entry_frame_stores = try render_entry_frame_stores(temporary_allocator, plan, route);
    const make_record_arguments = try render_make_record_arguments(temporary_allocator, plan, write_count);
    const write_completion_helper = try render_write_completion_helper(temporary_allocator, write_count);
    const write_failure_helper = try render_write_failure_helper(temporary_allocator);
    const current_payload_address = try render_current_payload_address(temporary_allocator, root.byte_size);
    const input_admission_check = try render_input_admission_check(temporary_allocator, plan);
    const mode_error_code_function = try render_mode_error_code_function(temporary_allocator, plan.mode_error_codes);
    const replacements = [_]TemplateReplacement{
        .{ .marker = "@SOURCE_SIGNATURE@", .value = source_signature },
        .{ .marker = "@SINK_SIGNATURE@", .value = sink_signature },
        .{ .marker = "@STREAM_TYPES@", .value = stream_types },
        .{ .marker = "@ENTRY_CORE_PARAMS@", .value = entry_core_params },
        .{ .marker = "@RESOURCE_IMPORTS@", .value = resource_imports },
        .{ .marker = "@PARTIAL_RESOURCE_DROP_FUNCTION@", .value = partial_resource_drop_function },
        .{ .marker = "@SOURCE_IMPORT@", .value = source_import },
        .{ .marker = "@SINK_MODULE@", .value = plan.contract.sink.module },
        .{ .marker = "@SINK_ASYNC_IMPORT@", .value = plan.sink_async_import_name },
        .{ .marker = "@STREAM_NEW_IMPORT@", .value = plan.stream.new.import_name },
        .{ .marker = "@STREAM_CANCEL_READ_IMPORT@", .value = plan.stream.cancel_read.import_name },
        .{ .marker = "@STREAM_CANCEL_WRITE_IMPORT@", .value = plan.stream.cancel_write.import_name },
        .{ .marker = "@STREAM_DROP_READABLE_IMPORT@", .value = plan.stream.drop_readable.import_name },
        .{ .marker = "@STREAM_DROP_WRITABLE_IMPORT@", .value = plan.stream.drop_writable.import_name },
        .{ .marker = "@STREAM_READ_IMPORT@", .value = plan.stream.read.import_name },
        .{ .marker = "@STREAM_WRITE_IMPORT@", .value = plan.stream.write.import_name },
        .{ .marker = "@FRAME_SIZE@", .value = try render_u32(temporary_allocator, route.frame_size) },
        .{ .marker = "@SIZE@", .value = try render_u32(temporary_allocator, root.byte_size) },
        .{ .marker = "@ALIGNMENT@", .value = try render_u32(temporary_allocator, root.alignment) },
        .{ .marker = "@FIELD_MARKERS@", .value = field_markers },
        .{ .marker = "@STREAM_CAPACITY@", .value = try render_u32(temporary_allocator, plan.contract.sink.capacity) },
        .{ .marker = "@NODES@", .value = try render_usize(temporary_allocator, payload.value_plan.nodes.len) },
        .{ .marker = "@HELPERS@", .value = helpers },
        .{ .marker = "@OWNERSHIP_RELEASE_FUNCTION@", .value = ownership_release },
        .{ .marker = "@OWNERSHIP_TRANSFER_FUNCTION@", .value = ownership_transfer },
        .{ .marker = "@LIFECYCLE_WRAPPERS@", .value = lifecycle_wrappers },
        .{ .marker = "@WRITE_COMPLETION_HELPER@", .value = write_completion_helper },
        .{ .marker = "@WRITE_FAILURE_HELPER@", .value = write_failure_helper },
        .{ .marker = "@CURRENT_PAYLOAD_ADDRESS@", .value = current_payload_address },
        .{ .marker = "@INPUT_ARGUMENT_PARAMS@", .value = input_argument_params },
        .{ .marker = "@MAKE_CONSTRUCTION_ARGUMENTS@", .value = make_construction_arguments },
        .{ .marker = "@SET_GUEST_OWNERSHIP_STATE@", .value = ownership_state },
        .{ .marker = "@STREAM_WRITE_COUNT@", .value = "1" },
        .{ .marker = "@ENTRY_PARAMS@", .value = entry_params },
        .{ .marker = "@CONTROL_MODE_SET@", .value = control_mode },
        .{ .marker = "@CANCEL_BEFORE_WRITE@", .value = cancel_before_write },
        .{ .marker = "@CANCEL_AFTER_WRITE@", .value = cancel_after_write },
        .{ .marker = "@CANCELLATION_RESULT@", .value = switch (plan.cancellation.result) {
            .ok => "(i32.const 0) (i32.const 0)",
            .pipe => "(i32.const 1) (i32.const 1)",
        } },
        .{ .marker = "@ENTRY_FRAME_STORES@", .value = entry_frame_stores },
        .{ .marker = "@MAKE_RECORD_ARGUMENT_VALUES@", .value = make_record_arguments },
        .{ .marker = "@INPUT_ADMISSION_CHECK@", .value = input_admission_check },
        .{ .marker = "@MODE_ERROR_CODE_FUNCTION@", .value = mode_error_code_function },
    };
    const rendered = try render_template(temporary_allocator, producer_stream_template.source, &replacements);
    return allocator.dupe(u8, rendered) catch return error.OutOfMemory;
}

pub fn emit_producer_component_wit(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    try validate_producer_plan_metadata(plan);
    if (manifest.recursive_producer_variant_wit(plan.descriptor_id)) |wit_source| {
        return allocator.dupe(u8, wit_source) catch return error.OutOfMemory;
    }
    var scratch = std.heap.ArenaAllocator.init(allocator);
    defer scratch.deinit();
    return render_producer_wit(allocator, scratch.allocator(), plan) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
}

const WitNameList = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList([]const u8) = .empty,

    fn deinit(self: *WitNameList) void {
        self.items.deinit(self.allocator);
    }

    fn contains(self: WitNameList, name: []const u8) bool {
        for (self.items.items) |item| {
            if (std.mem.eql(u8, item, name)) return true;
        }
        return false;
    }

    fn append(self: *WitNameList, name: []const u8) ProducerEmitError!void {
        if (self.contains(name)) return;
        self.items.append(self.allocator, name) catch return error.OutOfMemory;
    }
};

fn render_producer_wit(
    allocator: std.mem.Allocator,
    temporary_allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    const source_result = try render_do_wit_type(temporary_allocator, plan.source_result_type, plan);
    const sink_result = try render_do_wit_type(temporary_allocator, plan.sink_result_type, plan);
    if (!std.mem.startsWith(u8, sink_result, "result<") or
        std.mem.indexOf(u8, sink_result, "error-code") == null)
    {
        return error.InvalidProducerPlan;
    }

    var type_names = WitNameList{ .allocator = temporary_allocator };
    defer type_names.deinit();
    var declared_names = WitNameList{ .allocator = temporary_allocator };
    defer declared_names.deinit();
    try type_names.append("error-code");
    try declared_names.append("error-code");

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.print("package {s};\n\ninterface types {{\n", .{plan.wit.package}) catch return error.OutOfMemory;
    try render_error_code_type(temporary_allocator, &writer.writer, plan.source_tokens);
    try render_resource_types(
        temporary_allocator,
        &writer.writer,
        payload.value_plan.resources,
        &type_names,
        &declared_names,
    );
    try render_named_payload_types(
        temporary_allocator,
        &writer.writer,
        payload.source_type,
        plan.stream.element,
        plan.source_tokens,
        plan,
        &type_names,
        &declared_names,
    );
    writer.writer.writeAll("}\n\n") catch return error.OutOfMemory;

    if (plan.source_binding) |source| {
        const source_names = try referenced_wit_names(temporary_allocator, source_result, type_names);
        defer temporary_allocator.free(source_names);
        const source_parameter_count: usize = 1;
        writer.writer.writeAll("interface source {\n") catch return error.OutOfMemory;
        try write_wit_use_list(&writer.writer, source_names);
        try write_source_wit_function(
            temporary_allocator,
            &writer.writer,
            source.member,
            source_parameter_count,
            source_result,
        );
        writer.writer.writeAll("}\n\n") catch return error.OutOfMemory;
    }

    const sink_names = try referenced_wit_names(temporary_allocator, plan.stream.element, type_names);
    defer temporary_allocator.free(sink_names);
    const rendered_stream_element = try render_do_wit_type(temporary_allocator, plan.stream.element, plan);
    var sink_use_names = std.ArrayList([]const u8).empty;
    defer sink_use_names.deinit(temporary_allocator);
    const recursive_descriptor = std.mem.indexOf(u8, plan.descriptor_id, "recursive-producer") != null;
    if (recursive_descriptor) {
        for (sink_names) |name| try append_unique_name(temporary_allocator, &sink_use_names, name);
        try append_unique_name(temporary_allocator, &sink_use_names, "error-code");
    } else {
        try append_unique_name(temporary_allocator, &sink_use_names, "error-code");
        for (sink_names) |name| try append_unique_name(temporary_allocator, &sink_use_names, name);
        std.mem.sort([]const u8, sink_use_names.items, {}, less_wit_name);
    }

    writer.writer.print("interface {s} {{\n", .{plan.wit.interface}) catch return error.OutOfMemory;
    try write_wit_use_list(&writer.writer, sink_use_names.items);
    const multiline_operation = switch (payload.source_type.kind()) {
        .record, .option, .result, .variant => true,
        else => false,
    };
    if (multiline_operation) {
        writer.writer.print(
            "  {s}: async func(\n    {s}: stream<{s}>\n  ) -> {s};\n",
            .{ plan.wit.operation, plan.wit.parameter, rendered_stream_element, sink_result },
        ) catch return error.OutOfMemory;
    } else {
        writer.writer.print(
            "  {s}: async func({s}: stream<{s}>) -> {s};\n",
            .{ plan.wit.operation, plan.wit.parameter, rendered_stream_element, sink_result },
        ) catch return error.OutOfMemory;
    }
    writer.writer.writeAll("}\n\n") catch return error.OutOfMemory;

    const world_name = plan.wit.world;
    const entry_name = try source_identifier_to_wit(temporary_allocator, plan.entry_function_name);
    writer.writer.print("world {s} {{\n  use types.{{error-code}};\n", .{world_name}) catch return error.OutOfMemory;
    if (plan.source_binding != null) writer.writer.writeAll("  import source;\n") catch return error.OutOfMemory;
    writer.writer.print("  import {s};\n  export {s}: async func", .{ plan.wit.interface, entry_name }) catch return error.OutOfMemory;
    if (plan.entry_parameters.len == 1) {
        const parameter = plan.entry_parameters[0];
        const name = try source_identifier_to_wit(temporary_allocator, parameter.name);
        const core_type = core_type_to_wit(parameter.core_type) orelse return error.InvalidProducerPlan;
        writer.writer.print("({s}: {s})", .{ name, core_type }) catch return error.OutOfMemory;
    } else {
        writer.writer.writeByte('(') catch return error.OutOfMemory;
        for (plan.entry_parameters, 0..) |parameter, index| {
            const name = try source_identifier_to_wit(temporary_allocator, parameter.name);
            const core_type = core_type_to_wit(parameter.core_type) orelse return error.InvalidProducerPlan;
            if (index == 0) {
                writer.writer.writeByte('\n') catch return error.OutOfMemory;
            } else {
                writer.writer.writeAll(",\n") catch return error.OutOfMemory;
            }
            writer.writer.print("    {s}: {s}", .{ name, core_type }) catch return error.OutOfMemory;
        }
        if (plan.entry_parameters.len != 0) {
            writer.writer.writeAll("\n  )") catch return error.OutOfMemory;
        } else {
            writer.writer.writeByte(')') catch return error.OutOfMemory;
        }
    }
    writer.writer.print(" -> {s};\n}}\n", .{sink_result}) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_error_code_type(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    tokens: []const @import("lexer.zig").Token,
) ProducerEmitError!void {
    var variants: std.ArrayList([]const u8) = .empty;
    defer variants.deinit(allocator);
    var source_line: ?usize = null;
    for (tokens, 0..) |token, index| {
        if (token.kind != .ident or index + 2 >= tokens.len or
            !std.mem.eql(u8, tokens[index + 1].lexeme, "error") or
            !std.mem.eql(u8, tokens[index + 2].lexeme, "=")) continue;
        source_line = token.line;
        var cursor = index + 3;
        while (cursor < tokens.len and tokens[cursor].line == token.line) : (cursor += 1) {
            if (tokens[cursor].kind != .ident) continue;
            const name = source_identifier_to_wit(allocator, tokens[cursor].lexeme) catch
                return error.OutOfMemory;
            variants.append(allocator, name) catch return error.OutOfMemory;
        }
        break;
    }
    if (source_line == null or variants.items.len == 0) return error.InvalidProducerPlan;
    out.writeAll("  enum error-code { ") catch return error.OutOfMemory;
    for (variants.items, 0..) |variant, index| {
        if (index != 0) out.writeAll(", ") catch return error.OutOfMemory;
        out.writeAll(variant) catch return error.OutOfMemory;
    }
    out.writeAll(" }\n") catch return error.OutOfMemory;
}

fn render_resource_types(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    resources: []const @import("codegen_component_value_plan.zig").ResourceLeaf,
    type_names: *WitNameList,
    declared_names: *WitNameList,
) ProducerEmitError!void {
    for (resources) |resource| {
        const name = try source_identifier_to_wit(allocator, resource.type_name);
        if (!valid_wit_identifier(name)) return error.InvalidProducerPlan;
        if (declared_names.contains(name)) continue;
        try type_names.append(name);
        try declared_names.append(name);
        out.print("  resource {s} {{}}\n", .{name}) catch return error.OutOfMemory;
    }
}

fn render_named_payload_types(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    source_type: *const wit_abi_types.AbiType,
    wit_type: []const u8,
    source_tokens: []const @import("lexer.zig").Token,
    plan: *const producer_plan.ProducerPlan,
    type_names: *WitNameList,
    declared_names: *WitNameList,
) ProducerEmitError!void {
    try append_named_payload_type(
        allocator,
        out,
        source_type,
        wit_type,
        source_tokens,
        plan,
        type_names,
        declared_names,
        0,
    );
}

fn append_named_payload_type(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    source_type: *const wit_abi_types.AbiType,
    wit_type: []const u8,
    source_tokens: []const @import("lexer.zig").Token,
    plan: *const producer_plan.ProducerPlan,
    type_names: *WitNameList,
    declared_names: *WitNameList,
    depth: usize,
) ProducerEmitError!void {
    if (depth >= 64) return error.InvalidProducerPlan;
    switch (source_type.kind()) {
        .record => {
            if (!valid_wit_identifier(wit_type)) return error.InvalidProducerPlan;
            if (declared_names.contains(wit_type)) return;
            const declaration = (try find_do_record_declaration(allocator, source_tokens, wit_type)) orelse
                return error.InvalidProducerPlan;
            const fields = source_type.record_field_count() orelse return error.InvalidProducerPlan;
            if (fields != declaration.fields.len) return error.InvalidProducerPlan;
            const rendered_fields = allocator.alloc([]const u8, fields) catch return error.OutOfMemory;
            for (0..fields) |index| {
                const field = source_type.record_field_at(index) orelse return error.InvalidProducerPlan;
                const source_field_type = try record_field_source_type(allocator, source_tokens, declaration, field.name);
                rendered_fields[index] = try render_do_wit_type(allocator, source_field_type, plan);
                try append_named_payload_type(
                    allocator,
                    out,
                    field.value,
                    rendered_fields[index],
                    source_tokens,
                    plan,
                    type_names,
                    declared_names,
                    depth + 1,
                );
            }
            try type_names.append(wit_type);
            try declared_names.append(wit_type);
            const single_field = if (fields == 1) source_type.record_field_at(0) else null;
            if (depth == 0 and single_field != null and single_field.?.value.kind() == .resource) {
                const field = single_field.?;
                const field_name = try source_identifier_to_wit(allocator, field.name);
                out.print("  record {s} {{ {s}: ", .{ wit_type, field_name }) catch return error.OutOfMemory;
                try write_wit_abi_type(out, allocator, field.value, rendered_fields[0]);
                out.writeAll(" }\n") catch return error.OutOfMemory;
            } else {
                out.print("  record {s} {{\n", .{wit_type}) catch return error.OutOfMemory;
                for (0..fields) |index| {
                    const field = source_type.record_field_at(index) orelse return error.InvalidProducerPlan;
                    const field_name = try source_identifier_to_wit(allocator, field.name);
                    out.print("    {s}: ", .{field_name}) catch return error.OutOfMemory;
                    try write_wit_abi_type(out, allocator, field.value, rendered_fields[index]);
                    out.writeAll(",\n") catch return error.OutOfMemory;
                }
                out.writeAll("  }\n") catch return error.OutOfMemory;
            }
        },
        .variant => {
            if (!valid_wit_identifier(wit_type)) return error.InvalidProducerPlan;
            if (declared_names.contains(wit_type)) return;
            const case_count = source_type.variant_case_count() orelse return error.InvalidProducerPlan;
            for (0..case_count) |index| {
                const variant_case = source_type.variant_case_at(index) orelse return error.InvalidProducerPlan;
                if (variant_case.payload) |payload| {
                    const case_name = try source_identifier_to_wit(allocator, variant_case.name);
                    try append_named_payload_type(
                        allocator,
                        out,
                        payload,
                        case_name,
                        source_tokens,
                        plan,
                        type_names,
                        declared_names,
                        depth + 1,
                    );
                }
            }
            try type_names.append(wit_type);
            try declared_names.append(wit_type);
            out.print("  variant {s} {{\n", .{wit_type}) catch return error.OutOfMemory;
            for (0..case_count) |index| {
                const variant_case = source_type.variant_case_at(index) orelse return error.InvalidProducerPlan;
                const case_name = try source_identifier_to_wit(allocator, variant_case.name);
                if (variant_case.payload) |payload| {
                    out.print("    {s}(", .{case_name}) catch return error.OutOfMemory;
                    try write_wit_abi_type(out, allocator, payload, case_name);
                    out.writeAll("),\n") catch return error.OutOfMemory;
                } else {
                    out.print("    {s},\n", .{case_name}) catch return error.OutOfMemory;
                }
            }
            out.writeAll("  }\n") catch return error.OutOfMemory;
        },
        .option, .list => {
            const constructor: []const u8 = if (source_type.kind() == .option) "option" else "list";
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            const open = std.mem.indexOfScalar(u8, wit_type, '<') orelse return error.InvalidProducerPlan;
            if (arguments.len != 1 or !std.mem.eql(u8, wit_type[0..open], constructor)) {
                return error.InvalidProducerPlan;
            }
            const child = if (source_type.kind() == .option)
                source_type.option_value() orelse return error.InvalidProducerPlan
            else
                source_type.list_element() orelse return error.InvalidProducerPlan;
            try append_named_payload_type(allocator, out, child, arguments[0], source_tokens, plan, type_names, declared_names, depth + 1);
        },
        .tuple => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            const count = source_type.tuple_element_count() orelse return error.InvalidProducerPlan;
            if (arguments.len != count) return error.InvalidProducerPlan;
            for (0..count) |index| {
                const child = source_type.tuple_element_at(index) orelse return error.InvalidProducerPlan;
                try append_named_payload_type(allocator, out, child, arguments[index], source_tokens, plan, type_names, declared_names, depth + 1);
            }
        },
        .result => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            if (arguments.len != 2) return error.InvalidProducerPlan;
            const ok = source_type.result_ok();
            const err = source_type.result_err();
            if (ok) |child| try append_named_payload_type(allocator, out, child, arguments[0], source_tokens, plan, type_names, declared_names, depth + 1);
            if (err) |child| try append_named_payload_type(allocator, out, child, arguments[1], source_tokens, plan, type_names, declared_names, depth + 1);
        },
        .map => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            if (arguments.len != 2) return error.InvalidProducerPlan;
            try append_named_payload_type(allocator, out, source_type.map_key() orelse return error.InvalidProducerPlan, arguments[0], source_tokens, plan, type_names, declared_names, depth + 1);
            try append_named_payload_type(allocator, out, source_type.map_value() orelse return error.InvalidProducerPlan, arguments[1], source_tokens, plan, type_names, declared_names, depth + 1);
        },
        .unit, .scalar, .text, .resource => {},
    }
}

fn write_wit_abi_type(
    out: *std.Io.Writer,
    allocator: std.mem.Allocator,
    source_type: *const wit_abi_types.AbiType,
    wit_type: []const u8,
) ProducerEmitError!void {
    switch (source_type.kind()) {
        .unit => out.writeAll("_") catch return error.OutOfMemory,
        .scalar => {
            const name = scalar_wit_name(source_type.scalar_kind() orelse return error.InvalidProducerPlan);
            out.writeAll(name) catch return error.OutOfMemory;
        },
        .text => out.writeAll("string") catch return error.OutOfMemory,
        .resource => {
            const mode = source_type.resource_mode() orelse return error.InvalidProducerPlan;
            const name = source_type.resource_name() orelse return error.InvalidProducerPlan;
            const wit_name = try source_identifier_to_wit(allocator, name);
            out.writeAll(if (mode == .own) "own<" else "borrow<") catch return error.OutOfMemory;
            out.writeAll(wit_name) catch return error.OutOfMemory;
            out.writeAll(">") catch return error.OutOfMemory;
        },
        .record, .variant => {
            if (!valid_wit_identifier(wit_type)) return error.InvalidProducerPlan;
            out.writeAll(wit_type) catch return error.OutOfMemory;
        },
        .option, .list => {
            const constructor: []const u8 = if (source_type.kind() == .option) "option" else "list";
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            if (arguments.len != 1) return error.InvalidProducerPlan;
            out.print("{s}<", .{constructor}) catch return error.OutOfMemory;
            const child = if (source_type.kind() == .option)
                source_type.option_value() orelse return error.InvalidProducerPlan
            else
                source_type.list_element() orelse return error.InvalidProducerPlan;
            try write_wit_abi_type(out, allocator, child, arguments[0]);
            out.writeAll(">") catch return error.OutOfMemory;
        },
        .tuple => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            const count = source_type.tuple_element_count() orelse return error.InvalidProducerPlan;
            if (arguments.len != count) return error.InvalidProducerPlan;
            out.writeAll("tuple<") catch return error.OutOfMemory;
            for (0..count) |index| {
                if (index != 0) out.writeAll(", ") catch return error.OutOfMemory;
                try write_wit_abi_type(out, allocator, source_type.tuple_element_at(index) orelse return error.InvalidProducerPlan, arguments[index]);
            }
            out.writeAll(">") catch return error.OutOfMemory;
        },
        .result => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            if (arguments.len != 2) return error.InvalidProducerPlan;
            out.writeAll("result<") catch return error.OutOfMemory;
            if (source_type.result_ok()) |child| try write_wit_abi_type(out, allocator, child, arguments[0]) else out.writeAll("_") catch return error.OutOfMemory;
            out.writeAll(", ") catch return error.OutOfMemory;
            if (source_type.result_err()) |child| try write_wit_abi_type(out, allocator, child, arguments[1]) else out.writeAll("_") catch return error.OutOfMemory;
            out.writeAll(">") catch return error.OutOfMemory;
        },
        .map => {
            const arguments = try split_wit_type_arguments(allocator, wit_type);
            defer allocator.free(arguments);
            if (arguments.len != 2) return error.InvalidProducerPlan;
            out.writeAll("map<") catch return error.OutOfMemory;
            try write_wit_abi_type(out, allocator, source_type.map_key() orelse return error.InvalidProducerPlan, arguments[0]);
            out.writeAll(", ") catch return error.OutOfMemory;
            try write_wit_abi_type(out, allocator, source_type.map_value() orelse return error.InvalidProducerPlan, arguments[1]);
            out.writeAll(">") catch return error.OutOfMemory;
        },
    }
}

const direct_route_id = "owned-record-direct";
const direct_descriptor_id = "do:g6-2-owned-record-producer@0.1.0";
const direct_source_module = "do:g6-2-owned-record-producer/source@0.1.0";
const direct_sink_module = "do:g6-2-owned-record-producer/sink@0.1.0";

pub fn emit_pilot_wat(allocator: std.mem.Allocator, input: PilotInput) PilotError![]u8 {
    try validate_identity_and_hash(input);
    try validate_direct_admission(input.facts.contract);
    if (!facts.route_facts_equal(input.facts.frame_facts, facts.direct_route_facts())) return error.InvalidAdmission;

    const assembled = try emit_contract_wat(allocator, .{
        .route_id = input.facts.route_id,
        .descriptor_id = input.facts.descriptor_id,
        .contract = input.facts.contract,
        .frame_facts = input.facts.frame_facts,
        .fragments = input.facts.fragments,
        .template_wat = input.template_wat,
        .canonical_wit_hash = input.canonical_wit_hash,
    });
    errdefer allocator.free(assembled);

    if (!std.mem.eql(u8, assembled, input.facts.golden_wat)) return error.ByteParityMismatch;
    return assembled;
}

pub fn emit_contract_wat(allocator: std.mem.Allocator, input: ContractEmitInput) PilotError![]u8 {
    if (input.route_id.len == 0 or input.descriptor_id.len == 0 or
        !std.mem.eql(u8, input.route_id, input.frame_facts.route_id) or
        !std.mem.eql(u8, input.descriptor_id, input.frame_facts.descriptor_id) or
        !std.mem.eql(u8, input.descriptor_id, input.contract.descriptor_id))
    {
        return error.InvalidIdentity;
    }
    if (input.canonical_wit_hash.len == 0) return error.InvalidHash;
    const contract_hash = input.contract.descriptor_hash orelse return error.InvalidHash;
    if (!std.mem.eql(u8, input.canonical_wit_hash, contract_hash)) return error.InvalidHash;
    for (input.contract.ownership.leaves) |leaf| {
        if (leaf.variant_guards.len != 0) return error.InvalidLifecycle;
    }

    const map = state_ir.build_frame_map(.{
        .route_id = input.route_id,
        .descriptor_id = input.descriptor_id,
        .contract = input.contract,
        .frame_facts = input.frame_facts,
    }) catch return error.InvalidMap;
    const lifecycle = state_ir.build_lifecycle_ir(input.contract, map) catch return error.InvalidLifecycle;

    validate_fragment_marker_ownership(input.fragments, map) catch return error.InvalidFragments;
    const assembled = fragments.assemble_with_lifecycle(allocator, input.template_wat, input.fragments, lifecycle) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.LifecycleMismatch => return error.InvalidLifecycle,
        else => return error.InvalidFragments,
    };
    errdefer allocator.free(assembled);

    if (std.mem.indexOf(u8, assembled, "__arc_") != null) return error.ArcRuntimeMarker;
    if (contains_canonical_gc_reference(assembled)) {
        return error.CanonicalGcReference;
    }
    return assembled;
}

fn validate_identity_and_hash(input: PilotInput) PilotError!void {
    if (!std.mem.eql(u8, input.facts.route_id, direct_route_id) or
        !std.mem.eql(u8, input.facts.descriptor_id, direct_descriptor_id) or
        !std.mem.eql(u8, input.facts.contract.descriptor_id, direct_descriptor_id) or
        !std.mem.eql(u8, input.facts.frame_facts.route_id, direct_route_id) or
        !std.mem.eql(u8, input.facts.frame_facts.descriptor_id, direct_descriptor_id))
    {
        return error.InvalidIdentity;
    }
    if (input.canonical_wit_hash.len == 0 or !std.mem.eql(u8, input.canonical_wit_hash, facts.direct_descriptor_hash)) return error.InvalidHash;
    const contract_hash = input.facts.contract.descriptor_hash orelse return error.InvalidHash;
    if (!std.mem.eql(u8, contract_hash, facts.direct_descriptor_hash) or
        !std.mem.eql(u8, input.canonical_wit_hash, contract_hash)) return error.InvalidHash;
}

fn validate_fragment_marker_ownership(fragment_table: []const fragments.Fragment, map: state_ir.CanonicalFrameMap) PilotError!void {
    for (fragment_table) |fragment| {
        for (fragment.required_markers) |required| {
            if (fragment.kind != .payload or count_marker_owners(fragment_table, required) != 1 or
                !marker_matches_fact(required, map.markers)) return error.InvalidFragments;
        }
    }
    for (map.markers) |marker| {
        var owner_count: usize = 0;
        for (fragment_table) |fragment| {
            for (fragment.required_markers) |required| {
                if (marker_matches_name(required, marker.name)) owner_count += 1;
            }
        }
        if (owner_count != 1) return error.InvalidFragments;
    }
}

fn count_marker_owners(fragment_table: []const fragments.Fragment, required: []const u8) usize {
    var count: usize = 0;
    for (fragment_table) |fragment| {
        for (fragment.required_markers) |candidate| {
            if (std.mem.eql(u8, candidate, required)) count += 1;
        }
    }
    return count;
}

fn marker_matches_fact(required: []const u8, markers: []const facts.MarkerBinding) bool {
    for (markers) |marker| if (marker_matches_name(required, marker.name)) {
        if (marker.expected_value) |expected| {
            const prefix_len = marker.name.len + 2;
            return required.len == prefix_len + 1 + expected.len and required[prefix_len] == ' ' and
                marker_matches_name(required, marker.name) and
                std.mem.eql(u8, required[prefix_len + 1 ..], expected);
        }
        return required.len == marker.name.len + 2;
    };
    return false;
}

fn marker_matches_name(required: []const u8, name: []const u8) bool {
    return required.len >= name.len + 2 and required[0] == '[' and
        required[name.len + 1] == ']' and std.mem.eql(u8, required[1 .. name.len + 1], name);
}

fn validate_direct_admission(contract: producer_contract.ProducerContract) PilotError!void {
    if (!std.mem.eql(u8, contract.source.module, direct_source_module) or
        !std.mem.eql(u8, contract.source.import_name, "make-ticket") or
        !same_string_list(contract.source.core_params, &.{"i32"}) or
        !same_string_list(contract.source.core_results, &.{"i32"}) or
        !std.mem.eql(u8, contract.sink.module, direct_sink_module) or
        !std.mem.eql(u8, contract.sink.member, "consume-via-stream") or
        contract.sink.capacity != 1 or
        !std.mem.eql(u8, contract.sink.read_import, "[async-lower][stream-read-0]consume-via-stream") or
        !std.mem.eql(u8, contract.sink.write_import, "[async-lower][stream-write-0]consume-via-stream") or
        !std.mem.eql(u8, contract.sink.drop_import, "[stream-drop-writable-0]consume-via-stream"))
    {
        return error.InvalidAdmission;
    }

    const record = switch (contract.payload) {
        .record => |value| value,
        else => return error.InvalidAdmission,
    };
    if (!std.mem.eql(u8, record.name, "resource-entry") or record.byte_size != 4 or record.fields.len != 1 or
        !std.mem.eql(u8, record.fields[0].name, "ticket") or
        !std.mem.eql(u8, record.fields[0].core_type, "i32") or record.fields[0].offset != 0 or
        record.source_fields.len != 1 or !std.mem.eql(u8, record.source_fields[0].name, "ticket") or
        !std.mem.eql(u8, record.source_fields[0].source_type, "ticket") or
        record.source_fields[0].ownership != .own or record.source_fields[0].resource == null or
        !std.mem.eql(u8, record.source_fields[0].resource.?, "ticket") or
        record.source_fields[0].drop_import == null or
        !std.mem.eql(u8, record.source_fields[0].drop_import.?, "[resource-drop]ticket"))
    {
        return error.InvalidAdmission;
    }
    const has_expected_mode = switch (contract.input) {
        .runtime_mode => |policy| std.mem.eql(u8, policy.parameter, "u32"),
        else => false,
    };
    if (contract.ownership.leaves.len != 1 or contract.ownership.parents.len != 0 or
        contract.ownership.leaves[0].path.len != 1 or
        !std.mem.eql(u8, contract.ownership.leaves[0].path[0], "ticket") or
        !std.mem.eql(u8, contract.ownership.leaves[0].resource, "ticket") or
        contract.ownership.leaves[0].handle_offset != 0 or
        !std.mem.eql(u8, contract.ownership.leaves[0].drop_import, "[resource-drop]ticket") or
        contract.ownership.leaves[0].bit != 0 or contract.list_allocations.len != 0 or
        !has_expected_mode)
    {
        return error.InvalidAdmission;
    }
}

fn same_string_list(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_item, right_item| {
        if (!std.mem.eql(u8, left_item, right_item)) return false;
    }
    return true;
}

const TemplateReplacement = struct { marker: []const u8, value: []const u8 };

fn validate_producer_plan(plan: *const producer_plan.ProducerPlan) ProducerEmitError!void {
    try validate_producer_plan_metadata(plan);
    producer_construction.validate(plan) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
}

fn validate_producer_plan_metadata(plan: *const producer_plan.ProducerPlan) ProducerEmitError!void {
    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    if (plan.descriptor_id.len == 0 or plan.descriptor_hash.len != 64 or
        !std.mem.eql(u8, plan.descriptor_id, plan.contract.descriptor_id) or
        plan.contract.descriptor_hash == null or
        !std.mem.eql(u8, plan.descriptor_hash, plan.contract.descriptor_hash.?) or
        !is_lower_sha256(plan.descriptor_hash) or payload.value_plan.nodes.len == 0 or
        !std.mem.eql(u8, plan.wit.package, payload.value_plan.descriptor.package) or
        !std.mem.eql(u8, plan.wit.world, payload.value_plan.descriptor.world) or
        !std.mem.eql(u8, plan.wit.operation, plan.contract.sink.member) or
        !valid_wit_identifier(plan.wit.interface) or !valid_wit_identifier(plan.wit.operation) or
        !valid_wit_identifier(plan.wit.world) or !valid_wit_identifier(plan.wit.parameter) or
        !valid_do_identifier(plan.entry_function_name) or
        plan.sink_result_type.len == 0 or
        !package_interface_matches(plan.wit.package, plan.contract.sink.module, plan.wit.interface) or
        !std.mem.eql(u8, plan.sink_binding.member, plan.contract.sink.member) or
        !same_string_list(plan.sink_binding.core_params, &.{ "i32", "i32" }) or
        !same_string_list(plan.sink_binding.core_results, &.{"i32"}) or
        !matches_member_import(plan.sink_async_import_name, "[async-lower]", plan.contract.sink.member))
    {
        return error.InvalidProducerPlan;
    }
    for (plan.canonical_markers) |marker| if (!valid_producer_marker(marker)) return error.InvalidProducerPlan;

    for (plan.entry_parameters) |parameter| {
        if (!valid_do_identifier(parameter.name) or !std.mem.eql(u8, parameter.core_type, "i32")) {
            return error.InvalidProducerPlan;
        }
    }

    if (plan.source_binding) |source| {
        if (source.local_name.len == 0 or
            !std.mem.eql(u8, source.locator, plan.contract.source.module) or
            !std.mem.eql(u8, source.member, plan.contract.source.import_name) or
            !same_string_list(source.core_params, plan.contract.source.core_params) or
            !same_string_list(source.core_results, plan.contract.source.core_results) or
            !module_has_interface_suffix(source.locator, "source"))
        {
            return error.InvalidProducerPlan;
        }
    } else if (plan.source_result_type.len != 0 or
        !std.mem.eql(u8, plan.contract.source.module, plan.contract.sink.module) or
        !std.mem.eql(u8, plan.contract.source.import_name, plan.sink_async_import_name) or
        !same_string_list(plan.contract.source.core_params, plan.sink_binding.core_params) or
        !same_string_list(plan.contract.source.core_results, plan.sink_binding.core_results))
    {
        return error.InvalidProducerPlan;
    }

    try validate_stream_imports(plan);
}

fn measured_payload(contract: producer_contract.ProducerContract) ?producer_contract.PayloadPlan {
    return switch (contract.payload) {
        .measured => |payload| payload,
        else => null,
    };
}

fn is_lower_sha256(value: []const u8) bool {
    if (value.len != 64) return false;
    for (value) |character| if (!std.ascii.isHex(character) or std.ascii.isUpper(character)) return false;
    return true;
}

fn valid_producer_marker(value: []const u8) bool {
    if (!std.mem.startsWith(u8, value, "[producer-") or std.mem.indexOfScalar(u8, value, ']') == null) return false;
    for (value) |character| if (character == '\n' or character == '\r') return false;
    return true;
}

fn valid_wit_identifier(value: []const u8) bool {
    if (value.len == 0 or !std.ascii.isLower(value[0])) return false;
    for (value[1..]) |character| {
        if (!std.ascii.isLower(character) and !std.ascii.isDigit(character) and character != '-') return false;
    }
    return true;
}

fn valid_do_identifier(value: []const u8) bool {
    if (value.len == 0 or (!std.ascii.isAlphabetic(value[0]) and value[0] != '_')) return false;
    for (value[1..]) |character| {
        if (!std.ascii.isAlphanumeric(character) and character != '_') return false;
    }
    return true;
}

fn package_interface_matches(package: []const u8, module: []const u8, interface: []const u8) bool {
    const version_start = std.mem.lastIndexOfScalar(u8, package, '@') orelse return false;
    if (version_start == 0 or version_start + 1 == package.len) return false;
    const package_name = package[0..version_start];
    const version = package[version_start..];
    return module.len == package_name.len + 1 + interface.len + version.len and
        std.mem.eql(u8, module[0..package_name.len], package_name) and
        module[package_name.len] == '/' and
        std.mem.eql(u8, module[package_name.len + 1 .. package_name.len + 1 + interface.len], interface) and
        std.mem.eql(u8, module[package_name.len + 1 + interface.len ..], version);
}

fn module_has_interface_suffix(module: []const u8, interface: []const u8) bool {
    const at = std.mem.lastIndexOfScalar(u8, module, '@') orelse return false;
    const slash = std.mem.lastIndexOfScalar(u8, module[0..at], '/') orelse return false;
    return std.mem.eql(u8, module[slash + 1 .. at], interface) and at + 1 < module.len;
}

fn matches_member_import(value: []const u8, prefix: []const u8, member: []const u8) bool {
    return value.len == prefix.len + member.len and
        std.mem.eql(u8, value[0..prefix.len], prefix) and
        std.mem.eql(u8, value[prefix.len..], member);
}

fn validate_stream_imports(plan: *const producer_plan.ProducerPlan) ProducerEmitError!void {
    const operation = plan.contract.sink.member;
    if (!matches_member_import(plan.stream.new.import_name, "[stream-new-0]", operation) or
        !same_string_list(plan.stream.new.core_params, &.{}) or
        !same_string_list(plan.stream.new.core_results, &.{"i64"}) or
        !matches_member_import(plan.stream.cancel_read.import_name, "[stream-cancel-read-0]", operation) or
        !same_string_list(plan.stream.cancel_read.core_params, &.{"i32"}) or
        !same_string_list(plan.stream.cancel_read.core_results, &.{"i32"}) or
        !matches_member_import(plan.stream.cancel_write.import_name, "[stream-cancel-write-0]", operation) or
        !same_string_list(plan.stream.cancel_write.core_params, &.{"i32"}) or
        !same_string_list(plan.stream.cancel_write.core_results, &.{"i32"}) or
        !matches_member_import(plan.stream.drop_readable.import_name, "[stream-drop-readable-0]", operation) or
        !same_string_list(plan.stream.drop_readable.core_params, &.{"i32"}) or
        plan.stream.drop_readable.core_results.len != 0 or
        !matches_member_import(plan.stream.drop_writable.import_name, "[stream-drop-writable-0]", operation) or
        !same_string_list(plan.stream.drop_writable.core_params, &.{"i32"}) or
        plan.stream.drop_writable.core_results.len != 0 or
        !matches_member_import(plan.stream.read.import_name, "[async-lower][stream-read-0]", operation) or
        !same_string_list(plan.stream.read.core_params, &.{ "i32", "i32", "i32" }) or
        !same_string_list(plan.stream.read.core_results, &.{"i32"}) or
        !matches_member_import(plan.stream.write.import_name, "[async-lower][stream-write-0]", operation) or
        !same_string_list(plan.stream.write.core_params, &.{ "i32", "i32", "i32" }) or
        !same_string_list(plan.stream.write.core_results, &.{"i32"}))
    {
        return error.InvalidProducerPlan;
    }
}

fn render_core_signature(
    allocator: std.mem.Allocator,
    params: []const []const u8,
    results: []const []const u8,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (params) |parameter| {
        if (!valid_core_type(parameter)) return error.InvalidProducerPlan;
        writer.writer.print("(param {s})", .{parameter}) catch return error.OutOfMemory;
    }
    for (results) |result| {
        if (!valid_core_type(result)) return error.InvalidProducerPlan;
        writer.writer.print(" (result {s})", .{result}) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn valid_core_type(value: []const u8) bool {
    return std.mem.eql(u8, value, "i32") or std.mem.eql(u8, value, "i64") or
        std.mem.eql(u8, value, "f32") or std.mem.eql(u8, value, "f64");
}

fn render_stream_types(allocator: std.mem.Allocator, stream: manifest.StreamCanonical) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    try write_stream_type(&writer.writer, "stream-new", stream.new);
    try write_stream_type(&writer.writer, "stream-cancel-read", stream.cancel_read);
    try write_stream_type(&writer.writer, "stream-cancel-write", stream.cancel_write);
    try write_stream_type(&writer.writer, "stream-drop-readable", stream.drop_readable);
    try write_stream_type(&writer.writer, "stream-drop-writable", stream.drop_writable);
    try write_stream_type(&writer.writer, "stream-read", stream.read);
    try write_stream_type(&writer.writer, "stream-write", stream.write);
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn write_stream_type(out: *std.Io.Writer, name: []const u8, operation: manifest.StreamOperation) ProducerEmitError!void {
    out.print("  (type ${s} (func", .{name}) catch return error.OutOfMemory;
    for (operation.core_params) |parameter| {
        if (!valid_core_type(parameter)) return error.InvalidProducerPlan;
        out.print(" (param {s})", .{parameter}) catch return error.OutOfMemory;
    }
    for (operation.core_results) |result| {
        if (!valid_core_type(result)) return error.InvalidProducerPlan;
        out.print(" (result {s})", .{result}) catch return error.OutOfMemory;
    }
    out.writeAll("))\n") catch return error.OutOfMemory;
}

fn render_entry_core_params(
    allocator: std.mem.Allocator,
    parameters: []const producer_plan.ProducerEntryParameter,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (parameters) |parameter| writer.writer.print("(param {s})", .{parameter.core_type}) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_entry_params(
    allocator: std.mem.Allocator,
    parameters: []const producer_plan.ProducerEntryParameter,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (parameters, 0..) |parameter, index| {
        writer.writer.print("(param $entry-{d} {s})", .{ index, parameter.core_type }) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_input_argument_params(
    allocator: std.mem.Allocator,
    parameters: []const producer_plan.ProducerEntryParameter,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (parameters, 0..) |parameter, index| {
        writer.writer.print(" (param $input-{d} {s})", .{ index, parameter.core_type }) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_make_construction_arguments(
    allocator: std.mem.Allocator,
    parameters: []const producer_plan.ProducerEntryParameter,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (parameters, 0..) |_, index| {
        writer.writer.print("    (local.get $input-{d})\n", .{index}) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_make_record_arguments(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    write_count: usize,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (0..write_count) |batch_index| {
        writer.writer.writeAll("    (local.get $frame)\n    (local.get $mode)\n") catch return error.OutOfMemory;
        writer.writer.print("    (i32.const {d})\n", .{batch_index}) catch return error.OutOfMemory;
        for (plan.entry_parameters, 0..) |_, index| {
            writer.writer.print("    (local.get $entry-{d})\n", .{index}) catch return error.OutOfMemory;
        }
        writer.writer.writeAll(
            "    call $make-record\n    local.tee $status\n    i32.eqz\n    if\n    else\n      (local.get $frame)\n      (i32.const 1)\n      (local.get $status)\n      (i32.const -2)\n      i32.eq\n      if (result i32)\n        (i32.const 0)\n      else\n        (i32.const 2)\n      end\n      call $cleanup\n      return\n    end\n",
        ) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_control_mode(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    const role: manifest.ProducerEntryRole = switch (plan.contract.input) {
        .runtime_mode, .batch, .parameterized_pair => .mode,
        .runtime_count => .count,
        .none => {
            if (plan.cancellation.before_write_modes.len != 0 or plan.cancellation.after_write_modes.len != 0) {
                return error.InvalidProducerPlan;
            }
            return allocator.dupe(u8, "    (i32.const 0)\n    local.set $mode\n") catch return error.OutOfMemory;
        },
    };

    const index = for (plan.entry_parameters, 0..) |parameter, parameter_index| {
        if (parameter.role == role) break parameter_index;
    } else return error.InvalidProducerPlan;
    return std.fmt.allocPrint(allocator, "    (local.get $entry-{d})\n    local.set $mode\n", .{index}) catch return error.OutOfMemory;
}

fn render_input_admission_check(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    const admission = plan.mode_admission orelse return allocator.dupe(u8, "") catch return error.OutOfMemory;
    const has_mode_role = for (plan.entry_parameters) |parameter| {
        if (parameter.role == .mode) break true;
    } else false;
    if (!has_mode_role) return error.InvalidProducerPlan;

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    switch (admission) {
        .reject_values => |values| {
            if (values.len == 0) return error.InvalidProducerPlan;
            for (values, 0..) |value, index| {
                writer.writer.writeAll("    (local.get $mode)\n") catch return error.OutOfMemory;
                writer.writer.print("    (i32.const {d})\n", .{value}) catch return error.OutOfMemory;
                writer.writer.writeAll("    (i32.eq)\n") catch return error.OutOfMemory;
                if (index != 0) writer.writer.writeAll("    (i32.or)\n") catch return error.OutOfMemory;
            }
            writer.writer.writeAll("    if\n      (i32.const -1)\n      return\n    end\n") catch return error.OutOfMemory;
        },
        .max_value => |value| {
            writer.writer.writeAll("    (local.get $mode)\n") catch return error.OutOfMemory;
            writer.writer.print("    (i32.const {d})\n", .{value}) catch return error.OutOfMemory;
            writer.writer.writeAll("    (i32.gt_u)\n    if\n      (i32.const -1)\n      return\n    end\n") catch return error.OutOfMemory;
        },
        .allow_values => |values| {
            if (values.len == 0) return error.InvalidProducerPlan;
            for (values, 0..) |value, index| {
                writer.writer.writeAll("    (local.get $mode)\n") catch return error.OutOfMemory;
                writer.writer.print("    (i32.const {d})\n", .{value}) catch return error.OutOfMemory;
                writer.writer.writeAll("    (i32.eq)\n") catch return error.OutOfMemory;
                if (index != 0) writer.writer.writeAll("    (i32.or)\n") catch return error.OutOfMemory;
            }
            writer.writer.writeAll("    (i32.eqz)\n    if\n      (i32.const -1)\n      return\n    end\n") catch return error.OutOfMemory;
        },
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_mode_error_code_function(
    allocator: std.mem.Allocator,
    overrides: []const manifest.ProducerModeErrorCode,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  (func $mode-error-code (param $mode i32) (result i32)\n") catch return error.OutOfMemory;
    for (overrides) |override| {
        writer.writer.writeAll("    (local.get $mode)\n") catch return error.OutOfMemory;
        writer.writer.print("    (i32.const {d})\n    (i32.eq)\n    if (result i32)\n      (i32.const {d})\n    else\n", .{
            override.mode,
            @backingInt(override.error_code),
        }) catch return error.OutOfMemory;
    }
    writer.writer.writeAll("      (i32.const 1)\n") catch return error.OutOfMemory;
    for (overrides) |_| writer.writer.writeAll("    end\n") catch return error.OutOfMemory;
    writer.writer.writeAll("  )\n") catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_cancel_modes(allocator: std.mem.Allocator, modes: []const u32) ProducerEmitError![]u8 {
    if (modes.len == 0) return allocator.dupe(u8, "    i32.const 0\n") catch return error.OutOfMemory;

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (modes, 0..) |mode, index| {
        writer.writer.print("    (i32.eq (local.get $mode) (i32.const {d}))\n", .{mode}) catch return error.OutOfMemory;
        if (index != 0) writer.writer.writeAll("    i32.or\n") catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_entry_frame_stores(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    route: facts.RouteFrameFacts,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (plan.entry_parameters, 0..) |parameter, index| {
        if (!policy_uses_frame_role(plan.contract.input, parameter.role)) continue;
        const expected_name = frame_name_for_role(parameter.role) orelse return error.InvalidProducerPlan;
        const frame = for (route.frames) |candidate| {
            if (std.mem.eql(u8, candidate.name, expected_name)) break candidate;
        } else return error.InvalidProducerPlan;
        writer.writer.print(
            "    (local.get $frame)\n    (local.get $entry-{d})\n    i32.store offset={d}\n",
            .{ index, frame.offset },
        ) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn policy_uses_frame_role(policy: producer_contract.ProducerInputPolicy, role: manifest.ProducerEntryRole) bool {
    return switch (policy) {
        .none => false,
        .runtime_count => role == .count,
        .runtime_mode, .batch => role == .mode,
        .parameterized_pair => role == .mode,
    };
}

fn frame_name_for_role(role: manifest.ProducerEntryRole) ?[]const u8 {
    return switch (role) {
        .mode => "producer-mode",
        .count => "producer-count",
        .left_seed => "producer-left-seed",
        .middle_seed => "producer-middle-seed",
        .right_seed => "producer-right-seed",
    };
}

fn render_guest_ownership_state(resource_count: usize) ProducerEmitError![]const u8 {
    if (resource_count == 0) return "";
    return "    (local.get $frame)\n    (local.get $batch)\n    (i32.const 4)\n    i32.mul\n    (i32.const 20)\n    i32.add\n    i32.add\n    (i32.const 1)\n    i32.store\n";
}

fn render_ownership_release(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    write_count: usize,
    payload_size: u32,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  (func $release-guest-record (param $frame i32)\n") catch return error.OutOfMemory;
    for (0..write_count) |reverse_index| {
        const batch_index = write_count - reverse_index - 1;
        const state_offset = 20 + 4 * batch_index;
        try write_payload_address(&writer.writer, batch_index, payload_size, "    ");
        if (plan.contract.ownership.leaves.len == 0) {
            writer.writer.writeAll("    (i32.const 0)\n    call $release-payload\n") catch return error.OutOfMemory;
            continue;
        }
        writer.writer.print(
            "    (local.get $frame)\n    i32.load offset={d}\n    (i32.const 1)\n    i32.eq\n    call $release-payload\n    (local.get $frame)\n    i32.load offset={d}\n    (i32.const 1)\n    i32.eq\n    if\n      (local.get $frame)\n      (i32.const 3)\n      i32.store offset={d}\n    end\n",
            .{ state_offset, state_offset, state_offset },
        ) catch return error.OutOfMemory;
    }
    writer.writer.writeAll("  )\n") catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_ownership_transfer(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    write_count: usize,
    payload_size: u32,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  (func $transfer-record (param $frame i32)\n") catch return error.OutOfMemory;
    for (0..write_count) |batch_index| {
        const state_offset = 20 + 4 * batch_index;
        writer.writer.print(
            "    (local.get $frame)\n    i32.load offset=44\n    (i32.const {d})\n    i32.eq\n    if\n",
            .{batch_index},
        ) catch return error.OutOfMemory;
        try write_payload_address(&writer.writer, batch_index, payload_size, "      ");
        writer.writer.writeAll("      (i32.const 0)\n      call $release-payload\n") catch return error.OutOfMemory;
        if (plan.contract.ownership.leaves.len != 0) {
            writer.writer.print(
                "      (local.get $frame)\n      i32.load offset={d}\n      (i32.const 1)\n      i32.eq\n      if\n        (local.get $frame)\n        (i32.const 2)\n        i32.store offset={d}\n      end\n",
                .{ state_offset, state_offset },
            ) catch return error.OutOfMemory;
        }
        writer.writer.writeAll("    end\n") catch return error.OutOfMemory;
    }
    writer.writer.writeAll("  )\n") catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn output_write_count(plan: *const producer_plan.ProducerPlan) ?usize {
    const construction = plan.output_construction orelse return null;
    return switch (construction) {
        .stream_sequence => |sequence| sequence.writes.len,
        else => 1,
    };
}

fn write_payload_address(
    out: *std.Io.Writer,
    batch_index: usize,
    payload_size: u32,
    indentation: []const u8,
) ProducerEmitError!void {
    const offset = std.math.mul(u32, @intCast(batch_index), payload_size) catch return error.InvalidProducerPlan;
    out.print("{s}(local.get $frame)\n{s}(i32.const {d})\n{s}i32.add\n", .{ indentation, indentation, 64 + offset, indentation }) catch return error.OutOfMemory;
}

fn render_current_payload_address(
    allocator: std.mem.Allocator,
    payload_size: u32,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.print(
        "    local.get $frame\n    i32.const 64\n    i32.add\n    local.get $frame\n    i32.load offset=44\n    i32.const {d}\n    i32.mul\n    i32.add\n",
        .{payload_size},
    ) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_write_completion_helper(
    allocator: std.mem.Allocator,
    write_count: usize,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  (func $write-next-or-close (param $frame i32) (result i32)\n") catch return error.OutOfMemory;
    writer.writer.print(
        "    (local.get $frame)\n    i32.load offset=44\n    (i32.const {d})\n    i32.lt_u\n    if (result i32)\n      (local.get $frame)\n      (local.get $frame)\n      i32.load offset=44\n      (i32.const 1)\n      i32.add\n      i32.store offset=44\n      (local.get $frame)\n      call $write-record\n    else\n",
        .{write_count - 1},
    ) catch return error.OutOfMemory;
    writer.writer.writeAll(
        "      (local.get $frame)\n      i32.const 16\n      i32.add\n      i32.load\n      call $stream-drop-writable\n      (local.get $frame)\n      i32.const 16\n      i32.add\n      (i32.const 0)\n      i32.store\n      (local.get $frame)\n      i32.const 32\n      i32.add\n      i32.load\n      i32.eqz\n      if (result i32)\n        (local.get $frame)\n        (i32.const 0)\n        (i32.const 0)\n        call $cleanup\n      else\n        (local.get $frame)\n        call $wait-on-subtask\n      end\n    end\n  )\n",
    ) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_write_failure_helper(allocator: std.mem.Allocator) ProducerEmitError![]u8 {
    const source =
        \\  (func $write-failure-or-close (param $frame i32) (result i32)
        \\    (local.get $frame)
        \\    i32.const 16
        \\    i32.add
        \\    i32.load
        \\    call $stream-drop-writable
        \\    (local.get $frame)
        \\    i32.const 16
        \\    i32.add
        \\    (i32.const 0)
        \\    i32.store
        \\    (local.get $frame)
        \\    i32.load offset=32
        \\    i32.eqz
        \\    if (result i32)
        \\      (local.get $frame)
        \\      (i32.const 1)
        \\      (local.get $frame)
        \\      i32.load offset=60
        \\      call $mode-error-code
        \\      call $cleanup
        \\    else
        \\      (local.get $frame)
        \\      call $wait-on-subtask
        \\    end
        \\  )
    ;
    return allocator.dupe(u8, source) catch return error.OutOfMemory;
}

fn render_lifecycle_wrappers(
    allocator: std.mem.Allocator,
    lifecycle: state_ir.LifecycleStateIR,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.print(
        "  ;; [producer-complete-write-transfer] groups={d} assets={d}\n  (func $transfer-after-complete-write (param $frame i32)\n    (local.get $frame)\n    call $transfer-record\n  )\n  ;; [producer-pre-transfer-reverse-cleanup] releases={d}\n  (func $release-pre-transfer-in-reverse-order (param $frame i32)\n    (local.get $frame)\n    call $release-guest-record\n  )\n",
        .{ lifecycle.group_count, lifecycle.asset_count, lifecycle.reverse_release_count },
    ) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn build_resource_drop_aliases(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    resources: []const @import("codegen_component_value_plan.zig").ResourceLeaf,
) ProducerEmitError![]const []const u8 {
    const aliases = allocator.alloc([]const u8, resources.len) catch return error.OutOfMemory;
    var unique_count: usize = 0;
    for (resources, 0..) |resource, index| {
        var existing_alias: ?[]const u8 = null;
        for (resources[0..index], 0..) |previous, previous_index| {
            if (std.mem.eql(u8, previous.type_name, resource.type_name)) {
                existing_alias = aliases[previous_index];
                break;
            }
        }
        if (existing_alias) |alias| {
            aliases[index] = alias;
            continue;
        }
        var has_drop_action = false;
        for (plan.contract.ownership.leaves) |leaf| {
            if (std.mem.eql(u8, leaf.resource, resource.type_name)) {
                has_drop_action = true;
                break;
            }
        }
        if (!has_drop_action) return error.InvalidProducerPlan;
        aliases[index] = std.fmt.allocPrint(allocator, "$producer-drop-{d}", .{unique_count}) catch return error.OutOfMemory;
        unique_count += 1;
    }
    return aliases;
}

fn render_resource_imports(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    aliases: []const []const u8,
) ProducerEmitError![]u8 {
    if (plan.contract.ownership.leaves.len == 0) return allocator.dupe(u8, "") catch return error.OutOfMemory;
    const module = resource_types_module(allocator, plan.contract.source.module) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidProducerPlan,
    };
    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (plan.contract.ownership.leaves, 0..) |leaf, leaf_index| {
        var already_emitted = false;
        for (plan.contract.ownership.leaves[0..leaf_index]) |previous| {
            if (std.mem.eql(u8, previous.resource, leaf.resource)) {
                already_emitted = true;
                break;
            }
        }
        if (already_emitted) continue;
        var alias: ?[]const u8 = null;
        for (payload.value_plan.resources, aliases) |resource, candidate| {
            if (std.mem.eql(u8, resource.type_name, leaf.resource)) {
                alias = candidate;
                break;
            }
        }
        const imported_alias = alias orelse return error.InvalidProducerPlan;
        writer.writer.writeAll("  (import ") catch return error.OutOfMemory;
        try write_wat_string(&writer.writer, module);
        writer.writer.writeByte(' ') catch return error.OutOfMemory;
        try write_wat_string(&writer.writer, leaf.drop_import);
        writer.writer.print("\n    (func {s} (type $resource-drop)))\n", .{imported_alias}) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_partial_resource_drop_function(
    allocator: std.mem.Allocator,
    resources: []const @import("codegen_component_value_plan.zig").ResourceLeaf,
    aliases: []const []const u8,
) ProducerEmitError![]u8 {
    if (resources.len != aliases.len) return error.InvalidProducerPlan;
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();

    if (resources.len != 0) {
        writer.writer.writeAll(
            "  (func $drop-tracked-resource (param $kind i32) (param $handle i32)\n",
        ) catch return error.OutOfMemory;
        var unique_index: u32 = 0;
        for (resources, 0..) |resource, index| {
            for (resources[0..index]) |previous| {
                if (std.mem.eql(u8, previous.type_name, resource.type_name)) break;
            } else {
                writer.writer.print(
                    "    (if (i32.eq (local.get $kind) (i32.const {d})) (then (local.get $handle) (call {s}) (return)))\n",
                    .{ unique_index, aliases[index] },
                ) catch return error.OutOfMemory;
                unique_index += 1;
            }
        }
        writer.writer.writeAll("    unreachable\n  )\n") catch return error.OutOfMemory;
    }

    writer.writer.writeAll(
        "  (func $drop-partial-source-resources (param $frame i32)\n    (local $remaining i32) (local $tracker i32) (local $index i32) (local $kind i32) (local $handle i32)\n    (local.get $frame)\n    i32.load offset=56\n    local.set $remaining\n    (local.get $frame)\n    i32.load offset=52\n    local.set $tracker\n    block $tracked-done\n      loop $tracked-next\n        (local.get $remaining)\n        i32.eqz\n        br_if $tracked-done\n        (local.get $remaining)\n        (i32.const 1)\n        i32.sub\n        local.tee $remaining\n        local.set $index\n        (local.get $tracker)\n        (local.get $index)\n        (i32.const 8)\n        i32.mul\n        i32.add\n        i32.load\n        local.set $kind\n        (local.get $tracker)\n        (local.get $index)\n        (i32.const 8)\n        i32.mul\n        i32.add\n        (i32.const 4)\n        i32.add\n        i32.load\n        local.set $handle\n",
    ) catch return error.OutOfMemory;
    if (resources.len != 0) {
        writer.writer.writeAll("        (local.get $kind)\n        (local.get $handle)\n        call $drop-tracked-resource\n") catch return error.OutOfMemory;
    }
    writer.writer.writeAll(
        "        br $tracked-next\n      end\n    end\n    (local.get $frame)\n    (i32.const 52)\n    i32.add\n    (i32.const 0)\n    i32.store\n    (local.get $frame)\n    (i32.const 56)\n    i32.add\n    (i32.const 0)\n    i32.store\n  )\n",
    ) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn resource_types_module(allocator: std.mem.Allocator, source_module: []const u8) anyerror![]u8 {
    const marker = "/source@";
    const source = std.mem.indexOf(u8, source_module, marker) orelse return error.InvalidProducerPlan;
    const version_start = source + marker.len;
    if (version_start == source_module.len or std.mem.indexOf(u8, source_module[version_start..], "@") != null) {
        return error.InvalidProducerPlan;
    }
    return std.fmt.allocPrint(allocator, "{s}/types@{s}", .{ source_module[0..source], source_module[version_start..] });
}

fn render_source_import(allocator: std.mem.Allocator, plan: *const producer_plan.ProducerPlan) ProducerEmitError![]u8 {
    const source = plan.source_binding orelse return allocator.dupe(u8, "") catch return error.OutOfMemory;
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  (import ") catch return error.OutOfMemory;
    try write_wat_string(&writer.writer, source.locator);
    writer.writer.writeByte(' ') catch return error.OutOfMemory;
    try write_wat_string(&writer.writer, source.member);
    writer.writer.writeAll("\n    (func $producer-source (type $producer-source-type)))\n") catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn write_wat_string(out: *std.Io.Writer, value: []const u8) ProducerEmitError!void {
    out.writeByte('"') catch return error.OutOfMemory;
    for (value) |character| {
        switch (character) {
            '"' => out.writeAll("\\\"") catch return error.OutOfMemory,
            '\\' => out.writeAll("\\\\") catch return error.OutOfMemory,
            else => {
                if (character < 0x20 or character >= 0x7f) return error.InvalidProducerPlan;
                out.writeByte(character) catch return error.OutOfMemory;
            },
        }
    }
    out.writeByte('"') catch return error.OutOfMemory;
}

fn render_payload_markers(
    allocator: std.mem.Allocator,
    route: facts.RouteFrameFacts,
    payload: *const @import("codegen_component_value_plan.zig").ValuePlan,
    plan: *const producer_plan.ProducerPlan,
    lifecycle: state_ir.LifecycleStateIR,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (route.markers) |marker| {
        if (std.mem.eql(u8, marker.name, "producer-stream-capacity")) continue;
        if (marker.expected_value) |value| {
            writer.writer.print("  ;; [{s}] {s}\n", .{ marker.name, value }) catch return error.OutOfMemory;
        } else {
            writer.writer.print("  ;; [{s}]\n", .{marker.name}) catch return error.OutOfMemory;
        }
    }
    for (payload.nodes, 0..) |node, index| {
        writer.writer.print(
            "  ;; [producer-payload-node-{d}] kind={s} offset={d} size={d} alignment={d}\n",
            .{ index, @tagName(node.kind), node.offset, node.byte_size, node.alignment },
        ) catch return error.OutOfMemory;
    }
    const measured = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    const layout_markers = try render_measured_layout_markers(allocator, measured, plan);
    defer allocator.free(layout_markers);
    writer.writer.writeAll(layout_markers) catch return error.OutOfMemory;
    const construction_markers = try render_output_construction_markers(allocator, plan);
    defer allocator.free(construction_markers);
    writer.writer.writeAll(construction_markers) catch return error.OutOfMemory;
    const batch_markers = try render_batch_markers(allocator, plan, lifecycle);
    defer allocator.free(batch_markers);
    writer.writer.writeAll(batch_markers) catch return error.OutOfMemory;
    const input_markers = try render_entry_parameter_markers(allocator, plan);
    defer allocator.free(input_markers);
    writer.writer.writeAll(input_markers) catch return error.OutOfMemory;
    const source_ownership_markers = try render_source_ownership_markers(allocator, route, plan);
    defer allocator.free(source_ownership_markers);
    writer.writer.writeAll(source_ownership_markers) catch return error.OutOfMemory;
    const batch_marker = try render_batched_layout_marker(allocator, plan);
    defer allocator.free(batch_marker);
    writer.writer.writeAll(batch_marker) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_measured_layout_markers(
    allocator: std.mem.Allocator,
    payload: producer_contract.PayloadPlan,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    var path: [64][]const u8 = undefined;
    try append_measured_layout_markers(
        &writer.writer,
        payload.source_type,
        payload.measured,
        plan,
        0,
        &path,
        0,
        0,
    );
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn append_measured_layout_markers(
    out: *std.Io.Writer,
    abi: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    plan: *const producer_plan.ProducerPlan,
    base_offset: u32,
    path: *[64][]const u8,
    path_len: usize,
    depth: usize,
) ProducerEmitError!void {
    if (depth >= 64) return error.InvalidProducerPlan;
    switch (abi.shape) {
        .record => {
            if (measured.layout != .record) return error.InvalidProducerPlan;
            const field_count = abi.record_field_count() orelse return error.InvalidProducerPlan;
            if (measured.children.len != field_count or measured.layout.record.fields.len != field_count) {
                return error.InvalidProducerPlan;
            }
            for (0..field_count) |field_index| {
                const abi_field = abi.record_field_at(field_index) orelse return error.InvalidProducerPlan;
                const layout_field = measured.layout.record.fields[field_index];
                const child = measured.children[field_index];
                path[path_len] = abi_field.name;
                const field_path = path[0 .. path_len + 1];
                const field_offset = std.math.add(u32, base_offset, layout_field.offset) catch return error.InvalidProducerPlan;
                switch (abi_field.value.shape) {
                    .list => {
                        const allocation = find_payload_list_allocation(plan.contract, field_path) orelse
                            return error.InvalidProducerPlan;
                        try append_record_list_markers(out, abi_field.name, field_offset, allocation);
                    },
                    .resource, .scalar => try append_record_value_offset_markers(
                        out,
                        abi_field.name,
                        field_offset,
                        field_path,
                    ),
                    .record => try append_measured_layout_markers(
                        out,
                        abi_field.value,
                        child,
                        plan,
                        field_offset,
                        path,
                        path_len + 1,
                        depth + 1,
                    ),
                    else => {},
                }
            }
        },
        .list => {
            const allocation = find_payload_list_allocation(plan.contract, path[0..path_len]) orelse return error.InvalidProducerPlan;
            try append_root_list_markers(out, allocation, plan.contract.ownership.leaves.len != 0);
        },
        else => {},
    }
}

fn append_record_list_markers(
    out: *std.Io.Writer,
    field_name: []const u8,
    field_offset: u32,
    allocation: producer_contract.PayloadListAllocation,
) ProducerEmitError!void {
    const pointer_offset = std.math.add(u32, field_offset, allocation.pointer_offset) catch return error.InvalidProducerPlan;
    const length_offset = std.math.add(u32, field_offset, allocation.length_offset) catch return error.InvalidProducerPlan;
    if (std.mem.eql(u8, field_name, "values")) {
        try write_layout_marker_value(out, "producer-record-values-pointer-offset", pointer_offset);
        try write_layout_marker_value(out, "producer-record-values-length-offset", length_offset);
    }
    try write_named_layout_marker_value(out, field_name, "pointer-offset", pointer_offset);
    try write_named_layout_marker_value(out, field_name, "length-offset", length_offset);
    try write_layout_marker_value(out, "producer-list-stride", allocation.element_stride);
    try write_layout_marker_value(out, "producer-list-capacity", allocation.max_items);
}

fn append_root_list_markers(
    out: *std.Io.Writer,
    allocation: producer_contract.PayloadListAllocation,
    has_owned_resources: bool,
) ProducerEmitError!void {
    try write_layout_marker(out, "producer-list-pointer");
    try write_layout_marker(out, "producer-list-length");
    try write_layout_marker(out, "producer-list-element-stride");
    try write_layout_marker(out, "producer-list-capacity");
    try write_layout_marker(out, "producer-stream-item-slot");
    try write_layout_marker(out, "producer-stream-capacity");
    if (has_owned_resources) try write_layout_marker(out, "producer-list-ticket-offset");
    out.print("  ;; [producer-list-layout] pointer={d} length={d} stride={d} capacity={d}\n", .{
        allocation.pointer_offset,
        allocation.length_offset,
        allocation.element_stride,
        allocation.max_items,
    }) catch return error.OutOfMemory;
}

fn render_batch_markers(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
    lifecycle: state_ir.LifecycleStateIR,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    const construction = plan.output_construction orelse return error.InvalidProducerPlan;
    const sequence = switch (construction) {
        .stream_sequence => |value| value,
        else => return writer.toOwnedSlice() catch return error.OutOfMemory,
    };
    if (sequence.writes.len == 0 or sequence.writes.len > 3 or
        lifecycle.group_count != sequence.writes.len or lifecycle.transfer_count != sequence.writes.len)
    {
        return error.InvalidProducerPlan;
    }
    for (1..sequence.writes.len) |batch_index| {
        try write_batch_span_marker(&writer.writer, "pointer", batch_index);
        try write_batch_span_marker(&writer.writer, "length", batch_index);
    }

    for (0..sequence.writes.len) |batch_index| {
        try write_batch_index_marker(&writer.writer, "producer-batch", batch_index);
    }
    for (lifecycle.transfer_commit[0..lifecycle.transfer_count]) |transfer| {
        const batch_index: usize = @intCast(transfer.group_index);
        try write_batch_index_marker(&writer.writer, "producer-batch-transfer", batch_index);
        try write_batch_index_marker(&writer.writer, "producer-batch-transfer", batch_index);
    }

    var has_resource_asset = false;
    var has_list_asset = false;
    for (lifecycle.assets[0..lifecycle.asset_count]) |asset| {
        switch (asset.kind) {
            .resource => has_resource_asset = true,
            .list_backing => has_list_asset = true,
        }
    }
    if (has_resource_asset and has_list_asset and cleanup_precedes_list(lifecycle)) {
        try write_layout_marker(&writer.writer, "producer-batch-child-before-parent-cleanup");
    }
    if (has_list_asset) {
        try write_layout_marker(&writer.writer, "producer-batch-list-release");
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn cleanup_precedes_list(lifecycle: state_ir.LifecycleStateIR) bool {
    var resource_index: ?usize = null;
    var list_index: ?usize = null;
    for (lifecycle.cleanup_order[0..lifecycle.cleanup_count], 0..) |stage, index| {
        switch (stage) {
            .resource => resource_index = index,
            .list => list_index = index,
            else => {},
        }
    }
    const resource = resource_index orelse return false;
    const list = list_index orelse return false;
    return resource < list;
}

fn write_batch_span_marker(
    out: *std.Io.Writer,
    span_kind: []const u8,
    batch_index: usize,
) ProducerEmitError!void {
    out.print("  ;; [producer-list-{s}-batch-{d}]\n", .{ span_kind, batch_index }) catch return error.OutOfMemory;
}

fn write_batch_index_marker(
    out: *std.Io.Writer,
    marker_name: []const u8,
    batch_index: usize,
) ProducerEmitError!void {
    out.print("  ;; [{s}-{d}]\n", .{ marker_name, batch_index }) catch return error.OutOfMemory;
}

fn append_record_value_offset_markers(
    out: *std.Io.Writer,
    field_name: []const u8,
    offset: u32,
    path: []const []const u8,
) ProducerEmitError!void {
    if (std.mem.eql(u8, field_name, "ticket")) {
        if (path.len == 1) {
            try write_layout_marker_value(out, "producer-record-ticket-offset", offset);
            try write_layout_marker_value(out, "producer-ticket-offset", offset);
        } else {
            try write_layout_marker_value(out, "producer-nested-ticket-offset", offset);
            try write_layout_marker_path(out, "producer-nested-path", path);
        }
        return;
    }
    if (std.mem.eql(u8, field_name, "left") or
        std.mem.eql(u8, field_name, "middle") or
        std.mem.eql(u8, field_name, "right") or
        std.mem.eql(u8, field_name, "code"))
    {
        try write_record_layout_marker_value(out, field_name, offset);
    }
}

fn find_payload_list_allocation(
    contract: producer_contract.ProducerContract,
    path: []const []const u8,
) ?producer_contract.PayloadListAllocation {
    const payload = measured_payload(contract) orelse return null;
    for (payload.list_allocations) |allocation| {
        if (same_path(allocation.path, path)) return allocation;
    }
    return null;
}

fn same_path(left: []const []const u8, right: []const []const u8) bool {
    if (left.len != right.len) return false;
    for (left, right) |left_part, right_part| {
        if (!std.mem.eql(u8, left_part, right_part)) return false;
    }
    return true;
}

fn render_output_construction_markers(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    const construction = plan.output_construction orelse return error.InvalidProducerPlan;
    var path: [64][]const u8 = undefined;
    try append_output_construction_markers(&writer.writer, construction, &path, 0);
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn append_output_construction_markers(
    out: *std.Io.Writer,
    node: manifest.ProducerOutputNode,
    path: *[64][]const u8,
    depth: usize,
) ProducerEmitError!void {
    if (depth >= path.len) return error.InvalidProducerPlan;
    switch (node) {
        .source_call => |call| {
            const marker = source_seed_marker(path[0..depth]) orelse return;
            for (call.arguments) |argument| try append_source_seed_expression_markers(out, argument, marker, 0);
        },
        .record => |fields| {
            for (fields) |field| {
                path[depth] = field.name;
                try append_output_construction_markers(out, field.value.*, path, depth + 1);
            }
        },
        .tuple => |elements| {
            for (elements) |element| {
                path[depth] = "tuple-element";
                try append_output_construction_markers(out, element.*, path, depth + 1);
            }
        },
        .variant => |variant| {
            path[depth] = variant.case_name;
            if (variant.payload) |payload| try append_output_construction_markers(out, payload.*, path, depth + 1);
        },
        .list => |list| {
            path[depth] = "element";
            try append_output_construction_markers(out, list.element.*, path, depth + 1);
        },
        .stream_sequence => |sequence| {
            for (sequence.writes) |write| {
                path[depth] = "batch";
                try append_output_construction_markers(out, write.*, path, depth + 1);
            }
        },
        .scalar => {},
    }
}

fn source_seed_marker(path: []const []const u8) ?[]const u8 {
    if (path.len == 0) return null;
    const field_name = path[path.len - 1];
    if (std.mem.eql(u8, field_name, "ticket")) return "producer-ticket-seed";
    if (std.mem.eql(u8, field_name, "left")) return "producer-left-ticket-seed";
    if (std.mem.eql(u8, field_name, "middle")) return "producer-middle-ticket-seed";
    if (std.mem.eql(u8, field_name, "right")) return "producer-right-ticket-seed";
    return null;
}

fn append_source_seed_expression_markers(
    out: *std.Io.Writer,
    expression: manifest.ProducerOutputScalar,
    marker: []const u8,
    depth: usize,
) ProducerEmitError!void {
    if (depth >= 64) return error.InvalidProducerPlan;
    switch (expression) {
        .literal => |literal| out.print("  ;; [{s}] {d}\n", .{ marker, literal.bits }) catch return error.OutOfMemory,
        .parameter => out.print("  ;; [{s}-param]\n", .{marker}) catch return error.OutOfMemory,
        .conditional => |conditional| {
            try append_source_seed_expression_markers(out, conditional.when_true.*, marker, depth + 1);
            try append_source_seed_expression_markers(out, conditional.when_false.*, marker, depth + 1);
        },
        else => {},
    }
}

fn render_entry_parameter_markers(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    var has_mode = false;
    var seed_count: usize = 0;
    for (plan.entry_parameters) |parameter| {
        if (parameter.role == .mode) has_mode = true;
        if (producer_entry_role_name(parameter.role) != null) seed_count += 1;
    }
    if (has_mode) try write_layout_marker(&writer.writer, "producer-input-mode");
    if (seed_count != 0) {
        writer.writer.writeAll("  ;; [producer-seed-order] ") catch return error.OutOfMemory;
        var first = true;
        for (plan.entry_parameters) |parameter| {
            const role_name = producer_entry_role_name(parameter.role) orelse continue;
            if (!first) writer.writer.writeAll(" then ") catch return error.OutOfMemory;
            writer.writer.writeAll(role_name) catch return error.OutOfMemory;
            first = false;
        }
        writer.writer.writeByte('\n') catch return error.OutOfMemory;
        writer.writer.print("  ;; [producer-input-word-count] {d}\n", .{plan.entry_parameters.len}) catch
            return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn producer_entry_role_name(role: manifest.ProducerEntryRole) ?[]const u8 {
    return switch (role) {
        .mode => null,
        .count => null,
        .left_seed => "left",
        .middle_seed => "middle",
        .right_seed => "right",
    };
}

fn render_source_ownership_markers(
    allocator: std.mem.Allocator,
    route: facts.RouteFrameFacts,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll("  ;; [producer-source-signature] (") catch return error.OutOfMemory;
    for (plan.contract.source.core_params, 0..) |parameter, index| {
        if (index != 0) writer.writer.writeAll(", ") catch return error.OutOfMemory;
        if (!valid_core_type(parameter)) return error.InvalidProducerPlan;
        writer.writer.writeAll(parameter) catch return error.OutOfMemory;
    }
    writer.writer.writeAll(") -> (") catch return error.OutOfMemory;
    for (plan.contract.source.core_results, 0..) |result, index| {
        if (index != 0) writer.writer.writeAll(", ") catch return error.OutOfMemory;
        if (!valid_core_type(result)) return error.InvalidProducerPlan;
        writer.writer.writeAll(result) catch return error.OutOfMemory;
    }
    writer.writer.writeAll(")\n") catch return error.OutOfMemory;
    for (route.ownership) |ownership| {
        if (ownership.encoding != .mask) continue;
        writer.writer.print(
            "  ;; [producer-ownership-mask] guest={d} transferred={d}\n",
            .{ ownership.guest_value, ownership.transferred_value },
        ) catch return error.OutOfMemory;
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn write_layout_marker(out: *std.Io.Writer, name: []const u8) ProducerEmitError!void {
    out.print("  ;; [{s}]\n", .{name}) catch return error.OutOfMemory;
}

fn write_layout_marker_value(out: *std.Io.Writer, name: []const u8, value: u32) ProducerEmitError!void {
    out.print("  ;; [{s}] {d}\n", .{ name, value }) catch return error.OutOfMemory;
}

fn write_named_layout_marker_value(
    out: *std.Io.Writer,
    field_name: []const u8,
    suffix: []const u8,
    value: u32,
) ProducerEmitError!void {
    out.print("  ;; [producer-{s}-{s}] {d}\n", .{ field_name, suffix, value }) catch return error.OutOfMemory;
}

fn write_record_layout_marker_value(
    out: *std.Io.Writer,
    field_name: []const u8,
    value: u32,
) ProducerEmitError!void {
    out.print("  ;; [producer-record-{s}-offset] {d}\n", .{ field_name, value }) catch return error.OutOfMemory;
}

fn write_layout_marker_path(
    out: *std.Io.Writer,
    name: []const u8,
    path: []const []const u8,
) ProducerEmitError!void {
    out.print("  ;; [{s}] ", .{name}) catch return error.OutOfMemory;
    for (path, 0..) |part, index| {
        if (index != 0) out.writeByte('.') catch return error.OutOfMemory;
        out.writeAll(part) catch return error.OutOfMemory;
    }
    out.writeByte('\n') catch return error.OutOfMemory;
}

fn render_batched_layout_marker(
    allocator: std.mem.Allocator,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    const batch_policy = switch (plan.contract.input) {
        .batch => |policy| policy,
        else => return allocator.dupe(u8, "") catch return error.OutOfMemory,
    };
    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    if (payload.list_allocations.len != 1 or payload.list_allocations[0].path.len != 0 or
        plan.contract.ownership.leaves.len != 1)
    {
        return error.InvalidProducerPlan;
    }

    const allocation = payload.list_allocations[0];
    const ownership = plan.contract.ownership.leaves[0];
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.print(
        "  ;; [producer-batched-plan-layout] pointer={d} length={d} stride={d} ticket-offset={d} capacity={d} batches={d} lengths=",
        .{
            64 + allocation.pointer_offset,
            64 + allocation.length_offset,
            allocation.element_stride,
            ownership.handle_offset,
            plan.contract.sink.capacity,
            batch_policy.lengths.len,
        },
    ) catch return error.OutOfMemory;
    for (batch_policy.lengths, 0..) |length, index| {
        if (index != 0) writer.writer.writeByte(',') catch return error.OutOfMemory;
        writer.writer.print("{d}", .{length}) catch return error.OutOfMemory;
    }
    writer.writer.writeByte('\n') catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn render_template(
    allocator: std.mem.Allocator,
    template: []const u8,
    replacements: []const TemplateReplacement,
) ProducerEmitError![]u8 {
    const seen = allocator.alloc(bool, replacements.len) catch return error.OutOfMemory;
    @memset(seen, false);
    defer allocator.free(seen);

    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    var cursor: usize = 0;
    while (std.mem.indexOfScalarPos(u8, template, cursor, '@')) |start| {
        writer.writer.writeAll(template[cursor..start]) catch return error.OutOfMemory;
        const end = std.mem.indexOfScalarPos(u8, template, start + 1, '@') orelse return error.InvalidProducerPlan;
        const marker = template[start .. end + 1];
        const replacement_index = for (replacements, 0..) |replacement, index| {
            if (std.mem.eql(u8, replacement.marker, marker)) break index;
        } else return error.InvalidProducerPlan;
        writer.writer.writeAll(replacements[replacement_index].value) catch return error.OutOfMemory;
        seen[replacement_index] = true;
        cursor = end + 1;
    }
    writer.writer.writeAll(template[cursor..]) catch return error.OutOfMemory;
    for (seen) |was_seen| if (!was_seen) return error.InvalidProducerPlan;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn count_text(text: []const u8, expected: []const u8) usize {
    var count: usize = 0;
    var cursor: usize = 0;
    while (std.mem.indexOfPos(u8, text, cursor, expected)) |found| {
        count += 1;
        cursor = found + expected.len;
    }
    return count;
}

const DoRecordField = struct {
    name: []const u8,
    type_start: usize,
    type_end: usize,
};

const DoRecordDeclaration = struct {
    open: usize,
    close: usize,
    fields: []const DoRecordField,
};

fn find_do_record_declaration(
    allocator: std.mem.Allocator,
    tokens: []const @import("lexer.zig").Token,
    wit_name: []const u8,
) ProducerEmitError!?DoRecordDeclaration {
    for (tokens, 0..) |token, index| {
        if (token.kind != .ident or token.col != 1 or index + 1 >= tokens.len or
            !std.mem.eql(u8, tokens[index + 1].lexeme, "{")) continue;
        const candidate = try source_identifier_to_wit(allocator, token.lexeme);
        if (!std.mem.eql(u8, candidate, wit_name)) continue;
        const open = index + 1;
        const close = matching_token(tokens, open, "{", "}") orelse return error.InvalidProducerPlan;
        var fields: std.ArrayList(DoRecordField) = .empty;
        errdefer fields.deinit(allocator);
        var cursor = open + 1;
        while (cursor < close) {
            const field_token = tokens[cursor];
            if (field_token.kind != .ident or field_token.lexeme.len < 2 or field_token.lexeme[0] != '.') {
                cursor += 1;
                continue;
            }
            const field_start = cursor + 1;
            var field_end = field_start;
            while (field_end < close) : (field_end += 1) {
                const field_candidate = tokens[field_end];
                if (field_candidate.kind == .ident and field_candidate.lexeme.len >= 2 and field_candidate.lexeme[0] == '.') break;
            }
            if (field_start == field_end) return error.InvalidProducerPlan;
            fields.append(allocator, .{
                .name = field_token.lexeme[1..],
                .type_start = field_start,
                .type_end = field_end,
            }) catch return error.OutOfMemory;
            cursor = field_end;
        }
        return .{
            .open = open,
            .close = close,
            .fields = fields.toOwnedSlice(allocator) catch return error.OutOfMemory,
        };
    }
    return null;
}

fn matching_token(
    tokens: []const @import("lexer.zig").Token,
    open_index: usize,
    open: []const u8,
    close: []const u8,
) ?usize {
    var depth: usize = 0;
    for (tokens[open_index..], open_index..) |token, index| {
        if (std.mem.eql(u8, token.lexeme, open)) depth += 1;
        if (std.mem.eql(u8, token.lexeme, close)) {
            if (depth == 0) return null;
            depth -= 1;
            if (depth == 0) return index;
        }
    }
    return null;
}

fn record_field_source_type(
    allocator: std.mem.Allocator,
    tokens: []const @import("lexer.zig").Token,
    declaration: DoRecordDeclaration,
    field_name: []const u8,
) ProducerEmitError![]u8 {
    for (declaration.fields) |field| {
        if (!std.mem.eql(u8, field.name, field_name)) continue;
        var writer: std.Io.Writer.Allocating = .init(allocator);
        defer writer.deinit();
        for (tokens[field.type_start..field.type_end]) |token| {
            writer.writer.writeAll(token.lexeme) catch return error.OutOfMemory;
        }
        return writer.toOwnedSlice() catch return error.OutOfMemory;
    }
    return error.InvalidProducerPlan;
}

fn render_do_wit_type(
    allocator: std.mem.Allocator,
    source: []const u8,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError![]u8 {
    if (source.len == 0) return allocator.dupe(u8, "") catch return error.OutOfMemory;
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    try append_do_wit_type(&writer.writer, allocator, source, plan, false);
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn append_do_wit_type(
    out: *std.Io.Writer,
    allocator: std.mem.Allocator,
    source: []const u8,
    plan: *const producer_plan.ProducerPlan,
    resource_payload: bool,
) ProducerEmitError!void {
    if (std.mem.endsWith(u8, source, "|nil")) {
        out.writeAll("option<") catch return error.OutOfMemory;
        try append_do_wit_type(out, allocator, source[0 .. source.len - "|nil".len], plan, false);
        out.writeAll(">") catch return error.OutOfMemory;
        return;
    }
    if (std.mem.startsWith(u8, source, "[") and std.mem.endsWith(u8, source, "]")) {
        out.writeAll("list<") catch return error.OutOfMemory;
        try append_do_wit_type(out, allocator, source[1 .. source.len - 1], plan, false);
        out.writeAll(">") catch return error.OutOfMemory;
        return;
    }
    if (std.mem.indexOfScalar(u8, source, '<')) |open| {
        const constructor = source[0..open];
        const arguments = try split_wit_type_arguments(allocator, source);
        defer allocator.free(arguments);
        const wit_constructor = if (std.mem.eql(u8, constructor, "Tuple") or std.mem.eql(u8, constructor, "tuple"))
            "tuple"
        else if (std.mem.eql(u8, constructor, "List") or std.mem.eql(u8, constructor, "list"))
            "list"
        else if (std.mem.eql(u8, constructor, "HashMap") or std.mem.eql(u8, constructor, "Map") or std.mem.eql(u8, constructor, "map"))
            "map"
        else if (std.mem.eql(u8, constructor, "Option") or std.mem.eql(u8, constructor, "option"))
            "option"
        else if (std.mem.eql(u8, constructor, "Result") or std.mem.eql(u8, constructor, "result"))
            "result"
        else if (std.mem.eql(u8, constructor, "own") or std.mem.eql(u8, constructor, "borrow"))
            constructor
        else
            return error.InvalidProducerPlan;
        if ((std.mem.eql(u8, wit_constructor, "map") or std.mem.eql(u8, wit_constructor, "result")) and arguments.len != 2) {
            return error.InvalidProducerPlan;
        }
        const variadic_tuple = std.mem.eql(u8, wit_constructor, "tuple");
        if ((!std.mem.eql(u8, wit_constructor, "map") and !std.mem.eql(u8, wit_constructor, "result") and !variadic_tuple) and arguments.len != 1) {
            return error.InvalidProducerPlan;
        }
        if (variadic_tuple and arguments.len < 2) return error.InvalidProducerPlan;
        out.print("{s}<", .{wit_constructor}) catch return error.OutOfMemory;
        for (arguments, 0..) |argument, index| {
            if (index != 0) out.writeAll(", ") catch return error.OutOfMemory;
            try append_do_wit_type(
                out,
                allocator,
                argument,
                plan,
                std.mem.eql(u8, wit_constructor, "own") or std.mem.eql(u8, wit_constructor, "borrow"),
            );
        }
        out.writeAll(">") catch return error.OutOfMemory;
        return;
    }

    if (std.mem.eql(u8, source, "nil")) {
        out.writeAll("_") catch return error.OutOfMemory;
        return;
    }
    if (std.mem.eql(u8, source, "text") or std.mem.eql(u8, source, "string")) {
        out.writeAll("string") catch return error.OutOfMemory;
        return;
    }
    if (std.mem.eql(u8, source, "bool") or std.mem.eql(u8, source, "u8") or
        std.mem.eql(u8, source, "u16") or std.mem.eql(u8, source, "u32") or
        std.mem.eql(u8, source, "u64") or std.mem.eql(u8, source, "s8") or
        std.mem.eql(u8, source, "s16") or std.mem.eql(u8, source, "s32") or
        std.mem.eql(u8, source, "s64") or std.mem.eql(u8, source, "i8") or
        std.mem.eql(u8, source, "i16") or std.mem.eql(u8, source, "i32") or
        std.mem.eql(u8, source, "i64") or std.mem.eql(u8, source, "f32") or
        std.mem.eql(u8, source, "f64"))
    {
        const wit_scalar = if (std.mem.eql(u8, source, "i8")) "s8" else if (std.mem.eql(u8, source, "i16")) "s16" else if (std.mem.eql(u8, source, "i32")) "s32" else if (std.mem.eql(u8, source, "i64")) "s64" else source;
        out.writeAll(wit_scalar) catch return error.OutOfMemory;
        return;
    }
    if (try resource_wit_name(allocator, source, plan)) |resource_name| {
        if (resource_payload) {
            out.writeAll(resource_name) catch return error.OutOfMemory;
        } else {
            out.print("own<{s}>", .{resource_name}) catch return error.OutOfMemory;
        }
        return;
    }
    const name = try source_identifier_to_wit(allocator, source);
    if (!valid_wit_identifier(name)) return error.InvalidProducerPlan;
    out.writeAll(name) catch return error.OutOfMemory;
}

fn split_wit_type_arguments(allocator: std.mem.Allocator, source: []const u8) ProducerEmitError![][]const u8 {
    const open = std.mem.indexOfScalar(u8, source, '<') orelse return error.InvalidProducerPlan;
    if (!std.mem.endsWith(u8, source, ">")) return error.InvalidProducerPlan;
    const inner = source[open + 1 .. source.len - 1];
    if (inner.len == 0) return error.InvalidProducerPlan;
    var arguments: std.ArrayList([]const u8) = .empty;
    errdefer arguments.deinit(allocator);
    var angle_depth: usize = 0;
    var square_depth: usize = 0;
    var start: usize = 0;
    for (inner, 0..) |character, index| {
        switch (character) {
            '<' => angle_depth += 1,
            '>' => {
                if (angle_depth == 0) return error.InvalidProducerPlan;
                angle_depth -= 1;
            },
            '[' => square_depth += 1,
            ']' => {
                if (square_depth == 0) return error.InvalidProducerPlan;
                square_depth -= 1;
            },
            ',' => if (angle_depth == 0 and square_depth == 0) {
                if (start == index) return error.InvalidProducerPlan;
                const argument = std.mem.trim(u8, inner[start..index], " \t\r\n");
                if (argument.len == 0) return error.InvalidProducerPlan;
                arguments.append(allocator, argument) catch return error.OutOfMemory;
                start = index + 1;
            },
            else => {},
        }
    }
    if (angle_depth != 0 or square_depth != 0 or start >= inner.len) return error.InvalidProducerPlan;
    const final_argument = std.mem.trim(u8, inner[start..], " \t\r\n");
    if (final_argument.len == 0) return error.InvalidProducerPlan;
    arguments.append(allocator, final_argument) catch return error.OutOfMemory;
    return arguments.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

fn resource_wit_name(
    allocator: std.mem.Allocator,
    source_name: []const u8,
    plan: *const producer_plan.ProducerPlan,
) ProducerEmitError!?[]const u8 {
    const source_wit_name = try source_identifier_to_wit(allocator, source_name);
    const payload = measured_payload(plan.contract) orelse return error.InvalidProducerPlan;
    for (payload.value_plan.resources) |resource| {
        const resource_name = try source_identifier_to_wit(allocator, resource.type_name);
        if (std.mem.eql(u8, source_wit_name, resource_name)) return resource_name;
    }
    return null;
}

fn source_identifier_to_wit(allocator: std.mem.Allocator, source: []const u8) ProducerEmitError![]u8 {
    if (source.len == 0) return error.InvalidProducerPlan;
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    for (source, 0..) |character, index| {
        if (character == '_') {
            writer.writer.writeByte('-') catch return error.OutOfMemory;
            continue;
        }
        if (std.ascii.isUpper(character)) {
            if (index != 0 and source[index - 1] != '_' and source[index - 1] != '-' and
                (std.ascii.isLower(source[index - 1]) or std.ascii.isDigit(source[index - 1])))
            {
                writer.writer.writeByte('-') catch return error.OutOfMemory;
            }
            writer.writer.writeByte(std.ascii.toLower(character)) catch return error.OutOfMemory;
        } else {
            writer.writer.writeByte(character) catch return error.OutOfMemory;
        }
    }
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn write_source_wit_function(
    allocator: std.mem.Allocator,
    out: *std.Io.Writer,
    member: []const u8,
    parameter_count: usize,
    result: []const u8,
) ProducerEmitError!void {
    const name = try source_identifier_to_wit(allocator, member);
    out.print("  {s}: func(", .{name}) catch return error.OutOfMemory;
    for (0..parameter_count) |index| {
        if (index != 0) out.writeAll(", ") catch return error.OutOfMemory;
        if (parameter_count == 1) {
            out.writeAll("seed: u32") catch return error.OutOfMemory;
        } else {
            const parameter_name = std.fmt.allocPrint(allocator, "argument-{d}: u32", .{index}) catch return error.OutOfMemory;
            out.writeAll(parameter_name) catch return error.OutOfMemory;
        }
    }
    out.writeByte(')') catch return error.OutOfMemory;
    if (result.len != 0) out.print(" -> {s}", .{result}) catch return error.OutOfMemory;
    out.writeAll(";\n") catch return error.OutOfMemory;
}

fn referenced_wit_names(
    allocator: std.mem.Allocator,
    type_text: []const u8,
    available: WitNameList,
) ProducerEmitError![][]const u8 {
    var found: std.ArrayList([]const u8) = .empty;
    errdefer found.deinit(allocator);
    var cursor: usize = 0;
    while (cursor < type_text.len) {
        while (cursor < type_text.len and !wit_identifier_character(type_text[cursor])) : (cursor += 1) {}
        const start = cursor;
        while (cursor < type_text.len and wit_identifier_character(type_text[cursor])) : (cursor += 1) {}
        if (start == cursor) continue;
        const candidate = type_text[start..cursor];
        if (available.contains(candidate)) try append_unique_name(allocator, &found, candidate);
    }
    return found.toOwnedSlice(allocator) catch return error.OutOfMemory;
}

fn wit_identifier_character(character: u8) bool {
    return std.ascii.isLower(character) or std.ascii.isDigit(character) or character == '-';
}

fn append_unique_name(
    allocator: std.mem.Allocator,
    names: *std.ArrayList([]const u8),
    name: []const u8,
) ProducerEmitError!void {
    for (names.items) |existing| if (std.mem.eql(u8, existing, name)) return;
    names.append(allocator, name) catch return error.OutOfMemory;
}

fn less_wit_name(_: void, left: []const u8, right: []const u8) bool {
    return std.mem.order(u8, left, right) == .lt;
}

fn write_wit_use_list(out: *std.Io.Writer, names: []const []const u8) ProducerEmitError!void {
    if (names.len == 0) return;
    out.writeAll("  use types.{") catch return error.OutOfMemory;
    for (names, 0..) |name, index| {
        if (index != 0) out.writeAll(", ") catch return error.OutOfMemory;
        out.writeAll(name) catch return error.OutOfMemory;
    }
    out.writeAll("};\n") catch return error.OutOfMemory;
}

fn core_type_to_wit(core_type: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, core_type, "i32")) return "u32";
    if (std.mem.eql(u8, core_type, "i64")) return "u64";
    if (std.mem.eql(u8, core_type, "f32")) return "f32";
    if (std.mem.eql(u8, core_type, "f64")) return "f64";
    return null;
}

fn scalar_wit_name(kind: wit_abi_types.ScalarKind) []const u8 {
    return switch (kind) {
        .bool => "bool",
        .u8 => "u8",
        .u16 => "u16",
        .u32 => "u32",
        .u64 => "u64",
        .i8 => "s8",
        .i16 => "s16",
        .i32 => "s32",
        .i64 => "s64",
        .f32 => "f32",
        .f64 => "f64",
    };
}

fn render_u32(allocator: std.mem.Allocator, value: u32) ProducerEmitError![]u8 {
    return std.fmt.allocPrint(allocator, "{d}", .{value}) catch return error.OutOfMemory;
}

fn render_usize(allocator: std.mem.Allocator, value: usize) ProducerEmitError![]u8 {
    return std.fmt.allocPrint(allocator, "{d}", .{value}) catch return error.OutOfMemory;
}

fn join_text(allocator: std.mem.Allocator, first: []const u8, second: []const u8) ProducerEmitError![]u8 {
    var writer: std.Io.Writer.Allocating = .init(allocator);
    defer writer.deinit();
    writer.writer.writeAll(first) catch return error.OutOfMemory;
    writer.writer.writeByte('\n') catch return error.OutOfMemory;
    writer.writer.writeAll(second) catch return error.OutOfMemory;
    return writer.toOwnedSlice() catch return error.OutOfMemory;
}

fn contains_canonical_gc_reference(wat: []const u8) bool {
    var index: usize = 0;
    var block_comment_depth: usize = 0;
    var line_comment = false;
    var string = false;
    var escaped = false;
    var open_paren = false;
    while (index < wat.len) {
        if (line_comment) {
            if (wat[index] == '\n') line_comment = false;
            index += 1;
            continue;
        }
        if (block_comment_depth != 0) {
            if (index + 1 < wat.len and wat[index] == '(' and wat[index + 1] == ';') {
                block_comment_depth += 1;
                index += 2;
            } else if (index + 1 < wat.len and wat[index] == ';' and wat[index + 1] == ')') {
                block_comment_depth -= 1;
                index += 2;
            } else {
                index += 1;
            }
            continue;
        }
        if (string) {
            if (escaped) {
                escaped = false;
            } else if (wat[index] == '\\') {
                escaped = true;
            } else if (wat[index] == '"') {
                string = false;
            }
            index += 1;
            continue;
        }
        if (index + 1 < wat.len and wat[index] == ';' and wat[index + 1] == ';') {
            line_comment = true;
            index += 2;
            continue;
        }
        if (index + 1 < wat.len and wat[index] == '(' and wat[index + 1] == ';') {
            block_comment_depth = 1;
            index += 2;
            continue;
        }
        if (wat[index] == ';') {
            index += 1;
            continue;
        }
        if (wat[index] == '"') {
            string = true;
            index += 1;
            continue;
        }
        if (wat[index] == '(') {
            open_paren = true;
            index += 1;
            continue;
        }
        if (wat[index] == ')') {
            open_paren = false;
            index += 1;
            continue;
        }
        if (std.ascii.isWhitespace(wat[index])) {
            index += 1;
            continue;
        }
        const start = index;
        while (index < wat.len and !std.ascii.isWhitespace(wat[index]) and wat[index] != '(' and wat[index] != ')' and wat[index] != '"' and wat[index] != ';') {
            index += 1;
        }
        const token = wat[start..index];
        if ((open_paren and std.mem.eql(u8, token, "ref")) or is_gc_token(token)) return true;
        open_paren = false;
    }
    return false;
}

fn is_gc_token(token: []const u8) bool {
    const gc_tokens = [_][]const u8{
        "externref",      "anyref",          "eqref",           "funcref",            "i31ref",             "structref",          "arrayref",
        "i31.new",        "i31.get_s",       "i31.get_u",       "ref.i31",            "ref.null",           "ref.is_null",        "ref.func",
        "ref.eq",         "ref.as_non_null", "ref.cast",        "ref.test",           "struct.new",         "struct.new_default", "struct.get",
        "struct.get_s",   "struct.get_u",    "struct.set",      "array.new",          "array.new_default",  "array.new_fixed",    "array.get",
        "array.get_s",    "array.get_u",     "array.set",       "array.len",          "array.copy",         "array.fill",         "array.new_data",
        "array.new_elem", "array.init_data", "array.init_elem", "any.convert_extern", "extern.convert_any", "call_ref",           "return_call_ref",
        "br_on_cast",     "br_on_cast_fail", "br_on_non_null",  "br_on_null",
    };
    for (gc_tokens) |gc_token| if (std.mem.eql(u8, token, gc_token)) return true;
    return false;
}
