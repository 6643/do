const std = @import("std");
const generated_text = @import("codegen_text.zig");
const imports = @import("imports.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const async_model = @import("codegen_async_model.zig");
const component_async_plan = @import("codegen_component_async_plan.zig");
const component_resource_plan = @import("codegen_component_resource_plan.zig");
const component_value_plan = @import("codegen_component_value_plan.zig");
const gc_async_frame = @import("codegen_gc_async_frame.zig");
const async_byte_budget = @import("async_byte_budget.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const sema_tokens = @import("sema_tokens.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");

const string_token_body = sema_tokens.string_token_body;
const tok_eq = sema_tokens.tok_eq;

pub fn emit_component_wat(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
) ![]u8 {
    _ = program;
    _ = module_graph;
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var plan = component_async_plan.ComponentAsyncFunctionPlan.analyze(allocator, tokens, registry) catch return error.UnsupportedP3AsyncResourceComponent;
    defer plan.deinit(allocator);
    const descriptor = try require_probe_shape(tokens, &plan);
    const wat = if (plan.terminal == .cancel)
        try emit_resource_async_cancel_core_wat(allocator, descriptor, try resource_async_payload_layout(&plan))
    else
        try emit_resource_async_core_wat(allocator, descriptor, try resource_async_payload_layout(&plan));
    errdefer allocator.free(wat);
    const initialized = try gc_async_frame.inject_frame_constructor_initializers(allocator, wat);
    allocator.free(wat);
    return initialized;
}

pub fn emit_component_wit(allocator: std.mem.Allocator, tokens: []const lexer.Token) ![]u8 {
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var plan = component_async_plan.ComponentAsyncFunctionPlan.analyze(allocator, tokens, registry) catch return error.UnsupportedP3AsyncResourceComponent;
    defer plan.deinit(allocator);
    const descriptor = try require_probe_shape(tokens, &plan);
    if (descriptor_matches_nested_resource_probe(descriptor)) {
        return generated_text.alloc_block(allocator, 0, if (plan.terminal == .cancel)
            resource_owned_error_nested_cancel_component_wit
        else
            resource_owned_error_nested_component_wit);
    }
    if (plan.terminal == .cancel) return generated_text.alloc_block(allocator, 0, if (descriptor_matches_owned_error_probe(descriptor))
        resource_owned_error_cancel_component_wit
    else
        resource_async_cancel_component_wit);
    return generated_text.alloc_block(allocator, 0, if (descriptor_matches_owned_error_probe(descriptor))
        resource_owned_error_component_wit
    else
        resource_async_component_wit);
}

fn require_probe_shape(
    tokens: []const lexer.Token,
    plan: *const component_async_plan.ComponentAsyncFunctionPlan,
) !p3_async_manifest.Descriptor {
    if (plan.operations.len != 1 or
        (plan.terminal != .return_await and plan.terminal != .cancel) or
        plan.async_plan != null) return error.UnsupportedP3AsyncResourceComponent;
    const descriptor = plan.operations[0].descriptor;
    switch (plan.operations[0].payload_shape) {
        .resource_result_2word => {
            if (descriptor_matches_probe(descriptor)) {
                if (!matches_probe_resources(tokens)) return error.UnsupportedP3AsyncResourceComponent;
                return descriptor;
            }
            if (descriptor_matches_owned_error_probe(descriptor)) {
                if (!matches_owned_error_probe_resources(tokens)) return error.UnsupportedP3AsyncResourceComponent;
                return descriptor;
            }
        },
        .resource_result_nested => {
            if (!descriptor_matches_nested_resource_probe(descriptor) or
                !matches_nested_resource_probe_source(tokens)) return error.UnsupportedP3AsyncResourceComponent;
            _ = try resource_async_payload_layout(plan);
            return descriptor;
        },
        else => {},
    }
    return error.UnsupportedP3AsyncResourceComponent;
}

const ResourceAsyncPayloadLayout = struct {
    word_count: usize,
    buffer_bytes: u32,
    buffer_shift: u32,
    buffer_alignment: u32,
    tag_offset: u32,
    payload_offset: u32,
    value_node_count: usize = 0,
    linear_asset_count: usize = 0,
    resource_count: usize = 0,
    list_pointer_offset: ?u32 = null,
    list_length_offset: ?u32 = null,
    response_handle_offset: ?u32 = null,
    error_handle_offset: ?u32 = null,
    import_module: []const u8,
    payload_plan: *const component_async_plan.ResourcePayloadPlan,
    recursive_payload: *const p3_async_manifest.RecursivePayloadCanonical,
};

fn resource_async_payload_layout(
    plan: *const component_async_plan.ComponentAsyncFunctionPlan,
) !ResourceAsyncPayloadLayout {
    if (plan.operations.len != 1) return error.UnsupportedP3AsyncResourceComponent;
    const operation = &plan.operations[0];
    if (operation.payload_shape != .resource_result_2word and operation.payload_shape != .resource_result_nested) {
        return error.UnsupportedP3AsyncResourceComponent;
    }
    const payload = if (operation.resource_payload_plan) |*payload_plan|
        payload_plan
    else
        return error.UnsupportedP3AsyncResourceComponent;
    payload.value.validate() catch return error.UnsupportedP3AsyncResourceComponent;
    const recursive_payload = if (operation.descriptor.canonical.recursive_payload) |*metadata|
        metadata
    else
        return error.UnsupportedP3AsyncResourceComponent;
    p3_async_manifest.validate_recursive_payload_canonical(payload.value.allocator, recursive_payload) catch
        return error.UnsupportedP3AsyncResourceComponent;

    var expected_payload = component_async_plan.build_resource_payload_plan(payload.value.allocator, operation.descriptor) catch
        return error.UnsupportedP3AsyncResourceComponent;
    defer expected_payload.deinit(payload.value.allocator);
    if (!resource_async_payload_plans_equal(payload, &expected_payload)) {
        return error.UnsupportedP3AsyncResourceComponent;
    }

    if (recursive_payload.source_type.kind() != .result or
        payload.value.direction != .lift or
        payload.resources.terminal_action != .drop_owned or
        payload.resources.terminal_state != .pending or
        payload.resources.transfers.len != payload.value.resources.len) return error.UnsupportedP3AsyncResourceComponent;

    const words = payload.value.canonical_words;
    const root_variant = switch (recursive_payload.measured.layout) {
        .variant => |variant| variant,
        else => return error.UnsupportedP3AsyncResourceComponent,
    };
    const expected_bytes = std.math.mul(u32, @intCast(words.len), @sizeOf(u32)) catch return error.UnsupportedP3AsyncResourceComponent;
    if (words.len == 0 or
        words.len != operation.descriptor.canonical.core_results.len or
        words.len != operation.descriptor.canonical.completion_params.len or
        root_variant.byte_size != expected_bytes or
        payload.value.nodes.len == 0 or
        payload.value.nodes[0].byte_size != root_variant.byte_size or
        payload.value.nodes[0].alignment != root_variant.alignment or
        root_variant.cases.len != 2) return error.UnsupportedP3AsyncResourceComponent;

    for (words, operation.descriptor.canonical.core_results, operation.descriptor.canonical.completion_params) |word, core_result, completion_param| {
        if (word != .i32 or !std.mem.eql(u8, core_result, "i32") or !std.mem.eql(u8, completion_param, "i32")) {
            return error.UnsupportedP3AsyncResourceComponent;
        }
    }

    const buffer_shift = try resource_buffer_shift(root_variant.byte_size);
    var list_pointer_offset: ?u32 = null;
    var list_length_offset: ?u32 = null;
    for (payload.value.linear_assets) |asset| {
        if (asset.kind == .indirect or asset.allocation != .cabi_realloc or asset.free != .cabi_realloc) {
            return error.UnsupportedP3AsyncResourceComponent;
        }
        if (asset.kind != .list) continue;
        if (list_pointer_offset != null) return error.UnsupportedP3AsyncResourceComponent;
        const pointer_offset = asset.pointer_offset orelse return error.UnsupportedP3AsyncResourceComponent;
        const length_offset = asset.length_offset orelse return error.UnsupportedP3AsyncResourceComponent;
        const node = payload.value.nodes[asset.node_index];
        if (node.storage_domain != payload.value.nodes[0].storage_domain) return error.UnsupportedP3AsyncResourceComponent;
        list_pointer_offset = try add_payload_offset(node.offset, pointer_offset);
        list_length_offset = try add_payload_offset(node.offset, length_offset);
        try ensure_word_fits(root_variant.byte_size, list_pointer_offset.?);
        try ensure_word_fits(root_variant.byte_size, list_length_offset.?);
    }

    var response_handle_offset: ?u32 = null;
    var error_handle_offset: ?u32 = null;
    for (payload.value.resources) |resource| {
        if (resource.path.len == 0 or resource.node_index >= payload.value.nodes.len) {
            return error.UnsupportedP3AsyncResourceComponent;
        }
        const node = payload.value.nodes[resource.node_index];
        if (node.storage_domain != payload.value.nodes[0].storage_domain) return error.UnsupportedP3AsyncResourceComponent;
        try ensure_word_fits(root_variant.byte_size, node.offset);
        if (resource.path[0] == 0) {
            if (response_handle_offset == null) response_handle_offset = node.offset;
        } else if (resource.path[0] == 1) {
            if (error_handle_offset == null) error_handle_offset = node.offset;
        } else {
            return error.UnsupportedP3AsyncResourceComponent;
        }
    }

    return .{
        .word_count = words.len,
        .buffer_bytes = root_variant.byte_size,
        .buffer_shift = buffer_shift,
        .buffer_alignment = root_variant.alignment,
        .tag_offset = root_variant.tag_offset,
        .payload_offset = root_variant.payload_offset,
        .value_node_count = payload.value.nodes.len,
        .linear_asset_count = payload.value.linear_assets.len,
        .resource_count = payload.resources.transfers.len,
        .list_pointer_offset = list_pointer_offset,
        .list_length_offset = list_length_offset,
        .response_handle_offset = response_handle_offset,
        .error_handle_offset = error_handle_offset,
        .import_module = operation.descriptor.canonical.async_import_module,
        .payload_plan = payload,
        .recursive_payload = recursive_payload,
    };
}

fn resource_buffer_shift(value: u32) !u32 {
    if (value == 0) return error.UnsupportedP3AsyncResourceComponent;
    var capacity: u64 = 1;
    var shift: u32 = 0;
    while (capacity < value) : (shift += 1) {
        capacity <<= 1;
    }
    return shift;
}

fn add_payload_offset(base: u32, offset: u32) !u32 {
    return std.math.add(u32, base, offset) catch error.UnsupportedP3AsyncResourceComponent;
}

fn ensure_word_fits(buffer_bytes: u32, offset: u32) !void {
    const end = std.math.add(u32, offset, @sizeOf(u32)) catch return error.UnsupportedP3AsyncResourceComponent;
    if (end > buffer_bytes) return error.UnsupportedP3AsyncResourceComponent;
}

fn resource_async_payload_plans_equal(
    actual: *const component_async_plan.ResourcePayloadPlan,
    expected: *const component_async_plan.ResourcePayloadPlan,
) bool {
    if (!resource_async_value_plans_equal(&actual.value, &expected.value) or
        actual.resources.terminal_action != expected.resources.terminal_action or
        actual.resources.terminal_state != expected.resources.terminal_state or
        actual.resources.transfers.len != expected.resources.transfers.len) return false;

    for (actual.resources.transfers, expected.resources.transfers) |actual_transfer, expected_transfer| {
        if (!std.mem.eql(u8, actual_transfer.type_name, expected_transfer.type_name) or
            actual_transfer.direction != expected_transfer.direction or
            actual_transfer.drop_authority != expected_transfer.drop_authority or
            !std.mem.eql(u32, actual_transfer.path, expected_transfer.path)) return false;
    }
    return true;
}

fn resource_async_value_plans_equal(
    actual: *const component_value_plan.ValuePlan,
    expected: *const component_value_plan.ValuePlan,
) bool {
    if (actual.direction != expected.direction or
        !std.mem.eql(wit_abi_layout.CoreWord, actual.canonical_words, expected.canonical_words) or
        !std.mem.eql(u8, actual.descriptor.package, expected.descriptor.package) or
        !std.mem.eql(u8, actual.descriptor.world, expected.descriptor.world) or
        !std.mem.eql(u8, actual.descriptor.member, expected.descriptor.member) or
        !std.mem.eql(u8, actual.descriptor.revision, expected.descriptor.revision) or
        !std.mem.eql(u8, actual.descriptor.schema_hash, expected.descriptor.schema_hash) or
        actual.nodes.len != expected.nodes.len or
        actual.linear_assets.len != expected.linear_assets.len or
        actual.resources.len != expected.resources.len or
        actual.cleanup_ledger.entries.len != expected.cleanup_ledger.entries.len) return false;

    for (actual.nodes, expected.nodes) |actual_node, expected_node| {
        if (!std.mem.eql(u32, actual_node.path, expected_node.path) or
            actual_node.kind != expected_node.kind or
            actual_node.storage_domain != expected_node.storage_domain or
            actual_node.offset != expected_node.offset or
            actual_node.byte_size != expected_node.byte_size or
            actual_node.alignment != expected_node.alignment or
            !indirect_measurements_equal(actual_node.slot_indirect, expected_node.slot_indirect) or
            !indirect_measurements_equal(actual_node.indirect, expected_node.indirect) or
            !std.mem.eql(wit_abi_layout.CoreWord, actual_node.canonical_words, expected_node.canonical_words)) return false;
    }
    for (actual.linear_assets, expected.linear_assets) |actual_asset, expected_asset| {
        if (actual_asset.node_index != expected_asset.node_index or
            !std.mem.eql(u32, actual_asset.path, expected_asset.path) or
            actual_asset.kind != expected_asset.kind or
            actual_asset.storage_domain != expected_asset.storage_domain or
            actual_asset.pointer_offset != expected_asset.pointer_offset or
            actual_asset.length_offset != expected_asset.length_offset or
            actual_asset.element_byte_size != expected_asset.element_byte_size or
            actual_asset.element_alignment != expected_asset.element_alignment or
            actual_asset.element_stride != expected_asset.element_stride or
            actual_asset.allocation != expected_asset.allocation or
            actual_asset.free != expected_asset.free) return false;
    }
    for (actual.resources, expected.resources) |actual_resource, expected_resource| {
        if (actual_resource.node_index != expected_resource.node_index or
            !std.mem.eql(u32, actual_resource.path, expected_resource.path) or
            !std.mem.eql(u8, actual_resource.type_name, expected_resource.type_name) or
            actual_resource.mode != expected_resource.mode) return false;
    }
    for (actual.cleanup_ledger.entries, expected.cleanup_ledger.entries) |actual_entry, expected_entry| {
        if (actual_entry.kind != expected_entry.kind or
            actual_entry.index != expected_entry.index or
            actual_entry.node_index != expected_entry.node_index) return false;
    }
    return true;
}

fn indirect_measurements_equal(
    actual: ?wit_abi_layout.IndirectMeasurement,
    expected: ?wit_abi_layout.IndirectMeasurement,
) bool {
    if (actual == null or expected == null) return actual == null and expected == null;
    const actual_value = actual.?;
    const expected_value = expected.?;
    return actual_value.allocation == expected_value.allocation and
        actual_value.free == expected_value.free and
        std.mem.eql(wit_abi_layout.CoreWord, actual_value.core_words, expected_value.core_words);
}

fn nested_resource_result_shape(descriptor: p3_async_manifest.Descriptor) ?p3_async_manifest.ResourceResultNestedShape {
    const lowering = p3_async_manifest.lowering_shape(descriptor) orelse return null;
    return switch (lowering) {
        .resource_result_nested => |shape| shape,
        else => null,
    };
}

fn descriptor_matches_nested_resource_probe(descriptor: p3_async_manifest.Descriptor) bool {
    const shape = nested_resource_result_shape(descriptor) orelse return false;
    return std.mem.eql(u8, descriptor.locator, "do:resource-probe-owned-error-nested/http@0.1.0") and
        std.mem.eql(u8, descriptor.member, "send") and
        std.mem.eql(u8, descriptor.effect, "async") and
        std.mem.eql(u8, shape.source_param, "HttpRequest") and
        std.mem.eql(u8, shape.source_result, "Result<ResponseEnvelope,HttpErrorResource>") and
        std.mem.eql(u8, shape.request_resource, "request") and
        std.mem.eql(u8, shape.response_resource, "response") and
        std.mem.eql(u8, shape.error_resource, "error-resource") and
        std.mem.eql(u8, descriptor.wit.package, "do:resource-probe-owned-error-nested@0.1.0") and
        std.mem.eql(u8, descriptor.wit.interface, "http") and
        std.mem.eql(u8, descriptor.wit.operation, "send") and
        std.mem.eql(u8, descriptor.wit.world, "nested-owned-error-result-probe") and
        std.mem.eql(u8, descriptor.wit.parameter, "request");
}

fn matches_nested_resource_probe_source(tokens: []const lexer.Token) bool {
    return has_resource_decl(tokens, "HttpRequest", "do:resource-probe-owned-error-nested/http/request") and
        has_resource_decl(tokens, "HttpResponse", "do:resource-probe-owned-error-nested/http/response") and
        has_resource_decl(tokens, "HttpErrorResource", "do:resource-probe-owned-error-nested/http/error-resource") and
        has_nested_response_envelope(tokens);
}

fn has_nested_response_envelope(tokens: []const lexer.Token) bool {
    var i: usize = 0;
    while (i + 8 < tokens.len) : (i += 1) {
        if (tokens[i].kind != .ident or !std.mem.eql(u8, tokens[i].lexeme, "ResponseEnvelope") or
            !tok_eq(tokens[i + 1], "{") or
            !tok_eq(tokens[i + 2], "values") or
            !tok_eq(tokens[i + 3], "[") or
            !tok_eq(tokens[i + 4], "u32") or
            !tok_eq(tokens[i + 5], "]") or
            !tok_eq(tokens[i + 6], "response") or
            !tok_eq(tokens[i + 7], "HttpResponse") or
            !tok_eq(tokens[i + 8], "}")) continue;
        return true;
    }
    return false;
}

fn descriptor_matches_probe(descriptor: p3_async_manifest.Descriptor) bool {
    const shape = p3_async_manifest.lowering_shape(descriptor) orelse return false;
    const resource = switch (shape) {
        .resource_result_2word => |value| value,
        else => return false,
    };
    return std.mem.eql(u8, descriptor.locator, "do:resource-probe/http@0.1.0") and
        std.mem.eql(u8, descriptor.member, "send") and
        std.mem.eql(u8, resource.source_param, "HttpRequest") and
        std.mem.eql(u8, descriptor.result, "Result<HttpResponse,HttpError>") and
        std.mem.eql(u8, resource.resource, "request") and
        descriptor.canonical.async_import_module.len != 0 and
        descriptor.canonical.async_import_name.len != 0 and
        std.mem.eql(u8, descriptor.wit.package, "do:resource-probe@0.1.0") and
        std.mem.eql(u8, descriptor.wit.interface, "http") and
        std.mem.eql(u8, descriptor.wit.operation, "send") and
        std.mem.eql(u8, descriptor.wit.world, "async-resource-probe") and
        std.mem.eql(u8, descriptor.wit.parameter, "request");
}

fn matches_probe_resources(tokens: []const lexer.Token) bool {
    return has_resource_decl(tokens, "HttpRequest", "do:resource-probe/http/request") and
        has_resource_decl(tokens, "HttpResponse", "do:resource-probe/http/response");
}

fn descriptor_matches_owned_error_probe(descriptor: p3_async_manifest.Descriptor) bool {
    const shape = p3_async_manifest.lowering_shape(descriptor) orelse return false;
    const resource = switch (shape) {
        .resource_result_2word => |value| value,
        else => return false,
    };
    return std.mem.eql(u8, descriptor.locator, "do:resource-probe-owned-error/http@0.1.0") and
        std.mem.eql(u8, descriptor.member, "send") and
        std.mem.eql(u8, resource.source_param, "HttpRequest") and
        std.mem.eql(u8, descriptor.result, "Result<HttpResponse,HttpErrorResource>") and
        std.mem.eql(u8, resource.resource, "request") and
        descriptor.canonical.async_import_module.len != 0 and
        descriptor.canonical.async_import_name.len != 0 and
        std.mem.eql(u8, descriptor.wit.package, "do:resource-probe-owned-error@0.1.0") and
        std.mem.eql(u8, descriptor.wit.interface, "http") and
        std.mem.eql(u8, descriptor.wit.operation, "send") and
        std.mem.eql(u8, descriptor.wit.world, "owned-error-result-probe") and
        std.mem.eql(u8, descriptor.wit.parameter, "request");
}

fn matches_owned_error_probe_resources(tokens: []const lexer.Token) bool {
    return has_resource_decl(tokens, "HttpRequest", "do:resource-probe-owned-error/http/request") and
        has_resource_decl(tokens, "HttpResponse", "do:resource-probe-owned-error/http/response") and
        has_resource_decl(tokens, "HttpErrorResource", "do:resource-probe-owned-error/http/error-resource");
}

fn has_resource_decl(tokens: []const lexer.Token, type_name: []const u8, path: []const u8) bool {
    var i: usize = 0;
    while (i + 5 < tokens.len) : (i += 1) {
        if (tokens[i].kind != .ident or !std.mem.eql(u8, tokens[i].lexeme, type_name) or !tok_eq(tokens[i + 1], "=") or !tok_eq(tokens[i + 2], "@") or !tok_eq(tokens[i + 3], "wasi_resource") or !tok_eq(tokens[i + 4], "(")) continue;
        const resource_path = string_token_body(tokens[i + 5].lexeme) orelse continue;
        if (std.mem.eql(u8, resource_path, path)) return true;
    }
    return false;
}

fn emit_resource_async_core_wat(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    payload_layout: ResourceAsyncPayloadLayout,
) ![]u8 {
    var slots = [_]async_model.FrameLayoutSlot{.{
        .name = "result-ptr",
        .storage = .i32,
        .offset = 16,
    }};
    const layout = async_model.FrameLayout{ .size = 24, .slots = &slots };
    var gc_frame_runtime = std.ArrayList(u8).empty;
    defer gc_frame_runtime.deinit(allocator);
    try gc_async_frame.emit_frame_table_layout(allocator, &gc_frame_runtime, layout);
    try append_canonical_buffer_metadata(allocator, &gc_frame_runtime, payload_layout.buffer_bytes);
    try append_resource_payload_metadata(allocator, &gc_frame_runtime, payload_layout);
    try gc_async_frame.emit_frame_table_allocator_with_bytes(allocator, &gc_frame_runtime, layout.size);

    const async_import = try generated_text.alloc_fmt(
        allocator,
        "(import \"{[module]s}\" \"{[name]s}\"",
        .{ .module = descriptor.canonical.async_import_module, .name = descriptor.canonical.async_import_name },
    );
    defer allocator.free(async_import);
    const buffer_bytes = try generated_text.alloc_fmt(allocator, "{[value]d}", .{ .value = payload_layout.buffer_bytes });
    defer allocator.free(buffer_bytes);
    const buffer_shift = try generated_text.alloc_fmt(allocator, "{[value]d}", .{ .value = payload_layout.buffer_shift });
    defer allocator.free(buffer_shift);
    const task_return_params = try format_task_return_params(allocator, payload_layout.word_count);
    defer allocator.free(task_return_params);
    const result_word_loads = try format_result_word_loads(allocator, payload_layout.word_count);
    defer allocator.free(result_word_loads);
    const result_error_stores = try format_result_error_stores(allocator, payload_layout);
    defer allocator.free(result_error_stores);
    var wat = try generated_text.alloc_block(allocator, 0, resource_async_core_wat);
    wat = try replace_and_free(allocator, wat, "[gc-frame-runtime]", gc_frame_runtime.items);
    wat = try replace_and_free(allocator, wat, "[task-return-params]", task_return_params);
    wat = try replace_and_free(allocator, wat, "[canonical-buffer-size-value]", buffer_bytes);
    wat = try replace_and_free(allocator, wat, "[canonical-buffer-shift]", buffer_shift);
    wat = try replace_and_free(allocator, wat, "[resource-result-load-words]", result_word_loads);
    wat = try replace_and_free(allocator, wat, "[resource-result-error-stores]", result_error_stores);
    wat = try replace_and_free(allocator, wat, "(import \"do:resource-probe/http@0.1.0\" \"[async-lower]send\"", async_import);
    const resource_drop_imports = try format_resource_drop_imports(allocator, payload_layout);
    defer allocator.free(resource_drop_imports);
    const has_owned_error = has_resource_in_result_case(payload_layout, 1);
    const result_marker = if (has_owned_error)
        "  ;; [resource-owned-error-result]\n"
    else
        "";
    wat = try replace_and_free(allocator, wat, "[resource-owned-error-result]", result_marker);
    wat = try replace_and_free(allocator, wat, "[resource-owned-error-drop-import]", resource_drop_imports);
    wat = try replace_and_free(allocator, wat, "do:resource-probe/http@0.1.0", descriptor.canonical.async_import_module);
    return wat;
}

fn emit_resource_async_cancel_core_wat(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    payload_layout: ResourceAsyncPayloadLayout,
) ![]u8 {
    var slots = [_]async_model.FrameLayoutSlot{.{
        .name = "result-ptr",
        .storage = .i32,
        .offset = 16,
    }};
    const layout = async_model.FrameLayout{ .size = 24, .slots = &slots };
    var gc_frame_runtime = std.ArrayList(u8).empty;
    defer gc_frame_runtime.deinit(allocator);
    try gc_async_frame.emit_frame_table_layout(allocator, &gc_frame_runtime, layout);
    try append_canonical_buffer_metadata(allocator, &gc_frame_runtime, payload_layout.buffer_bytes);
    try append_resource_payload_metadata(allocator, &gc_frame_runtime, payload_layout);
    try gc_async_frame.emit_frame_table_allocator_with_bytes(allocator, &gc_frame_runtime, layout.size);

    const async_import = try generated_text.alloc_fmt(
        allocator,
        "(import \"{[module]s}\" \"{[name]s}\"",
        .{ .module = descriptor.canonical.async_import_module, .name = descriptor.canonical.async_import_name },
    );
    defer allocator.free(async_import);
    const resource_drop_imports = try format_resource_drop_imports(allocator, payload_layout);
    defer allocator.free(resource_drop_imports);
    const buffer_bytes = try generated_text.alloc_fmt(allocator, "{[value]d}", .{ .value = payload_layout.buffer_bytes });
    defer allocator.free(buffer_bytes);
    const buffer_alignment = try generated_text.alloc_fmt(allocator, "{[value]d}", .{ .value = payload_layout.buffer_alignment });
    defer allocator.free(buffer_alignment);
    const cleanup_body = try format_cancel_result_cleanup(allocator, payload_layout);
    defer allocator.free(cleanup_body);
    var wat = try generated_text.alloc_block(allocator, 0, resource_async_cancel_core_wat);
    wat = try replace_and_free(allocator, wat, "[gc-frame-runtime]", gc_frame_runtime.items);
    wat = try replace_and_free(allocator, wat, "[resource-owned-error-cancel-drop-import]", resource_drop_imports);
    const result_plan = try format_resource_payload_metadata(allocator, payload_layout);
    defer allocator.free(result_plan);
    wat = try replace_and_free(allocator, wat, "[resource-result-plan]", result_plan);
    wat = try replace_and_free(allocator, wat, "[canonical-buffer-size-value]", buffer_bytes);
    wat = try replace_and_free(allocator, wat, "[canonical-buffer-alignment]", buffer_alignment);
    wat = try replace_and_free(allocator, wat, "[resource-result-cancel-drop-body]", cleanup_body);
    const cabi_realloc = try resource_async_cabi_realloc(allocator);
    defer allocator.free(cabi_realloc);
    wat = try replace_and_free(allocator, wat, "[cabi-realloc]", cabi_realloc);
    wat = try replace_and_free(allocator, wat, "(import \"do:resource-probe/http@0.1.0\" \"[async-lower]send\"", async_import);
    return replace_and_free(allocator, wat, "do:resource-probe/http@0.1.0", descriptor.canonical.async_import_module);
}

fn resource_async_cabi_realloc(allocator: std.mem.Allocator) ![]u8 {
    const start_marker = "  (func (export \"cabi_realloc\")";
    const end_marker = "  (func (export \"_initialize\")";
    const start = std.mem.indexOf(u8, resource_async_core_wat, start_marker) orelse return error.InvalidResourceAsyncTemplate;
    const end = std.mem.indexOfPos(u8, resource_async_core_wat, start, end_marker) orelse return error.InvalidResourceAsyncTemplate;
    return replace_all(
        allocator,
        resource_async_core_wat[start..end],
        "(func (export \"cabi_realloc\")",
        "(func $cabi_realloc (export \"cabi_realloc\")",
    );
}

fn format_cancel_result_cleanup(
    allocator: std.mem.Allocator,
    payload_layout: ResourceAsyncPayloadLayout,
) ![]u8 {
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    const root_variant = switch (payload_layout.recursive_payload.measured.layout) {
        .variant => |variant| variant,
        else => return error.UnsupportedP3AsyncResourceComponent,
    };
    const payload = payload_layout.payload_plan;
    for (root_variant.cases, 0..) |case, case_index| {
        try append_result_ptr_load(allocator, &out, payload_layout.tag_offset, "    ");
        try generated_text.append_fmt(
            allocator,
            &out,
            "    i32.const {[tag]d}\n    i32.eq\n    if\n",
            .{ .tag = case.tag },
        );
        for (payload.value.cleanup_ledger.entries) |entry| {
            const path = switch (entry.kind) {
                .linear => payload.value.linear_assets[@intCast(entry.index)].path,
                .resource => payload.value.resources[@intCast(entry.index)].path,
            };
            if (path.len == 0 or path[0] != case_index) continue;
            switch (entry.kind) {
                .linear => try append_linear_asset_release(
                    allocator,
                    &out,
                    payload_layout,
                    payload.value.linear_assets[@intCast(entry.index)],
                ),
                .resource => {
                    const transfer_index: usize = @intCast(entry.index);
                    const node = payload.value.nodes[entry.node_index];
                    const symbol_index = try resource_drop_symbol_index(allocator, payload_layout, transfer_index);
                    try append_result_ptr_load(allocator, &out, node.offset, "      ");
                    try generated_text.append_fmt(
                        allocator,
                        &out,
                        "      call $resource-drop-{[symbol]d}\n",
                        .{ .symbol = symbol_index },
                    );
                },
            }
        }
        try out.appendSlice(allocator, "    end\n");
    }
    return out.toOwnedSlice(allocator);
}

fn append_linear_asset_release(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    payload_layout: ResourceAsyncPayloadLayout,
    asset: component_value_plan.LinearAsset,
) !void {
    if (asset.free != .cabi_realloc) return error.UnsupportedP3AsyncResourceComponent;
    const node = payload_layout.payload_plan.value.nodes[asset.node_index];
    const pointer_offset = try add_payload_offset(
        node.offset,
        asset.pointer_offset orelse return error.UnsupportedP3AsyncResourceComponent,
    );
    const length_offset = try add_payload_offset(
        node.offset,
        asset.length_offset orelse return error.UnsupportedP3AsyncResourceComponent,
    );
    try ensure_word_fits(payload_layout.buffer_bytes, pointer_offset);
    try ensure_word_fits(payload_layout.buffer_bytes, length_offset);
    try append_result_ptr_load(allocator, out, pointer_offset, "      ");
    try append_result_ptr_load(allocator, out, length_offset, "      ");

    const alignment: u32 = switch (asset.kind) {
        .list, .map => blk: {
            const stride = asset.element_stride orelse return error.UnsupportedP3AsyncResourceComponent;
            const element_alignment = asset.element_alignment orelse return error.UnsupportedP3AsyncResourceComponent;
            try generated_text.append_fmt(
                allocator,
                out,
                "      i32.const {[stride]d}\n      i32.mul\n",
                .{ .stride = stride },
            );
            break :blk element_alignment;
        },
        .text => 1,
        .indirect => return error.UnsupportedP3AsyncResourceComponent,
    };
    try generated_text.append_fmt(
        allocator,
        out,
        "      i32.const {[alignment]d}\n      i32.const 0\n      call $cabi_realloc\n      drop\n",
        .{ .alignment = alignment },
    );
}

fn format_resource_drop_imports(
    allocator: std.mem.Allocator,
    payload_layout: ResourceAsyncPayloadLayout,
) ![]u8 {
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    const transfers = payload_layout.payload_plan.resources.transfers;
    for (transfers, 0..) |_, transfer_index| {
        const symbol_index = try resource_drop_symbol_index(allocator, payload_layout, transfer_index);
        if (symbol_index != transfer_index) continue;
        const action = try resource_action_for_transfer(allocator, payload_layout, transfer_index);
        try generated_text.append_fmt(
            allocator,
            &out,
            "  (import \"{[module]s}\" \"{[name]s}\" (func $resource-drop-{[symbol]d} (type $resource-drop)))\n",
            .{ .module = payload_layout.import_module, .name = action.drop_import, .symbol = symbol_index },
        );
    }
    return out.toOwnedSlice(allocator);
}

fn resource_drop_symbol_index(
    allocator: std.mem.Allocator,
    payload_layout: ResourceAsyncPayloadLayout,
    transfer_index: usize,
) !usize {
    const action = try resource_action_for_transfer(allocator, payload_layout, transfer_index);
    const transfers = payload_layout.payload_plan.resources.transfers;
    for (0..transfer_index) |previous_index| {
        const previous = try resource_action_for_transfer(allocator, payload_layout, previous_index);
        if (std.mem.eql(u8, previous.drop_import, action.drop_import)) return previous_index;
    }
    if (transfer_index >= transfers.len) return error.UnsupportedP3AsyncResourceComponent;
    return transfer_index;
}

fn resource_action_for_transfer(
    allocator: std.mem.Allocator,
    payload_layout: ResourceAsyncPayloadLayout,
    transfer_index: usize,
) !p3_async_manifest.RecursivePayloadResourceAction {
    const transfers = payload_layout.payload_plan.resources.transfers;
    if (transfer_index >= transfers.len) return error.UnsupportedP3AsyncResourceComponent;
    const transfer = transfers[transfer_index];
    var found: ?p3_async_manifest.RecursivePayloadResourceAction = null;
    for (payload_layout.recursive_payload.resource_actions) |action| {
        if (!std.mem.eql(u8, action.resource, transfer.type_name)) continue;
        const action_path = component_async_plan.recursive_payload_action_path_indices(
            allocator,
            &payload_layout.recursive_payload.source_type,
            action.path,
        ) catch return error.UnsupportedP3AsyncResourceComponent;
        defer allocator.free(action_path);
        if (!std.mem.eql(u32, action_path, transfer.path)) continue;
        if (found != null) return error.UnsupportedP3AsyncResourceComponent;
        found = action;
    }
    return found orelse error.UnsupportedP3AsyncResourceComponent;
}

fn has_resource_in_result_case(payload_layout: ResourceAsyncPayloadLayout, case_index: usize) bool {
    for (payload_layout.payload_plan.resources.transfers) |transfer| {
        if (transfer.path.len != 0 and transfer.path[0] == case_index and transfer.drop_authority) return true;
    }
    return false;
}

fn append_result_ptr_load(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    offset: u32,
    indent: []const u8,
) !void {
    try out.appendSlice(allocator, indent);
    try out.appendSlice(allocator, "local.get $result-ptr\n");
    if (offset != 0) {
        try out.appendSlice(allocator, indent);
        try generated_text.append_fmt(allocator, out, "i32.const {[offset]d}\n", .{ .offset = offset });
        try out.appendSlice(allocator, indent);
        try out.appendSlice(allocator, "i32.add\n");
    }
    try out.appendSlice(allocator, indent);
    try out.appendSlice(allocator, "i32.load\n");
}

fn append_canonical_buffer_metadata(allocator: std.mem.Allocator, out: *std.ArrayList(u8), buffer_bytes: u32) !void {
    const bytes = try async_byte_budget.bytes_for_canonical_buffer(0, @intCast(buffer_bytes));
    const metadata = try generated_text.alloc_fmt(allocator, "  ;; [canonical-buffer-bytes] {[bytes]d}\n", .{ .bytes = bytes });
    defer allocator.free(metadata);
    try out.appendSlice(allocator, metadata);
}

fn append_resource_payload_metadata(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    payload_layout: ResourceAsyncPayloadLayout,
) !void {
    const metadata = try format_resource_payload_metadata(allocator, payload_layout);
    defer allocator.free(metadata);
    try out.appendSlice(allocator, metadata);
}

fn format_resource_payload_metadata(allocator: std.mem.Allocator, payload_layout: ResourceAsyncPayloadLayout) ![]u8 {
    const pointer_offset = payload_layout.list_pointer_offset orelse return allocator.dupe(u8, "");
    const length_offset = payload_layout.list_length_offset orelse return error.UnsupportedP3AsyncResourceComponent;
    const response_handle_offset = payload_layout.response_handle_offset orelse return error.UnsupportedP3AsyncResourceComponent;
    const error_handle_offset = payload_layout.error_handle_offset orelse return error.UnsupportedP3AsyncResourceComponent;

    var list_element_stride: ?u32 = null;
    for (payload_layout.payload_plan.value.linear_assets) |asset| {
        if (asset.kind != .list) continue;
        if (list_element_stride != null) return error.UnsupportedP3AsyncResourceComponent;
        list_element_stride = asset.element_stride orelse return error.UnsupportedP3AsyncResourceComponent;
    }
    const stride = list_element_stride orelse return error.UnsupportedP3AsyncResourceComponent;
    return generated_text.alloc_fmt(
        allocator,
        "  ;; [resource-value-plan] nodes={[nodes]d} linear-assets={[assets]d} resources={[resources]d} words={[words]d}\n  ;; [resource-result-layout] size={[size]d} alignment={[alignment]d} tag={[tag]d} payload={[payload]d}\n  ;; [resource-list-layout] pointer={[pointer]d} length={[length]d} response={[response]d} error={[error_offset]d} stride={[stride]d} alloc=cabi_realloc free=cabi_realloc\n",
        .{
            .nodes = payload_layout.value_node_count,
            .assets = payload_layout.linear_asset_count,
            .resources = payload_layout.resource_count,
            .words = payload_layout.word_count,
            .size = payload_layout.buffer_bytes,
            .alignment = payload_layout.buffer_alignment,
            .tag = payload_layout.tag_offset,
            .payload = payload_layout.payload_offset,
            .pointer = pointer_offset,
            .length = length_offset,
            .response = response_handle_offset,
            .error_offset = error_handle_offset,
            .stride = stride,
        },
    );
}

fn format_task_return_params(allocator: std.mem.Allocator, word_count: usize) ![]u8 {
    if (word_count == 0) return error.UnsupportedP3AsyncResourceComponent;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    for (0..word_count) |index| {
        if (index != 0) try out.append(allocator, ' ');
        try out.appendSlice(allocator, "i32");
    }
    return out.toOwnedSlice(allocator);
}

fn format_result_word_loads(allocator: std.mem.Allocator, word_count: usize) ![]u8 {
    if (word_count == 0) return error.UnsupportedP3AsyncResourceComponent;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    for (0..word_count) |index| {
        try out.appendSlice(allocator, "      local.get $frame-ref\n      struct.get $async-frame $slot-result-ptr\n");
        if (index != 0) {
            const offset = try std.fmt.allocPrint(allocator, "      i32.const {d}\n      i32.add\n", .{index * @sizeOf(u32)});
            defer allocator.free(offset);
            try out.appendSlice(allocator, offset);
        }
        try out.appendSlice(allocator, "      i32.load\n");
    }
    return out.toOwnedSlice(allocator);
}

fn format_result_error_stores(allocator: std.mem.Allocator, payload_layout: ResourceAsyncPayloadLayout) ![]u8 {
    if (payload_layout.word_count < 2) return error.UnsupportedP3AsyncResourceComponent;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    for (0..payload_layout.word_count) |index| {
        try out.appendSlice(allocator, "        local.get $frame-ref\n        struct.get $async-frame $slot-result-ptr\n");
        if (index != 0) {
            const offset = try std.fmt.allocPrint(allocator, "        i32.const {d}\n        i32.add\n", .{index * @sizeOf(u32)});
            defer allocator.free(offset);
            try out.appendSlice(allocator, offset);
        }
        if (index == 0) {
            try out.appendSlice(allocator, "        i32.const 0\n");
        } else if (index == 1) {
            try out.appendSlice(allocator, "        local.get 2\n");
        } else {
            try out.appendSlice(allocator, "        i32.const 0\n");
        }
        try out.appendSlice(allocator, "        i32.store\n");
    }
    return out.toOwnedSlice(allocator);
}

fn replace_and_free(allocator: std.mem.Allocator, input: []u8, needle: []const u8, replacement: []const u8) ![]u8 {
    const replaced = try replace_all(allocator, input, needle, replacement);
    allocator.free(input);
    return replaced;
}

fn replace_all(allocator: std.mem.Allocator, input: []const u8, needle: []const u8, replacement: []const u8) ![]u8 {
    if (needle.len == 0) return error.UnsupportedP3AsyncResourceComponent;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    var remainder = input;
    while (std.mem.indexOf(u8, remainder, needle)) |idx| {
        try out.appendSlice(allocator, remainder[0..idx]);
        try out.appendSlice(allocator, replacement);
        remainder = remainder[idx + needle.len ..];
    }
    try out.appendSlice(allocator, remainder);
    return out.toOwnedSlice(allocator);
}

const resource_async_component_wit = @embedFile("p3_async_resource_probe.wit");
const resource_async_cancel_component_wit = @embedFile("p3_async_resource_cancel_probe.wit");
const resource_owned_error_component_wit = @embedFile("p3_async_resource_owned_error_probe.wit");
const resource_owned_error_cancel_component_wit = @embedFile("p3_async_resource_owned_error_cancel_probe.wit");
const resource_owned_error_nested_component_wit = @embedFile("p3_async_resource_owned_error_nested_probe.wit");
const resource_owned_error_nested_cancel_component_wit = @embedFile("p3_async_resource_owned_error_nested_cancel_probe.wit");

const resource_async_cancel_core_wat =
    \\(module
    \\  (type $async-lower-send (func (param i32 i32) (result i32)))
    \\  (type $resource-drop (func (param i32)))
    \\  (type $task-return (func))
    \\  (type $root-noargs (func))
    \\  (type $root-cancel (func (param i32) (result i32)))
    \\  (type $async-run (func (param i32) (result i32)))
    \\  (type $async-run-callback (func (param i32 i32 i32) (result i32)))
    \\  (type $cabi-realloc (func (param i32 i32 i32 i32) (result i32)))
    \\  (import "do:resource-probe/http@0.1.0" "[async-lower]send"
    \\    (func $send (type $async-lower-send)))
    \\  (import "do:resource-probe/http@0.1.0" "[resource-drop]request"
    \\    (func $drop-request (type $resource-drop)))
    \\  (import "do:resource-probe/http@0.1.0" "[resource-drop]response"
    \\    (func $drop-response (type $resource-drop)))
    \\[resource-owned-error-cancel-drop-import]
    \\[resource-result-plan]
    \\  (import "[export]$root" "[task-cancel]" (func $task-cancel (type $root-noargs)))
    \\  (import "$root" "[subtask-cancel]" (func $subtask-cancel (type $root-cancel)))
    \\  (import "$root" "[subtask-drop]" (func $subtask-drop (type $resource-drop)))
    \\  (import "[export]$root" "[task-return]cancel" (func $task-return (type $task-return)))
    \\  (memory (export "memory") 1)
    \\[gc-frame-runtime]
    \\  (global $heap-next (mut i32) (i32.const 65536))
    \\  (func (export "[async-lift]cancel") (type $async-run)
    \\    (local $subtask i32)
    \\    (local $result-ptr i32)
    \\    i32.const 0
    \\    i32.const 0
    \\    i32.const [canonical-buffer-alignment]
    \\    i32.const [canonical-buffer-size-value]
    \\    call $cabi_realloc
    \\    local.set $result-ptr
    \\    local.get 0
    \\    local.get $result-ptr
    \\    call $send
    \\    local.set $subtask
    \\    local.get $subtask
    \\    i32.const 2
    \\    i32.eq
    \\    if (result i32)
    \\      ;; [resource-result-cancel] immediate terminal
    \\[resource-result-cancel-drop-body]
    \\      local.get $result-ptr
    \\      i32.const [canonical-buffer-size-value]
    \\      i32.const [canonical-buffer-alignment]
    \\      i32.const 0
    \\      call $cabi_realloc
    \\      drop
    \\      call $task-return
    \\      i32.const 0
    \\    else
    \\      local.get $subtask
    \\      i32.const 4
    \\      i32.shr_u
    \\      call $subtask-cancel
    \\      i32.const 4
    \\      i32.ne
    \\      if
    \\        unreachable
    \\      end
    \\      ;; [resource-result-cancel] pending terminal
    \\      local.get $subtask
    \\      i32.const 4
    \\      i32.shr_u
    \\      call $subtask-drop
    \\      local.get $result-ptr
    \\      i32.const [canonical-buffer-size-value]
    \\      i32.const [canonical-buffer-alignment]
    \\      i32.const 0
    \\      call $cabi_realloc
    \\      drop
    \\      call $task-return
    \\      i32.const 0
    \\    end
    \\  )
    \\  (func (export "[callback][async-lift]cancel") (type $async-run-callback)
    \\    unreachable)
    \\[cabi-realloc]
    \\  (func (export "_initialize"))
    \\)
;

const resource_async_core_wat =
    \\(module
    \\  (type $async-lower-send (func (param i32 i32) (result i32)))
    \\  (type $resource-drop (func (param i32)))
    \\  (type $task-return (func (param [task-return-params])))
    \\  (type $waitable-set-new (func (result i32)))
    \\  (type $waitable-join (func (param i32 i32)))
    \\  (type $async-run (func (param i32) (result i32)))
    \\  (type $async-run-callback (func (param i32 i32 i32) (result i32)))
    \\  (type $cabi-realloc (func (param i32 i32 i32 i32) (result i32)))
    \\  (type $initialize (func))
    \\  (import "do:resource-probe/http@0.1.0" "[async-lower]send" (func $send (type $async-lower-send)))
    \\  (import "do:resource-probe/http@0.1.0" "[resource-drop]request" (func $drop-request (type $resource-drop)))
    \\  (import "do:resource-probe/http@0.1.0" "[resource-drop]response" (func $drop-response (type $resource-drop)))
    \\[resource-owned-error-drop-import]
    \\[resource-owned-error-result]
    \\  (import "$root" "[waitable-set-new]" (func $waitable-set-new (type $waitable-set-new)))
    \\  (import "$root" "[waitable-set-wait]" (func $waitable-set-wait (param i32 i32) (result i32)))
    \\  (import "$root" "[waitable-join]" (func $waitable-join (type $waitable-join)))
    \\  (import "$root" "[context-get-0]" (func $context-get-0 (result i32)))
    \\  (import "$root" "[context-set-0]" (func $context-set-0 (param i32)))
    \\  (import "[export]$root" "[task-return]run" (func $task-return (type $task-return)))
    \\  (memory (export "memory") 1)
    \\  (global $heap-next (mut i32) (i32.const 65536))
    \\[gc-frame-runtime]
    \\  (func $result-buffer-for-handle (param $handle i32) (result i32)
    \\    (local $required-bytes i32)
    \\    i64.const [canonical-buffer-size-value]
    \\    call $async-byte-budget-reserve
    \\    i32.eqz
    \\    if unreachable end
    \\    local.get $handle
    \\    i32.const [canonical-buffer-shift]
    \\    i32.shl
    \\    i32.const [canonical-buffer-size-value]
    \\    i32.add
    \\    local.tee $required-bytes
    \\    memory.size
    \\    i32.const 16
    \\    i32.shl
    \\    i32.gt_u
    \\    if
    \\      local.get $required-bytes
    \\      i32.const 65535
    \\      i32.add
    \\      i32.const 16
    \\      i32.shr_u
    \\      memory.size
    \\      i32.sub
    \\      memory.grow
    \\      i32.const -1
    \\      i32.eq
    \\      if
    \\        i64.const [canonical-buffer-size-value]
    \\        call $async-byte-budget-release
    \\        unreachable
    \\      end
    \\    end
    \\    local.get $handle
    \\    i32.const [canonical-buffer-shift]
    \\    i32.shl
    \\  )
    \\  (func $canonical-buffer-release
    \\    i64.const [canonical-buffer-size-value]
    \\    call $async-byte-budget-release
    \\  )
    \\  (func (export "[async-lift]run") (type $async-run) (param $request i32) (result i32) (local $frame i32) (local $frame-ref (ref $async-frame)) (local $subtask i32)
    \\    i32.const 1
    \\    call $waitable-set-new
    \\    i32.const 0
    \\    i32.const 0
    \\    i32.const 0
    \\    struct.new $async-frame
    \\    call $frame-alloc
    \\    local.tee $frame
    \\    call $context-set-0
    \\    local.get $frame
    \\    table.get $async-frames
    \\    ref.as_non_null
    \\    local.set $frame-ref
    \\    local.get $frame-ref
    \\    local.get $frame
    \\    call $result-buffer-for-handle
    \\    struct.set $async-frame $slot-result-ptr
    \\    local.get $request
    \\    local.get $frame-ref
    \\    struct.get $async-frame $slot-result-ptr
    \\    call $send
    \\    local.set $subtask
    \\    local.get $subtask
    \\    i32.const 2
    \\    i32.eq
    \\    if (result i32)
    \\      i32.const 0
    \\      call $context-set-0
    \\[resource-result-load-words]
    \\      call $task-return
    \\      call $canonical-buffer-release
    \\      local.get $frame
    \\      call $frame-free
    \\      i32.const 0
    \\    else
    \\    local.get $subtask
    \\    i32.const 4
    \\    i32.shr_u
    \\    local.get $frame-ref
    \\    struct.get $async-frame $waitable-set
    \\    call $waitable-join
    \\    local.get $frame-ref
    \\    struct.get $async-frame $waitable-set
    \\    i32.const 4
    \\    i32.shl
    \\    i32.const 2
    \\    i32.or
    \\    end
    \\  )
    \\  (func (export "[callback][async-lift]run") (type $async-run-callback) (param i32 i32 i32) (result i32) (local $frame i32) (local $frame-ref (ref $async-frame))
    \\    call $context-get-0
    \\    local.set $frame
    \\    local.get $frame
    \\    table.get $async-frames
    \\    ref.as_non_null
    \\    local.set $frame-ref
    \\    local.get 0
    \\    i32.const 1
    \\    i32.eq
    \\    local.get 2
    \\    i32.const 2
    \\    i32.eq
    \\    i32.and
    \\    if (result i32)
    \\[resource-result-load-words]
    \\      call $task-return
    \\      call $canonical-buffer-release
    \\      i32.const 0
    \\      call $context-set-0
    \\      local.get $frame
    \\      call $frame-free
    \\      i32.const 0
    \\    else
    \\      local.get 0
    \\      i32.const 1
    \\      i32.eq
    \\      local.get 2
    \\      i32.const 1
    \\      i32.eq
    \\      i32.and
    \\      if (result i32)
    \\        ;; [resource-result-error-terminal]
    \\[resource-result-error-stores]
    \\[resource-result-load-words]
    \\        call $task-return
    \\        call $canonical-buffer-release
    \\        i32.const 0
    \\        call $context-set-0
    \\        local.get $frame
    \\        call $frame-free
    \\        i32.const 0
    \\      else
    \\        local.get $frame-ref
    \\        struct.get $async-frame $waitable-set
    \\        i32.const 4
    \\        i32.shl
    \\        i32.const 2
    \\        i32.or
    \\      end
    \\    end
    \\  )
    \\  (func (export "cabi_realloc") (type $cabi-realloc) (param $old i32) (param $old-size i32) (param $align i32) (param $size i32) (result i32)
    \\    (local $ptr i32)
    \\    (local $end i32)
    \\    (local $budget-delta i64)
    \\    local.get $size
    \\    local.get $old-size
    \\    i32.gt_u
    \\    if
    \\      local.get $size
    \\      local.get $old-size
    \\      i32.sub
    \\      i64.extend_i32_u
    \\      local.tee $budget-delta
    \\      call $async-byte-budget-reserve
    \\      i32.eqz
    \\      if unreachable end
    \\    else
    \\      local.get $old-size
    \\      local.get $size
    \\      i32.gt_u
    \\      if
    \\        local.get $old-size
    \\        local.get $size
    \\        i32.sub
    \\        i64.extend_i32_u
    \\        call $async-byte-budget-release
    \\      end
    \\    end
    \\    global.get $heap-next
    \\    local.set $ptr
    \\    local.get $ptr
    \\    local.get $size
    \\    i32.add
    \\    local.set $end
    \\    local.get $end
    \\    memory.size
    \\    i32.const 16
    \\    i32.shl
    \\    i32.gt_u
    \\    if
    \\      local.get $end
    \\      i32.const 65535
    \\      i32.add
    \\      i32.const 16
    \\      i32.shr_u
    \\      memory.size
    \\      i32.sub
    \\      memory.grow
    \\      i32.const -1
    \\      i32.eq
    \\      if
    \\        local.get $budget-delta
    \\        call $async-byte-budget-release
    \\        unreachable
    \\      end
    \\    end
    \\    local.get $end
    \\    global.set $heap-next
    \\    local.get $ptr
    \\  )
    \\  (func (export "_initialize") (type $initialize))
    \\)
;

test "private async resource probe emits a two-word Result completion frame" {
    const source =
        \\send = @host_async_func("do:resource-probe/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpError>)
        \\HttpRequest = @wasi_resource("do:resource-probe/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe/http/response", { .id i64 })
        \\HttpError error = HttpFailure
        \\async run(request HttpRequest) -> Result<HttpResponse, HttpError> {
        \\    pending Future<Result<HttpResponse, HttpError>> = send(request)
        \\    return await(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[async-lower]send") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $async-frame (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $slot-result-ptr (mut i32))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(table $async-frames 0 (ref null $async-frame))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "table.get $async-frames") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$result-buffer-for-handle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "global $frame-next") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [canonical-buffer-bytes] 8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i64.const 8\n    call $async-byte-budget-reserve") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $canonical-buffer-release") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $task-return\n      call $canonical-buffer-release\n      local.get $frame\n      call $frame-free") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $task-return\n      call $canonical-buffer-release\n      i32.const 0\n      call $context-set-0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-error-terminal]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 0\n        i32.store") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[task-return]run") != null);
    const realloc_start = std.mem.indexOf(u8, wat, "(func (export \"cabi_realloc\")") orelse return error.TestUnexpectedResult;
    const realloc = wat[realloc_start..];
    try std.testing.expect(std.mem.indexOf(u8, realloc, "call $async-byte-budget-reserve") != null);
    try std.testing.expect(std.mem.indexOf(u8, realloc, "call $async-byte-budget-release") != null);
    try std.testing.expect(std.mem.indexOf(u8, realloc, "memory.grow") != null);
}

