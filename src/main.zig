const std = @import("std");
const build_cmd = @import("build/run.zig");
const check_cmd = @import("check/run.zig");
const fmt_cmd = @import("fmt/run.zig");
const lsp_cmd = @import("lsp/run.zig");
const run_cmd = @import("run/run.zig");
const wit_cmd = @import("wit/run.zig");

const Command = enum {
    build,
    test_cmd,
    check,
    run,
    fmt,
    lsp,
    wit,
};

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const args = try init.minimal.args.toSlice(init.arena.allocator());

    if (args.len < 2) {
        try print_usage(io);
        return;
    }

    if (std.mem.eql(u8, args[1], "--help") or std.mem.eql(u8, args[1], "-h")) {
        try print_usage(io);
        return;
    }

    const command = parse_command(args[1]) catch |err| {
        try print_command_error(io, err);
        std.process.exit(1);
    };

    switch (command) {
        .build => try build_cmd.run(init, args[1..]),
        .test_cmd => try build_cmd.run_test(init, args[1..]),
        .check => try check_cmd.run(init, args[1..]),
        .run => try run_cmd.run(init, args[1..]),
        .fmt => try fmt_cmd.run(init, args[1..]),
        .lsp => try lsp_cmd.run(init, args[1..]),
        .wit => try wit_cmd.run(init, args[1..]),
    }
}

fn parse_command(name: []const u8) !Command {
    if (std.mem.eql(u8, name, "build")) return .build;
    if (std.mem.eql(u8, name, "test")) return .test_cmd;
    if (std.mem.eql(u8, name, "check")) return .check;
    if (std.mem.eql(u8, name, "run")) return .run;
    if (std.mem.eql(u8, name, "fmt")) return .fmt;
    if (std.mem.eql(u8, name, "lsp")) return .lsp;
    if (std.mem.eql(u8, name, "wit")) return .wit;
    return error.UnknownCommand;
}

fn print_usage(io: std.Io) !void {
    var out_buffer: [512]u8 = undefined;
    var out = std.Io.File.stdout().writer(io, &out_buffer);
    try out.interface.print(
        \\do toolchain
        \\usage:
        \\  do build <input.do> [--component-core] [--p3-async-map-component --p3-wit-output out.wit] [--p3-async-component --p3-wit-output out.wit] [--p3-async-call-component --p3-wit-output out.wit] [--p3-async-host-arg-component --p3-wit-output out.wit] [--p3-owned-future-component --p3-wit-output out.wit] [--p3-wasi-filesystem-stat-component --p3-wit-output out.wit] [--p3-async-component-v2 --p3-wit-output out.wit] [--p3-async-v2-scalar-i64 --p3-wit-output out.wit] [--host-export --host-manifest out.json] -o out.wat
        \\  do test <input.do>
        \\  do test <input.do> --compiled -o out.wat
        \\  do check <input.do>...
        \\  do run <input.do>
        \\  do fmt <input.do>
        \\  do fmt --check <input.do>
        \\  do fmt --write <input.do>
        \\  do lsp [--stdio]
        \\  do wit check <wit-input> [--world <world>] [--manifest <manifest.json>]
        \\  do wit bind <wit-input> --world <world> --out <directory>
        \\
    , .{});
    try out.interface.flush();
}

fn print_command_error(io: std.Io, err: anyerror) !void {
    var err_buffer: [512]u8 = undefined;
    var out = std.Io.File.stderr().writer(io, &err_buffer);
    try out.interface.print("error[{s}]: 命令语法: `do build ...`、`do test ...`、`do check ...`、`do run ...`、`do fmt ...`、`do lsp ...` 或 `do wit ...`\n", .{@errorName(err)});
    try out.interface.flush();
}

