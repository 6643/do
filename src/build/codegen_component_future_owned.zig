const std = @import("std");
const generated_text = @import("codegen_text.zig");
const p3_async_manifest = @import("p3_async_manifest.zig");
const future_owned_plan = @import("codegen_component_future_owned_plan.zig");
const component_abi = @import("codegen_component_abi_plan.zig");
const component_resources = @import("codegen_component_resource_plan.zig");

const future_owned_wat = @embedFile("future_owned_component_template.wat");

pub fn emit_component_wat(
    allocator: std.mem.Allocator,
    plan: future_owned_plan.FutureOwnedPlan,
) ![]u8 {
    try component_abi.validate_abi_plan(plan.abi_plan);
    if (plan.resource_plan.terminal_state != .pending) return error.TerminalAlreadyDecided;
    const shape = switch (p3_async_manifest.lowering_shape(plan.descriptor) orelse return error.UnsupportedP3OwnedFutureComponent) {
        .future_owned_resource => |value| value,
        else => return error.UnsupportedP3OwnedFutureComponent,
    };
    if (shape.payload_offset != plan.payload_offset or
        shape.resource_offset != plan.resource_offset or
        shape.presence_offset != plan.presence_offset or
        !std.mem.eql(u8, shape.drop_import, plan.drop_import)) return error.UnsupportedP3OwnedFutureComponent;

    plan.payload_plan.validate() catch return error.UnsupportedP3OwnedFutureComponent;
    if (plan.payload_plan.direction != .lift or
        plan.payload_plan.nodes.len != 1 or
        plan.payload_plan.linear_assets.len != 0 or
        plan.payload_plan.resources.len != 1 or
        plan.payload_plan.cleanup_ledger.entries.len != 1 or
        !std.mem.eql(u8, plan.payload_plan.descriptor.package, plan.descriptor.wit.package) or
        !std.mem.eql(u8, plan.payload_plan.descriptor.world, plan.descriptor.wit.world) or
        !std.mem.eql(u8, plan.payload_plan.descriptor.member, plan.descriptor.wit.operation) or
        plan.descriptor.wit_sha256 == null or
        !std.mem.eql(u8, plan.payload_plan.descriptor.schema_hash, plan.descriptor.wit_sha256.?))
    {
        return error.UnsupportedP3OwnedFutureComponent;
    }
    const payload_resource = plan.payload_plan.resources[0];
    const resource_node = plan.payload_plan.nodes[payload_resource.node_index];
    if (payload_resource.node_index != 0 or
        payload_resource.path.len != 0 or
        payload_resource.mode != .own or
        !std.mem.eql(u8, payload_resource.type_name, plan.ticket_type_name) or
        resource_node.kind != .resource or
        resource_node.offset != shape.resource_offset or
        resource_node.byte_size != 4 or
        resource_node.alignment != 4 or
        plan.resource_plan.terminal_action != .drop_owned or
        plan.resource_plan.transfers.len != 1 or
        plan.resource_plan.transfers[0].direction != .own_out or
        !plan.resource_plan.transfers[0].drop_authority or
        !std.mem.eql(u8, plan.resource_plan.transfers[0].type_name, payload_resource.type_name) or
        !std.mem.eql(u32, plan.resource_plan.transfers[0].path, payload_resource.path))
    {
        return error.UnsupportedP3OwnedFutureComponent;
    }

    const markers = try generated_text.alloc_fmt_block(
        allocator,
        0,
        \\(module
        \\  ;; [gc-root-plan] suspendable-fields={[root_fields]d}
        \\  ;; [abi-plan] arguments={[arguments]d} results={[results]d}
        \\  ;; [resource-terminal] {[terminal]s}
        \\  ;; [future-owned-value-plan] nodes={[payload_nodes]d} linear-assets={[linear_assets]d} resources={[resources]d}
        \\  ;; [future-owned-payload-layout] payload={[payload_offset]d} resource={[resource_offset]d} presence={[presence_offset]d}
        \\
    ,
        .{
            .root_fields = plan.root_plan.fields.len,
            .arguments = plan.abi_plan.arguments.len,
            .results = plan.abi_plan.results.len,
            .terminal = terminal_action_name(plan.resource_plan.terminal_action),
            .payload_nodes = plan.payload_plan.nodes.len,
            .linear_assets = plan.payload_plan.linear_assets.len,
            .resources = plan.payload_plan.resources.len,
            .payload_offset = plan.payload_offset,
            .resource_offset = resource_node.offset,
            .presence_offset = plan.presence_offset,
        },
    );
    defer allocator.free(markers);
    var wat = try generated_text.alloc_block(allocator, 0, future_owned_wat);
    errdefer allocator.free(wat);
    const payload_offset = try std.fmt.allocPrint(allocator, "{d}", .{plan.payload_offset});
    defer allocator.free(payload_offset);
    const resource_offset = try std.fmt.allocPrint(allocator, "{d}", .{resource_node.offset});
    defer allocator.free(resource_offset);
    const presence_offset = try std.fmt.allocPrint(allocator, "{d}", .{plan.presence_offset});
    defer allocator.free(presence_offset);
    wat = try replace_all(allocator, wat, "@PAYLOAD_OFFSET@", payload_offset);
    wat = try replace_all(allocator, wat, "@RESOURCE_OFFSET@", resource_offset);
    wat = try replace_all(allocator, wat, "@PRESENCE_OFFSET@", presence_offset);
    return replace_all(allocator, wat, "(module\n", markers);
}

fn terminal_action_name(action: component_resources.TerminalAction) []const u8 {
    return switch (action) {
        .no_resource => "no_resource",
        .drop_owned => "drop_owned",
        .retain_for_host => "retain_for_host",
    };
}

fn replace_all(allocator: std.mem.Allocator, input: []u8, needle: []const u8, replacement: []const u8) ![]u8 {
    if (needle.len == 0) return error.InvalidTemplate;
    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    var cursor: usize = 0;
    var match_count: usize = 0;
    while (std.mem.indexOf(u8, input[cursor..], needle)) |relative_index| {
        const index = cursor + relative_index;
        try out.appendSlice(allocator, input[cursor..index]);
        try out.appendSlice(allocator, replacement);
        cursor = index + needle.len;
        match_count += 1;
    }
    if (match_count == 0) return error.InvalidTemplate;
    try out.appendSlice(allocator, input[cursor..]);
    const output = try out.toOwnedSlice(allocator);
    allocator.free(input);
    return output;
}

pub fn emit_component_wit(allocator: std.mem.Allocator) ![]u8 {
    return generated_text.alloc_block(
        allocator,
        0,
        \\package do:future-owned-canonical@0.1.0;
        \\
        \\interface source {
        \\  resource ticket {}
        \\  read: func() -> future<own<ticket>>;
        \\}
        \\
        \\interface probe {
        \\  run: async func(mode: u32);
        \\}
        \\
        \\world future-owned-canonical {
        \\  import source;
        \\  export probe;
        \\}
        \\
        ,
    );
}