test "private async resource cancellation emits direct subtask cancellation" {
    const source =
        \\send = @host_async_func("do:resource-probe/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpError>)
        \\HttpRequest = @wasi_resource("do:resource-probe/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe/http/response", { .id i64 })
        \\HttpError error = HttpFailure
        \\async cancel_request(request HttpRequest) -> nil {
        \\    completion Future<Result<HttpResponse, HttpError>> = send(request)
        \\    @cancel(completion)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-cancel]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[subtask-cancel]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $subtask-cancel") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[subtask-drop]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $subtask-drop") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[task-return]cancel") != null);

    const wit = try emit_component_wit(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "world async-resource-cancel-probe") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export cancel: async func(request: request);") != null);
}

test "private async resource probe checks immediate host completion before joining" {
    const source =
        \\send = @host_async_func("do:resource-probe/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpError>)
        \\HttpRequest = @wasi_resource("do:resource-probe/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe/http/response", { .id i64 })
        \\HttpError error = HttpFailure
        \\async run(request HttpRequest) -> Result<HttpResponse, HttpError> {
        \\    pending Future<Result<HttpResponse, HttpError>> = send(request)
        \\    return await(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 2\n    i32.eq\n    if (result i32)") != null);
}

test "private async resource probe resolves a renamed descriptor binding" {
    const source =
        \\dispatch = @host_async_func("do:resource-probe/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpError>)
        \\HttpRequest = @wasi_resource("do:resource-probe/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe/http/response", { .id i64 })
        \\HttpError error = HttpFailure
        \\async run(request HttpRequest) -> Result<HttpResponse, HttpError> {
        \\    pending Future<Result<HttpResponse, HttpError>> = dispatch(request)
        \\    return await(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "do:resource-probe/http@0.1.0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[async-lower]send") != null);

    const wit = try emit_component_wit(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "world async-resource-probe") != null);
}

test "private owned-error resource probe emits its private WIT and drop import" {
    const source =
        \\send = @host_async_func("do:resource-probe-owned-error/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpErrorResource>)
        \\HttpRequest = @wasi_resource("do:resource-probe-owned-error/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe-owned-error/http/response", { .id i64 })
        \\HttpErrorResource = @wasi_resource("do:resource-probe-owned-error/http/error-resource", { .id i64 })
        \\async run(request HttpRequest) -> Result<HttpResponse, HttpErrorResource> {
        \\    pending Future<Result<HttpResponse, HttpErrorResource>> = send(request)
        \\    return await(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var registry = try p3_async_manifest.Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:resource-probe-owned-error/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    try std.testing.expect(descriptor_matches_owned_error_probe(descriptor));
    try std.testing.expect(matches_owned_error_probe_resources(tokens));
    const plan = try component_async_plan.ComponentAsyncFunctionPlan.analyze(std.testing.allocator, tokens, registry);
    defer {
        var owned_plan = plan;
        owned_plan.deinit(std.testing.allocator);
    }
    const wat = try emit_component_wat(std.testing.allocator, undefined, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [resource-owned-error-result]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-drop]error-resource") != null);
    const wit = try emit_component_wit(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "world owned-error-result-probe") != null);
}

test "private owned-error resource cancellation preserves its package and resource graph" {
    const source =
        \\send = @host_async_func("do:resource-probe-owned-error/http@0.1.0", "send", (HttpRequest) -> Result<HttpResponse, HttpErrorResource>)
        \\HttpRequest = @wasi_resource("do:resource-probe-owned-error/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe-owned-error/http/response", { .id i64 })
        \\HttpErrorResource = @wasi_resource("do:resource-probe-owned-error/http/error-resource", { .id i64 })
        \\async cancel_request(request HttpRequest) -> nil {
        \\    completion Future<Result<HttpResponse, HttpErrorResource>> = send(request)
        \\    @cancel(completion)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);

    const wat = try emit_component_wat(std.testing.allocator, undefined, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"do:resource-probe-owned-error/http@0.1.0\" \"[async-lower]send\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-drop]error-resource") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "do:resource-probe/http@0.1.0") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-cancel]") != null);

    const wit = try emit_component_wit(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "package do:resource-probe-owned-error@0.1.0;") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "world owned-error-resource-cancel-probe") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "use http.{request, response, error-resource};") != null);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export cancel: async func(request: request);") != null);
}