test {
    _ = @import("run/run.zig");
    _ = @import("fmt/run.zig");
    _ = @import("lsp/run.zig");
    _ = @import("check/run.zig");
    _ = @import("lsp/completion.zig");
    _ = @import("lsp/definition.zig");
    _ = @import("build/diagnostics.zig");
    _ = @import("lsp/hover.zig");
    _ = @import("lsp/protocol.zig");
    _ = @import("lsp/semantic_tokens.zig");
    _ = @import("lsp/workspace.zig");
    _ = @import("wit/cli.zig");
    _ = @import("wit/emit_do.zig");
    _ = @import("wit/emit_lock.zig");
    _ = @import("wit/emit_manifest.zig");
    _ = @import("wit/lexer.zig");
    _ = @import("wit/model.zig");
    _ = @import("wit/parser.zig");
    _ = @import("wit/resolve.zig");
    _ = @import("wit/run.zig");
    _ = @import("wit/signature.zig");
    _ = @import("wit/tests.zig");
    _ = @import("build/codegen_ir.zig");
    // Keep legacy emitter unit tests and the explicit equivalence oracle out
    // of the installed compiler while still running them in the test root.
    _ = @import("build/codegen_api.zig");
    _ = @import("build/run.zig");
    _ = @import("build/codegen_gc_facts_test.zig");
    _ = @import("build/codegen_gc_model_adapter_test.zig");
    _ = @import("build/codegen_gc_sync_adapter_test.zig");
    _ = @import("build/codegen_gc_diagnostic_compat.zig");
    _ = @import("build/codegen_control_flow_test.zig");
    _ = @import("build/codegen_gc_plans_test.zig");
    _ = @import("build/codegen_gc_async_frame_test.zig");
    _ = @import("build/codegen_gc_sync.zig");
    _ = @import("build/codegen_gc_generics_test.zig");
    _ = @import("build/gc_marshal_record_probe.zig");
    _ = @import("build/codegen_component_marshal_route.zig");
    _ = @import("build/codegen_component_manifest_route_test.zig");
    _ = @import("build/codegen_component_value_plan_test.zig");
    _ = @import("build/codegen_component_list_owned_record_stream_producer_test.zig");
    _ = @import("build/codegen_component_two_list_owned_record_stream_producer_test.zig");
    _ = @import("build/codegen_component_producer_runtime_audit_test.zig");
    _ = @import("build/codegen_component_producer_mapping_probe_test.zig");
    _ = @import("build/codegen_component_producer_lifecycle_state_probe_test.zig");
    _ = @import("build/codegen_component_producer_lifecycle_test.zig");
    _ = @import("build/codegen_component_producer_state_ir_test.zig");
    _ = @import("build/codegen_component_producer_fragments_test.zig");
    _ = @import("build/codegen_component_producer_emitter_test.zig");
    _ = @import("build/codegen_component_owned_record_stream_producer.zig");
    _ = @import("build/codegen_component_producer_runtime_counters_test.zig");
    _ = @import("build/codegen_component_descriptor_manifest.zig");
    _ = @import("build/codegen_component_marshal_wat.zig");
    _ = @import("build/codegen_text.zig");
    _ = @import("build/codegen_gc_wit_marshal.zig");
    _ = @import("build/codegen_gc_wit_host_boundary.zig");
    _ = @import("build/gc_wasi_random_probe.zig");
    _ = @import("build/gc_marshal_text_probe.zig");
    _ = @import("build/gc_marshal_u32_probe.zig");
    _ = @import("build/gc_marshal_u32_lift_probe.zig");
    _ = @import("build/gc_marshal_record_lower_probe.zig");
    _ = @import("build/gc_marshal_record_lift_probe.zig");
    _ = @import("build/gc_marshal_record_mixed_lift_probe.zig");
    _ = @import("build/gc_marshal_record_mixed_text_byte_list_lift_probe.zig");
    _ = @import("build/gc_marshal_record_indirect_lower_manifest_probe.zig");
    _ = @import("build/gc_marshal_record_nested_lift_probe.zig");
    _ = @import("build/gc_marshal_record_nested_lower_probe.zig");
    _ = @import("build/gc_marshal_record_nested_lower_deep_probe.zig");
    _ = @import("build/gc_marshal_record_nested_lift_deep_probe.zig");
    _ = @import("build/gc_marshal_record_managed_lift_probe.zig");
    _ = @import("build/gc_marshal_record_managed_lower_probe.zig");
    _ = @import("build/gc_marshal_record_managed_lower_multi_probe.zig");
    _ = @import("build/codegen_gc_emit_test.zig");
    _ = @import("build/test/gc_arc_equivalence_oracle.zig");
    _ = @import("build/wat_component_metadata.zig");
    _ = @import("build/wat_function_body.zig");
    _ = @import("build/ownership_facts.zig");
    _ = @import("build/type_name.zig");
    _ = @import("build/wat_payload.zig");
    _ = @import("build/wat_storage.zig");
    _ = @import("build/async_byte_budget_test.zig");
    _ = @import("build/codegen_component_async_shape_test.zig");
    _ = @import("build/codegen_component_async_differential_test.zig");
    _ = @import("build/codegen_component_future_owned_plan_test.zig");
    _ = @import("build/codegen_component_future_owned_test.zig");
    _ = @import("build/test/toolchain_adapter_test.zig");
    _ = @import("build/toolchain_cli.zig");
    _ = @import("build/sema_error.zig");
    _ = @import("wit/manifest.zig");
    _ = @import("wit/manifest_test.zig");
    _ = @import("wit/descriptor_manifest.zig");
    _ = @import("wit/descriptor_manifest_test.zig");
}