test "private async resource probe rejects a mismatched task-return shape" {
    const descriptor = p3_async_manifest.Descriptor{
        .locator = "do:resource-probe/http@0.1.0",
        .member = "send",
        .effect = "async",
        .params = &.{"HttpRequest"},
        .result = "Result<HttpResponse,HttpError>",
        .resource = "request",
        .wit_sha256 = null,
        .canonical = .{
            .core_params = &.{ "i32", "i32" },
            .core_results = &.{ "i32", "i32" },
            .completion_params = &.{"i32"},
            .completion = "task-return",
            .result_payload = null,
            .async_import_module = "do:resource-probe/http@0.1.0",
            .async_import_name = "[async-lower]send",
        },
        .wit = .{ .package = "do:resource-probe@0.1.0", .interface = "http", .operation = "send", .world = "async-resource-probe", .parameter = "request" },
    };
    try std.testing.expect(!descriptor_matches_probe(descriptor));
}

test "private async resource probe accepts a registry-provided canonical import" {
    const allocator = std.testing.allocator;
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var descriptor = registry.find("do:resource-probe/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    descriptor.canonical.async_import_module = "test:resource-probe/http@0.1.0";
    descriptor.canonical.async_import_name = "[async-lower]dispatch";
    try std.testing.expect(descriptor_matches_probe(descriptor));
    const payload = try component_async_plan.build_resource_payload_plan(allocator, descriptor);
    var plan = try make_resource_async_test_plan(allocator, descriptor, payload, .resource_result_2word);
    defer plan.deinit(allocator);
    const layout = try resource_async_payload_layout(&plan);
    const wat = try emit_resource_async_core_wat(allocator, descriptor, layout);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(import \"test:resource-probe/http@0.1.0\" \"[async-lower]dispatch\"") != null);
}

test "nested async resource result emits measured list and resource layout" {
    const source =
        \\send = @host_async_func("do:resource-probe-owned-error-nested/http@0.1.0", "send", (HttpRequest) -> Result<ResponseEnvelope, HttpErrorResource>)
        \\HttpRequest = @wasi_resource("do:resource-probe-owned-error-nested/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe-owned-error-nested/http/response", { .id i64 })
        \\HttpErrorResource = @wasi_resource("do:resource-probe-owned-error-nested/http/error-resource", { .id i64 })
        \\ResponseEnvelope {
        \\    values [u32]
        \\    response HttpResponse
        \\}
        \\async run(request HttpRequest) -> Result<ResponseEnvelope, HttpErrorResource> {
        \\    pending Future<Result<ResponseEnvelope, HttpErrorResource>> = send(request)
        \\    return @await(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-value-plan] nodes=6 linear-assets=1 resources=2 words=4") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-layout] size=16 alignment=4 tag=0 payload=4") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-list-layout] pointer=4 length=8 response=12 error=4 stride=4 alloc=cabi_realloc free=cabi_realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; [canonical-buffer-bytes] 16") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i64.const 16\n    call $async-byte-budget-reserve") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 12\n      i32.add\n      i32.load") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-drop]error-resource") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $task-return (func (param i32 i32 i32 i32)))") != null);
}

test "nested async resource cancellation validates measured payload before emission" {
    const source =
        \\send = @host_async_func("do:resource-probe-owned-error-nested/http@0.1.0", "send", (HttpRequest) -> Result<ResponseEnvelope, HttpErrorResource>)
        \\HttpRequest = @wasi_resource("do:resource-probe-owned-error-nested/http/request", { .id i64 })
        \\HttpResponse = @wasi_resource("do:resource-probe-owned-error-nested/http/response", { .id i64 })
        \\HttpErrorResource = @wasi_resource("do:resource-probe-owned-error-nested/http/error-resource", { .id i64 })
        \\ResponseEnvelope {
        \\    values [u32]
        \\    response HttpResponse
        \\}
        \\async cancel_request(request HttpRequest) -> nil {
        \\    pending Future<Result<ResponseEnvelope, HttpErrorResource>> = send(request)
        \\    @cancel(pending)
        \\}
        \\start() {}
    ;
    const tokens = try lexer.tokenize(std.testing.allocator, source);
    defer std.testing.allocator.free(tokens);
    var program = try parser.parse_program(std.testing.allocator, tokens, source.len);
    defer program.deinit(std.testing.allocator);

    const wat = try emit_component_wat(std.testing.allocator, program, tokens, null);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-value-plan] nodes=6 linear-assets=1 resources=2 words=4") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-cancel]") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-list-layout] pointer=4 length=8 response=12 error=4 stride=4 alloc=cabi_realloc free=cabi_realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 0\n    i32.const 0\n    i32.const 4\n    i32.const 16\n    call $cabi_realloc\n    local.set $result-ptr") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $result-ptr\n    call $send") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "[resource-result-cancel-drop-body]") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 16\n      i32.const 4\n      i32.const 0\n      call $cabi_realloc") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(export \"cabi_realloc\") (type $cabi-realloc) unreachable") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $task-return (func))") != null);
    const wit = try emit_component_wit(std.testing.allocator, tokens);
    defer std.testing.allocator.free(wit);
    try std.testing.expect(std.mem.indexOf(u8, wit, "export cancel: async func(request: request);") != null);
}

test "nested async resource result traverses a second measured aggregate tree" {
    const allocator = std.testing.allocator;
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var descriptor = registry.find("do:resource-probe-owned-error-nested/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    const fixture_hash = resource_async_test_second_tree_wit_hash();
    try std.testing.expectEqualStrings(resource_async_test_second_tree_wit_sha256, &fixture_hash);
    descriptor.locator = resource_async_test_second_tree_locator;
    descriptor.result = "Result<ResponseEnvelope,HttpErrorResource>";
    descriptor.wit_sha256 = resource_async_test_second_tree_wit_sha256;
    descriptor.wit = .{
        .package = "do:resource-async-test-second-tree@0.1.0",
        .interface = "http",
        .operation = "send",
        .world = "nested-owned-error-second-tree-probe",
        .parameter = "request",
    };
    descriptor.canonical.core_results = &resource_async_test_seven_i32_words;
    descriptor.canonical.completion_params = &resource_async_test_seven_i32_words;
    descriptor.canonical.record_layout = null;
    descriptor.canonical.resource_result_layout = null;
    descriptor.canonical.async_import_module = resource_async_test_second_tree_locator;
    var tree = try ResourceAsyncTestTree.init(allocator, .second);
    defer tree.deinit();
    var recursive_payload = try tree.canonical_payload(allocator);
    defer recursive_payload.source_type.deinit();
    descriptor.canonical.recursive_payload = recursive_payload;

    var plan = try make_resource_async_test_plan(
        allocator,
        descriptor,
        try make_resource_async_test_payload(allocator, descriptor, tree),
        .resource_result_nested,
    );
    defer plan.deinit(allocator);

    const layout = try resource_async_payload_layout(&plan);
    try std.testing.expectEqual(@as(usize, 7), layout.word_count);
    try std.testing.expectEqual(@as(u32, 28), layout.buffer_bytes);
    try std.testing.expectEqual(@as(u32, 5), layout.buffer_shift);
    try std.testing.expectEqual(@as(u32, 4), layout.buffer_alignment);
    try std.testing.expectEqual(@as(u32, 0), layout.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), layout.payload_offset);
    try std.testing.expectEqual(@as(?u32, 12), layout.list_pointer_offset);
    try std.testing.expectEqual(@as(?u32, 16), layout.list_length_offset);
    try std.testing.expectEqual(@as(?u32, 24), layout.response_handle_offset);
    try std.testing.expectEqual(@as(?u32, 4), layout.error_handle_offset);
    try std.testing.expectEqual(@as(usize, 9), layout.value_node_count);
    try std.testing.expectEqual(@as(usize, 1), layout.linear_asset_count);
    try std.testing.expectEqual(@as(usize, 2), layout.resource_count);
    const metadata = try format_resource_payload_metadata(allocator, layout);
    defer allocator.free(metadata);
    try std.testing.expect(std.mem.indexOf(u8, metadata, "size=28 alignment=4 tag=0 payload=4") != null);
    try std.testing.expect(std.mem.indexOf(u8, metadata, "pointer=12 length=16 response=24 error=4 stride=4") != null);
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.result, tree.source_type.kind());
    const transfers = plan.operations[0].resource_payload_plan.?.resources.transfers;
    try std.testing.expectEqualStrings("response", transfers[0].type_name);
    try std.testing.expectEqualSlices(u32, &.{ 0, 4 }, transfers[0].path);
    try std.testing.expectEqualStrings("error-resource", transfers[1].type_name);
    try std.testing.expectEqualSlices(u32, &.{1}, transfers[1].path);
}

test "nested async resource result rejects ownership and layout drift" {
    const allocator = std.testing.allocator;
    var registry = try p3_async_manifest.Registry.load(allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(allocator);
    var descriptor = registry.find("do:resource-probe-owned-error-nested/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    var tree = try ResourceAsyncTestTree.init(allocator, .legacy);
    defer tree.deinit();
    var recursive_payload = try tree.canonical_payload(allocator);
    defer recursive_payload.source_type.deinit();
    descriptor.canonical.recursive_payload = recursive_payload;

    var plan = try make_resource_async_test_plan(
        allocator,
        descriptor,
        try make_resource_async_test_payload(allocator, descriptor, tree),
        .resource_result_nested,
    );
    defer plan.deinit(allocator);
    const stored = &plan.operations[0].descriptor.canonical.recursive_payload.?;

    const missing_resource_path = [_][]const u8{ "ok", "missing" };
    tree.resource_actions[0].path = &missing_resource_path;
    try std.testing.expectError(error.UnsupportedP3AsyncResourceComponent, resource_async_payload_layout(&plan));
    tree.resource_actions[0].path = &resource_async_test_response_path;

    tree.variant_cases[0].tag = 2;
    try std.testing.expectError(error.UnsupportedP3AsyncResourceComponent, resource_async_payload_layout(&plan));
    tree.variant_cases[0].tag = 0;

    var list_layout = tree.record_children[0].layout.list;
    list_layout.pointer_offset = 8;
    tree.record_children[0].layout = .{ .list = list_layout };
    try std.testing.expectError(error.UnsupportedP3AsyncResourceComponent, resource_async_payload_layout(&plan));
    list_layout.pointer_offset = 0;
    tree.record_children[0].layout = .{ .list = list_layout };

    tree.resource_actions[1].drop_import = "[resource-drop]wrong-resource";
    try std.testing.expectError(error.UnsupportedP3AsyncResourceComponent, resource_async_payload_layout(&plan));
    tree.resource_actions[1].drop_import = "[resource-drop]error-resource";

    try std.testing.expect(stored.resource_actions.len == 2);
}

const ResourceAsyncTestTreeLayout = enum { legacy, second };

const resource_async_test_response_path = [_][]const u8{ "ok", "response" };
const resource_async_test_error_path = [_][]const u8{"err"};
const resource_async_test_seven_i32_words = [_][]const u8{ "i32", "i32", "i32", "i32", "i32", "i32", "i32" };
const resource_async_test_second_tree_locator = "do:resource-async-test-second-tree/http@0.1.0";
const resource_async_test_second_tree_wit = @embedFile("test/fixtures/resource-async-second-tree.wit");
const resource_async_test_second_tree_wit_sha256 = "4d0d5b0ec113f1bdb2bc69e6a9e604c31d35a971cbf98666a58d3003ed787b57";

fn resource_async_test_second_tree_wit_hash() [64]u8 {
    var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(resource_async_test_second_tree_wit, &digest, .{});
    var encoded: [64]u8 = undefined;
    const digits = "0123456789abcdef";
    for (digest, 0..) |byte, index| {
        encoded[index * 2] = digits[byte >> 4];
        encoded[index * 2 + 1] = digits[byte & 0x0f];
    }
    return encoded;
}

const ResourceAsyncTestTree = struct {
    allocator: std.mem.Allocator,
    selected_layout: ResourceAsyncTestTreeLayout,
    source_type: wit_abi_types.AbiType,
    scalar_node: marshal_types.MeasuredNode,
    list_children: [1]marshal_types.MeasuredNode,
    list_node: marshal_types.MeasuredNode,
    response_node: marshal_types.MeasuredNode,
    record_fields: [5]wit_abi_layout.FieldMeasurement,
    record_children: [5]marshal_types.MeasuredNode,
    record_node: marshal_types.MeasuredNode,
    error_node: marshal_types.MeasuredNode,
    variant_cases: [2]wit_abi_layout.VariantCaseMeasurement,
    variant_children: [2]marshal_types.MeasuredNode,
    root_node: marshal_types.MeasuredNode,
    resource_actions: [2]p3_async_manifest.RecursivePayloadResourceAction,

    fn init(allocator: std.mem.Allocator, layout: ResourceAsyncTestTreeLayout) !*ResourceAsyncTestTree {
        const tree = try allocator.create(ResourceAsyncTestTree);
        errdefer allocator.destroy(tree);
        tree.* = undefined;
        tree.allocator = allocator;
        tree.selected_layout = layout;

        var u32_type = wit_abi_types.AbiType.scalar(allocator, .u32);
        defer u32_type.deinit();
        var values_type = try wit_abi_types.AbiType.list(allocator, &u32_type);
        defer values_type.deinit();
        var response_type = try wit_abi_types.AbiType.resource(allocator, "response", .own);
        defer response_type.deinit();
        var record_type = if (layout == .second)
            try wit_abi_types.AbiType.record(allocator, &.{
                .{ .name = "prefix-a", .value = &u32_type },
                .{ .name = "prefix-b", .value = &u32_type },
                .{ .name = "values", .value = &values_type },
                .{ .name = "marker", .value = &u32_type },
                .{ .name = "response", .value = &response_type },
            })
        else
            try wit_abi_types.AbiType.record(allocator, &.{
                .{ .name = "values", .value = &values_type },
                .{ .name = "response", .value = &response_type },
            });
        defer record_type.deinit();
        var error_type = try wit_abi_types.AbiType.resource(allocator, "error-resource", .own);
        defer error_type.deinit();
        tree.source_type = try wit_abi_types.AbiType.result(allocator, &record_type, &error_type);
        errdefer tree.source_type.deinit();

        tree.scalar_node = .{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } };
        tree.list_children = .{tree.scalar_node};
        tree.list_node = .{
            .layout = .{ .list = .{
                .pointer_offset = 0,
                .length_offset = 4,
                .element_byte_size = 4,
                .element_stride = 4,
                .element_alignment = 4,
                .ticket_offset = 0,
                .capacity = 3,
                .accepted_lengths = &.{ 0, 1, 3 },
                .allocation = .cabi_realloc,
                .free = .cabi_realloc,
            } },
            .children = &tree.list_children,
        };
        tree.response_node = .{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } };
        const field_count: usize = if (layout == .legacy) 2 else 5;
        const record_size: u32 = if (layout == .legacy) 12 else 24;
        const result_size: u32 = if (layout == .legacy) 16 else 28;
        if (layout == .legacy) {
            tree.record_fields[0] = .{ .name = "values", .offset = 0, .byte_size = 8, .alignment = 4, .indirect = null };
            tree.record_fields[1] = .{ .name = "response", .offset = 8, .byte_size = 4, .alignment = 4, .indirect = null };
            tree.record_children[0] = tree.list_node;
            tree.record_children[1] = tree.response_node;
        } else {
            tree.record_fields[0] = .{ .name = "prefix-a", .offset = 0, .byte_size = 4, .alignment = 4, .indirect = null };
            tree.record_fields[1] = .{ .name = "prefix-b", .offset = 4, .byte_size = 4, .alignment = 4, .indirect = null };
            tree.record_fields[2] = .{ .name = "values", .offset = 8, .byte_size = 8, .alignment = 4, .indirect = null };
            tree.record_fields[3] = .{ .name = "marker", .offset = 16, .byte_size = 4, .alignment = 4, .indirect = null };
            tree.record_fields[4] = .{ .name = "response", .offset = 20, .byte_size = 4, .alignment = 4, .indirect = null };
            tree.record_children = .{ tree.scalar_node, tree.scalar_node, tree.list_node, tree.scalar_node, tree.response_node };
        }
        tree.record_node = .{
            .layout = .{ .record = .{
                .byte_size = record_size,
                .alignment = 4,
                .fields = tree.record_fields[0..field_count],
            } },
            .children = tree.record_children[0..field_count],
        };
        tree.error_node = .{ .layout = .{ .scalar = .{
            .offset = 0,
            .byte_size = 4,
            .alignment = 4,
            .core_type = .i32,
        } } };
        tree.variant_cases = .{
            .{
                .name = "ok",
                .tag = 0,
                .payload_required = true,
                .payload = .{ .offset = 4, .byte_size = record_size, .alignment = 4, .core_type = .i32 },
            },
            .{
                .name = "err",
                .tag = 1,
                .payload_required = true,
                .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 },
            },
        };
        tree.variant_children = .{ tree.record_node, tree.error_node };
        tree.root_node = .{
            .layout = .{ .variant = .{
                .tag_offset = 0,
                .payload_offset = 4,
                .byte_size = result_size,
                .alignment = 4,
                .cases = &tree.variant_cases,
            } },
            .children = &tree.variant_children,
        };
        tree.resource_actions = .{
            .{ .path = &resource_async_test_response_path, .resource = "response", .drop_import = "[resource-drop]response" },
            .{ .path = &resource_async_test_error_path, .resource = "error-resource", .drop_import = "[resource-drop]error-resource" },
        };
        return tree;
    }

    fn canonical_payload(self: *const ResourceAsyncTestTree, allocator: std.mem.Allocator) !p3_async_manifest.RecursivePayloadCanonical {
        return .{
            .source_type = try self.source_type.clone(allocator),
            .measured = self.root_node,
            .resource_actions = &self.resource_actions,
        };
    }

    fn deinit(self: *ResourceAsyncTestTree) void {
        self.source_type.deinit();
        self.allocator.destroy(self);
    }
};

fn make_resource_async_test_payload(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    tree: *const ResourceAsyncTestTree,
) !component_async_plan.ResourcePayloadPlan {
    var value = try component_value_plan.build(
        allocator,
        .{
            .package = descriptor.wit.package,
            .world = descriptor.wit.world,
            .member = descriptor.wit.operation,
            .revision = "p3-async-registry-v1",
            .schema_hash = descriptor.wit_sha256 orelse "test-resource-layout",
        },
        &tree.source_type,
        .lift,
        tree.root_node,
    );
    errdefer value.deinit();
    const response_path: []const u32 = if (tree.selected_layout == .second) &.{ 0, 4 } else &.{ 0, 1 };
    const error_path = [_]u32{1};
    const policies = [_]component_resource_plan.ResourceTransferPolicy{
        .{ .path = response_path, .direction = .own_out, .drop_authority = true },
        .{ .path = &error_path, .direction = .own_out, .drop_authority = true },
    };
    const resources = try component_resource_plan.build_resource_plan_from_value_plan(
        allocator,
        &value,
        &policies,
        .drop_owned,
    );
    return .{ .value = value, .resources = resources };
}

fn make_resource_async_test_plan(
    allocator: std.mem.Allocator,
    descriptor: p3_async_manifest.Descriptor,
    payload: component_async_plan.ResourcePayloadPlan,
    payload_shape: component_async_plan.PayloadShape,
) !component_async_plan.ComponentAsyncFunctionPlan {
    const operations = try allocator.alloc(component_async_plan.Operation, 1);
    errdefer allocator.free(operations);
    operations[0] = .{
        .descriptor = descriptor,
        .future_name = "pending",
        .argument_name = "request",
        .argument = .parameter,
        .payload_shape = payload_shape,
        .result_payload = null,
        .resource_payload_plan = payload,
    };
    return .{
        .export_name = "run",
        .parameter = .{ .name = "request", .storage = undefined },
        .operations = operations,
        .control = .linear,
        .terminal = .return_await,
        .async_plan = null,
    };
}
