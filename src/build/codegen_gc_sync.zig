//! Restricted synchronous Wasm-GC lowering used by the migration gate.
//!
//! This module intentionally has a small admitted surface.  It lowers scalar
//! values, `text`, and `[u8]` values with typed GC references and fails closed
//! for aggregates, resources, host calls, and async syntax.  The GC route is
//! selected by the normal compiler entry; ARC is test-only equivalence code.
const std = @import("std");
const generated_text = @import("codegen_text.zig");
const imports = @import("imports.zig");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const payload_wat = @import("wat_payload.zig");
const type_name = @import("type_name.zig");
const codegen_tokens = @import("codegen_tokens.zig");
const codegen_control_flow = @import("codegen_control_flow.zig");
const codegen_names = @import("codegen_names.zig");
const codegen_model = @import("codegen_model.zig");
const codegen_context = @import("codegen_context.zig");
const codegen_collect_structs = @import("codegen_collect_structs.zig");
const codegen_collect_declarations = @import("codegen_collect_declarations.zig");
const codegen_collect_util = @import("codegen_collect_util.zig");
const codegen_collect_reflection = @import("codegen_collect_reflection.zig");
const codegen_storage_layout = @import("codegen_storage_layout.zig");
const codegen_union_layout = @import("codegen_union_layout.zig");
const codegen_collect_functions = @import("codegen_collect_functions.zig");
const codegen_gc_generics = @import("codegen_gc_generics.zig");
const codegen_body = @import("codegen_body.zig");
const codegen_callbacks = @import("codegen_callbacks.zig");
const gc_adapter = @import("codegen_gc_sync_adapter.zig");
const gc_model_adapter = @import("codegen_gc_model_adapter.zig");
const gc_roots = @import("codegen_gc_roots.zig");
const runtime_gc_prelude = @import("runtime_gc_prelude_wat.zig");
const gc_layout = @import("codegen_gc_layout.zig");
const gc_representation = @import("codegen_gc_representation.zig");
const codegen_imports = @import("codegen_imports.zig");
const codegen_host_imports = @import("codegen_host_imports.zig");
const codegen_core_imports = @import("codegen_core_imports.zig");
const marshal_plan = @import("codegen_component_marshal_plan.zig");
const marshal_module = @import("codegen_component_marshal_module.zig");
const marshal_wat = @import("codegen_component_marshal_wat.zig");
const test_runner = @import("test_runner.zig");
const wat_function_body = @import("wat_function_body.zig");
const wat_component_metadata = @import("wat_component_metadata.zig");

const FuncDecl = codegen_model.FuncDecl;
const FuncResultItem = codegen_model.FuncResultItem;
const StructDecl = codegen_model.StructDecl;
const StructField = codegen_model.StructField;
const StructLocal = codegen_model.StructLocal;
const StructLayout = codegen_model.StructLayout;
const ValueEnumDecl = codegen_model.ValueEnumDecl;
const PayloadEnumDecl = codegen_model.PayloadEnumDecl;
const LocalSet = codegen_context.LocalSet;
const CodegenContext = codegen_context.CodegenContext;
const CollectionLoopHeader = codegen_context.CollectionLoopHeader;
const StringDataContext = codegen_context.StringDataContext;
const ImportedAliasContext = codegen_model.ImportedAliasContext;
const GcSyncHostWitRoute = codegen_model.GcSyncHostWitRoute;
const HostImport = codegen_model.HostImport;
const CoreImport = codegen_core_imports.CoreImport;
const TestDecl = test_runner.TestDecl;

const tok_eq = codegen_tokens.tok_eq;
const find_matching = codegen_tokens.find_matching;
const find_matching_in_range = codegen_tokens.find_matching_in_range;
const find_stmt_end = codegen_tokens.find_stmt_end;
const find_line_end = codegen_tokens.find_line_end;
const find_top_level_block_open = codegen_tokens.find_top_level_block_open;
const find_arg_end = codegen_tokens.find_arg_end;
const find_top_level_token = codegen_tokens.find_top_level_token;
const trim_parens = codegen_tokens.trim_parens;
const find_start_func = codegen_tokens.find_start_func;
const find_local_name = codegen_context.find_local_name;
const find_local_type = codegen_context.find_local_type;
const find_struct_local = codegen_context.find_struct_local;
const find_union_local = codegen_context.find_union_local;
const find_narrowed_union_type = codegen_storage_layout.find_narrowed_union_type;
const union_payload_local_name_from_locals = codegen_context.union_payload_local_name_from_locals;
const public_decl_name = codegen_names.public_decl_name;
const find_root_module_index = codegen_imports.find_root_module_index;
const imported_scalar_const = codegen_imports.imported_scalar_const;
const find_host_import_for_tokens = codegen_host_imports.find_host_import_for_tokens;
const is_error_like_type = codegen_collect_util.is_error_like_type;
const func_param_abi_type = codegen_collect_util.func_param_abi_type;
const find_struct_decl = codegen_collect_util.find_struct_decl;
const substitute_generic_type_owned = codegen_collect_util.substitute_generic_type_owned;
const generic_type_args_range = codegen_collect_util.generic_type_args_range;
const parse_codegen_type_expr = codegen_collect_util.parse_codegen_type_expr;
const bind_struct_type_args = codegen_collect_structs.bind_struct_type_args;
const union_layouts_equal = codegen_union_layout.union_layouts_equal;
const find_field_meta_local = codegen_storage_layout.find_field_meta_local;
const field_from_meta = codegen_storage_layout.field_from_meta;
const error_enum_branch_value = codegen_storage_layout.error_enum_branch_value;
const value_enum_branch_value = codegen_storage_layout.value_enum_branch_value;
const module_tokens_equal = codegen_tokens.module_tokens_equal;

const INDENT = "    ";

const DeferredCall = struct {
    start_idx: usize,
    end_idx: usize,
    condition_site_idx: ?usize = null,
    cleanup_is_block: bool = false,
};

const conditional_defer_range = codegen_tokens.conditional_defer_range;
const conditional_defer_flag_name = codegen_context.conditional_defer_flag_name;

const GcLoopFrame = struct {
    source_label: ?[]const u8,
    break_label: []const u8,
    continue_label: []const u8,
    defer_count: usize,
};

const CallShape = struct {
    name_idx: usize,
    open_idx: usize,
    close_idx: usize,
};

const MatchBinding = struct {
    name: []const u8,
    ty: []const u8,
};

const ExprRange = struct { start: usize, end: usize };

const UnionPayloadSource = union(enum) {
    expression: ExprRange,
    local_name: []const u8,
};

const GuardBranch = struct {
    union_name: []const u8,
    wanted: []const u8,
};

const StructCtorValue = struct {
    start_idx: usize,
    end_idx: usize,
};

fn gc_array_get_op(array_name: []const u8) []const u8 {
    // `$do_u8` is a packed i8 array. Current Wasm GC syntax requires the
    // signedness of packed reads to be explicit; Do's byte lists are unsigned.
    return if (std.mem.eql(u8, array_name, "$do_u8")) "array.get_u" else "array.get";
}

fn is_gc_sync_scalar_host_type(tokens: []const lexer.Token, ty: []const u8) bool {
    return type_name.is_core_wasm_scalar(ty) or is_error_like_type(tokens, ty);
}

fn is_gc_sync_scalar_env_host_import(host: HostImport) bool {
    if (!std.mem.eql(u8, host.locator, "env")) return false;
    for (host.params) |param| {
        if (!type_name.is_core_wasm_scalar(param)) return false;
    }
    if (host.result) |result| if (!type_name.is_core_wasm_scalar(result)) return false;
    return true;
}

fn is_unsigned_scalar(ty: []const u8) bool {
    return std.mem.eql(u8, ty, "u8") or std.mem.eql(u8, ty, "u16") or
        std.mem.eql(u8, ty, "u32") or std.mem.eql(u8, ty, "u64") or
        std.mem.eql(u8, ty, "usize");
}

fn memory_load_width(name: []const u8) ?usize {
    if (std.mem.eql(u8, name, "load_u8") or std.mem.eql(u8, name, "load_i8")) return 1;
    if (std.mem.eql(u8, name, "load_u16_le") or std.mem.eql(u8, name, "load_i16_le")) return 2;
    if (std.mem.eql(u8, name, "load_u32_le") or std.mem.eql(u8, name, "load_i32_le")) return 4;
    if (std.mem.eql(u8, name, "load_u64_le") or std.mem.eql(u8, name, "load_i64_le")) return 8;
    return null;
}

fn linear_memory_intrinsic_call(tokens: []const lexer.Token, start_idx: usize, end_idx: usize) ?CallShape {
    if (start_idx + 2 >= end_idx or !tok_eq(tokens[start_idx], "@") or
        tokens[start_idx + 1].kind != .ident or !tok_eq(tokens[start_idx + 2], "(")) return null;
    if (!codegen_names.is_linear_memory_intrinsic_name(tokens[start_idx + 1].lexeme)) return null;
    const close_idx = find_matching_in_range(tokens, start_idx + 2, "(", ")", end_idx) catch return null;
    if (close_idx + 1 != end_idx) return null;
    return .{ .name_idx = start_idx + 1, .open_idx = start_idx + 2, .close_idx = close_idx };
}

fn tokens_use_linear_memory_intrinsic(tokens: []const lexer.Token) bool {
    for (tokens, 0..) |token, index| {
        if (!tok_eq(token, "@") or index + 2 >= tokens.len or tokens[index + 1].kind != .ident) continue;
        if (!codegen_names.is_linear_memory_intrinsic_name(tokens[index + 1].lexeme)) continue;
        if (tok_eq(tokens[index + 2], "(")) return true;
    }
    return false;
}

fn tokens_use_linear_memory_grow(tokens: []const lexer.Token) bool {
    for (tokens, 0..) |token, index| {
        if (!tok_eq(token, "@") or index + 2 >= tokens.len or tokens[index + 1].kind != .ident) continue;
        if (!std.mem.eql(u8, tokens[index + 1].lexeme, "linear_memory_grow")) continue;
        if (tok_eq(tokens[index + 2], "(")) return true;
    }
    return false;
}

fn program_uses_linear_memory_intrinsic(entry_tokens: []const lexer.Token, module_graph: ?*const imports.ModuleGraph) bool {
    if (tokens_use_linear_memory_intrinsic(entry_tokens)) return true;
    if (module_graph) |graph| for (graph.modules) |module| {
        if (tokens_use_linear_memory_intrinsic(module.tokens)) return true;
    };
    return false;
}

fn program_uses_linear_memory_grow(entry_tokens: []const lexer.Token, module_graph: ?*const imports.ModuleGraph) bool {
    if (tokens_use_linear_memory_grow(entry_tokens)) return true;
    if (module_graph) |graph| for (graph.modules) |module| {
        if (tokens_use_linear_memory_grow(module.tokens)) return true;
    };
    return false;
}

fn emit_linear_memory_grow_helper(allocator: std.mem.Allocator, out: *std.ArrayList(u8)) !void {
    try generated_text.append_block(allocator, out, 2,
        \\(func $__core_linear_memory_grow (param $pages i32) (result i32 i32) (local $old_pages i32)
        \\  local.get $pages
        \\  memory.grow 0
        \\  local.set $old_pages
        \\  local.get $old_pages
        \\  local.get $old_pages
        \\  i32.const -1
        \\  i32.ne
        \\)
    );
    try out.append(allocator, '\n');
}

const GenericNestedFieldPath = struct {
    root_local: []const u8,
    root_ty: []const u8,
    layouts: []gc_layout.GcStructLayout,
    managed_fields: []gc_layout.GcFieldLayout,
    managed_depth: usize,
    terminal_field: gc_layout.GcFieldLayout,
    value_start: ?usize,
    value_end: ?usize,

    fn deinit(self: GenericNestedFieldPath, allocator: std.mem.Allocator) void {
        allocator.free(self.layouts);
        allocator.free(self.managed_fields);
    }
};

const GcListTemps = struct {
    bytes_next_name: []u8,
    bytes_value_name: []u8,
    scalar_next_names: [gc_layout.scalar_array_specs.len][]u8,
    scalar_value_names: [gc_layout.scalar_array_specs.len][]u8,
    has_scalar_arrays: [gc_layout.scalar_array_specs.len]bool,
    managed_next_names: [][]u8,
    length_name: []u8,

    fn deinit(self: GcListTemps, allocator: std.mem.Allocator) void {
        allocator.free(self.bytes_next_name);
        allocator.free(self.bytes_value_name);
        for (self.scalar_next_names) |name| allocator.free(name);
        for (self.scalar_value_names) |name| allocator.free(name);
        for (self.managed_next_names) |name| allocator.free(name);
        allocator.free(self.managed_next_names);
        allocator.free(self.length_name);
    }
};

const BodyEmitter = struct {
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    functions: []const FuncDecl,
    gc_structs: []const gc_representation.StructShape,
    gc_layouts: []const gc_layout.GcStructLayout,
    gc_payload_unions: []const gc_layout.GcPayloadUnionLayout,
    gc_managed_arrays: []const gc_layout.GcManagedArrayLayout,
    locals: *LocalSet,
    result_tys: []const []const u8,
    result_items: []const FuncResultItem,
    result_struct: ?[]const u8,
    ctx: CodegenContext,
    out: *std.ArrayList(u8),
    gc_list_temps: GcListTemps,
    loop_stack: *std.ArrayList(GcLoopFrame),
    gc_host_route: ?*const GcSyncHostWitRoute = null,
    allow_text_len: bool = false,
    label_id: usize = 0,
    active_break_label: ?[]const u8 = null,
    active_loop_label: ?[]const u8 = null,
    active_guard_branch: ?GuardBranch = null,

    fn append_fmt(self: *BodyEmitter, comptime fmt: []const u8, args: anytype) !void {
        try generated_text.append_fmt(self.allocator, self.out, fmt, args);
    }

    fn append_static(self: *BodyEmitter, text: []const u8) !void {
        try self.out.appendSlice(self.allocator, text);
    }

    fn append_block(self: *BodyEmitter, base_indent: usize, template: []const u8) !void {
        try generated_text.append_block(self.allocator, self.out, base_indent, template);
    }

    fn append_fmt_block(self: *BodyEmitter, base_indent: usize, comptime template: []const u8, args: anytype) !void {
        try generated_text.append_fmt_block(self.allocator, self.out, base_indent, template, args);
    }

    fn list_next_name(self: *const BodyEmitter, list_ty: []const u8) ![]const u8 {
        if (std.mem.eql(u8, list_ty, "[u8]")) return self.gc_list_temps.bytes_next_name;
        for (gc_layout.scalar_array_specs, 0..) |spec, index| {
            if (std.mem.eql(u8, list_ty, spec.list_ty)) return self.gc_list_temps.scalar_next_names[index];
        }
        for (self.gc_managed_arrays, 0..) |managed_array, index| {
            if (std.mem.eql(u8, managed_array.list_ty, list_ty)) return self.gc_list_temps.managed_next_names[index];
        }
        return error.UnsupportedGcSyncType;
    }

    fn list_array_name(self: *const BodyEmitter, list_ty: []const u8) ![]const u8 {
        if (std.mem.eql(u8, list_ty, "[u8]")) return "$do_u8";
        if (gc_layout.scalar_array_spec_for_type(list_ty)) |spec| return spec.array_name;
        for (self.gc_managed_arrays) |managed_array| {
            if (std.mem.eql(u8, managed_array.list_ty, list_ty)) return managed_array.array_name;
        }
        return error.UnsupportedGcSyncType;
    }

    fn list_update_value_name(self: *const BodyEmitter, list_ty: []const u8) ![]const u8 {
        if (std.mem.eql(u8, list_ty, "[u8]")) return self.gc_list_temps.bytes_value_name;
        for (gc_layout.scalar_array_specs, 0..) |spec, index| {
            if (std.mem.eql(u8, list_ty, spec.list_ty)) return self.gc_list_temps.scalar_value_names[index];
        }
        return error.UnsupportedGcSyncType;
    }

    fn next_label(self: *BodyEmitter, prefix: []const u8) ![]u8 {
        const id = self.label_id;
        self.label_id += 1;
        return try std.fmt.allocPrint(self.allocator, "__gc_{s}_{d}", .{ prefix, id });
    }

    fn loop_control_frame(self: *BodyEmitter, start_idx: usize, end_idx: usize) !GcLoopFrame {
        var requested_label: ?[]const u8 = null;
        if (end_idx == start_idx + 1) {
            requested_label = null;
        } else if (end_idx == start_idx + 3 and tok_eq(self.tokens[start_idx + 1], "#") and
            self.tokens[start_idx + 2].kind == .ident)
        {
            requested_label = self.tokens[start_idx + 2].lexeme;
        } else {
            return error.UnsupportedGcSyncControl;
        }

        var index = self.loop_stack.items.len;
        while (index > 0) {
            index -= 1;
            const frame = self.loop_stack.items[index];
            if (requested_label) |label| {
                if (frame.source_label) |source_label| {
                    if (!std.mem.eql(u8, source_label, label)) continue;
                    return frame;
                }
                continue;
            }
            return frame;
        }
        return error.UnsupportedGcSyncControl;
    }

    fn find_func(self: *BodyEmitter, name: []const u8, expected: ?[]const u8) ?FuncDecl {
        for (self.functions) |func| {
            if (func.is_generic_template or !std.mem.eql(u8, public_decl_name(func.name), public_decl_name(name))) continue;
            if (self.function_visible(func, name)) return func;
        }
        for (self.functions) |func| {
            if (func.is_generic_template or
                !std.mem.eql(u8, public_decl_name(func.source_name), public_decl_name(name)) or
                !self.function_visible(func, name)) continue;
            const result_matches = expected == null or
                (func.results.len == 1 and std.mem.eql(u8, func.results[0], expected.?)) or
                (func.result_union != null and std.mem.eql(u8, func.result_union.?.source_ty, expected.?));
            if (result_matches) return func;
        }
        return null;
    }

    fn function_visible(self: *const BodyEmitter, func: FuncDecl, name: []const u8) bool {
        if (module_tokens_equal(func.tokens, self.tokens)) return true;
        return std.mem.eql(u8, func.name, name) and
            codegen_imports.find_codegen_import_by_alias(self.tokens, name) != null;
    }

    fn find_payload_union(self: *BodyEmitter, name: []const u8) ?gc_layout.GcPayloadUnionLayout {
        return find_gc_payload_union(self.gc_payload_unions, name);
    }

    fn find_scalar_union(self: *BodyEmitter, name: []const u8) ?codegen_union_layout.UnionLayout {
        for (self.locals.union_locals.items) |union_local| {
            if (std.mem.eql(u8, union_local.layout.source_ty, name) and
                is_gc_scalar_union_layout(self.tokens, union_local.layout)) return union_local.layout;
        }
        for (self.functions) |func| {
            if (func.result_union) |layout| {
                if (std.mem.eql(u8, layout.source_ty, name) and is_gc_scalar_union_layout(self.tokens, layout)) return layout;
            }
        }
        return null;
    }

    fn scalar_union_result_layout(self: *const BodyEmitter) ?codegen_union_layout.UnionLayout {
        if (self.result_items.len != 1) return null;
        const layout = self.result_items[0].union_layout orelse return null;
        if (!is_gc_scalar_union_layout(self.tokens, layout)) return null;
        return layout;
    }

    fn emit_scalar_zero(self: *BodyEmitter, ty: []const u8) !void {
        const wasm_ty = gc_scalar_slot_wasm_type(self.tokens, ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
        try self.append_fmt("    {[wasm_ty]s}.const 0\n", .{ .wasm_ty = wasm_ty });
    }

    fn union_payload_local(self: *const BodyEmitter, base: []const u8, index: usize) ![]const u8 {
        return union_payload_local_name_from_locals(self.locals.locals.items, base, index) orelse error.UnknownGcSyncLocal;
    }

    fn union_tag_local(self: *const BodyEmitter, base: []const u8) ![]const u8 {
        return union_tag_local_name_from_locals(self.locals.locals.items, base) orelse error.UnknownGcSyncLocal;
    }

    fn emit_gc_narrowed_union_payload(
        self: *BodyEmitter,
        union_local: codegen_model.UnionLocal,
        narrowed_ty: []const u8,
    ) !bool {
        const payload_union = find_gc_payload_union(self.gc_payload_unions, union_local.layout.source_ty) orelse return false;
        for (union_local.layout.branches) |branch| {
            if (branch.payload_len != 1 or branch.payload_start >= payload_union.payload_tys.len) continue;
            if (!std.mem.eql(u8, payload_union.payload_tys[branch.payload_start], narrowed_ty)) continue;
            try self.append_fmt("    local.get ${[name]s}\n    ref.as_non_null\n    struct.get $", .{ .name = union_local.name });
            try append_lowered_wat_name(self.allocator, self.out, payload_union.name);
            if (branch.payload_start == payload_union.managed_payload_index) {
                try self.append_static(" $bytes\n");
            } else {
                try self.append_fmt(" $payload_{[index]d}\n", .{ .index = branch.payload_start });
            }
            return true;
        }
        return false;
    }

    fn append_struct_symbol(self: *BodyEmitter, name: []const u8) !void {
        try self.out.appendSlice(self.allocator, "$");
        try append_lowered_wat_name(self.allocator, self.out, name);
    }

    fn append_nested_temp_symbol(self: *BodyEmitter, name: []const u8) !void {
        try self.out.appendSlice(self.allocator, "$__gc_nested_");
        try append_lowered_wat_name(self.allocator, self.out, name);
    }

    fn emit_struct_field_from_local(
        self: *BodyEmitter,
        local_name: []const u8,
        layout: gc_layout.GcStructLayout,
        field: gc_layout.GcFieldLayout,
    ) !void {
        try self.append_fmt_block(4,
            \\local.get ${[local_name]s}
            \\ref.as_non_null
            \\struct.get{[space]s}
        , .{ .local_name = local_name, .space = " " });
        try self.append_struct_symbol(layout.name);
        try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
    }

    fn emit_reflection_text_value(self: *BodyEmitter, value: []const u8) !void {
        try self.append_fmt("    i32.const {[length]d}\n", .{ .length = value.len });
        if (value.len == 0) {
            try self.append_block(4,
                \\i32.const 0
                \\array.new_default $do_u8
                \\
            );
        } else {
            for (value) |byte| try self.append_fmt("    i32.const {[byte]d}\n", .{ .byte = byte });
            try self.append_fmt("    array.new_fixed $do_u8 {[length]d}\n", .{ .length = value.len });
        }
        try self.append_static("    struct.new $do_text\n");
    }

    fn emit_field_reflection_intrinsic(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "field_name") and
                !tok_eq(self.tokens[start_idx + 1], "field_index") and
                !tok_eq(self.tokens[start_idx + 1], "field_has_default"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const arg_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (arg_end != close_idx or arg_end != start_idx + 4 or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const meta = find_field_meta_local(self.locals.field_meta_locals.items, self.tokens[start_idx + 3].lexeme) orelse return error.UnsupportedGcSyncExpression;
        const field = field_from_meta(self.ctx, meta) orelse return error.UnsupportedGcSyncExpression;
        if (tok_eq(self.tokens[start_idx + 1], "field_name")) {
            try ensure_compatible(expected, "text");
            try self.emit_reflection_text_value(public_decl_name(field.name));
            return "text";
        }
        if (tok_eq(self.tokens[start_idx + 1], "field_index")) {
            try ensure_compatible(expected, "usize");
            try self.append_fmt("    i32.const {[index]d}\n", .{ .index = meta.visible_index });
            return "usize";
        }
        try ensure_compatible(expected, "bool");
        try self.append_fmt("    i32.const {[value]d}\n", .{ .value = @intFromBool(field.default_start != null) });
        return "bool";
    }

    fn emit_field_get_reflection_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "field_get")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const root_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (root_end >= close_idx or !tok_eq(self.tokens[root_end], ",") or root_end != start_idx + 4 or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const field_start = root_end + 1;
        const field_end = find_arg_end(self.tokens, field_start, close_idx);
        if (field_end != close_idx or field_end != field_start + 1 or self.tokens[field_start].kind != .ident) return error.UnsupportedGcSyncExpression;
        const root_name = self.tokens[start_idx + 3].lexeme;
        const root_local = find_local_name(self.locals.locals.items, root_name) orelse return error.UnknownGcSyncLocal;
        const root_ty = find_local_type(self.locals.locals.items, root_name) orelse return error.UnknownGcSyncLocal;
        const meta = find_field_meta_local(self.locals.field_meta_locals.items, self.tokens[field_start].lexeme) orelse return error.UnsupportedGcSyncExpression;
        if (!std.mem.eql(u8, root_ty, meta.struct_name)) return error.GcSyncTypeMismatch;
        const layout = find_gc_layout(self.gc_layouts, root_ty) orelse return error.UnsupportedGcSyncType;
        const field = field_from_meta(self.ctx, meta) orelse return error.UnsupportedGcSyncExpression;
        const gc_field = find_gc_field(layout, public_decl_name(field.name)) orelse return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, field.ty);
        try self.emit_struct_field_from_local(root_local, layout, gc_field);
        return field.ty;
    }

    fn emit_struct_new(self: *BodyEmitter, layout: gc_layout.GcStructLayout) !void {
        try self.append_static(INDENT ++ "struct.new ");
        try self.append_struct_symbol(layout.name);
        try self.append_static("\n");
    }

    fn field_segment_name(self: *const BodyEmitter, start_idx: usize, end_idx: usize) ?[]const u8 {
        if (start_idx + 1 != end_idx or self.tokens[start_idx].kind != .ident) return null;
        const lexeme = self.tokens[start_idx].lexeme;
        if (lexeme.len < 2 or lexeme[0] != '.') return null;
        return lexeme[1..];
    }

    fn parse_generic_nested_field_path(
        self: *BodyEmitter,
        args_start: usize,
        args_end: usize,
        with_value: bool,
    ) anyerror!?GenericNestedFieldPath {
        const root_end = find_arg_end(self.tokens, args_start, args_end);
        if (root_end >= args_end or !tok_eq(self.tokens[root_end], ",") or
            root_end != args_start + 1 or self.tokens[args_start].kind != .ident)
        {
            return null;
        }
        const root_local = find_local_name(self.locals.locals.items, self.tokens[args_start].lexeme) orelse return null;
        const root_ty = find_local_type(self.locals.locals.items, self.tokens[args_start].lexeme) orelse return null;
        const root_layout = find_gc_layout(self.gc_layouts, root_ty) orelse return null;

        var layouts = std.ArrayList(gc_layout.GcStructLayout).empty;
        var managed_fields = std.ArrayList(gc_layout.GcFieldLayout).empty;
        var transferred = false;
        defer if (!transferred) {
            layouts.deinit(self.allocator);
            managed_fields.deinit(self.allocator);
        };
        try layouts.append(self.allocator, root_layout);

        var depth: usize = 0;
        var cursor = root_end + 1;
        if (cursor >= args_end) return null;

        if (!with_value) {
            while (cursor < args_end) {
                const segment_end = find_arg_end(self.tokens, cursor, args_end);
                const segment_name = self.field_segment_name(cursor, segment_end) orelse return error.UnsupportedGcSyncExpression;
                const current_layout = layouts.items[depth];
                const field = find_gc_field(current_layout, segment_name) orelse return error.UnsupportedGcSyncExpression;
                const has_next_segment = segment_end < args_end;
                if (has_next_segment) {
                    const child_layout = if (field.rep == .gc_managed)
                        find_gc_layout(self.gc_layouts, field.ty)
                    else
                        null;
                    if (child_layout == null) return null;
                    try managed_fields.append(self.allocator, field);
                    try layouts.append(self.allocator, child_layout.?);
                    depth += 1;
                    cursor = segment_end + 1;
                    continue;
                }
                if (depth == 0) return null;
                const owned_layouts = try layouts.toOwnedSlice(self.allocator);
                errdefer self.allocator.free(owned_layouts);
                const owned_fields = try managed_fields.toOwnedSlice(self.allocator);
                transferred = true;
                return .{
                    .root_local = root_local,
                    .root_ty = root_ty,
                    .layouts = owned_layouts,
                    .managed_fields = owned_fields,
                    .managed_depth = depth,
                    .terminal_field = field,
                    .value_start = null,
                    .value_end = null,
                };
            }
            return null;
        }

        while (cursor < args_end) {
            const segment_end = find_arg_end(self.tokens, cursor, args_end);
            if (segment_end >= args_end) return null;
            const segment_name = self.field_segment_name(cursor, segment_end) orelse return error.UnsupportedGcSyncExpression;
            const current_layout = layouts.items[depth];
            const field = find_gc_field(current_layout, segment_name) orelse return error.UnsupportedGcSyncExpression;
            const value_start = segment_end + 1;
            if (value_start >= args_end) return error.UnsupportedGcSyncExpression;
            const value_end = find_arg_end(self.tokens, value_start, args_end);
            const next_is_field = self.field_segment_name(value_start, value_end) != null;
            if (next_is_field) {
                const child_layout = if (field.rep == .gc_managed)
                    find_gc_layout(self.gc_layouts, field.ty)
                else
                    null;
                if (child_layout == null) return null;
                try managed_fields.append(self.allocator, field);
                try layouts.append(self.allocator, child_layout.?);
                depth += 1;
                cursor = value_start;
                continue;
            }
            if (depth == 0) return null;
            if (value_end != args_end) return error.UnsupportedGcSyncExpression;
            const owned_layouts = try layouts.toOwnedSlice(self.allocator);
            errdefer self.allocator.free(owned_layouts);
            const owned_fields = try managed_fields.toOwnedSlice(self.allocator);
            transferred = true;
            return .{
                .root_local = root_local,
                .root_ty = root_ty,
                .layouts = owned_layouts,
                .managed_fields = owned_fields,
                .managed_depth = depth,
                .terminal_field = field,
                .value_start = value_start,
                .value_end = value_end,
            };
        }
        return null;
    }

    fn emit_struct_field_chain_from_local(
        self: *BodyEmitter,
        local_name: []const u8,
        layouts: []const gc_layout.GcStructLayout,
        fields: []const gc_layout.GcFieldLayout,
    ) !void {
        if (layouts.len != fields.len or layouts.len == 0) return error.UnsupportedGcSyncExpression;
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = local_name });
        for (layouts, fields) |layout, field| {
            try self.append_fmt_block(4,
                \\ref.as_non_null
                \\struct.get{[space]s}
            , .{ .space = " " });
            try self.append_struct_symbol(layout.name);
            try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
        }
    }

    fn emit_struct_field_chain_to_field(
        self: *BodyEmitter,
        local_name: []const u8,
        layouts: []const gc_layout.GcStructLayout,
        fields: []const gc_layout.GcFieldLayout,
        terminal_layout: gc_layout.GcStructLayout,
        terminal_field: gc_layout.GcFieldLayout,
    ) !void {
        if (layouts.len != fields.len) return error.UnsupportedGcSyncExpression;
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = local_name });
        for (layouts, fields) |layout, field| {
            try self.append_fmt_block(4,
                \\ref.as_non_null
                \\struct.get{[space]s}
            , .{ .space = " " });
            try self.append_struct_symbol(layout.name);
            try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
        }
        try self.append_fmt_block(4,
            \\ref.as_non_null
            \\struct.get{[space]s}
        , .{ .space = " " });
        try self.append_struct_symbol(terminal_layout.name);
        try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(terminal_field.name) });
    }

    fn emit_generic_nested_get(self: *BodyEmitter, path: GenericNestedFieldPath) !void {
        const depth = path.managed_depth;
        try self.emit_struct_field_chain_from_local(
            path.root_local,
            path.layouts[0..depth],
            path.managed_fields[0..depth],
        );
        try self.append_fmt_block(4,
            \\ref.as_non_null
            \\struct.get{[space]s}
        , .{ .space = " " });
        try self.append_struct_symbol(path.layouts[depth].name);
        try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(path.terminal_field.name) });
    }

    fn emit_generic_nested_set(
        self: *BodyEmitter,
        path: GenericNestedFieldPath,
        expected: ?[]const u8,
    ) ![]const u8 {
        if (path.terminal_field.rep != .inline_value or !type_name.is_core_wasm_scalar(path.terminal_field.ty)) {
            return error.UnsupportedGcSyncType;
        }
        try ensure_compatible(expected, path.root_ty);
        const value_start = path.value_start orelse return error.UnsupportedGcSyncExpression;
        const value_end = path.value_end orelse return error.UnsupportedGcSyncExpression;

        var level = path.managed_depth;
        while (true) {
            const layout = path.layouts[level];
            for (layout.fields) |field| {
                if (level == path.managed_depth and field.field_index == path.terminal_field.field_index) {
                    _ = try self.emit_expr(value_start, value_end, field.ty);
                } else if (level < path.managed_depth and field.field_index == path.managed_fields[level].field_index) {
                    try self.append_static(INDENT ++ "local.get ");
                    try self.append_nested_temp_symbol(path.layouts[level + 1].name);
                    try self.append_static("\n");
                } else {
                    try self.emit_struct_field_chain_to_field(
                        path.root_local,
                        path.layouts[0..level],
                        path.managed_fields[0..level],
                        layout,
                        field,
                    );
                }
            }
            try self.emit_struct_new(layout);
            if (level == 0) return path.root_ty;
            try self.append_static(INDENT ++ "local.set ");
            try self.append_nested_temp_symbol(layout.name);
            try self.append_static("\n");
            level -= 1;
        }
    }

    fn emit_scalar_union_local(self: *BodyEmitter, union_local: codegen_model.UnionLocal, layout: codegen_union_layout.UnionLayout) !void {
        if (!is_gc_scalar_union_layout(self.tokens, layout)) return error.UnsupportedGcSyncType;
        for (layout.payload_tys, 0..) |_, index| {
            const name = try self.union_payload_local(union_local.name, index);
            try self.append_fmt("    local.get ${[name]s}\n", .{ .name = name });
        }
        const tag = try self.union_tag_local(union_local.name);
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = tag });
    }

    fn store_scalar_union_local(self: *BodyEmitter, union_local: codegen_model.UnionLocal, layout: codegen_union_layout.UnionLayout) !void {
        var index = layout.payload_tys.len + 1;
        while (index > 0) {
            index -= 1;
            if (index == layout.payload_tys.len) {
                const tag = try self.union_tag_local(union_local.name);
                try self.append_fmt("    local.set ${[name]s}\n", .{ .name = tag });
            } else {
                const payload = try self.union_payload_local(union_local.name, index);
                try self.append_fmt("    local.set ${[name]s}\n", .{ .name = payload });
            }
        }
    }

    fn parse_call(self: *BodyEmitter, start_idx: usize, end_idx: usize) ?CallShape {
        if (start_idx + 2 > end_idx) return null;
        if (self.tokens[start_idx].kind != .ident or !tok_eq(self.tokens[start_idx + 1], "(")) return null;
        const close_idx = find_matching(self.tokens, start_idx + 1, "(", ")") catch return null;
        if (close_idx + 1 != end_idx) return null;
        return .{ .name_idx = start_idx, .open_idx = start_idx + 1, .close_idx = close_idx };
    }

    fn ensure_compatible(expected: ?[]const u8, actual: []const u8) !void {
        const wanted = expected orelse return;
        if (std.mem.eql(u8, wanted, actual)) return;
        if (type_name.is_core_wasm_scalar(wanted) and type_name.is_core_wasm_scalar(actual) and
            std.mem.eql(u8, payload_wat.wasm_type(wanted), payload_wat.wasm_type(actual))) return;
        return error.GcSyncTypeMismatch;
    }

    fn validate_numeric_literal(ty: []const u8, raw: []const u8) !void {
        if (std.mem.eql(u8, ty, "bool")) return error.GcSyncTypeMismatch;
        if (type_name.is_float_type_name(ty)) {
            _ = std.fmt.parseFloat(f64, raw) catch return error.GcSyncTypeMismatch;
            return;
        }
        if (!type_name.is_integer_type_name(ty)) return error.GcSyncTypeMismatch;
        const value = std.fmt.parseInt(i128, raw, 10) catch return error.GcSyncTypeMismatch;
        if (std.mem.eql(u8, ty, "i8")) {
            if (value < std.math.minInt(i8) or value > std.math.maxInt(i8)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "i16")) {
            if (value < std.math.minInt(i16) or value > std.math.maxInt(i16)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "i32")) {
            if (value < std.math.minInt(i32) or value > std.math.maxInt(i32)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "i64")) {
            if (value < std.math.minInt(i64) or value > std.math.maxInt(i64)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "u8")) {
            if (value < 0 or value > std.math.maxInt(u8)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "u16")) {
            if (value < 0 or value > std.math.maxInt(u16)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "u32")) {
            if (value < 0 or value > std.math.maxInt(u32)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "u64")) {
            if (value < 0 or value > std.math.maxInt(u64)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "isize")) {
            if (value < std.math.minInt(i32) or value > std.math.maxInt(i32)) return error.GcSyncTypeMismatch;
        } else if (std.mem.eql(u8, ty, "usize")) {
            if (value < 0 or value > std.math.maxInt(u32)) return error.GcSyncTypeMismatch;
        }
    }

    fn emit_literal(self: *BodyEmitter, token: lexer.Token, expected: ?[]const u8) ![]const u8 {
        if (token.kind == .string) {
            const bytes = try codegen_tokens.decode_quoted_string_token(self.allocator, token.lexeme);
            defer self.allocator.free(bytes);
            if (expected) |wanted| {
                if (std.mem.eql(u8, wanted, "[u8]")) {
                    if (bytes.len == 0) {
                        try self.append_block(4,
                            \\i32.const 0
                            \\array.new_default $do_u8
                            \\
                        );
                    } else {
                        for (bytes) |byte| try self.append_fmt("    i32.const {[byte]d}\n", .{ .byte = byte });
                        try self.append_fmt("    array.new_fixed $do_u8 {[length]d}\n", .{ .length = bytes.len });
                    }
                    return "[u8]";
                }
            }
            try self.append_fmt("    i32.const {[length]d}\n", .{ .length = bytes.len });
            if (bytes.len == 0) {
                try self.append_static("    i32.const 0\n");
                try self.append_static("    array.new_default $do_u8\n");
            } else {
                for (bytes) |byte| try self.append_fmt("    i32.const {[byte]d}\n", .{ .byte = byte });
                try self.append_fmt("    array.new_fixed $do_u8 {[length]d}\n", .{ .length = bytes.len });
            }
            try self.append_static("    struct.new $do_text\n");
            return "text";
        }
        return error.UnsupportedGcSyncExpression;
    }

    fn emit_byte_list_literal(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) ![]const u8 {
        const list_ty = expected orelse return error.UnsupportedGcSyncType;
        const array_name = try self.list_array_name(list_ty);
        const elem_ty = type_name.storage_elem_type_from_name(list_ty) orelse return error.UnsupportedGcSyncType;
        const scalar_elem = type_name.is_core_wasm_scalar(elem_ty);
        const managed_elem = gc_adapter.is_admitted_managed_type_with_layouts(elem_ty, self.gc_structs, self.gc_layouts);
        if (!scalar_elem and !managed_elem) return error.UnsupportedGcSyncType;
        if (start_idx + 2 > end_idx or !tok_eq(self.tokens[start_idx], ".") or !tok_eq(self.tokens[start_idx + 1], "{")) {
            return error.UnsupportedGcSyncExpression;
        }
        const close_brace = find_matching_in_range(self.tokens, start_idx + 1, "{", "}", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_brace + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        var count: usize = 0;
        var item_start = start_idx + 2;
        while (item_start < close_brace) {
            if (tok_eq(self.tokens[item_start], ",")) {
                item_start += 1;
                continue;
            }
            const item_end = find_arg_end(self.tokens, item_start, close_brace);
            if (item_end == item_start + 2 and tok_eq(self.tokens[item_start], "-") and self.tokens[item_start + 1].kind == .number) {
                return error.GcSyncTypeMismatch;
            }
            if (item_end <= item_start or item_end != item_start + 1) {
                return error.UnsupportedGcSyncExpression;
            }
            const token = self.tokens[item_start];
            if (!scalar_elem) {
                const actual_ty = try self.emit_expr(item_start, item_end, elem_ty);
                try ensure_compatible(elem_ty, actual_ty);
            } else if (std.mem.eql(u8, elem_ty, "bool")) {
                if (token.kind != .ident or
                    (!std.mem.eql(u8, token.lexeme, "true") and !std.mem.eql(u8, token.lexeme, "false")))
                {
                    return error.GcSyncTypeMismatch;
                }
                try self.append_fmt("    i32.const {[value]d}\n", .{ .value = @intFromBool(std.mem.eql(u8, token.lexeme, "true")) });
            } else {
                if (token.kind != .number) return error.UnsupportedGcSyncExpression;
                const value = token.lexeme;
                try validate_numeric_literal(elem_ty, value);
                try self.append_fmt("    {[wasm_type]s}.const {[value]s}\n", .{
                    .wasm_type = payload_wat.wasm_type(elem_ty),
                    .value = value,
                });
            }
            count += 1;
            item_start = item_end;
            if (item_start < close_brace and tok_eq(self.tokens[item_start], ",")) item_start += 1;
        }

        if (count == 0) {
            try self.append_fmt_block(4,
                \\i32.const 0
                \\array.new_default{[space]s}
            , .{ .space = " " });
            try self.append_fmt("{[array_name]s}\n", .{ .array_name = array_name });
        } else {
            try self.append_fmt("    array.new_fixed {[array_name]s} {[count]d}\n", .{
                .array_name = array_name,
                .count = count,
            });
        }
        return list_ty;
    }

    fn emit_gc_host_call(
        self: *BodyEmitter,
        route: *const GcSyncHostWitRoute,
        shape: CallShape,
        expected: ?[]const u8,
    ) anyerror![]const u8 {
        const host = route.host_import;
        const plan = route.plan;
        if (host.tokens.ptr != self.tokens.ptr or host.tokens.len != self.tokens.len) return error.UnsupportedGcSyncCall;
        try marshal_plan.validate_sync_value_plan(plan);

        switch (plan.direction) {
            .lower => {
                if (host.params.len != 1 or host.result != null or plan.abi.arguments.len != 1 or plan.abi.results.len != 0) {
                    return error.UnsupportedGcSyncCall;
                }
                if (expected) |wanted| if (!std.mem.eql(u8, wanted, "nil")) return error.GcSyncTypeMismatch;
                const arg_start = shape.open_idx + 1;
                if (arg_start >= shape.close_idx) return error.GcSyncArityMismatch;
                const arg_end = find_arg_end(self.tokens, arg_start, shape.close_idx);
                if (arg_end <= arg_start or (arg_end < shape.close_idx and !tok_eq(self.tokens[arg_end], ","))) return error.GcSyncArityMismatch;
                const actual_ty = if (try is_pure_scalar_record_plan(plan))
                    try self.emit_inline_scalar_record_value(arg_start, arg_end, host.params[0])
                else
                    try self.emit_expr(arg_start, arg_end, host.params[0]);
                if (!std.mem.eql(u8, actual_ty, host.params[0])) return error.GcSyncTypeMismatch;
                if (arg_end != shape.close_idx) return error.GcSyncArityMismatch;
                try self.append_fmt("    call ${[name]s}\n", .{ .name = host.alias });
                return "nil";
            },
            .lift => {
                if (host.params.len != 0 or host.result == null or plan.abi.arguments.len != 0 or plan.abi.results.len != 1) {
                    return error.UnsupportedGcSyncCall;
                }
                if (shape.open_idx + 1 != shape.close_idx) return error.GcSyncArityMismatch;
                try self.append_fmt("    call ${[name]s}\n", .{ .name = host.alias });
                try ensure_compatible(expected, host.result.?);
                return host.result.?;
            },
        }
    }

    fn emit_gc_scalar_env_host_call(
        self: *BodyEmitter,
        host: HostImport,
        shape: CallShape,
        expected: ?[]const u8,
    ) anyerror![]const u8 {
        if (!is_gc_sync_scalar_env_host_import(host)) return error.UnsupportedGcSyncCall;

        var arg_idx = shape.open_idx + 1;
        var param_idx: usize = 0;
        while (arg_idx < shape.close_idx) {
            if (param_idx >= host.params.len) return error.GcSyncArityMismatch;
            const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(arg_idx, arg_end, host.params[param_idx]);
            if (!is_gc_sync_scalar_host_type(self.tokens, actual_ty) or
                !std.mem.eql(u8, actual_ty, host.params[param_idx])) return error.GcSyncTypeMismatch;
            param_idx += 1;
            arg_idx = arg_end;
            if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (param_idx != host.params.len) return error.GcSyncArityMismatch;

        if (host.result) |result| {
            try ensure_compatible(expected, result);
            try self.append_fmt("    call ${[name]s}\n", .{ .name = host.alias });
            return result;
        }
        if (expected) |wanted| if (!std.mem.eql(u8, wanted, "nil")) return error.GcSyncTypeMismatch;
        try self.append_fmt("    call ${[name]s}\n", .{ .name = host.alias });
        return "nil";
    }

    fn emit_gc_core_import_call(
        self: *BodyEmitter,
        core_import: CoreImport,
        shape: CallShape,
        expected: ?[]const u8,
    ) anyerror![]const u8 {
        var arg_idx = shape.open_idx + 1;
        var param_idx: usize = 0;
        while (arg_idx < shape.close_idx) {
            if (param_idx >= core_import.params.len) return error.GcSyncArityMismatch;
            const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(arg_idx, arg_end, core_import.params[param_idx]);
            if (!std.mem.eql(u8, actual_ty, core_import.params[param_idx])) return error.GcSyncTypeMismatch;
            param_idx += 1;
            arg_idx = arg_end;
            if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (param_idx != core_import.params.len) return error.GcSyncArityMismatch;

        if (core_import.result) |result| {
            try ensure_compatible(expected, result);
            try self.append_fmt("    call ${[name]s}\n", .{ .name = core_import.wasm_alias });
            return result;
        }
        if (expected) |wanted| if (!std.mem.eql(u8, wanted, "nil")) return error.GcSyncTypeMismatch;
        try self.append_fmt("    call ${[name]s}\n", .{ .name = core_import.wasm_alias });
        return "nil";
    }

    fn emit_inline_scalar_record_value(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) anyerror![]const u8 {
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            const local = find_struct_local(self.locals.struct_locals.items, self.tokens[range.start].lexeme) orelse return error.UnknownGcSyncLocal;
            if (!std.mem.eql(u8, local.ty, expected)) return error.GcSyncTypeMismatch;
            try self.emit_inline_scalar_record_local(local.name, expected);
            return expected;
        }
        try self.emit_inline_struct_values(range.start, range.end, expected);
        return expected;
    }

    fn emit_inline_scalar_record_local(self: *BodyEmitter, local_name: []const u8, ty: []const u8) anyerror!void {
        const shape = self.inline_scalar_struct_shape(ty) orelse return error.UnsupportedGcSyncType;
        for (shape.fields) |field| {
            const field_name = try std.fmt.allocPrint(self.allocator, "{[base]s}.{[field]s}", .{
                .base = local_name,
                .field = public_decl_name(field.name),
            });
            defer self.allocator.free(field_name);
            if (self.inline_scalar_struct_shape(field.ty) != null) {
                try self.emit_inline_scalar_record_local(field_name, field.ty);
            } else {
                const field_local = find_local_name(self.locals.locals.items, field_name) orelse return error.UnknownGcSyncLocal;
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field_local });
            }
        }
    }

    fn emit_inline_scalar_record_local_sets(self: *BodyEmitter, local_name: []const u8, ty: []const u8) anyerror!void {
        const shape = self.inline_scalar_struct_shape(ty) orelse return error.UnsupportedGcSyncType;
        var index = shape.fields.len;
        while (index > 0) {
            index -= 1;
            const field = shape.fields[index];
            const field_name = try std.fmt.allocPrint(self.allocator, "{s}.{s}", .{ local_name, public_decl_name(field.name) });
            defer self.allocator.free(field_name);
            if (self.inline_scalar_struct_shape(field.ty) != null) {
                try self.emit_inline_scalar_record_local_sets(field_name, field.ty);
            } else {
                const field_local = find_local_name(self.locals.locals.items, field_name) orelse return error.UnknownGcSyncLocal;
                try self.append_fmt("    local.set ${[name]s}\n", .{ .name = field_local });
            }
        }
    }

    fn emit_call_expr(self: *BodyEmitter, shape: CallShape, expected: ?[]const u8) anyerror![]const u8 {
        const name = self.tokens[shape.name_idx].lexeme;
        if (codegen_core_imports.find_core_import_for_tokens(self.ctx.core_imports, self.tokens, name)) |core_import| {
            return self.emit_gc_core_import_call(core_import, shape, expected);
        }
        if (self.gc_host_route) |route| {
            if (std.mem.eql(u8, name, route.host_import.source_alias)) {
                return self.emit_gc_host_call(route, shape, expected);
            }
        }
        if (find_host_import_for_tokens(self.ctx.host_imports, self.tokens, name)) |host| {
            return self.emit_gc_scalar_env_host_call(host, shape, expected);
        }
        const func = self.find_func(name, expected) orelse return error.NoMatchingCall;
        if (func.is_async or func.contains_await) return error.UnsupportedGcSyncCall;

        var arg_idx = shape.open_idx + 1;
        var param_idx: usize = 0;
        while (arg_idx < shape.close_idx) {
            if (param_idx >= func.params.len) {
                std.debug.print("DBG call arity excess {s} params={d} at={d}\n", .{ name, func.params.len, arg_idx });
                return error.GcSyncArityMismatch;
            }
            const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(arg_idx, arg_end, func.params[param_idx].ty);
            if (!std.mem.eql(u8, actual_ty, func.params[param_idx].ty)) return error.GcSyncTypeMismatch;
            param_idx += 1;
            arg_idx = arg_end;
            if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (param_idx != func.params.len) {
            std.debug.print("DBG call arity short {s} params={d} args={d}\n", .{ name, func.params.len, param_idx });
            return error.GcSyncArityMismatch;
        }
        try self.append_fmt("    call ${[name]s}\n", .{ .name = func.name });
        if (func.results.len == 0) {
            if (expected != null) return error.GcSyncTypeMismatch;
            return "nil";
        }
        if (func.result_union) |layout| {
            if (is_gc_scalar_union_layout(self.tokens, layout)) {
                if (expected == null or !std.mem.eql(u8, expected.?, layout.source_ty)) return error.UnsupportedGcSyncResult;
                return layout.source_ty;
            }
            if (find_gc_payload_union(self.gc_payload_unions, layout.source_ty) != null) {
                if (expected) |wanted| try ensure_compatible(wanted, layout.source_ty);
                try self.append_static("    ;; gc-root call_result\n");
                return layout.source_ty;
            }
            return error.UnsupportedGcSyncResult;
        }
        if (func.results.len != 1) return error.UnsupportedGcSyncResult;
        if (gc_adapter.is_admitted_managed_type_with_layouts_and_unions(
            func.results[0],
            self.gc_structs,
            self.gc_layouts,
            self.gc_payload_unions,
        )) {
            try self.append_static("    ;; gc-root call_result\n");
        }
        try ensure_compatible(expected, func.results[0]);
        return func.results[0];
    }

    fn emit_multi_result_return(self: *BodyEmitter, start_idx: usize, end_idx: usize) anyerror!void {
        if (self.result_tys.len <= 1) return error.UnsupportedGcSyncResult;
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (linear_memory_intrinsic_call(self.tokens, range.start, range.end)) |core_shape| {
            if (!std.mem.eql(u8, self.tokens[core_shape.name_idx].lexeme, "linear_memory_grow") or
                self.result_tys.len != 2 or !std.mem.eql(u8, self.result_tys[0], "usize") or
                !std.mem.eql(u8, self.result_tys[1], "bool")) return error.UnsupportedGcSyncResult;
            try self.emit_linear_memory_grow_call(core_shape);
            try self.append_static("    return\n");
            return;
        }
        if (self.parse_call(range.start, range.end)) |shape| {
            const func = self.find_func(self.tokens[shape.name_idx].lexeme, null) orelse return error.UnsupportedGcSyncCall;
            if (func.is_async or func.contains_await or func.results.len != self.result_tys.len or func.result_items.len != func.results.len) return error.UnsupportedGcSyncResult;
            for (func.results, self.result_tys, func.result_items) |actual_ty, expected_ty, item| {
                if (item.abi_len != 1 or item.union_layout != null or !self.is_supported_multi_result_type(actual_ty)) return error.UnsupportedGcSyncResult;
                try ensure_compatible(expected_ty, actual_ty);
            }

            var arg_idx = shape.open_idx + 1;
            var param_idx: usize = 0;
            while (arg_idx < shape.close_idx) {
                if (param_idx >= func.params.len) return error.GcSyncArityMismatch;
                const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
                if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
                const actual_ty = try self.emit_expr(arg_idx, arg_end, func.params[param_idx].ty);
                if (!std.mem.eql(u8, actual_ty, func.params[param_idx].ty)) return error.GcSyncTypeMismatch;
                param_idx += 1;
                arg_idx = arg_end;
                if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
            }
            if (param_idx != func.params.len) return error.GcSyncArityMismatch;
            try self.append_fmt_block(4,
                \\call ${[name]s}
                \\return
                \\
            , .{ .name = func.name });
            return;
        }
        var expr_start = start_idx;
        var result_idx: usize = 0;
        while (expr_start < end_idx) {
            if (result_idx >= self.result_tys.len) return error.GcSyncArityMismatch;
            const expr_end = find_arg_end(self.tokens, expr_start, end_idx);
            if (expr_end <= expr_start) return error.GcSyncArityMismatch;
            const result_ty = self.result_tys[result_idx];
            if (!self.is_supported_multi_result_type(result_ty)) return error.UnsupportedGcSyncResult;
            _ = try self.emit_expr(expr_start, expr_end, result_ty);
            result_idx += 1;
            expr_start = expr_end;
            if (expr_start < end_idx and tok_eq(self.tokens[expr_start], ",")) expr_start += 1;
        }
        if (result_idx != self.result_tys.len) return error.GcSyncArityMismatch;
        try self.append_static("    return\n");
    }

    fn emit_multi_result_assignment(self: *BodyEmitter, start_idx: usize, end_idx: usize) anyerror!void {
        const eq_idx = find_top_level_token(self.tokens, start_idx, end_idx, "=") orelse return error.UnsupportedGcSyncStatement;
        if (find_top_level_token(self.tokens, start_idx, eq_idx, ",") == null) return error.UnsupportedGcSyncStatement;
        const range = trim_parens(self.tokens, eq_idx + 1, end_idx);
        if (linear_memory_intrinsic_call(self.tokens, range.start, range.end)) |core_shape| {
            if (!std.mem.eql(u8, self.tokens[core_shape.name_idx].lexeme, "linear_memory_grow")) return error.UnsupportedGcSyncResult;
            try self.emit_linear_memory_grow_assignment(start_idx, eq_idx, core_shape);
            return;
        }
        const shape = self.parse_call(range.start, range.end) orelse return error.UnsupportedGcSyncStatement;
        const func = self.find_func(self.tokens[shape.name_idx].lexeme, null) orelse return error.UnsupportedGcSyncCall;
        if (func.is_async or func.contains_await or func.results.len <= 1 or func.result_items.len != func.results.len) return error.UnsupportedGcSyncResult;

        var lhs_names = std.ArrayList([]const u8).empty;
        defer lhs_names.deinit(self.allocator);
        var lhs_start = start_idx;
        var result_idx: usize = 0;
        while (lhs_start < eq_idx) {
            if (result_idx >= func.results.len) return error.GcSyncArityMismatch;
            const lhs_end = find_arg_end(self.tokens, lhs_start, eq_idx);
            if (lhs_end != lhs_start + 1 or self.tokens[lhs_start].kind != .ident) return error.UnsupportedGcSyncStatement;
            const local_name = find_local_name(self.locals.locals.items, self.tokens[lhs_start].lexeme) orelse return error.UnknownGcSyncLocal;
            const local_ty = find_local_type(self.locals.locals.items, self.tokens[lhs_start].lexeme) orelse return error.UnknownGcSyncLocal;
            const result_ty = func.results[result_idx];
            const item = func.result_items[result_idx];
            if (item.abi_len != 1 or item.union_layout != null or !self.is_supported_multi_result_type(result_ty)) return error.UnsupportedGcSyncResult;
            try BodyEmitter.ensure_compatible(local_ty, result_ty);
            try lhs_names.append(self.allocator, local_name);
            result_idx += 1;
            lhs_start = lhs_end;
            if (lhs_start < eq_idx and tok_eq(self.tokens[lhs_start], ",")) lhs_start += 1;
        }
        if (result_idx != func.results.len) return error.GcSyncArityMismatch;

        var arg_idx = shape.open_idx + 1;
        var param_idx: usize = 0;
        while (arg_idx < shape.close_idx) {
            if (param_idx >= func.params.len) return error.GcSyncArityMismatch;
            const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(arg_idx, arg_end, func.params[param_idx].ty);
            try BodyEmitter.ensure_compatible(func.params[param_idx].ty, actual_ty);
            param_idx += 1;
            arg_idx = arg_end;
            if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (param_idx != func.params.len) return error.GcSyncArityMismatch;
        try self.append_fmt("    call ${[name]s}\n", .{ .name = func.name });

        var set_idx = lhs_names.items.len;
        while (set_idx > 0) {
            set_idx -= 1;
            try self.append_fmt("    local.set ${[name]s}\n", .{ .name = lhs_names.items[set_idx] });
        }
    }

    fn emit_linear_memory_grow_call(self: *BodyEmitter, shape: CallShape) anyerror!void {
        const arg_start = shape.open_idx + 1;
        const arg_end = find_arg_end(self.tokens, arg_start, shape.close_idx);
        if (arg_end != shape.close_idx or arg_end <= arg_start) return error.GcSyncArityMismatch;
        const actual_ty = try self.emit_expr(arg_start, arg_end, "usize");
        if (!std.mem.eql(u8, actual_ty, "usize")) return error.GcSyncTypeMismatch;
        try self.append_static("    call $__core_linear_memory_grow\n");
    }

    fn emit_linear_memory_grow_assignment(
        self: *BodyEmitter,
        lhs_start: usize,
        eq_idx: usize,
        shape: CallShape,
    ) anyerror!void {
        const result_tys = [_][]const u8{ "usize", "bool" };
        var lhs_names = std.ArrayList([]const u8).empty;
        defer lhs_names.deinit(self.allocator);

        var current_lhs = lhs_start;
        for (result_tys) |result_ty| {
            const lhs_end = find_arg_end(self.tokens, current_lhs, eq_idx);
            if (lhs_end != current_lhs + 1 or self.tokens[current_lhs].kind != .ident) return error.UnsupportedGcSyncStatement;
            const local_name = find_local_name(self.locals.locals.items, self.tokens[current_lhs].lexeme) orelse return error.UnknownGcSyncLocal;
            const local_ty = find_local_type(self.locals.locals.items, self.tokens[current_lhs].lexeme) orelse return error.UnknownGcSyncLocal;
            try BodyEmitter.ensure_compatible(result_ty, local_ty);
            try lhs_names.append(self.allocator, local_name);
            current_lhs = lhs_end;
            if (current_lhs < eq_idx and tok_eq(self.tokens[current_lhs], ",")) current_lhs += 1;
        }
        if (current_lhs != eq_idx) return error.GcSyncArityMismatch;

        try self.emit_linear_memory_grow_call(shape);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = lhs_names.items[1] });
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = lhs_names.items[0] });
    }

    fn emit_payload_union_ctor(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        const expected_ty = expected orelse return null;
        const layout = self.find_payload_union(expected_ty) orelse return null;
        if (layout.unit_case.len != 0 and start_idx + 1 == end_idx and self.tokens[start_idx].kind == .ident and
            std.mem.eql(u8, self.tokens[start_idx].lexeme, layout.unit_case))
        {
            try self.emit_payload_union_fields(layout, layout.unit_tag, null, null);
            return expected_ty;
        }
        const shape = self.parse_call(start_idx, end_idx) orelse return null;
        const case_name = self.tokens[shape.name_idx].lexeme;
        if (layout.unit_case.len != 0 and std.mem.eql(u8, case_name, layout.unit_case)) return error.UnsupportedGcSyncUnionConstructor;
        const is_managed_case = std.mem.eql(u8, case_name, layout.managed_case);
        const is_scalar_case = if (layout.scalar_case) |scalar_case|
            std.mem.eql(u8, case_name, scalar_case)
        else
            false;
        if (!is_managed_case and !is_scalar_case) return null;
        const arg_start = shape.open_idx + 1;
        if (arg_start >= shape.close_idx) return error.UnsupportedGcSyncUnionConstructor;
        const arg_end = find_arg_end(self.tokens, arg_start, shape.close_idx);
        if (arg_end != shape.close_idx) return error.UnsupportedGcSyncUnionConstructor;
        if (is_managed_case) {
            try self.emit_payload_union_fields(layout, layout.managed_tag, .{ .expression = .{ .start = arg_start, .end = arg_end } }, null);
            return expected_ty;
        }
        if (is_scalar_case) {
            try self.emit_payload_union_fields(layout, layout.scalar_tag, null, .{ .expression = .{ .start = arg_start, .end = arg_end } });
            return expected_ty;
        }
        return null;
    }

    fn emit_payload_union_fields(
        self: *BodyEmitter,
        layout: gc_layout.GcPayloadUnionLayout,
        tag: u32,
        managed_source: ?UnionPayloadSource,
        scalar_source: ?UnionPayloadSource,
    ) !void {
        try self.append_fmt("    i32.const {[tag]d}\n", .{ .tag = tag });
        for (layout.payload_tys, 0..) |payload_ty, index| {
            if (index == layout.managed_payload_index) {
                if (managed_source) |source| {
                    switch (source) {
                        .expression => |expr| _ = try self.emit_expr(expr.start, expr.end, "[u8]"),
                        .local_name => |name| try self.append_fmt("    local.get ${[name]s}\n", .{ .name = name }),
                    }
                } else {
                    try self.append_static("    ref.null $do_u8\n");
                }
            } else if (layout.scalar_case != null and index == layout.scalar_payload_index) {
                if (scalar_source) |source| {
                    switch (source) {
                        .expression => |expr| try self.emit_scalar_payload_expr(expr.start, expr.end, payload_ty),
                        .local_name => |name| try self.append_fmt("    local.get ${[name]s}\n", .{ .name = name }),
                    }
                } else {
                    try self.emit_scalar_zero(payload_ty);
                }
            } else {
                try self.emit_scalar_zero(payload_ty);
            }
        }
        try self.append_static(INDENT ++ "struct.new $");
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.out.appendSlice(self.allocator, "\n");
    }

    fn emit_scalar_payload_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, payload_ty: []const u8) !void {
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            if (error_enum_branch_value(self.tokens, payload_ty, self.tokens[range.start].lexeme)) |value| {
                try self.append_fmt("    i32.const {[value]d}\n", .{ .value = value });
                return;
            }
        }
        const actual = try self.emit_expr(range.start, range.end, payload_ty);
        try ensure_compatible(payload_ty, actual);
    }

    fn emit_managed_union_value(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        layout: gc_layout.GcPayloadUnionLayout,
    ) anyerror!bool {
        if (layout.unit_case.len != 0 and end_idx == start_idx + 1 and tok_eq(self.tokens[start_idx], layout.unit_case)) {
            try self.emit_payload_union_fields(layout, layout.unit_tag, null, null);
            return true;
        }
        if (end_idx == start_idx + 1 and self.tokens[start_idx].kind == .ident) {
            const token_name = self.tokens[start_idx].lexeme;
            if (self.active_guard_branch) |guard| {
                if (std.mem.eql(u8, guard.union_name, token_name)) {
                    if (layout.scalar_case) |scalar_case| {
                        if (std.mem.eql(u8, public_decl_name(scalar_case), public_decl_name(guard.wanted))) {
                            const source_union = find_union_local(self.locals.union_locals.items, token_name) orelse return false;
                            for (source_union.layout.branches) |branch| {
                                if (!std.mem.eql(u8, public_decl_name(branch.ty), public_decl_name(guard.wanted)) or branch.payload_len != 1) continue;
                                const payload = try self.union_payload_local(source_union.name, branch.payload_start);
                                try self.emit_payload_union_fields(layout, layout.scalar_tag, null, .{ .local_name = payload });
                                return true;
                            }
                        }
                    }
                }
            }
            const local_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx].lexeme) orelse return false;
            if (std.mem.eql(u8, local_ty, "[u8]")) {
                try self.emit_payload_union_fields(layout, layout.managed_tag, .{ .expression = .{ .start = start_idx, .end = end_idx } }, null);
                return true;
            }
            if (layout.scalar_case) |scalar_case| {
                const scalar_ty = layout.payload_tys[layout.scalar_payload_index];
                if (std.mem.eql(u8, local_ty, scalar_ty) or std.mem.eql(u8, local_ty, scalar_case)) {
                    try self.emit_payload_union_fields(layout, layout.scalar_tag, null, .{ .expression = .{ .start = start_idx, .end = end_idx } });
                    return true;
                }
            }
            if (layout.scalar_case) |scalar_case| {
                const scalar_ty = layout.payload_tys[layout.scalar_payload_index];
                if (error_enum_branch_value(self.tokens, scalar_ty, token_name) != null) {
                    try self.emit_payload_union_fields(layout, layout.scalar_tag, null, .{ .expression = .{ .start = start_idx, .end = end_idx } });
                    return true;
                }
                _ = scalar_case;
            }
        }
        return false;
    }

    fn emit_scalar_union_branch(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        layout: codegen_union_layout.UnionLayout,
        branch: codegen_union_layout.UnionBranch,
    ) anyerror!bool {
        const range = trim_parens(self.tokens, start_idx, end_idx);
        var payload_start = branch.payload_start;
        var payload_end = branch.payload_start + branch.payload_len;
        if (payload_end > layout.payload_tys.len) return error.UnsupportedGcSyncUnionConstructor;

        for (layout.payload_tys[0..payload_start]) |payload_ty| try self.emit_scalar_zero(payload_ty);

        var emitted_payload = false;
        if (branch.payload_len == 0) {
            emitted_payload = range.end == range.start + 1 and
                self.tokens[range.start].kind == .ident and
                std.mem.eql(u8, public_decl_name(self.tokens[range.start].lexeme), public_decl_name(branch.ty));
            if (!emitted_payload) {
                if (self.parse_call(range.start, range.end)) |shape| {
                    emitted_payload = self.tokens[shape.name_idx].kind == .ident and
                        shape.open_idx + 1 == shape.close_idx and
                        std.mem.eql(u8, public_decl_name(self.tokens[shape.name_idx].lexeme), public_decl_name(branch.ty));
                }
            }
        } else if (self.inline_scalar_struct_shape(branch.ty)) |shape| {
            if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
                const local = find_struct_local(self.locals.struct_locals.items, self.tokens[range.start].lexeme) orelse return false;
                if (std.mem.eql(u8, local.ty, branch.ty)) {
                    for (shape.fields) |field| {
                        const field_name = try std.fmt.allocPrint(self.allocator, "{[base]s}.{[field]s}", .{
                            .base = local.name,
                            .field = public_decl_name(field.name),
                        });
                        defer self.allocator.free(field_name);
                        const field_local = find_local_name(self.locals.locals.items, field_name) orelse return error.UnknownGcSyncLocal;
                        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field_local });
                    }
                    emitted_payload = true;
                }
            } else if (range.start + 1 < range.end and self.tokens[range.start].kind == .ident and
                std.mem.eql(u8, self.tokens[range.start].lexeme, branch.ty))
            {
                try self.emit_inline_struct_values(range.start, range.end, branch.ty);
                emitted_payload = true;
            }
        } else if (branch.payload_len == 1 and range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            const token_name = self.tokens[range.start].lexeme;
            if (error_enum_branch_value(self.tokens, branch.ty, token_name)) |value| {
                try self.append_fmt("    i32.const {[value]d}\n", .{ .value = value });
                emitted_payload = true;
            } else if (std.mem.eql(u8, token_name, "true") or std.mem.eql(u8, token_name, "false")) {
                const payload_ty = layout.payload_tys[branch.payload_start];
                if (!std.mem.eql(u8, payload_ty, "bool")) return false;
                try self.append_fmt("    i32.const {[value]d}\n", .{ .value = @intFromBool(std.mem.eql(u8, token_name, "true")) });
                emitted_payload = true;
            } else if (find_local_type(self.locals.locals.items, token_name)) |local_ty| {
                const payload_ty = layout.payload_tys[branch.payload_start];
                if (std.mem.eql(u8, local_ty, branch.ty) and is_error_like_type(self.tokens, branch.ty)) {
                    const local_name = find_local_name(self.locals.locals.items, token_name) orelse return error.UnknownGcSyncLocal;
                    try self.append_fmt("    local.get ${[name]s}\n", .{ .name = local_name });
                    emitted_payload = true;
                } else if (std.mem.eql(u8, local_ty, payload_ty)) {
                    _ = try self.emit_expr(range.start, range.end, payload_ty);
                    emitted_payload = true;
                } else {
                    return false;
                }
            } else {
                // A bare identifier that is not an error arm, boolean, or
                // local cannot be this scalar branch. Let the next union arm
                // inspect it instead of turning it into a local lookup error.
                return false;
            }
        } else if (branch.payload_len == 1) {
            const payload_ty = layout.payload_tys[branch.payload_start];
            _ = try self.emit_expr(range.start, range.end, payload_ty);
            emitted_payload = true;
        }
        if (!emitted_payload) return false;
        payload_start = branch.payload_start;
        payload_end = branch.payload_start + branch.payload_len;
        for (layout.payload_tys[payload_end..]) |payload_ty| try self.emit_scalar_zero(payload_ty);
        try self.append_fmt("    i32.const {[tag]d}\n", .{ .tag = branch.tag });
        return true;
    }

    fn emit_scalar_union_value(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        layout: codegen_union_layout.UnionLayout,
    ) anyerror!void {
        if (!is_gc_scalar_union_layout(self.tokens, layout)) return error.UnsupportedGcSyncType;
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (range.start >= range.end) return error.UnsupportedGcSyncExpression;
        if (self.parse_call(range.start, range.end)) |shape| {
            const actual = try self.emit_call_expr(shape, layout.source_ty);
            if (!std.mem.eql(u8, actual, layout.source_ty)) return error.GcSyncTypeMismatch;
            return;
        }
        if (range.end == range.start + 1 and tok_eq(self.tokens[range.start], "nil")) {
            for (layout.payload_tys) |payload_ty| try self.emit_scalar_zero(payload_ty);
            try self.append_static("    i32.const 0\n");
            return;
        }
        if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            if (find_union_local(self.locals.union_locals.items, self.tokens[range.start].lexeme)) |union_local| {
                if (union_layouts_equal(union_local.layout, layout)) {
                    try self.emit_scalar_union_local(union_local, layout);
                    return;
                }
            }
        }
        for (layout.branches) |branch| {
            if (try self.emit_scalar_union_branch(range.start, range.end, layout, branch)) return;
        }
        return error.UnsupportedGcSyncUnionConstructor;
    }

    fn emit_scalar_union_result_values(self: *BodyEmitter, start_idx: usize, end_idx: usize, layout: codegen_union_layout.UnionLayout) !void {
        try self.emit_scalar_union_value(start_idx, end_idx, layout);
    }

    fn emit_get_field_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 1 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "get")) return null;
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        if (try self.parse_generic_nested_field_path(start_idx + 3, close_idx, false)) |path| {
            defer path.deinit(self.allocator);
            try ensure_compatible(expected, path.terminal_field.ty);
            try self.emit_generic_nested_get(path);
            return path.terminal_field.ty;
        }
        const first_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.UnsupportedGcSyncExpression;
        const second_start = first_end + 1;
        if (second_start + 1 != close_idx or self.tokens[second_start].kind != .ident) return error.UnsupportedGcSyncExpression;
        const field_token = self.tokens[second_start];
        if (field_token.lexeme.len < 2 or field_token.lexeme[0] != '.') return error.UnsupportedGcSyncExpression;
        if (first_end != start_idx + 4 or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const receiver_source_name = self.tokens[start_idx + 3].lexeme;
        if (find_union_local(self.locals.union_locals.items, receiver_source_name)) |union_local| {
            if (!is_gc_scalar_union_layout(self.tokens, union_local.layout)) return error.UnsupportedGcSyncType;
            const guard = self.active_guard_branch orelse return error.UnionPayloadRequiresNarrowing;
            if (!std.mem.eql(u8, guard.union_name, receiver_source_name)) return error.UnionPayloadRequiresNarrowing;
            var branch: ?codegen_union_layout.UnionBranch = null;
            for (union_local.layout.branches) |candidate| {
                if (std.mem.eql(u8, public_decl_name(candidate.ty), public_decl_name(guard.wanted))) {
                    branch = candidate;
                    break;
                }
            }
            const selected = branch orelse return error.UnsupportedGcSyncType;
            const struct_decl = find_struct_decl(self.ctx.structs, selected.ty) orelse return error.UnsupportedGcSyncType;
            const field_name = field_token.lexeme[1..];
            var field_index: ?usize = null;
            var field_ty: ?[]const u8 = null;
            for (struct_decl.fields, 0..) |field, index| {
                if (!std.mem.eql(u8, public_decl_name(field.name), field_name)) continue;
                field_index = index;
                field_ty = field.ty;
                break;
            }
            const index = field_index orelse return error.UnsupportedGcSyncExpression;
            const ty = field_ty orelse return error.UnsupportedGcSyncType;
            try ensure_compatible(expected, ty);
            if (selected.payload_len != struct_decl.fields.len or index >= selected.payload_len) return error.UnsupportedGcSyncType;
            const payload = try self.union_payload_local(union_local.name, selected.payload_start + index);
            try self.append_fmt("    local.get ${[name]s}\n", .{ .name = payload });
            return ty;
        }
        const aggregate_local = find_local_name(self.locals.locals.items, receiver_source_name);
        const struct_local = find_struct_local(self.locals.struct_locals.items, receiver_source_name);
        const struct_ty = find_local_type(self.locals.locals.items, receiver_source_name) orelse
            if (struct_local) |local| local.ty else return error.UnknownGcSyncLocal;
        const layout = find_gc_layout(self.gc_layouts, struct_ty) orelse return error.UnsupportedGcSyncType;
        const field_name = field_token.lexeme[1..];
        const field = find_gc_field(layout, field_name) orelse return error.UnsupportedGcSyncExpression;
        const inline_scalar = field.rep == .inline_value and type_name.is_core_wasm_scalar(field.ty);
        const admitted_managed = field.rep == .gc_managed and
            (std.mem.eql(u8, field.ty, "[u8]") or
                std.mem.eql(u8, field.ty, "text") or
                find_gc_layout(self.gc_layouts, field.ty) != null or
                gc_adapter.is_managed_list_type(field.ty, self.gc_structs));
        if (!inline_scalar and !admitted_managed) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, field.ty);
        if (aggregate_local == null) {
            // Inline scalar records are flattened into one ABI local per
            // field. There is no aggregate GC reference to dereference here;
            // read the corresponding field local directly and keep all other
            // aggregate shapes fail-closed.
            const flattened = struct_local orelse return error.UnknownGcSyncLocal;
            if (!inline_scalar) return error.UnsupportedGcSyncType;
            try self.emit_inline_struct_field_get(flattened.name, field_name);
            return field.ty;
        }
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[name]s}
            \\    ref.as_non_null
            \\    struct.get $
        , .{ .name = aggregate_local.? });
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
        return field.ty;
    }

    fn emit_get_scalar_list_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 1 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "get")) return null;
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end != start_idx + 4 or receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or self.tokens[start_idx + 3].kind != .ident) return null;
        const receiver_source_name = self.tokens[start_idx + 3].lexeme;
        const receiver_name = find_local_name(self.locals.locals.items, receiver_source_name) orelse {
            if (find_struct_local(self.locals.struct_locals.items, receiver_source_name) != null or
                find_union_local(self.locals.union_locals.items, receiver_source_name) != null) return null;
            return error.UnknownGcSyncLocal;
        };
        const list_ty = find_local_type(self.locals.locals.items, receiver_source_name) orelse return error.UnknownGcSyncLocal;
        if (!std.mem.eql(u8, list_ty, "[u8]") and
            gc_layout.scalar_array_spec_for_type(list_ty) == null and
            !gc_adapter.is_managed_list_type(list_ty, self.gc_structs)) return null;
        const index_start = receiver_end + 1;
        const index_end = find_arg_end(self.tokens, index_start, close_idx);
        if (index_end != close_idx) return error.UnsupportedGcSyncExpression;
        const elem_ty = type_name.storage_elem_type_from_name(list_ty) orelse return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, elem_ty);
        const array_name = try self.list_array_name(list_ty);
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[name]s}
            \\    ref.as_non_null
        , .{ .name = receiver_name });
        _ = try self.emit_expr(index_start, index_end, "usize");
        try self.append_fmt("    {[op]s} {[array_name]s}\n", .{ .op = gc_array_get_op(array_name), .array_name = array_name });
        return elem_ty;
    }

    fn emit_memory_load_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            self.tokens[start_idx + 1].kind != .ident or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const call_name = self.tokens[start_idx + 1].lexeme;
        if (!codegen_names.is_memory_load_name(call_name)) return null;
        const result_ty = codegen_storage_layout.memory_load_result_type(call_name) orelse return error.UnsupportedGcSyncExpression;
        const width = memory_load_width(call_name) orelse return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const bytes_start = start_idx + 3;
        const bytes_end = find_arg_end(self.tokens, bytes_start, close_idx);
        if (bytes_end >= close_idx or !tok_eq(self.tokens[bytes_end], ",")) return error.UnsupportedGcSyncExpression;
        const offset_start = bytes_end + 1;
        const offset_end = find_arg_end(self.tokens, offset_start, close_idx);
        if (offset_end != close_idx) return error.UnsupportedGcSyncExpression;

        try ensure_compatible(expected, result_ty);
        const bytes_local = try std.fmt.allocPrint(self.allocator, "__gc_load_bytes_{d}", .{start_idx});
        defer self.allocator.free(bytes_local);
        const offset_local = try std.fmt.allocPrint(self.allocator, "__gc_load_offset_{d}", .{start_idx});
        defer self.allocator.free(offset_local);

        const bytes_ty = try self.emit_expr(bytes_start, bytes_end, "[u8]");
        try ensure_compatible("[u8]", bytes_ty);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = bytes_local });
        const offset_ty = try self.emit_expr(offset_start, offset_end, "usize");
        try ensure_compatible("usize", offset_ty);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = offset_local });

        // Check offset <= len before subtracting, then ensure the full width fits.
        try self.append_fmt_block(4,
            \\local.get ${[bytes]s}
            \\ref.as_non_null
            \\array.len
            \\local.get ${[offset]s}
            \\i32.lt_u
            \\if
            \\unreachable
            \\end
            \\local.get ${[bytes]s}
            \\ref.as_non_null
            \\array.len
            \\local.get ${[offset]s}
            \\i32.sub
            \\i32.const {[width]d}
            \\i32.lt_u
            \\if
            \\unreachable
            \\end
            \\
        , .{ .bytes = bytes_local, .offset = offset_local, .width = width });

        const wasm_ty = gc_scalar_slot_wasm_type(self.tokens, result_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
        for (0..width) |byte_index| {
            try self.append_fmt_block(4,
                \\local.get ${[bytes]s}
                \\ref.as_non_null
                \\local.get ${[offset]s}
                \\i32.const {[index]d}
                \\i32.add
                \\array.get_u $do_u8
                \\
            , .{ .bytes = bytes_local, .offset = offset_local, .index = byte_index });
            if (byte_index == 0) {
                if (std.mem.eql(u8, wasm_ty, "i64")) try self.append_static("    i64.extend_i32_u\n");
                continue;
            }
            if (std.mem.eql(u8, wasm_ty, "i64")) {
                try self.append_static("    i64.extend_i32_u\n");
                try self.append_fmt("    i64.const {[shift]d}\n    i64.shl\n    i64.or\n", .{ .shift = byte_index * 8 });
            } else {
                try self.append_fmt("    i32.const {[shift]d}\n    i32.shl\n    i32.or\n", .{ .shift = byte_index * 8 });
            }
        }
        if (std.mem.eql(u8, result_ty, "i8")) {
            try self.append_static("    i32.const 24\n    i32.shl\n    i32.const 24\n    i32.shr_s\n");
        } else if (std.mem.eql(u8, result_ty, "i16")) {
            try self.append_static("    i32.const 16\n    i32.shl\n    i32.const 16\n    i32.shr_s\n");
        }
        return result_ty;
    }

    fn emit_linear_memory_intrinsic_expr(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        expected: ?[]const u8,
    ) anyerror!?[]const u8 {
        const shape = linear_memory_intrinsic_call(self.tokens, start_idx, end_idx) orelse return null;
        const name = self.tokens[shape.name_idx].lexeme;
        if (std.mem.eql(u8, name, "linear_memory_grow")) return error.UnsupportedGcSyncResult;

        const result_ty = codegen_names.linear_memory_intrinsic_result_type(name) orelse return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, result_ty);
        const first_arg = shape.open_idx + 1;

        if (std.mem.eql(u8, name, "linear_memory_size_pages")) {
            if (first_arg != shape.close_idx) return error.GcSyncArityMismatch;
            try self.append_static("    memory.size 0\n");
            return result_ty;
        }

        if (std.mem.eql(u8, name, "linear_memory_load_u8") or
            std.mem.eql(u8, name, "linear_memory_load_u32"))
        {
            const arg_end = find_arg_end(self.tokens, first_arg, shape.close_idx);
            if (arg_end != shape.close_idx or arg_end <= first_arg) return error.GcSyncArityMismatch;
            const address_ty = try self.emit_expr(first_arg, arg_end, "usize");
            if (!std.mem.eql(u8, address_ty, "usize")) return error.GcSyncTypeMismatch;
            try self.append_static(if (std.mem.eql(u8, name, "linear_memory_load_u8"))
                "    i32.load8_u\n"
            else
                "    i32.load\n");
            return result_ty;
        }

        if (std.mem.eql(u8, name, "linear_memory_store_u8") or
            std.mem.eql(u8, name, "linear_memory_store_u32"))
        {
            const address_end = find_arg_end(self.tokens, first_arg, shape.close_idx);
            if (address_end >= shape.close_idx or !tok_eq(self.tokens[address_end], ",")) return error.GcSyncArityMismatch;
            const value_start = address_end + 1;
            const value_end = find_arg_end(self.tokens, value_start, shape.close_idx);
            if (value_end != shape.close_idx or value_end <= value_start) return error.GcSyncArityMismatch;

            const address_ty = try self.emit_expr(first_arg, address_end, "usize");
            if (!std.mem.eql(u8, address_ty, "usize")) return error.GcSyncTypeMismatch;
            const value_ty = if (std.mem.eql(u8, name, "linear_memory_store_u8")) "u8" else "u32";
            const actual_value_ty = try self.emit_expr(value_start, value_end, value_ty);
            if (!std.mem.eql(u8, actual_value_ty, value_ty)) return error.GcSyncTypeMismatch;
            try self.append_static(if (std.mem.eql(u8, name, "linear_memory_store_u8"))
                "    i32.store8\n"
            else
                "    i32.store\n");
            return "nil";
        }

        return error.UnsupportedGcSyncExpression;
    }

    fn emit_get_tuple_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 1 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "get")) return null;
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end != start_idx + 4 or receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const receiver_source_name = self.tokens[start_idx + 3].lexeme;
        const struct_local = find_struct_local(self.locals.struct_locals.items, receiver_source_name);
        const receiver_name = find_local_name(self.locals.locals.items, receiver_source_name);
        const receiver_ty = find_local_type(self.locals.locals.items, receiver_source_name) orelse
            if (struct_local) |local| local.ty else if (find_union_local(self.locals.union_locals.items, receiver_source_name) != null) return null else return error.UnknownGcSyncLocal;
        if (!gc_adapter.is_gc_sync_tuple_text_bytes(receiver_ty)) {
            if (type_name.is_tuple_type_name(receiver_ty)) return error.UnsupportedGcSyncType;
            return null;
        }
        const index_idx = receiver_end + 1;
        if (index_idx + 1 != close_idx or self.tokens[index_idx].kind != .number) return error.UnsupportedGcSyncExpression;
        const index = std.fmt.parseInt(u8, self.tokens[index_idx].lexeme, 10) catch return error.UnsupportedGcSyncExpression;
        const field_ty: []const u8 = switch (index) {
            0 => "text",
            1 => "[u8]",
            else => return error.UnsupportedGcSyncExpression,
        };
        try ensure_compatible(expected, field_ty);
        const field_name = if (index == 0) "text" else "bytes";
        if (receiver_name) |aggregate_name| {
            try self.append_fmt_block(4,
                \\local.get ${[receiver]s}
                \\ref.as_non_null
                \\struct.get $tuple_text_bytes ${[field]s}
                \\
            , .{ .receiver = aggregate_name, .field = field_name });
        } else {
            const field_local = try self.tuple_field_local(receiver_source_name, index);
            try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field_local });
        }
        return field_ty;
    }

    fn tuple_field_local(self: *BodyEmitter, tuple_name: []const u8, index: u8) ![]const u8 {
        var index_buf: [3]u8 = undefined;
        const index_name = try std.fmt.bufPrint(&index_buf, "{d}", .{index});
        const candidate = try std.fmt.allocPrint(self.allocator, "{[tuple]s}.{[index]s}", .{
            .tuple = tuple_name,
            .index = index_name,
        });
        defer self.allocator.free(candidate);
        return find_local_name(self.locals.locals.items, candidate) orelse error.UnknownGcSyncLocal;
    }

    fn tuple_bytes_receiver_local(self: *BodyEmitter, start_idx: usize, end_idx: usize) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "get") or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return null;
        if (close_idx + 1 != end_idx) return null;
        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end != start_idx + 4 or receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or self.tokens[start_idx + 3].kind != .ident) return null;
        const index_idx = receiver_end + 1;
        if (index_idx + 1 != close_idx or !tok_eq(self.tokens[index_idx], "1")) return null;
        const receiver_source_name = self.tokens[start_idx + 3].lexeme;
        const struct_local = find_struct_local(self.locals.struct_locals.items, receiver_source_name);
        const receiver_ty = find_local_type(self.locals.locals.items, receiver_source_name) orelse
            if (struct_local) |local| local.ty else return error.UnknownGcSyncLocal;
        if (!gc_adapter.is_gc_sync_tuple_text_bytes(receiver_ty)) return null;
        if (find_local_name(self.locals.locals.items, receiver_source_name)) |aggregate_name| return aggregate_name;
        _ = try self.tuple_field_local(receiver_source_name, 1);
        return receiver_source_name;
    }

    fn emit_tuple_bytes_get(self: *BodyEmitter, tuple_name: []const u8) !void {
        if (find_local_name(self.locals.locals.items, tuple_name)) |aggregate_name| {
            try generated_text.append_fmt_block(self.allocator, self.out, 4,
                \\    local.get ${[name]s}
                \\    ref.as_non_null
                \\    struct.get $tuple_text_bytes $bytes
            , .{ .name = aggregate_name });
            return;
        }
        const field_local = try self.tuple_field_local(tuple_name, 1);
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field_local });
    }

    fn emit_tuple_text_bytes_values(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (expected == null or !gc_adapter.is_gc_sync_tuple_text_bytes(expected.?)) return null;
        if (start_idx + 8 >= end_idx or !tok_eq(self.tokens[start_idx], "Tuple") or !tok_eq(self.tokens[start_idx + 1], "<")) return null;
        const close_angle = find_matching_in_range(self.tokens, start_idx + 1, "<", ">", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_angle != start_idx + 7 or !tok_eq(self.tokens[start_idx + 2], "text") or !tok_eq(self.tokens[start_idx + 3], ",") or !tok_eq(self.tokens[start_idx + 4], "[") or !tok_eq(self.tokens[start_idx + 5], "u8") or !tok_eq(self.tokens[start_idx + 6], "]")) return error.UnsupportedGcSyncType;
        if (close_angle + 1 >= end_idx or !tok_eq(self.tokens[close_angle + 1], "{")) return error.UnsupportedGcSyncExpression;
        const close_brace = find_matching_in_range(self.tokens, close_angle + 1, "{", "}", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_brace + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        var element_start = close_angle + 2;
        const first_end = find_arg_end(self.tokens, element_start, close_brace);
        if (first_end >= close_brace or !tok_eq(self.tokens[first_end], ",")) return error.UnsupportedGcSyncExpression;
        _ = try self.emit_expr(element_start, first_end, "text");
        element_start = first_end + 1;
        const second_end = find_arg_end(self.tokens, element_start, close_brace);
        if (second_end != close_brace) return error.UnsupportedGcSyncExpression;
        _ = try self.emit_expr(element_start, second_end, "[u8]");
        return expected.?;
    }

    fn emit_tuple_text_bytes_constructor(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (try self.emit_tuple_text_bytes_values(start_idx, end_idx, expected)) |tuple_ty| {
            try self.append_static("    struct.new $tuple_text_bytes\n");
            return tuple_ty;
        }
        return null;
    }

    fn emit_tuple_text_bytes_assignment(self: *BodyEmitter, target_name: []const u8, start_idx: usize, end_idx: usize, expected: []const u8) anyerror!bool {
        if (!gc_adapter.is_gc_sync_tuple_text_bytes(expected)) return false;
        if ((try self.emit_tuple_text_bytes_values(start_idx, end_idx, expected)) == null) return false;
        const bytes_local = try self.tuple_field_local(target_name, 1);
        const text_local = try self.tuple_field_local(target_name, 0);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = bytes_local });
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = text_local });
        return true;
    }

    fn inline_scalar_struct_shape(self: *const BodyEmitter, ty: []const u8) ?gc_representation.StructShape {
        for (self.gc_structs) |shape| {
            if (!std.mem.eql(u8, shape.name, ty)) continue;
            const rep = gc_representation.classify_type(ty, self.gc_structs, &.{}) catch return null;
            if (rep != .inline_value) return null;
            return shape;
        }
        return null;
    }

    fn emit_inline_scalar_struct_replacement(
        self: *BodyEmitter,
        local_name: []const u8,
        ty: []const u8,
        target_field_name: []const u8,
        value_start: usize,
        value_end: usize,
    ) anyerror!void {
        const shape = self.inline_scalar_struct_shape(ty) orelse return error.UnsupportedGcSyncType;
        for (shape.fields) |field| {
            const field_name = public_decl_name(field.name);
            if (std.mem.eql(u8, field_name, target_field_name)) {
                if (self.inline_scalar_struct_shape(field.ty) != null) return error.UnsupportedGcSyncType;
                _ = try self.emit_expr(value_start, value_end, field.ty);
                continue;
            }

            const nested_name = try std.fmt.allocPrint(self.allocator, "{[base]s}.{[field]s}", .{
                .base = local_name,
                .field = field_name,
            });
            defer self.allocator.free(nested_name);
            if (self.inline_scalar_struct_shape(field.ty) != null) {
                try self.emit_inline_scalar_record_local(nested_name, field.ty);
            } else {
                const field_local = find_local_name(self.locals.locals.items, nested_name) orelse return error.UnknownGcSyncLocal;
                try self.append_static("    ;; gc-root-read\n    ;; gc-unique-reuse\n");
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field_local });
            }
        }
    }

    fn struct_field_local(self: *const BodyEmitter, struct_name: []const u8, field_name: []const u8) ![]const u8 {
        const candidate = try std.fmt.allocPrint(self.allocator, "{[base]s}.{[field]s}", .{
            .base = struct_name,
            .field = field_name,
        });
        defer self.allocator.free(candidate);
        return find_local_name(self.locals.locals.items, candidate) orelse error.UnknownGcSyncLocal;
    }

    fn emit_inline_struct_field_get(self: *BodyEmitter, struct_name: []const u8, field_name: []const u8) !void {
        const local_name = try self.struct_field_local(struct_name, field_name);
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = local_name });
    }

    fn emit_inline_struct_field_set(self: *BodyEmitter, struct_name: []const u8, field_name: []const u8) !void {
        const local_name = try self.struct_field_local(struct_name, field_name);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = local_name });
    }

    fn emit_inline_struct_values(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) anyerror!void {
        const shape = self.inline_scalar_struct_shape(expected) orelse return error.UnsupportedGcSyncType;
        if (start_idx + 2 >= end_idx or self.tokens[start_idx].kind != .ident or
            !std.mem.eql(u8, self.tokens[start_idx].lexeme, expected) or !tok_eq(self.tokens[start_idx + 1], "{")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 1, "{", "}", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        for (shape.fields) |field| {
            var field_start: ?usize = null;
            var i = start_idx + 2;
            while (i + 1 < close_idx) : (i += 1) {
                if (self.tokens[i].kind != .ident or
                    (!std.mem.eql(u8, self.tokens[i].lexeme, field.name) and
                        !std.mem.eql(u8, self.tokens[i].lexeme, public_decl_name(field.name))) or
                    !tok_eq(self.tokens[i + 1], "=") or field_start != null) continue;
                field_start = i;
                break;
            }
            const field_idx = field_start orelse return error.UnsupportedGcSyncExpression;
            const value_start = field_idx + 2;
            const value_end = find_arg_end(self.tokens, value_start, close_idx);
            if (value_end <= value_start) return error.UnsupportedGcSyncExpression;
            const actual = try self.emit_expr(value_start, value_end, field.ty);
            try BodyEmitter.ensure_compatible(field.ty, actual);
        }
    }

    fn emit_inline_struct_call_values(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) anyerror!void {
        const shape = self.inline_scalar_struct_shape(expected) orelse return error.UnsupportedGcSyncType;
        const call = self.parse_call(start_idx, end_idx) orelse return error.UnsupportedGcSyncExpression;
        if (self.gc_host_route) |route| {
            if (std.mem.eql(u8, self.tokens[call.name_idx].lexeme, route.host_import.source_alias)) {
                const actual = try self.emit_gc_host_call(route, call, expected);
                try BodyEmitter.ensure_compatible(expected, actual);
                return;
            }
        }
        const func = self.find_func(self.tokens[call.name_idx].lexeme, null) orelse return error.UnsupportedGcSyncCall;
        if (func.is_async or func.contains_await or func.result_struct == null or
            !std.mem.eql(u8, func.result_struct.?, expected) or func.result_items.len != 1 or
            func.result_items[0].abi_len != shape.fields.len or func.results.len != shape.fields.len) return error.UnsupportedGcSyncResult;
        for (shape.fields, 0..) |field, index| {
            try BodyEmitter.ensure_compatible(field.ty, func.results[index]);
        }

        var arg_idx = call.open_idx + 1;
        var param_idx: usize = 0;
        while (arg_idx < call.close_idx) {
            if (param_idx >= func.params.len) return error.GcSyncArityMismatch;
            const arg_end = find_arg_end(self.tokens, arg_idx, call.close_idx);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual = try self.emit_expr(arg_idx, arg_end, func.params[param_idx].ty);
            try BodyEmitter.ensure_compatible(func.params[param_idx].ty, actual);
            param_idx += 1;
            arg_idx = arg_end;
            if (arg_idx < call.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (param_idx != func.params.len) return error.GcSyncArityMismatch;
        try self.append_fmt("    call ${[name]s}\n", .{ .name = func.name });
    }

    fn emit_inline_struct_result_values(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) anyerror!void {
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (try self.emit_set_field_expr(range.start, range.end, expected)) |actual| {
            try ensure_compatible(expected, actual);
            return;
        }
        if (self.parse_call(range.start, range.end) != null) {
            try self.emit_inline_struct_call_values(range.start, range.end, expected);
            return;
        }
        if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            const struct_local = find_struct_local(self.locals.struct_locals.items, self.tokens[range.start].lexeme) orelse return error.UnknownGcSyncLocal;
            if (!std.mem.eql(u8, struct_local.ty, expected)) return error.GcSyncTypeMismatch;
            try self.emit_inline_scalar_record_local(struct_local.name, expected);
            return;
        }
        try self.emit_inline_struct_values(range.start, range.end, expected);
    }

    fn emit_inline_struct_assignment(self: *BodyEmitter, target_name: []const u8, target_ty: []const u8, expr_start: usize, expr_end: usize) anyerror!void {
        try self.emit_inline_struct_result_values(expr_start, expr_end, target_ty);
        try self.emit_inline_scalar_record_local_sets(target_name, target_ty);
    }

    fn has_inline_scalar_struct_result(self: *const BodyEmitter) bool {
        return self.result_struct != null and self.result_items.len == 1 and self.result_items[0].abi_len == self.result_tys.len and self.inline_scalar_struct_shape(self.result_struct.?) != null;
    }

    fn emit_struct_ctor_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        const expected_ty = expected orelse return null;
        if (self.inline_scalar_struct_shape(expected_ty) != null) {
            try self.emit_inline_struct_values(start_idx, end_idx, expected_ty);
            return expected_ty;
        }
        const open_idx = if (start_idx + 1 < end_idx and self.tokens[start_idx].kind == .ident and
            !tok_eq(self.tokens[start_idx], ".") and tok_eq(self.tokens[start_idx + 1], "{"))
        blk: {
            if (!std.mem.eql(u8, self.tokens[start_idx].lexeme, expected_ty)) return null;
            break :blk start_idx + 1;
        } else if (start_idx + 1 < end_idx and self.tokens[start_idx].kind == .ident and
            tok_eq(self.tokens[start_idx + 1], "<"))
        blk: {
            const parsed = (try parse_codegen_type_expr(self.allocator, self.tokens, start_idx, end_idx, &self.locals.owned_names)) orelse return null;
            if (parsed.next_idx >= end_idx or !tok_eq(self.tokens[parsed.next_idx], "{")) return null;
            const concrete_ty = try substitute_generic_type_owned(self.allocator, parsed.ty, self.ctx.type_bindings, &self.locals.owned_names);
            if (!std.mem.eql(u8, concrete_ty, expected_ty)) return null;
            break :blk parsed.next_idx;
        } else if (start_idx + 1 < end_idx and tok_eq(self.tokens[start_idx], ".") and tok_eq(self.tokens[start_idx + 1], "{"))
            start_idx + 1
        else
            return null;
        const layout = find_gc_layout(self.gc_layouts, expected_ty) orelse return null;
        const close_idx = find_matching_in_range(self.tokens, open_idx, "{", "}", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        var values = try self.allocator.alloc(?StructCtorValue, layout.fields.len);
        defer self.allocator.free(values);
        for (values) |*value| value.* = null;

        var field_start = open_idx + 1;
        while (field_start < close_idx) {
            if (tok_eq(self.tokens[field_start], ",")) {
                field_start += 1;
                continue;
            }
            if (self.tokens[field_start].kind != .ident or field_start + 1 >= close_idx or !tok_eq(self.tokens[field_start + 1], "=")) return error.UnsupportedGcSyncExpression;
            const value_start = field_start + 2;
            const value_end = find_arg_end(self.tokens, value_start, close_idx);
            if (value_end <= value_start) return error.UnsupportedGcSyncExpression;
            const field = find_gc_field(layout, self.tokens[field_start].lexeme) orelse return error.UnsupportedGcSyncExpression;
            const field_index: usize = @intCast(field.field_index);
            if (values[field_index] != null) return error.UnsupportedGcSyncExpression;
            values[field_index] = .{ .start_idx = value_start, .end_idx = value_end };
            field_start = value_end;
            if (field_start < close_idx and !tok_eq(self.tokens[field_start], ",")) return error.UnsupportedGcSyncExpression;
        }

        for (layout.fields, 0..) |field, index| {
            const value = values[index] orelse return error.UnsupportedGcSyncExpression;
            _ = try self.emit_expr(value.start_idx, value.end_idx, field.ty);
        }
        try self.append_static(INDENT ++ "struct.new $");
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.out.appendSlice(self.allocator, "\n");
        return expected_ty;
    }

    fn emit_set_field_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 1 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "set")) return null;
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        if (try self.parse_generic_nested_field_path(start_idx + 3, close_idx, true)) |path| {
            defer path.deinit(self.allocator);
            return @as(?[]const u8, try self.emit_generic_nested_set(path, expected));
        }
        const target_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (target_end >= close_idx or !tok_eq(self.tokens[target_end], ",")) return error.UnsupportedGcSyncExpression;
        if (try self.emit_set_tuple_bytes_expr(start_idx + 3, target_end, close_idx, expected)) |tuple_ty| return tuple_ty;
        if (target_end != start_idx + 4 or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const source_token = self.tokens[start_idx + 3];
        const struct_local = find_struct_local(self.locals.struct_locals.items, source_token.lexeme);
        const local_name = find_local_name(self.locals.locals.items, source_token.lexeme) orelse
            if (struct_local) |local| local.name else return error.UnknownGcSyncLocal;
        const struct_ty = find_local_type(self.locals.locals.items, source_token.lexeme) orelse
            if (struct_local) |local| local.ty else return error.UnknownGcSyncLocal;
        if (std.mem.eql(u8, struct_ty, "[u8]") or gc_layout.scalar_array_spec_for_type(struct_ty) != null) {
            return @as(?[]const u8, try self.emit_set_scalar_list_expr(local_name, struct_ty, target_end, close_idx, expected));
        }
        const layout = find_gc_layout(self.gc_layouts, struct_ty) orelse return error.UnsupportedGcSyncType;

        const field_start = target_end + 1;
        const field_end = find_arg_end(self.tokens, field_start, close_idx);
        if (field_end != field_start + 1 or self.tokens[field_start].kind != .ident) return error.UnsupportedGcSyncExpression;
        const field_token = self.tokens[field_start];
        if (field_token.lexeme.len < 2 or field_token.lexeme[0] != '.') return error.UnsupportedGcSyncExpression;
        if (field_end >= close_idx or !tok_eq(self.tokens[field_end], ",")) return error.UnsupportedGcSyncExpression;
        const target_field_name = field_token.lexeme[1..];
        const target_field = find_gc_field(layout, target_field_name) orelse return error.UnsupportedGcSyncExpression;
        const scalar_field = target_field.rep == .inline_value and type_name.is_core_wasm_scalar(target_field.ty);
        const managed_byte_field = target_field.rep == .gc_managed and std.mem.eql(u8, target_field.ty, "[u8]");
        const managed_scalar_array_field = target_field.rep == .gc_managed and gc_layout.scalar_array_spec_for_type(target_field.ty) != null;
        const managed_text_field = target_field.rep == .gc_managed and std.mem.eql(u8, target_field.ty, "text");
        const managed_struct_field = target_field.rep == .gc_managed and find_gc_layout(self.gc_layouts, target_field.ty) != null;
        const managed_struct_list_field = target_field.rep == .gc_managed and gc_adapter.is_managed_list_type(target_field.ty, self.gc_structs);
        if (!scalar_field and !managed_byte_field and !managed_scalar_array_field and !managed_text_field and !managed_struct_field and !managed_struct_list_field) return error.UnsupportedGcSyncType;

        const value_start = field_end + 1;
        if (value_start >= close_idx) return error.UnsupportedGcSyncExpression;
        const value_end = find_arg_end(self.tokens, value_start, close_idx);
        if (value_end != close_idx) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, struct_ty);

        if (self.inline_scalar_struct_shape(struct_ty) != null) {
            if (target_field.rep != .inline_value or gc_scalar_slot_wasm_type(self.tokens, target_field.ty, self.ctx.value_enums) == null) {
                return error.UnsupportedGcSyncType;
            }
            try self.append_static("    ;; gc-value-replacement\n");
            try self.emit_inline_scalar_struct_replacement(local_name, struct_ty, target_field_name, value_start, value_end);
            return struct_ty;
        }

        const direct_managed_call = if (target_field.rep == .gc_managed)
            self.is_direct_managed_call_producer(value_start, value_end, target_field.ty)
        else
            false;
        if (managed_byte_field) {
            if (try self.emit_nested_byte_field_expr(
                value_start,
                value_end,
                expected,
                source_token.lexeme,
                local_name,
                struct_ty,
                layout,
                target_field_name,
            )) |nested_ty| return nested_ty;
        }
        if (managed_byte_field and !self.is_direct_local_of_type(value_start, value_end, "[u8]") and
            !self.is_direct_field_get_of_type(value_start, value_end, "[u8]") and !direct_managed_call)
        {
            return error.UnsupportedGcSyncProducer;
        }
        if (managed_scalar_array_field and !self.is_direct_local_of_type(value_start, value_end, target_field.ty) and
            !self.is_direct_field_get_of_type(value_start, value_end, target_field.ty) and !direct_managed_call)
        {
            return error.UnsupportedGcSyncProducer;
        }
        if (managed_text_field and !self.is_direct_local_of_type(value_start, value_end, "text") and
            !(value_start + 1 == value_end and self.tokens[value_start].kind == .string) and
            !self.is_direct_field_get_of_type(value_start, value_end, "text") and !direct_managed_call)
        {
            return error.UnsupportedGcSyncProducer;
        }
        if (managed_struct_field and !self.is_direct_local_of_type(value_start, value_end, target_field.ty) and
            !self.is_direct_field_get_of_type(value_start, value_end, target_field.ty) and !direct_managed_call)
        {
            return error.UnsupportedGcSyncProducer;
        }
        if (managed_struct_list_field and !self.is_direct_local_of_type(value_start, value_end, target_field.ty) and
            !self.is_direct_field_get_of_type(value_start, value_end, target_field.ty) and !direct_managed_call)
        {
            return error.UnsupportedGcSyncProducer;
        }

        // Published values remain immutable: rebuild the aggregate and reuse
        // unchanged child references instead of mutating the source object.
        for (layout.fields) |field| {
            if (std.mem.eql(u8, public_decl_name(field.name), target_field_name)) {
                _ = try self.emit_expr(value_start, value_end, field.ty);
                continue;
            }
            try generated_text.append_fmt_block(self.allocator, self.out, 4,
                \\    local.get ${[name]s}
                \\    ref.as_non_null
                \\    struct.get $
            , .{ .name = local_name });
            try append_lowered_wat_name(self.allocator, self.out, layout.name);
            try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
        }
        try self.append_static(INDENT ++ "struct.new $");
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.out.appendSlice(self.allocator, "\n");
        return struct_ty;
    }

    fn emit_nested_byte_field_expr(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        expected: ?[]const u8,
        source_name: []const u8,
        local_name: []const u8,
        struct_ty: []const u8,
        layout: gc_layout.GcStructLayout,
        field_name: []const u8,
    ) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "set") or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const inner_close = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (inner_close + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const inner_target_end = find_arg_end(self.tokens, start_idx + 3, inner_close);
        if (inner_target_end >= inner_close or !tok_eq(self.tokens[inner_target_end], ",")) return error.UnsupportedGcSyncProducer;
        if (!self.is_exact_get_field_local(start_idx + 3, inner_target_end, source_name, field_name)) return error.UnsupportedGcSyncProducer;

        const index_start = inner_target_end + 1;
        if (index_start >= inner_close) return error.UnsupportedGcSyncExpression;
        const index_end = find_arg_end(self.tokens, index_start, inner_close);
        if (index_end >= inner_close or !tok_eq(self.tokens[index_end], ",")) return error.UnsupportedGcSyncExpression;
        const value_start = index_end + 1;
        if (value_start >= inner_close) return error.UnsupportedGcSyncExpression;
        const value_end = find_arg_end(self.tokens, value_start, inner_close);
        if (value_end != inner_close) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, struct_ty);

        const next_name = try self.list_next_name("[u8]");
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[name]s}
            \\    ref.as_non_null
            \\    struct.get $
        , .{ .name = local_name });
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.append_fmt(" ${[field]s}\n", .{ .field = field_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    ref.as_non_null
            \\    array.len
            \\    local.set ${[length]s}
        , .{ .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    i32.eqz
            \\    if unreachable end
        , .{ .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    array.new_default $do_u8
            \\    local.set ${[next]s}
        , .{ .length = self.gc_list_temps.length_name, .next = next_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[next]s}
            \\    i32.const 0
            \\    local.get ${[local]s}
            \\    ref.as_non_null
            \\    struct.get $
        , .{ .next = next_name, .local = local_name });
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.append_fmt(" ${[field]s}\n", .{ .field = field_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[length]s}
            \\    array.copy $do_u8 $do_u8
        , .{ .length = self.gc_list_temps.length_name });
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
        _ = try self.emit_expr(index_start, index_end, "usize");
        _ = try self.emit_expr(value_start, value_end, "u8");
        try self.append_static("    array.set $do_u8\n");

        // Keep the old outer object and its other fields untouched.
        for (layout.fields) |field| {
            if (std.mem.eql(u8, public_decl_name(field.name), field_name)) {
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
                continue;
            }
            try generated_text.append_fmt_block(self.allocator, self.out, 4,
                \\    local.get ${[name]s}
                \\    ref.as_non_null
                \\    struct.get $
            , .{ .name = local_name });
            try append_lowered_wat_name(self.allocator, self.out, layout.name);
            try self.append_fmt(" ${[name]s}\n", .{ .name = public_decl_name(field.name) });
        }
        try self.append_static(INDENT ++ "struct.new $");
        try append_lowered_wat_name(self.allocator, self.out, layout.name);
        try self.out.appendSlice(self.allocator, "\n");
        return struct_ty;
    }

    fn is_exact_get_field_local(
        self: *const BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        local_name: []const u8,
        field_name: []const u8,
    ) bool {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "get") or !tok_eq(self.tokens[start_idx + 2], "(")) return false;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return false;
        if (close_idx + 1 != end_idx) return false;
        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or receiver_end != start_idx + 4) return false;
        if (self.tokens[start_idx + 3].kind != .ident or !std.mem.eql(u8, self.tokens[start_idx + 3].lexeme, local_name)) return false;
        const field_idx = receiver_end + 1;
        if (field_idx + 1 != close_idx or self.tokens[field_idx].kind != .ident) return false;
        const field_token = self.tokens[field_idx];
        return field_token.lexeme.len == field_name.len + 1 and field_token.lexeme[0] == '.' and
            std.mem.eql(u8, field_token.lexeme[1..], field_name);
    }

    fn emit_set_tuple_bytes_expr(self: *BodyEmitter, receiver_start: usize, receiver_end: usize, close_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        const tuple_name = try self.tuple_bytes_receiver_local(receiver_start, receiver_end) orelse return null;
        const index_start = receiver_end + 1;
        if (index_start >= close_idx) return error.UnsupportedGcSyncExpression;
        const index_end = find_arg_end(self.tokens, index_start, close_idx);
        if (index_end >= close_idx or !tok_eq(self.tokens[index_end], ",")) return error.UnsupportedGcSyncExpression;
        const value_start = index_end + 1;
        if (value_start >= close_idx) return error.UnsupportedGcSyncExpression;
        const value_end = find_arg_end(self.tokens, value_start, close_idx);
        if (value_end != close_idx) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, "[u8]");

        try self.emit_tuple_bytes_get(tuple_name);
        const next_name = try self.list_next_name("[u8]");
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    ref.as_non_null
            \\    array.len
            \\    local.set ${[length]s}
        , .{ .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    i32.eqz
            \\    if unreachable end
        , .{ .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    array.new_default $do_u8
            \\    local.set ${[next]s}
        , .{ .length = self.gc_list_temps.length_name, .next = next_name });
        try self.append_fmt_block(4,
            \\local.get ${[name]s}
            \\i32.const 0
            \\
        , .{ .name = next_name });
        try self.emit_tuple_bytes_get(tuple_name);
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[length]s}
            \\    array.copy $do_u8 $do_u8
        , .{ .length = self.gc_list_temps.length_name });
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
        _ = try self.emit_expr(index_start, index_end, "usize");
        _ = try self.emit_expr(value_start, value_end, "u8");
        try self.append_fmt_block(4,
            \\array.set $do_u8
            \\local.get ${[name]s}
            \\
        , .{ .name = next_name });
        return "[u8]";
    }

    fn is_direct_local_of_type(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) bool {
        if (start_idx + 1 != end_idx or self.tokens[start_idx].kind != .ident) return false;
        const local_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx].lexeme) orelse return false;
        return std.mem.eql(u8, local_ty, expected);
    }

    fn is_supported_multi_result_type(self: *const BodyEmitter, ty: []const u8) bool {
        return is_bounded_multi_result_type(ty) or find_gc_layout(self.gc_layouts, ty) != null;
    }

    fn is_direct_field_get_of_type(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) bool {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "get") or !tok_eq(self.tokens[start_idx + 2], "(")) return false;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return false;
        if (close_idx + 1 != end_idx) return false;
        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end != start_idx + 4 or receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or
            self.tokens[start_idx + 3].kind != .ident) return false;
        const receiver_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx + 3].lexeme) orelse return false;
        const layout = find_gc_layout(self.gc_layouts, receiver_ty) orelse return false;
        const field_idx = receiver_end + 1;
        if (field_idx + 1 != close_idx or self.tokens[field_idx].kind != .ident) return false;
        const field_token = self.tokens[field_idx];
        if (field_token.lexeme.len < 2 or field_token.lexeme[0] != '.') return false;
        const field = find_gc_field(layout, field_token.lexeme[1..]) orelse return false;
        return std.mem.eql(u8, field.ty, expected);
    }

    fn is_direct_managed_call_producer(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: []const u8) bool {
        if (!std.mem.eql(u8, expected, "[u8]") and !std.mem.eql(u8, expected, "text")) return false;
        const range = trim_parens(self.tokens, start_idx, end_idx);
        const shape = self.parse_call(range.start, range.end) orelse return false;
        const func = self.find_func(self.tokens[shape.name_idx].lexeme, expected) orelse return false;
        if (func.is_async or func.contains_await or func.results.len != 1 or
            !std.mem.eql(u8, func.results[0], expected)) return false;

        // Keep this admission to one direct call. Its arguments may be
        // literals, locals, or field reads, but not another call chain.
        var arg_idx = shape.open_idx + 1;
        while (arg_idx < shape.close_idx) {
            const arg_end = find_arg_end(self.tokens, arg_idx, shape.close_idx);
            if (arg_end <= arg_idx) return false;
            const arg_range = trim_parens(self.tokens, arg_idx, arg_end);
            if (self.parse_call(arg_range.start, arg_range.end) != null) return false;
            arg_idx = arg_end;
            if (arg_idx < shape.close_idx and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        return true;
    }

    fn emit_set_byte_list_expr(
        self: *BodyEmitter,
        source_name: []const u8,
        target_end: usize,
        close_idx: usize,
        expected: ?[]const u8,
    ) anyerror![]const u8 {
        return self.emit_set_scalar_list_expr(source_name, "[u8]", target_end, close_idx, expected);
    }

    fn emit_set_scalar_list_expr(
        self: *BodyEmitter,
        source_name: []const u8,
        list_ty: []const u8,
        target_end: usize,
        close_idx: usize,
        expected: ?[]const u8,
    ) anyerror![]const u8 {
        const index_start = target_end + 1;
        if (index_start >= close_idx) return error.UnsupportedGcSyncExpression;
        const index_end = find_arg_end(self.tokens, index_start, close_idx);
        if (index_end >= close_idx or !tok_eq(self.tokens[index_end], ",")) return error.UnsupportedGcSyncExpression;
        const value_start = index_end + 1;
        if (value_start >= close_idx) return error.UnsupportedGcSyncExpression;
        const value_end = find_arg_end(self.tokens, value_start, close_idx);
        if (value_end != close_idx) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, list_ty);
        const elem_ty = type_name.storage_elem_type_from_name(list_ty) orelse return error.UnsupportedGcSyncType;
        const is_index_selector = index_start + 1 < index_end and tok_eq(self.tokens[index_start], ".") and
            tok_eq(self.tokens[index_start + 1], "{");
        var selector_close: usize = 0;
        if (is_index_selector) {
            selector_close = find_matching_in_range(self.tokens, index_start + 1, "{", "}", index_end) catch
                return error.UnsupportedGcSyncExpression;
            if (selector_close + 1 != index_end) return error.UnsupportedGcSyncExpression;
            var selector_idx = index_start + 2;
            var selector_count: usize = 0;
            while (selector_idx < selector_close) {
                if (self.tokens[selector_idx].kind != .number) return error.UnsupportedGcSyncExpression;
                _ = std.fmt.parseInt(usize, self.tokens[selector_idx].lexeme, 10) catch return error.UnsupportedGcSyncExpression;
                selector_count += 1;
                selector_idx += 1;
                if (selector_idx == selector_close) break;
                if (!tok_eq(self.tokens[selector_idx], ",")) return error.UnsupportedGcSyncExpression;
                selector_idx += 1;
            }
            if (selector_count == 0) return error.UnsupportedGcSyncExpression;
        }
        const array_name = try self.list_array_name(list_ty);
        const next_name = try self.list_next_name(list_ty);

        // A published list is immutable. Make a private backing copy before
        // the only in-place array.set in this lowering path.
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[source]s}
            \\    ref.as_non_null
            \\    array.len
            \\    local.set ${[length]s}
        , .{ .source = source_name, .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    i32.eqz
            \\    if unreachable end
        , .{ .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    array.new_default {[array]s}
            \\    local.set ${[next]s}
        , .{
            .length = self.gc_list_temps.length_name,
            .array = array_name,
            .next = next_name,
        });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[next]s}
            \\    i32.const 0
            \\    local.get ${[source]s}
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[length]s}
            \\    array.copy {[array]s} {[array]s}
        , .{
            .next = next_name,
            .source = source_name,
            .length = self.gc_list_temps.length_name,
            .array = array_name,
        });
        if (is_index_selector) {
            var selector_idx = index_start + 2;
            while (selector_idx < selector_close) {
                _ = try self.emit_expr(selector_idx, selector_idx + 1, "usize");
                try self.append_fmt("    local.get ${[name]s}\n    i32.ge_u\n    if unreachable end\n", .{
                    .name = self.gc_list_temps.length_name,
                });
                selector_idx += 1;
                if (selector_idx < selector_close and tok_eq(self.tokens[selector_idx], ",")) selector_idx += 1;
            }
        }
        const update_value_name: ?[]const u8 = if (is_index_selector) blk: {
            const actual_ty = try self.emit_expr(value_start, value_end, elem_ty);
            if (!std.mem.eql(u8, actual_ty, elem_ty)) return error.UnsupportedGcSyncType;
            const value_name = try self.list_update_value_name(list_ty);
            try self.append_fmt("    local.set ${[name]s}\n", .{ .name = value_name });
            break :blk value_name;
        } else null;
        if (update_value_name) |value_name| {
            var selector_idx = index_start + 2;
            while (selector_idx < selector_close) {
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
                _ = try self.emit_expr(selector_idx, selector_idx + 1, "usize");
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = value_name });
                try self.append_fmt("    array.set {[array]s}\n", .{ .array = array_name });
                selector_idx += 1;
                if (selector_idx < selector_close and tok_eq(self.tokens[selector_idx], ",")) selector_idx += 1;
            }
        } else {
            try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
            _ = try self.emit_expr(index_start, index_end, "usize");
            const value_ty = try self.emit_expr(value_start, value_end, elem_ty);
            if (!std.mem.eql(u8, value_ty, elem_ty)) return error.UnsupportedGcSyncType;
            try self.append_fmt("    array.set {[array]s}\n", .{ .array = array_name });
        }
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = next_name });
        return list_ty;
    }

    fn emit_put_scalar_list_expr(
        self: *BodyEmitter,
        start_idx: usize,
        end_idx: usize,
        expected: ?[]const u8,
    ) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "put")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (receiver_end != start_idx + 4 or receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const receiver_name = find_local_name(self.locals.locals.items, self.tokens[start_idx + 3].lexeme) orelse return error.UnknownGcSyncLocal;
        const receiver_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx + 3].lexeme) orelse return error.UnknownGcSyncLocal;
        const elem_ty = type_name.storage_elem_type_from_name(receiver_ty) orelse return error.UnsupportedGcSyncType;
        const is_scalar_list = std.mem.eql(u8, receiver_ty, "[u8]") or gc_layout.scalar_array_spec_for_type(receiver_ty) != null;
        const is_managed_list = gc_adapter.is_managed_list_type(receiver_ty, self.gc_structs);
        if (!is_scalar_list and !is_managed_list) return error.UnsupportedGcSyncType;

        const value_start = receiver_end + 1;
        if (value_start >= close_idx) return error.UnsupportedGcSyncExpression;
        if (tok_eq(self.tokens[value_start], "...")) {
            if (!std.mem.eql(u8, receiver_ty, "[i32]")) return error.UnsupportedGcSyncExpression;
            const rest_start = value_start + 1;
            const rest_end = find_arg_end(self.tokens, rest_start, close_idx);
            if (rest_end != close_idx or rest_end != rest_start + 1 or self.tokens[rest_start].kind != .ident) {
                return error.UnsupportedGcSyncExpression;
            }
            const rest_ty = find_local_type(self.locals.locals.items, self.tokens[rest_start].lexeme) orelse return error.UnknownGcSyncLocal;
            if (!std.mem.eql(u8, rest_ty, receiver_ty)) return error.GcSyncTypeMismatch;
            try ensure_compatible(expected, receiver_ty);
            return try self.emit_put_spread_i32_list(receiver_name, self.tokens[rest_start].lexeme);
        }
        const value_end = find_arg_end(self.tokens, value_start, close_idx);
        if (value_end != close_idx) {
            const is_byte_list = std.mem.eql(u8, receiver_ty, "[u8]");
            const is_scalar_value_list = gc_layout.scalar_array_spec_for_type(receiver_ty) != null;
            if (!is_byte_list and !is_scalar_value_list) return error.UnsupportedGcSyncExpression;
            var value_count: usize = 0;
            var value_cursor = value_start;
            while (value_cursor < close_idx) {
                const current_end = find_arg_end(self.tokens, value_cursor, close_idx);
                if (current_end <= value_cursor) return error.UnsupportedGcSyncExpression;
                try self.ensure_exact_put_value(value_cursor, current_end, elem_ty);
                value_count += 1;
                if (current_end == close_idx) break;
                if (!tok_eq(self.tokens[current_end], ",")) return error.UnsupportedGcSyncExpression;
                value_cursor = current_end + 1;
                if (value_cursor >= close_idx) return error.UnsupportedGcSyncExpression;
            }
            if (value_count < 2) return error.UnsupportedGcSyncExpression;
            try ensure_compatible(expected, receiver_ty);
            return try self.emit_put_variadic_scalar_list(receiver_name, receiver_ty, elem_ty, value_start, close_idx, value_count);
        }
        if (value_end == value_start + 2 and tok_eq(self.tokens[value_start], "-") and self.tokens[value_start + 1].kind == .number) return error.GcSyncTypeMismatch;
        try ensure_compatible(expected, receiver_ty);
        try self.ensure_exact_put_value(value_start, value_end, elem_ty);
        const array_name = try self.list_array_name(receiver_ty);
        const next_name = try self.list_next_name(receiver_ty);

        // GC list updates allocate a result backing, preserving the source value.
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    array.len
            \\    local.set ${[length]s}
        , .{ .receiver = receiver_name, .length = self.gc_list_temps.length_name });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[length]s}
            \\    i32.const 1
            \\    i32.add
            \\    array.new_default {[array]s}
            \\    local.set ${[next]s}
        , .{
            .length = self.gc_list_temps.length_name,
            .array = array_name,
            .next = next_name,
        });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[next]s}
            \\    i32.const 0
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[length]s}
            \\    array.copy {[array]s} {[array]s}
        , .{
            .next = next_name,
            .receiver = receiver_name,
            .length = self.gc_list_temps.length_name,
            .array = array_name,
        });
        try generated_text.append_fmt_block(self.allocator, self.out, 4,
            \\    local.get ${[next]s}
            \\    local.get ${[length]s}
        , .{ .next = next_name, .length = self.gc_list_temps.length_name });
        _ = try self.emit_expr(value_start, value_end, elem_ty);
        try self.append_fmt_block(4,
            \\array.set {[array]s}
            \\local.get ${[next]s}
            \\
        , .{
            .array = array_name,
            .next = next_name,
        });
        return receiver_ty;
    }

    fn emit_put_variadic_scalar_list(
        self: *BodyEmitter,
        receiver_name: []const u8,
        list_ty: []const u8,
        elem_ty: []const u8,
        values_start: usize,
        values_end: usize,
        value_count: usize,
    ) ![]const u8 {
        const array_name = try self.list_array_name(list_ty);
        const next_name = try self.list_next_name(list_ty);

        try self.append_fmt_block(4,
            \\local.get ${[receiver]s}
            \\ref.as_non_null
            \\array.len
            \\local.set ${[length]s}
            \\local.get ${[length]s}
            \\i32.const {[count]d}
            \\i32.add
            \\array.new_default {[array]s}
            \\local.set ${[next]s}
        , .{
            .receiver = receiver_name,
            .length = self.gc_list_temps.length_name,
            .count = value_count,
            .array = array_name,
            .next = next_name,
        });
        try self.append_static("\n");
        try self.append_fmt_block(4,
            \\local.get ${[next]s}
            \\i32.const 0
            \\local.get ${[receiver]s}
            \\ref.as_non_null
            \\i32.const 0
            \\local.get ${[length]s}
            \\array.copy {[array]s} {[array]s}
        , .{
            .next = next_name,
            .receiver = receiver_name,
            .length = self.gc_list_temps.length_name,
            .array = array_name,
        });
        try self.append_static("\n");

        var value_cursor = values_start;
        var value_index: usize = 0;
        while (value_cursor < values_end) : (value_index += 1) {
            const current_end = find_arg_end(self.tokens, value_cursor, values_end);
            if (current_end <= value_cursor) return error.UnsupportedGcSyncExpression;
            try self.append_fmt_block(4,
                \\local.get ${[next]s}
                \\local.get ${[length]s}
                \\i32.const {[index]d}
                \\i32.add
            , .{
                .next = next_name,
                .length = self.gc_list_temps.length_name,
                .index = value_index,
            });
            try self.append_static("\n");
            _ = try self.emit_expr(value_cursor, current_end, elem_ty);
            try self.append_fmt("    array.set {[array]s}\n", .{ .array = array_name });
            if (current_end == values_end) break;
            if (!tok_eq(self.tokens[current_end], ",")) return error.UnsupportedGcSyncExpression;
            value_cursor = current_end + 1;
        }
        try self.append_fmt("    local.get ${[next]s}\n", .{ .next = next_name });
        return list_ty;
    }

    fn emit_put_spread_i32_list(self: *BodyEmitter, receiver_name: []const u8, rest_name: []const u8) ![]const u8 {
        const array_name = try self.list_array_name("[i32]");
        const next_name = try self.list_next_name("[i32]");

        try self.append_fmt_block(4,
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    array.len
            \\    local.get ${[rest]s}
            \\    ref.as_non_null
            \\    array.len
            \\    i32.add
            \\    array.new_default {[array]s}
            \\    local.set ${[next]s}
        , .{
            .receiver = receiver_name,
            .rest = rest_name,
            .array = array_name,
            .next = next_name,
        });
        try self.append_static("\n");
        try self.append_fmt_block(4,
            \\    ;; gc-storage-put-spread-i32
            \\    local.get ${[next]s}
            \\    i32.const 0
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    array.len
            \\    array.copy {[array]s} {[array]s}
            \\    local.get ${[next]s}
            \\    local.get ${[receiver]s}
            \\    ref.as_non_null
            \\    array.len
            \\    local.get ${[rest]s}
            \\    ref.as_non_null
            \\    i32.const 0
            \\    local.get ${[rest]s}
            \\    ref.as_non_null
            \\    array.len
            \\    array.copy {[array]s} {[array]s}
            \\    local.get ${[next]s}
        , .{
            .next = next_name,
            .receiver = receiver_name,
            .rest = rest_name,
            .array = array_name,
        });
        try self.append_static("\n");
        return "[i32]";
    }

    fn emit_field_reflection_body(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!bool {
        var i = start_idx;
        while (i < end_idx) {
            const stmt_end = find_stmt_end(self.tokens, i, end_idx);
            if (stmt_end <= i) return error.UnsupportedGcSyncStatement;
            if (tok_eq(self.tokens[i], "if")) {
                const parts = codegen_collect_reflection.field_reflection_if_parts(self.tokens, i, stmt_end) orelse return error.UnsupportedGcSyncExpression;
                const condition = codegen_collect_reflection.field_static_bool_expr(self.tokens, parts.cond_start, parts.cond_end, self.locals, self.ctx) orelse return error.UnsupportedGcSyncExpression;
                if (condition) {
                    if (try self.emit_body(parts.then_start, parts.then_end, result_ty, deferred, true)) return true;
                } else if (parts.else_if_start) |nested_if| {
                    if (try self.emit_field_reflection_body(nested_if, stmt_end, result_ty, deferred)) return true;
                } else if (parts.else_start) |else_start| {
                    if (try self.emit_field_reflection_body(else_start, parts.else_end, result_ty, deferred)) return true;
                }
            } else if (try self.emit_body(i, stmt_end, result_ty, deferred, true)) {
                return true;
            }
            i = stmt_end;
        }
        return false;
    }

    fn emit_field_reflection_loop(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!void {
        const header = codegen_body.field_reflection_loop_header(self.tokens, start_idx, end_idx, self.ctx, self.locals) orelse return error.UnsupportedGcSyncExpression;
        try self.append_fmt("    ;; field-reflect-gc type={[type_name]s}\n", .{ .type_name = header.decl.name });
        var visible_index: usize = 0;
        for (header.decl.fields, 0..) |field, decl_index| {
            if (!codegen_collect_reflection.field_visible_from_tokens(field, header.decl, self.tokens)) continue;
            const prefix = try codegen_context.field_reflection_local_name_prefix(self.allocator, header, visible_index);
            defer self.allocator.free(prefix);
            var field_locals = try codegen_context.borrowed_field_meta_local_set(self.allocator, self.locals, .{
                .name = header.field_name,
                .struct_name = header.decl.name,
                .decl_index = decl_index,
                .visible_index = visible_index,
            }, prefix);
            defer field_locals.deinit(self.allocator);
            field_locals.local_name_prefix = prefix;
            const saw_return = blk: {
                const saved_locals = self.locals;
                defer self.locals = saved_locals;
                self.locals = &field_locals;
                break :blk try self.emit_field_reflection_body(header.open_brace + 1, header.close_brace, result_ty, deferred);
            };
            if (saw_return) break;
            visible_index += 1;
        }
    }

    fn emit_scalar_arithmetic_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "add") and
                !tok_eq(self.tokens[start_idx + 1], "sub") and
                !tok_eq(self.tokens[start_idx + 1], "mul") and
                !tok_eq(self.tokens[start_idx + 1], "div") and
                !tok_eq(self.tokens[start_idx + 1], "rem"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const first_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.UnsupportedGcSyncExpression;
        const left_ty = try self.emit_expr(start_idx + 3, first_end, expected);
        if (!type_name.is_core_wasm_scalar(left_ty) or std.mem.eql(u8, left_ty, "bool")) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, left_ty);
        const wasm_ty = payload_wat.wasm_type(left_ty);
        const op = if (tok_eq(self.tokens[start_idx + 1], "add"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.add" else if (std.mem.eql(u8, wasm_ty, "f32")) "f32.add" else if (std.mem.eql(u8, wasm_ty, "f64")) "f64.add" else "i32.add"
        else if (tok_eq(self.tokens[start_idx + 1], "sub"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.sub" else if (std.mem.eql(u8, wasm_ty, "f32")) "f32.sub" else if (std.mem.eql(u8, wasm_ty, "f64")) "f64.sub" else "i32.sub"
        else if (tok_eq(self.tokens[start_idx + 1], "mul"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.mul" else if (std.mem.eql(u8, wasm_ty, "f32")) "f32.mul" else if (std.mem.eql(u8, wasm_ty, "f64")) "f64.mul" else "i32.mul"
        else if (tok_eq(self.tokens[start_idx + 1], "div"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.div" else if (std.mem.eql(u8, wasm_ty, "f64")) "f64.div" else if (std.mem.eql(u8, wasm_ty, "i64")) (if (is_unsigned_scalar(left_ty)) "i64.div_u" else "i64.div_s") else (if (is_unsigned_scalar(left_ty)) "i32.div_u" else "i32.div_s")
        else if (std.mem.eql(u8, wasm_ty, "i64")) (if (is_unsigned_scalar(left_ty)) "i64.rem_u" else "i64.rem_s") else (if (is_unsigned_scalar(left_ty)) "i32.rem_u" else "i32.rem_s");
        var arg_start = first_end + 1;
        var arg_count: usize = 1;
        while (arg_start < close_idx) {
            const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
            if (arg_end <= arg_start) return error.GcSyncArityMismatch;
            const right_ty = try self.emit_expr(arg_start, arg_end, left_ty);
            try ensure_compatible(left_ty, right_ty);
            try self.append_fmt("    {[op]s}\n", .{ .op = op });
            arg_count += 1;
            arg_start = arg_end;
            if (arg_start < close_idx and tok_eq(self.tokens[arg_start], ",")) arg_start += 1 else if (arg_start != close_idx) return error.GcSyncArityMismatch;
        }
        if (arg_count < 2) return error.GcSyncArityMismatch;
        return left_ty;
    }

    fn emit_scalar_bitwise_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "and") and !tok_eq(self.tokens[start_idx + 1], "or") and
                !tok_eq(self.tokens[start_idx + 1], "xor") and !tok_eq(self.tokens[start_idx + 1], "shl") and
                !tok_eq(self.tokens[start_idx + 1], "shr") and !tok_eq(self.tokens[start_idx + 1], "rotl") and
                !tok_eq(self.tokens[start_idx + 1], "rotr"))) return null;
        // `@and` is also the boolean short-circuit core form. Leave it for
        // the boolean emitter when the expected result is bool.
        if ((tok_eq(self.tokens[start_idx + 1], "and") or tok_eq(self.tokens[start_idx + 1], "or")) and
            expected != null and std.mem.eql(u8, expected.?, "bool")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const first_start = start_idx + 3;
        const first_end = find_arg_end(self.tokens, first_start, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.GcSyncArityMismatch;
        const first_ty = try self.emit_expr(first_start, first_end, expected);
        if (!type_name.is_core_integer_scalar(first_ty)) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, first_ty);

        const name = self.tokens[start_idx + 1].lexeme;
        const is_shift = std.mem.eql(u8, name, "shl") or std.mem.eql(u8, name, "shr") or
            std.mem.eql(u8, name, "rotl") or std.mem.eql(u8, name, "rotr");
        const second_start = first_end + 1;
        const second_end = find_arg_end(self.tokens, second_start, close_idx);
        if (second_end != close_idx) return error.GcSyncArityMismatch;
        const wasm_ty = payload_wat.wasm_type(first_ty);
        const second_ty = try self.emit_expr(second_start, second_end, if (is_shift) "usize" else first_ty);
        if (is_shift) {
            if (!std.mem.eql(u8, second_ty, "usize")) return error.GcSyncTypeMismatch;
            if (std.mem.eql(u8, wasm_ty, "i64")) {
                try self.append_static("    i64.extend_i32_u\n");
            }
        } else {
            try ensure_compatible(first_ty, second_ty);
        }

        const op = if (std.mem.eql(u8, name, "and"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.and" else "i32.and"
        else if (std.mem.eql(u8, name, "or"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.or" else "i32.or"
        else if (std.mem.eql(u8, name, "xor"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.xor" else "i32.xor"
        else if (std.mem.eql(u8, name, "shl"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.shl" else "i32.shl"
        else if (std.mem.eql(u8, name, "shr"))
            if (std.mem.eql(u8, wasm_ty, "i64")) (if (is_unsigned_scalar(first_ty)) "i64.shr_u" else "i64.shr_s") else (if (is_unsigned_scalar(first_ty)) "i32.shr_u" else "i32.shr_s")
        else if (std.mem.eql(u8, name, "rotl"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.rotl" else "i32.rotl"
        else if (std.mem.eql(u8, wasm_ty, "i64")) "i64.rotr" else "i32.rotr";
        try self.append_fmt("    {[op]s}\n", .{ .op = op });
        return first_ty;
    }

    fn emit_count_bits_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "clz") and !tok_eq(self.tokens[start_idx + 1], "ctz") and
                !tok_eq(self.tokens[start_idx + 1], "popcnt"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const arg_start = start_idx + 3;
        const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
        if (arg_end != close_idx) return error.GcSyncArityMismatch;
        const arg_ty = try self.emit_expr(arg_start, arg_end, expected);
        if (!type_name.is_core_integer_scalar(arg_ty)) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, arg_ty);
        const wasm_ty = payload_wat.wasm_type(arg_ty);
        const op = if (tok_eq(self.tokens[start_idx + 1], "clz"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.clz" else "i32.clz"
        else if (tok_eq(self.tokens[start_idx + 1], "ctz"))
            if (std.mem.eql(u8, wasm_ty, "i64")) "i64.ctz" else "i32.ctz"
        else if (std.mem.eql(u8, wasm_ty, "i64")) "i64.popcnt" else "i32.popcnt";
        try self.append_fmt("    {[op]s}\n", .{ .op = op });
        return arg_ty;
    }

    fn emit_numeric_select_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "abs") and !tok_eq(self.tokens[start_idx + 1], "min") and
                !tok_eq(self.tokens[start_idx + 1], "max"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const name = self.tokens[start_idx + 1].lexeme;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const first_start = start_idx + 3;
        const first_end = find_arg_end(self.tokens, first_start, close_idx);
        if (first_end > close_idx or (first_end == close_idx and !std.mem.eql(u8, name, "abs"))) return error.GcSyncArityMismatch;
        const abs_expected = if (std.mem.eql(u8, name, "abs") and expected != null and type_name.is_core_float_scalar(expected.?)) expected else null;
        const first_ty = try self.emit_expr(first_start, first_end, if (std.mem.eql(u8, name, "abs")) abs_expected else expected);
        if (!type_name.is_core_wasm_scalar(first_ty) or std.mem.eql(u8, first_ty, "bool")) return error.UnsupportedGcSyncType;
        const wasm_ty = payload_wat.wasm_type(first_ty);

        if (std.mem.eql(u8, name, "abs")) {
            if (first_end != close_idx) return error.GcSyncArityMismatch;
            const result_ty = if (std.mem.eql(u8, first_ty, "i8")) "u8" else if (std.mem.eql(u8, first_ty, "i16")) "u16" else if (std.mem.eql(u8, first_ty, "i32")) "u32" else if (std.mem.eql(u8, first_ty, "i64")) "u64" else if (std.mem.eql(u8, first_ty, "isize")) "usize" else first_ty;
            try ensure_compatible(expected, result_ty);
            if (std.mem.eql(u8, wasm_ty, "f32") or std.mem.eql(u8, wasm_ty, "f64")) {
                try self.append_fmt("    {[op]s}\n", .{ .op = if (std.mem.eql(u8, wasm_ty, "f32")) "f32.abs" else "f64.abs" });
                return result_ty;
            }
            if (is_unsigned_scalar(first_ty)) return error.NoMatchingCall;
            const tmp = if (std.mem.eql(u8, wasm_ty, "i64")) "__gc_numeric_i64_abs" else "__gc_numeric_i32_abs";
            try self.append_fmt("    local.set ${[tmp]s}\n    {[wasm]s}.const 0\n    local.get ${[tmp]s}\n    {[wasm]s}.sub\n    local.get ${[tmp]s}\n    local.get ${[tmp]s}\n    {[wasm]s}.const 0\n", .{ .wasm = wasm_ty, .tmp = tmp });
            const cmp = if (std.mem.eql(u8, wasm_ty, "i64")) "i64.lt_s" else "i32.lt_s";
            try self.append_fmt("    {[cmp]s}\n    select\n", .{ .cmp = cmp });
            return result_ty;
        }

        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.GcSyncArityMismatch;
        if (std.mem.eql(u8, wasm_ty, "f32") or std.mem.eql(u8, wasm_ty, "f64")) {
            try ensure_compatible(expected, first_ty);
            const op = if (std.mem.eql(u8, name, "min"))
                if (std.mem.eql(u8, wasm_ty, "f32")) "f32.min" else "f64.min"
            else if (std.mem.eql(u8, wasm_ty, "f32")) "f32.max" else "f64.max";
            var arg_start = first_end + 1;
            var arg_count: usize = 1;
            while (arg_start < close_idx) {
                const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
                if (arg_end <= arg_start) return error.GcSyncArityMismatch;
                const arg_ty = try self.emit_expr(arg_start, arg_end, first_ty);
                try ensure_compatible(first_ty, arg_ty);
                try self.append_fmt("    {[op]s}\n", .{ .op = op });
                arg_count += 1;
                arg_start = arg_end;
                if (arg_start < close_idx and tok_eq(self.tokens[arg_start], ",")) arg_start += 1 else if (arg_start != close_idx) return error.GcSyncArityMismatch;
            }
            if (arg_count < 2) return error.GcSyncArityMismatch;
            return first_ty;
        }

        if (!is_unsigned_scalar(first_ty) and !std.mem.eql(u8, first_ty, "i8") and
            !std.mem.eql(u8, first_ty, "i16") and !std.mem.eql(u8, first_ty, "i32") and
            !std.mem.eql(u8, first_ty, "i64")) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, first_ty);
        const left_tmp = if (std.mem.eql(u8, wasm_ty, "i64")) "__gc_numeric_i64_left" else "__gc_numeric_i32_left";
        const right_tmp = if (std.mem.eql(u8, wasm_ty, "i64")) "__gc_numeric_i64_right" else "__gc_numeric_i32_right";
        const cmp = if (std.mem.eql(u8, name, "min")) "lt" else "gt";
        const cmp_op = if (std.mem.eql(u8, wasm_ty, "i64"))
            if (std.mem.eql(u8, cmp, "lt")) (if (is_unsigned_scalar(first_ty)) "i64.lt_u" else "i64.lt_s") else (if (is_unsigned_scalar(first_ty)) "i64.gt_u" else "i64.gt_s")
        else if (std.mem.eql(u8, cmp, "lt")) (if (is_unsigned_scalar(first_ty)) "i32.lt_u" else "i32.lt_s") else (if (is_unsigned_scalar(first_ty)) "i32.gt_u" else "i32.gt_s");
        try self.append_fmt("    local.set ${[left]s}\n", .{ .left = left_tmp });
        var arg_start = first_end + 1;
        var arg_count: usize = 1;
        while (arg_start < close_idx) {
            const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
            if (arg_end <= arg_start) return error.GcSyncArityMismatch;
            const arg_ty = try self.emit_expr(arg_start, arg_end, first_ty);
            try ensure_compatible(first_ty, arg_ty);
            try self.append_fmt("    local.set ${[right]s}\n    local.get ${[left]s}\n    local.get ${[right]s}\n    local.get ${[left]s}\n    local.get ${[right]s}\n    {[cmp]s}\n    select\n    local.set ${[left]s}\n", .{ .left = left_tmp, .right = right_tmp, .cmp = cmp_op });
            arg_count += 1;
            arg_start = arg_end;
            if (arg_start < close_idx and tok_eq(self.tokens[arg_start], ",")) arg_start += 1 else if (arg_start != close_idx) return error.GcSyncArityMismatch;
        }
        if (arg_count < 2) return error.GcSyncArityMismatch;
        try self.append_fmt("    local.get ${[left]s}\n", .{ .left = left_tmp });
        return first_ty;
    }

    fn emit_scalar_comparison_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "ge") and !tok_eq(self.tokens[start_idx + 1], "le"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, "bool");
        const first_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.GcSyncArityMismatch;
        const second_start = first_end + 1;
        const second_end = find_arg_end(self.tokens, second_start, close_idx);
        if (second_end != close_idx) return error.GcSyncArityMismatch;
        const left_ty = try self.emit_expr(start_idx + 3, first_end, null);
        if (!type_name.is_core_wasm_scalar(left_ty) or std.mem.eql(u8, left_ty, "bool")) return error.UnsupportedGcSyncType;
        const right_ty = try self.emit_expr(second_start, second_end, left_ty);
        try ensure_compatible(left_ty, right_ty);
        const wasm_ty = payload_wat.wasm_type(left_ty);
        const unsigned = is_unsigned_scalar(left_ty);
        const op = if (std.mem.eql(u8, wasm_ty, "i64"))
            if (std.mem.eql(u8, self.tokens[start_idx + 1].lexeme, "ge")) (if (unsigned) "i64.ge_u" else "i64.ge_s") else (if (unsigned) "i64.le_u" else "i64.le_s")
        else if (std.mem.eql(u8, wasm_ty, "f32"))
            if (std.mem.eql(u8, self.tokens[start_idx + 1].lexeme, "ge")) "f32.ge" else "f32.le"
        else if (std.mem.eql(u8, wasm_ty, "f64"))
            if (std.mem.eql(u8, self.tokens[start_idx + 1].lexeme, "ge")) "f64.ge" else "f64.le"
        else if (std.mem.eql(u8, self.tokens[start_idx + 1].lexeme, "ge")) (if (unsigned) "i32.ge_u" else "i32.ge_s") else (if (unsigned) "i32.le_u" else "i32.le_s");
        try self.append_fmt("    {[op]s}\n", .{ .op = op });
        return "bool";
    }

    fn emit_as_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 4 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "as") or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const type_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (type_end >= close_idx or !tok_eq(self.tokens[type_end], ",") or type_end != start_idx + 4 or
            self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const target_ty = self.tokens[start_idx + 3].lexeme;
        if (!type_name.is_core_wasm_scalar(target_ty)) return error.UnsupportedGcSyncType;
        const actual_ty = try self.emit_expr(type_end + 1, close_idx, null);
        if (!type_name.is_core_wasm_scalar(actual_ty)) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, target_ty);
        if (!std.mem.eql(u8, payload_wat.wasm_type(actual_ty), payload_wat.wasm_type(target_ty))) {
            const source_wasm = payload_wat.wasm_type(actual_ty);
            const target_wasm = payload_wat.wasm_type(target_ty);
            const op: ?[]const u8 = if (std.mem.eql(u8, source_wasm, "i32") and std.mem.eql(u8, target_wasm, "i64"))
                if (is_unsigned_scalar(actual_ty)) "i64.extend_i32_u" else "i64.extend_i32_s"
            else if (std.mem.eql(u8, source_wasm, "i64") and std.mem.eql(u8, target_wasm, "i32"))
                "i32.wrap_i64"
            else if (std.mem.eql(u8, source_wasm, "i32") and std.mem.eql(u8, target_wasm, "f32"))
                if (is_unsigned_scalar(actual_ty)) "f32.convert_i32_u" else "f32.convert_i32_s"
            else if (std.mem.eql(u8, source_wasm, "i32") and std.mem.eql(u8, target_wasm, "f64"))
                if (is_unsigned_scalar(actual_ty)) "f64.convert_i32_u" else "f64.convert_i32_s"
            else if (std.mem.eql(u8, source_wasm, "i64") and std.mem.eql(u8, target_wasm, "f32"))
                if (is_unsigned_scalar(actual_ty)) "f32.convert_i64_u" else "f32.convert_i64_s"
            else if (std.mem.eql(u8, source_wasm, "i64") and std.mem.eql(u8, target_wasm, "f64"))
                if (is_unsigned_scalar(actual_ty)) "f64.convert_i64_u" else "f64.convert_i64_s"
            else if (std.mem.eql(u8, source_wasm, "f32") and std.mem.eql(u8, target_wasm, "i32"))
                if (is_unsigned_scalar(target_ty)) "i32.trunc_f32_u" else "i32.trunc_f32_s"
            else if (std.mem.eql(u8, source_wasm, "f32") and std.mem.eql(u8, target_wasm, "i64"))
                if (is_unsigned_scalar(target_ty)) "i64.trunc_f32_u" else "i64.trunc_f32_s"
            else if (std.mem.eql(u8, source_wasm, "f64") and std.mem.eql(u8, target_wasm, "i32"))
                if (is_unsigned_scalar(target_ty)) "i32.trunc_f64_u" else "i32.trunc_f64_s"
            else if (std.mem.eql(u8, source_wasm, "f64") and std.mem.eql(u8, target_wasm, "i64"))
                if (is_unsigned_scalar(target_ty)) "i64.trunc_f64_u" else "i64.trunc_f64_s"
            else if (std.mem.eql(u8, source_wasm, "f32") and std.mem.eql(u8, target_wasm, "f64"))
                "f64.promote_f32"
            else if (std.mem.eql(u8, source_wasm, "f64") and std.mem.eql(u8, target_wasm, "f32"))
                "f32.demote_f64"
            else
                null;
            const conversion = op orelse return error.UnsupportedGcSyncType;
            try self.append_fmt("    {[op]s}\n", .{ .op = conversion });
        }
        return target_ty;
    }

    fn emit_float_unary_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            (!tok_eq(self.tokens[start_idx + 1], "neg") and !tok_eq(self.tokens[start_idx + 1], "sqrt") and
                !tok_eq(self.tokens[start_idx + 1], "ceil") and !tok_eq(self.tokens[start_idx + 1], "floor") and
                !tok_eq(self.tokens[start_idx + 1], "trunc") and !tok_eq(self.tokens[start_idx + 1], "nearest"))) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const arg_start = start_idx + 3;
        const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
        if (arg_end != close_idx) return error.GcSyncArityMismatch;
        const arg_expected = if (expected != null and type_name.is_core_float_scalar(expected.?)) expected else null;
        const arg_ty = try self.emit_expr(arg_start, arg_end, arg_expected);
        if (!type_name.is_core_float_scalar(arg_ty)) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, arg_ty);
        const wasm_ty = payload_wat.wasm_type(arg_ty);
        const op = if (tok_eq(self.tokens[start_idx + 1], "neg"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.neg" else "f64.neg"
        else if (tok_eq(self.tokens[start_idx + 1], "sqrt"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.sqrt" else "f64.sqrt"
        else if (tok_eq(self.tokens[start_idx + 1], "ceil"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.ceil" else "f64.ceil"
        else if (tok_eq(self.tokens[start_idx + 1], "floor"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.floor" else "f64.floor"
        else if (tok_eq(self.tokens[start_idx + 1], "trunc"))
            if (std.mem.eql(u8, wasm_ty, "f32")) "f32.trunc" else "f64.trunc"
        else if (std.mem.eql(u8, wasm_ty, "f32")) "f32.nearest" else "f64.nearest";
        try self.append_fmt("    {[op]s}\n", .{ .op = op });
        return arg_ty;
    }

    fn emit_float_binary_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "copysign")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const first_start = start_idx + 3;
        const first_end = find_arg_end(self.tokens, first_start, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.GcSyncArityMismatch;
        const first_expected = if (expected != null and type_name.is_core_float_scalar(expected.?)) expected else null;
        const first_ty = try self.emit_expr(first_start, first_end, first_expected);
        if (!type_name.is_core_float_scalar(first_ty)) return error.UnsupportedGcSyncType;
        try ensure_compatible(expected, first_ty);
        const second_start = first_end + 1;
        const second_end = find_arg_end(self.tokens, second_start, close_idx);
        if (second_end != close_idx) return error.GcSyncArityMismatch;
        const second_ty = try self.emit_expr(second_start, second_end, first_ty);
        try ensure_compatible(first_ty, second_ty);
        const wasm_ty = payload_wat.wasm_type(first_ty);
        try self.append_fmt("    {[op]s}\n", .{ .op = if (std.mem.eql(u8, wasm_ty, "f32")) "f32.copysign" else "f64.copysign" });
        return first_ty;
    }

    fn emit_bool_short_circuit_branch(self: *BodyEmitter, args: []const ExprRange, index: usize, is_and: bool) anyerror!void {
        const arg_ty = self.emit_expr(args[index].start, args[index].end, "bool") catch |err| switch (err) {
            error.GcSyncTypeMismatch,
            error.UnsupportedGcSyncType,
            error.UnsupportedGcSyncExpression,
            => return error.NoMatchingCall,
            else => return err,
        };
        if (!std.mem.eql(u8, arg_ty, "bool")) return error.NoMatchingCall;
        if (index + 1 == args.len) return;
        try self.append_static("    if (result i32)\n");
        if (is_and) {
            try self.emit_bool_short_circuit_branch(args, index + 1, is_and);
            try self.append_static("    else\n    i32.const 0\n");
        } else {
            try self.append_static("    i32.const 1\n    else\n");
            try self.emit_bool_short_circuit_branch(args, index + 1, is_and);
        }
        try self.append_static("    end\n");
    }

    fn emit_bool_short_circuit_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@")) return null;
        if (tok_eq(self.tokens[start_idx + 1], "not")) {
            if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
            const not_close = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
            if (not_close + 1 != end_idx) return error.UnsupportedGcSyncExpression;
            try ensure_compatible(expected, "bool");
            const arg_start = start_idx + 3;
            const arg_end = find_arg_end(self.tokens, arg_start, not_close);
            if (arg_end != not_close) return error.GcSyncArityMismatch;
            const arg_ty = self.emit_expr(arg_start, arg_end, "bool") catch |err| switch (err) {
                error.GcSyncTypeMismatch,
                error.UnsupportedGcSyncType,
                error.UnsupportedGcSyncExpression,
                => return error.NoMatchingCall,
                else => return err,
            };
            if (!std.mem.eql(u8, arg_ty, "bool")) return error.NoMatchingCall;
            try self.append_static("    i32.eqz\n");
            return "bool";
        }
        if (!tok_eq(self.tokens[start_idx + 1], "and") and !tok_eq(self.tokens[start_idx + 1], "or")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        try ensure_compatible(expected, "bool");

        var args = std.ArrayList(ExprRange).empty;
        defer args.deinit(self.allocator);
        var arg_start = start_idx + 3;
        while (arg_start < close_idx) {
            const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
            if (arg_end <= arg_start) return error.GcSyncArityMismatch;
            try args.append(self.allocator, .{ .start = arg_start, .end = arg_end });
            arg_start = arg_end;
            if (arg_start < close_idx and tok_eq(self.tokens[arg_start], ",")) arg_start += 1 else if (arg_start != close_idx) return error.GcSyncArityMismatch;
        }
        if (args.items.len < 2) return error.GcSyncArityMismatch;
        try self.emit_bool_short_circuit_branch(args.items, 0, tok_eq(self.tokens[start_idx + 1], "and"));
        return "bool";
    }

    fn ensure_exact_put_value(self: *BodyEmitter, start_idx: usize, end_idx: usize, elem_ty: []const u8) !void {
        if (start_idx + 1 == end_idx) {
            const token = self.tokens[start_idx];
            if (token.kind == .number) return validate_numeric_literal(elem_ty, token.lexeme);
            if (token.kind == .ident) {
                if (std.mem.eql(u8, token.lexeme, "true") or std.mem.eql(u8, token.lexeme, "false")) {
                    if (std.mem.eql(u8, elem_ty, "bool")) return;
                    return error.UnsupportedGcSyncType;
                }
                if (std.mem.eql(u8, token.lexeme, "nil")) return error.UnsupportedGcSyncType;
                const local_ty = find_local_type(self.locals.locals.items, token.lexeme) orelse return error.UnknownGcSyncLocal;
                if (!std.mem.eql(u8, local_ty, elem_ty)) return error.UnsupportedGcSyncType;
                return;
            }
            return error.UnsupportedGcSyncType;
        }
        if (start_idx + 3 < end_idx and tok_eq(self.tokens[start_idx], "@") and
            tok_eq(self.tokens[start_idx + 1], "get") and tok_eq(self.tokens[start_idx + 2], "("))
        {
            const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
            if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
            const receiver_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
            if (receiver_end >= close_idx or !tok_eq(self.tokens[receiver_end], ",") or
                receiver_end != start_idx + 4 or self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
            const receiver_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx + 3].lexeme) orelse return error.UnknownGcSyncLocal;
            const receiver_elem_ty = type_name.storage_elem_type_from_name(receiver_ty) orelse return error.UnsupportedGcSyncType;
            if (!std.mem.eql(u8, receiver_elem_ty, elem_ty)) return error.GcSyncTypeMismatch;
            const index_start = receiver_end + 1;
            const index_end = find_arg_end(self.tokens, index_start, close_idx);
            if (index_end != close_idx or index_start >= index_end) return error.UnsupportedGcSyncExpression;
            return;
        }
        const shape = self.parse_call(start_idx, end_idx) orelse return error.UnsupportedGcSyncExpression;
        const func = self.find_func(self.tokens[shape.name_idx].lexeme, elem_ty) orelse return error.UnsupportedGcSyncCall;
        if (func.results.len != 1 or !std.mem.eql(u8, func.results[0], elem_ty)) return error.UnsupportedGcSyncType;
    }

    fn emit_len_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "len")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const arg_start = start_idx + 3;
        const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
        if (arg_end != close_idx) return error.UnsupportedGcSyncExpression;
        const operand_ty = try self.emit_expr(arg_start, arg_end, null);
        const is_text = std.mem.eql(u8, operand_ty, "text");
        const is_list = std.mem.eql(u8, operand_ty, "[u8]") or
            gc_layout.scalar_array_spec_for_type(operand_ty) != null or
            gc_adapter.is_managed_list_type(operand_ty, self.gc_structs);
        if (!is_text and !is_list) return error.UnsupportedGcSyncType;
        if (is_text and !self.allow_text_len) return error.NoMatchingCall;
        try ensure_compatible(expected, "usize");
        if (is_text) {
            try self.append_block(4,
                \\ref.as_non_null
                \\struct.get $do_text $length
                \\
            );
        } else {
            try self.append_block(4,
                \\ref.as_non_null
                \\array.len
                \\
            );
        }
        return "usize";
    }

    fn emit_invalid_unsigned_abs(self: *BodyEmitter, start_idx: usize, end_idx: usize) anyerror!?[]const u8 {
        if (start_idx + 3 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "abs") or !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const arg_start = start_idx + 3;
        const arg_end = find_arg_end(self.tokens, arg_start, close_idx);
        if (arg_end != close_idx or arg_end != arg_start + 1 or self.tokens[arg_start].kind != .ident) return null;
        const arg_ty = find_local_type(self.locals.locals.items, self.tokens[arg_start].lexeme) orelse return null;
        if (arg_ty.len != 0 and arg_ty[0] == 'u') return error.NoMatchingCall;
        return null;
    }

    fn emit_is_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "is") or
            !tok_eq(self.tokens[start_idx + 2], "(")) return null;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;
        const value_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (value_end >= close_idx or !tok_eq(self.tokens[value_end], ",") or value_end != start_idx + 4 or
            self.tokens[start_idx + 3].kind != .ident) return error.UnsupportedGcSyncExpression;
        const union_local = find_union_local(self.locals.union_locals.items, self.tokens[start_idx + 3].lexeme) orelse return error.UnsupportedGcSyncType;
        const type_start = value_end + 1;
        if (type_start + 1 != close_idx or self.tokens[type_start].kind != .ident) return error.UnsupportedGcSyncExpression;
        const wanted = self.tokens[type_start].lexeme;
        try ensure_compatible(expected, "bool");

        if (find_gc_payload_union(self.gc_payload_unions, union_local.layout.source_ty)) |payload_union| {
            for (union_local.layout.branches) |branch| {
                if (!std.mem.eql(u8, public_decl_name(branch.ty), public_decl_name(wanted))) continue;
                try self.append_fmt_block(4,
                    \\local.get ${[name]s}
                    \\ref.as_non_null
                    \\struct.get $
                , .{ .name = union_local.name });
                try append_lowered_wat_name(self.allocator, self.out, payload_union.name);
                try self.append_static(" $tag\n");
                try self.append_fmt_block(4,
                    \\i32.const {[tag]d}
                    \\i32.eq
                    \\
                , .{ .tag = branch.tag });
                return "bool";
            }
            return error.UnsupportedGcSyncType;
        }
        if (!is_gc_scalar_union_layout(self.tokens, union_local.layout)) return error.UnsupportedGcSyncType;
        var matched = false;
        for (union_local.layout.branches) |branch| {
            if (!std.mem.eql(u8, public_decl_name(branch.ty), public_decl_name(wanted))) continue;
            try self.append_fmt_block(4,
                \\local.get ${[name]s}
                \\i32.const {[tag]d}
                \\i32.eq
                \\
            , .{
                .name = try self.union_tag_local(union_local.name),
                .tag = branch.tag,
            });
            matched = true;
            break;
        }
        if (!matched) return error.UnsupportedGcSyncType;
        return "bool";
    }

    fn emit_scalar_union_error_branch_comparison(
        self: *BodyEmitter,
        first_start: usize,
        first_end: usize,
        second_start: usize,
        second_end: usize,
    ) anyerror!?[]const u8 {
        const first_range = trim_parens(self.tokens, first_start, first_end);
        const second_range = trim_parens(self.tokens, second_start, second_end);
        const first_union = if (first_range.end == first_range.start + 1 and
            self.tokens[first_range.start].kind == .ident)
            find_union_local(self.locals.union_locals.items, self.tokens[first_range.start].lexeme)
        else
            null;
        const second_union = if (second_range.end == second_range.start + 1 and
            self.tokens[second_range.start].kind == .ident)
            find_union_local(self.locals.union_locals.items, self.tokens[second_range.start].lexeme)
        else
            null;

        if (first_union != null and second_union != null) return error.UnsupportedGcSyncType;
        const union_local = first_union orelse second_union orelse return null;
        if (!is_gc_scalar_union_layout(self.tokens, union_local.layout)) return null;

        const value_range = if (first_union != null) second_range else first_range;
        if (value_range.end != value_range.start + 1 or self.tokens[value_range.start].kind != .ident) return null;
        const value_name = self.tokens[value_range.start].lexeme;

        for (union_local.layout.branches) |branch| {
            if (branch.payload_len != 1) continue;
            const branch_value = error_enum_branch_value(self.tokens, branch.ty, value_name) orelse continue;
            const payload_ty = union_local.layout.payload_tys[branch.payload_start];
            const payload_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, payload_ty, self.ctx.value_enums) orelse continue;
            if (!std.mem.eql(u8, payload_wasm_ty, "i32")) continue;

            try self.append_fmt_block(4,
                \\local.get ${[tag_name]s}
                \\i32.const {[tag]d}
                \\i32.eq
                \\local.get ${[payload_name]s}
                \\i32.const {[value]d}
                \\i32.eq
                \\i32.and
                \\
            , .{
                .tag_name = try self.union_tag_local(union_local.name),
                .tag = branch.tag,
                .payload_name = try self.union_payload_local(union_local.name, branch.payload_start),
                .value = branch_value,
            });
            return "bool";
        }
        return null;
    }

    fn emit_eq_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror!?[]const u8 {
        if (start_idx + 2 >= end_idx or !tok_eq(self.tokens[start_idx], "@") or !tok_eq(self.tokens[start_idx + 1], "eq")) return null;
        if (!tok_eq(self.tokens[start_idx + 2], "(")) return error.UnsupportedGcSyncExpression;
        const close_idx = find_matching_in_range(self.tokens, start_idx + 2, "(", ")", end_idx) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncExpression;

        const first_end = find_arg_end(self.tokens, start_idx + 3, close_idx);
        if (first_end >= close_idx or !tok_eq(self.tokens[first_end], ",")) return error.UnsupportedGcSyncExpression;
        const second_start = first_end + 1;
        const second_end = find_arg_end(self.tokens, second_start, close_idx);
        if (second_end != close_idx) return error.UnsupportedGcSyncExpression;

        try ensure_compatible(expected, "bool");
        if (second_end == second_start + 1 and tok_eq(self.tokens[second_start], "nil")) {
            const left_range = trim_parens(self.tokens, start_idx + 3, first_end);
            if (left_range.end == left_range.start + 1 and self.tokens[left_range.start].kind == .ident) {
                if (find_union_local(self.locals.union_locals.items, self.tokens[left_range.start].lexeme)) |union_local| {
                    if (is_gc_scalar_union_layout(self.tokens, union_local.layout)) {
                        try self.append_fmt_block(4,
                            \\local.get ${[name]s}
                            \\i32.const 0
                            \\i32.eq
                            \\
                        , .{ .name = try self.union_tag_local(union_local.name) });
                        return "bool";
                    }
                }
            }
            if (self.parse_call(left_range.start, left_range.end)) |shape| {
                const func = self.find_func(self.tokens[shape.name_idx].lexeme, null) orelse return error.UnsupportedGcSyncCall;
                if (func.result_union) |union_layout| {
                    if (find_gc_payload_union(self.gc_payload_unions, union_layout.source_ty)) |payload_union| {
                        _ = try self.emit_expr(left_range.start, left_range.end, union_layout.source_ty);
                        try generated_text.append_block(self.allocator, self.out, 4,
                            \\    ref.as_non_null
                            \\    struct.get $
                        );
                        try append_lowered_wat_name(self.allocator, self.out, payload_union.name);
                        try self.append_static(" $tag\n");
                        try self.append_fmt_block(4,
                            \\i32.const {[tag]d}
                            \\i32.eq
                        , .{ .tag = payload_union.unit_tag });
                        return "bool";
                    }
                }
            }
        }
        if (try self.emit_scalar_union_error_branch_comparison(
            start_idx + 3,
            first_end,
            second_start,
            second_end,
        )) |comparison_ty| return comparison_ty;
        const left_ty = try self.emit_expr(start_idx + 3, first_end, null);
        if (std.mem.eql(u8, left_ty, "[u8]")) {
            const right_ty = try self.emit_expr(second_start, second_end, left_ty);
            if (!std.mem.eql(u8, left_ty, right_ty)) return error.GcSyncTypeMismatch;
            try self.append_static("    call $__gc_bytes_eq\n");
            return "bool";
        }
        if (std.mem.eql(u8, left_ty, "text")) {
            const right_ty = try self.emit_expr(second_start, second_end, left_ty);
            if (!std.mem.eql(u8, left_ty, right_ty)) return error.GcSyncTypeMismatch;
            try self.append_static("    call $__gc_text_eq\n");
            return "bool";
        }
        const left_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, left_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
        const right_ty = try self.emit_expr(second_start, second_end, left_ty);
        if (!std.mem.eql(u8, left_ty, right_ty)) return error.GcSyncTypeMismatch;

        const op = if (std.mem.eql(u8, left_wasm_ty, "i64"))
            "i64.eq"
        else if (std.mem.eql(u8, left_wasm_ty, "f32"))
            "f32.eq"
        else if (std.mem.eql(u8, left_wasm_ty, "f64"))
            "f64.eq"
        else
            "i32.eq";
        try self.append_fmt("    {[op]s}\n", .{ .op = op });
        return "bool";
    }

    fn emit_match_value_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror![]const u8 {
        const result_ty = expected orelse return error.UnsupportedGcSyncType;
        const result_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, result_ty, self.ctx.value_enums) orelse
            return error.UnsupportedGcSyncType;
        const shape = parser.parse_match_expr_shape(self.allocator, self.tokens, start_idx, end_idx) catch
            return error.UnsupportedGcSyncExpression;
        defer shape.deinit(self.allocator);
        if (shape.end_idx != end_idx) return error.UnsupportedGcSyncExpression;

        const subject = trim_parens(self.tokens, shape.subject.start, shape.subject.end);
        if (subject.end != subject.start + 1 or self.tokens[subject.start].kind != .ident) {
            return error.UnsupportedGcSyncExpression;
        }
        const subject_name = self.tokens[subject.start].lexeme;
        const union_local = find_union_local(self.locals.union_locals.items, subject_name);
        const subject_ty = find_local_type(self.locals.locals.items, subject_name) orelse
            if (union_local) |value| value.layout.source_ty else return error.UnknownGcSyncLocal;
        const subject_local = find_local_name(self.locals.locals.items, subject_name) orelse
            if (union_local) |value| value.name else return error.UnknownGcSyncLocal;

        try self.emit_match_value_arm(shape.arms, 0, subject_local, subject_ty, union_local, result_ty, result_wasm_ty);
        return result_ty;
    }

    fn emit_match_value_arm(
        self: *BodyEmitter,
        arms: []const parser.MatchArmShape,
        arm_index: usize,
        subject_local: []const u8,
        subject_ty: []const u8,
        union_local: ?codegen_model.UnionLocal,
        result_ty: []const u8,
        result_wasm_ty: []const u8,
    ) anyerror!void {
        if (arm_index >= arms.len) return error.UnsupportedGcSyncExpression;
        const arm = arms[arm_index];
        const binding = self.match_typed_binding(arm.pattern);
        const scope_len = self.locals.locals.items.len;
        if (binding) |matched| {
            const binding_local = if (union_local) |value| blk: {
                const branch = match_union_branch(value.layout, matched.ty) orelse return error.GcSyncTypeMismatch;
                if (branch.payload_len != 1) return error.UnsupportedGcSyncType;
                break :blk try self.union_payload_local(value.name, branch.payload_start);
            } else blk: {
                if (!std.mem.eql(u8, matched.ty, subject_ty)) return error.GcSyncTypeMismatch;
                break :blk subject_local;
            };
            try self.locals.locals.append(self.allocator, .{
                .name = binding_local,
                .source_name = matched.name,
                .ty = matched.ty,
                .emit_decl = false,
            });
        }
        const wildcard = arm.pattern.end == arm.pattern.start + 1 and tok_eq(self.tokens[arm.pattern.start], "_");
        const unconditional_binding = binding != null and union_local == null;
        if ((wildcard or unconditional_binding) and arm.guard == null) {
            if (arm_index + 1 != arms.len) return error.UnsupportedGcSyncExpression;
            try self.emit_if_value_branch(arm.body.start, arm.body.end, result_ty);
            self.locals.locals.shrinkRetainingCapacity(scope_len);
            return;
        }

        try self.emit_match_condition(arm, subject_local, subject_ty, union_local, binding, wildcard);

        try self.append_fmt("    if (result {[wasm]s})\n", .{ .wasm = result_wasm_ty });
        try self.emit_if_value_branch(arm.body.start, arm.body.end, result_ty);
        try self.append_static("    else\n");
        self.locals.locals.shrinkRetainingCapacity(scope_len);
        try self.emit_match_value_arm(arms, arm_index + 1, subject_local, subject_ty, union_local, result_ty, result_wasm_ty);
        try self.append_static("    end\n");
        self.locals.locals.shrinkRetainingCapacity(scope_len);
    }

    fn emit_match_condition(
        self: *BodyEmitter,
        arm: parser.MatchArmShape,
        subject_local: []const u8,
        subject_ty: []const u8,
        union_local: ?codegen_model.UnionLocal,
        binding: ?MatchBinding,
        wildcard: bool,
    ) anyerror!void {
        if (arm.predicate) |predicate| {
            try self.emit_match_predicate(predicate, subject_local, subject_ty);
        } else if (binding) |matched| {
            if (union_local) |value| {
                const branch = match_union_branch(value.layout, matched.ty) orelse return error.GcSyncTypeMismatch;
                try self.append_fmt("    local.get ${[name]s}\n    i32.const {[tag]d}\n    i32.eq\n", .{
                    .name = try self.union_tag_local(value.name),
                    .tag = branch.tag,
                });
            } else if (!std.mem.eql(u8, matched.ty, subject_ty)) {
                return error.GcSyncTypeMismatch;
            }
        } else if (!wildcard) {
            if (arm.pattern.end != arm.pattern.start + 1) return error.UnsupportedGcSyncExpression;
            const pattern = self.tokens[arm.pattern.start];
            if (tok_eq(pattern, "nil")) {
                const value = union_local orelse return error.UnsupportedGcSyncExpression;
                const branch = match_union_branch(value.layout, "nil") orelse return error.GcSyncTypeMismatch;
                try self.append_fmt("    local.get ${[name]s}\n    i32.const {[tag]d}\n    i32.eq\n", .{
                    .name = try self.union_tag_local(value.name),
                    .tag = branch.tag,
                });
            } else if (union_local) |value| {
                if (pattern.kind == .ident and try self.emit_match_error_case(value, pattern.lexeme)) {
                    // The helper emitted both the branch-tag and error-value tests.
                } else {
                    try self.emit_match_scalar_pattern(arm.pattern.start, subject_local, subject_ty);
                }
            } else {
                try self.emit_match_scalar_pattern(arm.pattern.start, subject_local, subject_ty);
            }
        }
        if (arm.guard) |guard| {
            const guard_ty = try self.emit_expr(guard.start, guard.end, "bool");
            try ensure_compatible("bool", guard_ty);
            if (!wildcard and (binding == null or union_local != null)) try self.append_static("    i32.and\n");
        }
    }

    fn emit_match_scalar_pattern(
        self: *BodyEmitter,
        pattern_idx: usize,
        subject_local: []const u8,
        subject_ty: []const u8,
    ) anyerror!void {
        const pattern = self.tokens[pattern_idx];
        if (pattern.kind != .number and
            !tok_eq(pattern, "true") and
            !tok_eq(pattern, "false") and
            (pattern.kind != .ident or value_enum_branch_value(self.ctx, self.tokens, subject_ty, pattern.lexeme) == null))
        {
            return error.UnsupportedGcSyncExpression;
        }

        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = subject_local });
        const pattern_ty = try self.emit_expr(pattern_idx, pattern_idx + 1, subject_ty);
        try ensure_compatible(subject_ty, pattern_ty);
        const subject_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, subject_ty, self.ctx.value_enums) orelse
            return error.UnsupportedGcSyncType;
        const equal_op = if (std.mem.eql(u8, subject_wasm_ty, "i64"))
            "i64.eq"
        else if (std.mem.eql(u8, subject_wasm_ty, "f32"))
            "f32.eq"
        else if (std.mem.eql(u8, subject_wasm_ty, "f64"))
            "f64.eq"
        else
            "i32.eq";
        try self.append_fmt("    {[op]s}\n", .{ .op = equal_op });
    }

    fn emit_match_error_case(self: *BodyEmitter, union_local: codegen_model.UnionLocal, case_name: []const u8) anyerror!bool {
        if (!is_gc_scalar_union_layout(self.tokens, union_local.layout)) return false;
        for (union_local.layout.branches) |branch| {
            if (branch.payload_len != 1) continue;
            const branch_value = error_enum_branch_value(self.tokens, branch.ty, case_name) orelse continue;
            const payload_ty = union_local.layout.payload_tys[branch.payload_start];
            const payload_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, payload_ty, self.ctx.value_enums) orelse continue;
            if (!std.mem.eql(u8, payload_wasm_ty, "i32")) continue;
            try self.append_fmt_block(4,
                \\local.get ${[tag_name]s}
                \\i32.const {[tag]d}
                \\i32.eq
                \\local.get ${[payload_name]s}
                \\i32.const {[value]d}
                \\i32.eq
                \\i32.and
                \\
            , .{
                .tag_name = try self.union_tag_local(union_local.name),
                .tag = branch.tag,
                .payload_name = try self.union_payload_local(union_local.name, branch.payload_start),
                .value = branch_value,
            });
            return true;
        }
        return false;
    }

    fn emit_match_predicate(
        self: *BodyEmitter,
        predicate: parser.TokenRange,
        subject_local: []const u8,
        subject_ty: []const u8,
    ) anyerror!void {
        const range = trim_parens(self.tokens, predicate.start, predicate.end);
        const call = self.parse_call(range.start, range.end);
        const name_idx = if (call) |shape| shape.name_idx else if (range.end == range.start + 1 and
            self.tokens[range.start].kind == .ident) range.start else return error.UnsupportedGcSyncExpression;
        const name = self.tokens[name_idx].lexeme;
        const func = self.find_func(name, "bool") orelse return error.NoMatchingCall;
        if (func.results.len != 1 or !std.mem.eql(u8, func.results[0], "bool")) return error.GcSyncTypeMismatch;
        if (func.params.len == 0 or !std.mem.eql(u8, func.params[0].ty, subject_ty)) return error.GcSyncTypeMismatch;

        var arg_idx = if (call) |shape| shape.open_idx + 1 else range.end;
        const arg_end_limit = if (call) |shape| shape.close_idx else range.end;
        var env_index: usize = 0;
        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = subject_local });
        while (arg_idx < arg_end_limit) {
            const parameter_index = env_index + 1;
            if (parameter_index >= func.params.len) return error.GcSyncArityMismatch;
            const arg_end = find_arg_end(self.tokens, arg_idx, arg_end_limit);
            if (arg_end <= arg_idx) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(arg_idx, arg_end, func.params[parameter_index].ty);
            try ensure_compatible(func.params[parameter_index].ty, actual_ty);
            env_index += 1;
            arg_idx = arg_end;
            if (arg_idx < arg_end_limit and tok_eq(self.tokens[arg_idx], ",")) arg_idx += 1;
        }
        if (env_index + 1 != func.params.len) return error.GcSyncArityMismatch;

        try self.append_fmt("    call ${[name]s}\n", .{ .name = func.name });
    }

    fn emit_match_statement(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!void {
        const shape = parser.parse_match_expr_shape(self.allocator, self.tokens, start_idx, end_idx) catch
            return error.UnsupportedGcSyncExpression;
        defer shape.deinit(self.allocator);
        if (shape.end_idx != end_idx) return error.UnsupportedGcSyncExpression;

        const subject = trim_parens(self.tokens, shape.subject.start, shape.subject.end);
        if (subject.end != subject.start + 1 or self.tokens[subject.start].kind != .ident) {
            return error.UnsupportedGcSyncExpression;
        }
        const subject_name = self.tokens[subject.start].lexeme;
        const union_local = find_union_local(self.locals.union_locals.items, subject_name);
        const subject_ty = find_local_type(self.locals.locals.items, subject_name) orelse
            if (union_local) |value| value.layout.source_ty else return error.UnknownGcSyncLocal;
        const subject_local = find_local_name(self.locals.locals.items, subject_name) orelse
            if (union_local) |value| value.name else return error.UnknownGcSyncLocal;
        try self.emit_match_statement_arm(shape.arms, 0, subject_local, subject_ty, union_local, result_ty, deferred);
    }

    fn emit_match_statement_arm(
        self: *BodyEmitter,
        arms: []const parser.MatchArmShape,
        arm_index: usize,
        subject_local: []const u8,
        subject_ty: []const u8,
        union_local: ?codegen_model.UnionLocal,
        result_ty: ?[]const u8,
        deferred: *std.ArrayList(DeferredCall),
    ) anyerror!void {
        if (arm_index >= arms.len) return error.UnsupportedGcSyncExpression;
        const arm = arms[arm_index];
        const binding = self.match_typed_binding(arm.pattern);
        const scope_len = self.locals.locals.items.len;
        if (binding) |matched| {
            const binding_local = if (union_local) |value| blk: {
                const branch = match_union_branch(value.layout, matched.ty) orelse return error.GcSyncTypeMismatch;
                if (branch.payload_len != 1) return error.UnsupportedGcSyncType;
                break :blk try self.union_payload_local(value.name, branch.payload_start);
            } else blk: {
                if (!std.mem.eql(u8, matched.ty, subject_ty)) return error.GcSyncTypeMismatch;
                break :blk subject_local;
            };
            try self.locals.locals.append(self.allocator, .{
                .name = binding_local,
                .source_name = matched.name,
                .ty = matched.ty,
                .emit_decl = false,
            });
        }
        const wildcard = arm.pattern.end == arm.pattern.start + 1 and tok_eq(self.tokens[arm.pattern.start], "_");
        const unconditional_binding = binding != null and union_local == null;
        if ((wildcard or unconditional_binding) and arm.guard == null) {
            if (arm_index + 1 != arms.len) return error.UnsupportedGcSyncExpression;
            try self.emit_match_statement_body(arm.body, result_ty, deferred);
            self.locals.locals.shrinkRetainingCapacity(scope_len);
            return;
        }

        try self.emit_match_condition(arm, subject_local, subject_ty, union_local, binding, wildcard);
        try self.append_static("    if\n");
        try self.emit_match_statement_body(arm.body, result_ty, deferred);
        try self.append_static("    else\n");
        self.locals.locals.shrinkRetainingCapacity(scope_len);
        try self.emit_match_statement_arm(arms, arm_index + 1, subject_local, subject_ty, union_local, result_ty, deferred);
        try self.append_static("    end\n");
        self.locals.locals.shrinkRetainingCapacity(scope_len);
    }

    fn match_typed_binding(self: *const BodyEmitter, pattern: parser.TokenRange) ?MatchBinding {
        if (pattern.end != pattern.start + 4 or !tok_eq(self.tokens[pattern.start], "(") or
            !tok_eq(self.tokens[pattern.start + 3], ")") or self.tokens[pattern.start + 1].kind != .ident or
            self.tokens[pattern.start + 2].kind != .ident) return null;
        const ty = self.tokens[pattern.start + 2].lexeme;
        return .{ .name = self.tokens[pattern.start + 1].lexeme, .ty = ty };
    }

    fn emit_match_statement_body(
        self: *BodyEmitter,
        body: parser.TokenRange,
        result_ty: ?[]const u8,
        deferred: *std.ArrayList(DeferredCall),
    ) anyerror!void {
        const start = if (tok_eq(self.tokens[body.start], "{")) body.start + 1 else body.start;
        const end = if (tok_eq(self.tokens[body.start], "{")) body.end - 1 else body.end;
        _ = try self.emit_body(start, end, result_ty, deferred, true);
    }

    fn emit_expr(self: *BodyEmitter, start_idx: usize, end_idx: usize, expected: ?[]const u8) anyerror![]const u8 {
        errdefer std.debug.print("DBG expr fail {s}..{s} expected={s}\n", .{
            if (start_idx < self.tokens.len) self.tokens[start_idx].lexeme else "<end>",
            if (end_idx > 0 and end_idx <= self.tokens.len) self.tokens[end_idx - 1].lexeme else "<end>",
            expected orelse "<none>",
        });
        const range = trim_parens(self.tokens, start_idx, end_idx);
        if (range.start >= range.end) return error.UnsupportedGcSyncExpression;
        if (tok_eq(self.tokens[range.start], "match")) {
            return self.emit_match_value_expr(range.start, range.end, expected);
        }
        if (tok_eq(self.tokens[range.start], "if")) {
            const parts = self.if_value_parts(range.start, range.end) orelse return error.UnsupportedGcSyncExpression;
            if (parts.else_end != range.end) return error.UnsupportedGcSyncExpression;
            const result_ty = expected orelse return error.UnsupportedGcSyncType;
            if (type_name.is_tuple_type_name(result_ty)) {
                try self.emit_scalar_tuple_if(parts, result_ty);
                return result_ty;
            }
            const cond_ty = try self.emit_expr(parts.cond_start, parts.cond_end, "bool");
            try ensure_compatible("bool", cond_ty);
            if (self.find_scalar_union(result_ty)) |layout| {
                try self.append_static("    if (result");
                for (layout.payload_tys) |payload_ty| {
                    const payload_wasm_ty = gc_scalar_slot_wasm_type(self.tokens, payload_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
                    try self.append_fmt(" {[wasm]s}", .{ .wasm = payload_wasm_ty });
                }
                try self.append_static(" i32)\n");
            } else {
                const wasm_ty = gc_scalar_slot_wasm_type(self.tokens, result_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
                try self.append_fmt("    if (result {[wasm]s})\n", .{ .wasm = wasm_ty });
            }
            try self.emit_if_value_branch(parts.then_start, parts.then_end, result_ty);
            try self.append_static("    else\n");
            try self.emit_if_value_branch(parts.else_start, parts.else_end, result_ty);
            try self.append_static("    end\n");
            return result_ty;
        }

        if (expected) |expected_ty| {
            if (self.find_scalar_union(expected_ty)) |union_layout| {
                try self.emit_scalar_union_value(range.start, range.end, union_layout);
                return expected_ty;
            }
            if (self.find_payload_union(expected_ty)) |payload_union| {
                if (try self.emit_managed_union_value(range.start, range.end, payload_union)) return expected_ty;
            }
        }
        if (range.start + 1 < range.end and tok_eq(self.tokens[range.start], ".") and tok_eq(self.tokens[range.start + 1], "{")) {
            if (try self.emit_struct_ctor_expr(range.start, range.end, expected)) |struct_ty| return struct_ty;
            return self.emit_byte_list_literal(range.start, range.end, expected);
        }
        if (try self.emit_scalar_arithmetic_expr(range.start, range.end, expected)) |arithmetic_ty| return arithmetic_ty;
        if (try self.emit_numeric_select_expr(range.start, range.end, expected)) |select_ty| return select_ty;
        if (try self.emit_scalar_bitwise_expr(range.start, range.end, expected)) |bitwise_ty| return bitwise_ty;
        if (try self.emit_count_bits_expr(range.start, range.end, expected)) |count_ty| return count_ty;
        if (try self.emit_float_unary_expr(range.start, range.end, expected)) |float_ty| return float_ty;
        if (try self.emit_float_binary_expr(range.start, range.end, expected)) |float_ty| return float_ty;
        if (try self.emit_scalar_comparison_expr(range.start, range.end, expected)) |comparison_ty| return comparison_ty;
        if (try self.emit_as_expr(range.start, range.end, expected)) |cast_ty| return cast_ty;
        if (try self.emit_bool_short_circuit_expr(range.start, range.end, expected)) |boolean_ty| return boolean_ty;
        if (try self.emit_invalid_unsigned_abs(range.start, range.end)) |abs_ty| return abs_ty;
        if (try self.emit_field_reflection_intrinsic(range.start, range.end, expected)) |reflection_ty| return reflection_ty;
        if (try self.emit_field_get_reflection_expr(range.start, range.end, expected)) |field_ty| return field_ty;
        if (try self.emit_len_expr(range.start, range.end, expected)) |length_ty| return length_ty;
        if (try self.emit_memory_load_expr(range.start, range.end, expected)) |load_ty| return load_ty;
        if (try self.emit_linear_memory_intrinsic_expr(range.start, range.end, expected)) |memory_ty| return memory_ty;
        if (try self.emit_is_expr(range.start, range.end, expected)) |is_ty| return is_ty;
        if (try self.emit_eq_expr(range.start, range.end, expected)) |comparison_ty| return comparison_ty;
        if (try self.emit_put_scalar_list_expr(range.start, range.end, expected)) |list_ty| return list_ty;
        if (try self.emit_get_scalar_list_expr(range.start, range.end, expected)) |element_ty| return element_ty;
        if (try self.emit_get_tuple_expr(range.start, range.end, expected)) |field_ty| return field_ty;
        if (try self.emit_get_field_expr(range.start, range.end, expected)) |field_ty| return field_ty;
        if (try self.emit_set_field_expr(range.start, range.end, expected)) |struct_ty| return struct_ty;
        if (try self.emit_tuple_text_bytes_constructor(range.start, range.end, expected)) |tuple_ty| return tuple_ty;
        if (try self.emit_struct_ctor_expr(range.start, range.end, expected)) |struct_ty| return struct_ty;
        if (try self.emit_payload_union_ctor(range.start, range.end, expected)) |union_ty| return union_ty;
        if (range.start + 1 == range.end) {
            const token = self.tokens[range.start];
            if (token.kind == .string) {
                const actual = try self.emit_literal(token, expected);
                try ensure_compatible(expected, actual);
                return actual;
            }
            if (token.kind == .number) {
                const ty = expected orelse "i32";
                try validate_numeric_literal(ty, token.lexeme);
                const wasm_ty = try gc_adapter.classify_admitted_type_with_layouts(ty, self.gc_structs, self.gc_layouts);
                if (wasm_ty.rep != .inline_value) return error.GcSyncTypeMismatch;
                try self.append_fmt("    {[wasm_type]s}.const {[value]s}\n", .{
                    .wasm_type = wasm_ty.wasm_type,
                    .value = token.lexeme,
                });
                return ty;
            }
            if (token.kind == .ident) {
                if (std.mem.eql(u8, token.lexeme, "true") or std.mem.eql(u8, token.lexeme, "false")) {
                    try ensure_compatible(expected, "bool");
                    try self.append_fmt("    i32.const {[value]d}\n", .{ .value = @intFromBool(std.mem.eql(u8, token.lexeme, "true")) });
                    return "bool";
                }
                if (std.mem.eql(u8, token.lexeme, "nil")) return "nil";
                if (expected) |expected_ty| {
                    if (value_enum_branch_value(self.ctx, self.tokens, expected_ty, token.lexeme)) |value| {
                        const carrier = value_enum_carrier(self.ctx.value_enums, expected_ty) orelse return error.UnsupportedGcSyncType;
                        try validate_numeric_literal(carrier, value);
                        const wasm_ty = gc_scalar_slot_wasm_type(self.tokens, expected_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
                        try self.append_fmt("    {[wasm_type]s}.const {[value]s}\n", .{
                            .wasm_type = wasm_ty,
                            .value = value,
                        });
                        return expected_ty;
                    }
                }
                if (find_narrowed_union_type(self.locals.narrowed_union_locals.items, token.lexeme)) |narrowed_ty| {
                    const union_local = find_union_local(self.locals.union_locals.items, token.lexeme) orelse return error.UnknownGcSyncLocal;
                    try ensure_compatible(expected, narrowed_ty);
                    if (try self.emit_gc_narrowed_union_payload(union_local, narrowed_ty)) return narrowed_ty;
                    for (union_local.layout.branches) |branch| {
                        if (branch.payload_len != 1 or !std.mem.eql(u8, union_local.layout.payload_tys[branch.payload_start], narrowed_ty)) continue;
                        const payload = try self.union_payload_local(union_local.name, branch.payload_start);
                        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = payload });
                        return narrowed_ty;
                    }
                    return error.UnsupportedGcSyncType;
                }
                if (find_union_local(self.locals.union_locals.items, token.lexeme)) |union_local| {
                    if (expected) |wanted| {
                        if (!std.mem.eql(u8, wanted, union_local.layout.source_ty)) {
                            for (union_local.layout.branches) |branch| {
                                if (std.mem.eql(u8, branch.ty, wanted)) return error.UnionPayloadRequiresNarrowing;
                            }
                        }
                    }
                    try ensure_compatible(expected, union_local.layout.source_ty);
                    if (is_gc_scalar_union_layout(self.tokens, union_local.layout)) {
                        try self.emit_scalar_union_local(union_local, union_local.layout);
                    } else {
                        try self.append_fmt("    local.get ${[name]s}\n", .{ .name = union_local.name });
                    }
                    return union_local.layout.source_ty;
                }
                if (find_local_name(self.locals.locals.items, token.lexeme)) |local_name| {
                    const local_ty = find_local_type(self.locals.locals.items, token.lexeme) orelse return error.UnknownGcSyncLocal;
                    try ensure_compatible(expected, local_ty);
                    try self.append_fmt("    local.get ${[name]s}\n", .{ .name = local_name });
                    return local_ty;
                }
            }
            if (imported_scalar_const(self.ctx, self.tokens, token.lexeme)) |imported_const| {
                try ensure_compatible(expected, imported_const.ty);
                try validate_numeric_literal(imported_const.ty, imported_const.value);
                const ty = expected orelse imported_const.ty;
                const wasm_ty = try gc_adapter.classify_admitted_type_with_layouts_and_unions_and_arrays(ty, self.gc_structs, self.gc_layouts, self.gc_payload_unions, self.gc_managed_arrays);
                if (wasm_ty.rep != .inline_value) return error.GcSyncTypeMismatch;
                try self.append_fmt("    {[wasm_type]s}.const {[value]s}\n", .{
                    .wasm_type = wasm_ty.wasm_type,
                    .value = imported_const.value,
                });
                return imported_const.ty;
            }
            return error.UnsupportedGcSyncExpression;
        }

        const shape = self.parse_call(range.start, range.end) orelse return error.UnsupportedGcSyncExpression;
        return self.emit_call_expr(shape, expected);
    }

    fn emit_scalar_tuple_if(self: *BodyEmitter, parts: IfValueParts, tuple_ty: []const u8) anyerror!void {
        const elements = try self.scalar_tuple_element_types(tuple_ty);
        defer self.allocator.free(elements);
        const cond_ty = try self.emit_expr(parts.cond_start, parts.cond_end, "bool");
        try ensure_compatible("bool", cond_ty);
        try self.append_static("    if (result");
        for (elements) |elem_ty| {
            const wasm_ty = gc_scalar_slot_wasm_type(self.tokens, elem_ty, self.ctx.value_enums) orelse return error.UnsupportedGcSyncType;
            try self.append_fmt(" {[wasm]s}", .{ .wasm = wasm_ty });
        }
        try self.append_static(")\n");
        try self.emit_scalar_tuple_branch(parts.then_start, parts.then_end, tuple_ty, elements);
        try self.append_static("    else\n");
        try self.emit_scalar_tuple_branch(parts.else_start, parts.else_end, tuple_ty, elements);
        try self.append_static("    end\n");
    }

    fn emit_scalar_tuple_branch(self: *BodyEmitter, start: usize, end: usize, tuple_ty: []const u8, elements: []const []const u8) anyerror!void {
        if (tok_eq(self.tokens[start], "{")) {
            const close_idx = find_matching_in_range(self.tokens, start, "{", "}", end) catch return error.UnsupportedGcSyncExpression;
            if (close_idx + 1 != end or close_idx <= start + 1) return error.UnsupportedGcSyncExpression;
            var value_start = close_idx - 1;
            while (value_start > start + 1 and self.tokens[value_start - 1].line == self.tokens[value_start].line) value_start -= 1;
            var deferred = std.ArrayList(DeferredCall).empty;
            defer deferred.deinit(self.allocator);
            _ = try self.emit_body(start + 1, value_start, null, &deferred, false);
            try self.emit_scalar_tuple_branch(value_start, close_idx, tuple_ty, elements);
            try self.emit_deferred(deferred.items);
            return;
        }
        const range = trim_parens(self.tokens, start, end);
        if (range.end == range.start + 1 and self.tokens[range.start].kind == .ident) {
            const tuple = find_struct_local(self.locals.struct_locals.items, self.tokens[range.start].lexeme) orelse return error.UnknownGcSyncLocal;
            if (!std.mem.eql(u8, tuple.ty, tuple_ty)) return error.GcSyncTypeMismatch;
            for (elements, 0..) |_, index| {
                const field = try self.tuple_field_local(tuple.name, @intCast(index));
                try self.append_fmt("    local.get ${[name]s}\n", .{ .name = field });
            }
            return;
        }
        const open_brace = if (range.start + 1 < range.end and tok_eq(self.tokens[range.start], ".") and tok_eq(self.tokens[range.start + 1], "{"))
            range.start + 1
        else blk: {
            if (!tok_eq(self.tokens[range.start], "Tuple") or range.start + 1 >= range.end or !tok_eq(self.tokens[range.start + 1], "<")) return error.UnsupportedGcSyncExpression;
            const close_angle = find_matching_in_range(self.tokens, range.start + 1, "<", ">", range.end) catch return error.UnsupportedGcSyncExpression;
            if (close_angle + 1 >= range.end or !tok_eq(self.tokens[close_angle + 1], "{")) return error.UnsupportedGcSyncExpression;
            break :blk close_angle + 1;
        };
        const close_brace = find_matching_in_range(self.tokens, open_brace, "{", "}", range.end) catch return error.UnsupportedGcSyncExpression;
        if (close_brace + 1 != range.end) return error.UnsupportedGcSyncExpression;
        if (tok_eq(self.tokens[range.start], "Tuple")) {
            const literal_ty = try codegen_tokens.compact_token_text(self.allocator, self.tokens, range.start, open_brace);
            defer self.allocator.free(literal_ty);
            if (!std.mem.eql(u8, literal_ty, tuple_ty)) return error.GcSyncTypeMismatch;
        }
        var item_start = open_brace + 1;
        for (elements) |elem_ty| {
            if (item_start >= close_brace) return error.GcSyncArityMismatch;
            const item_end = find_arg_end(self.tokens, item_start, close_brace);
            if (item_end <= item_start) return error.GcSyncArityMismatch;
            const actual_ty = try self.emit_expr(item_start, item_end, elem_ty);
            try ensure_compatible(elem_ty, actual_ty);
            item_start = item_end;
            if (item_start < close_brace and tok_eq(self.tokens[item_start], ",")) item_start += 1;
        }
        if (item_start != close_brace) return error.GcSyncArityMismatch;
    }

    fn scalar_tuple_element_types(self: *BodyEmitter, tuple_ty: []const u8) ![][]const u8 {
        const args = generic_type_args_range(tuple_ty) orelse return error.UnsupportedGcSyncType;
        var elements = std.ArrayList([]const u8).empty;
        errdefer elements.deinit(self.allocator);
        var start: usize = 0;
        var depth: usize = 0;
        var i: usize = 0;
        while (i <= args.args.len) : (i += 1) {
            if (i < args.args.len and args.args[i] == '<') depth += 1 else if (i < args.args.len and args.args[i] == '>') {
                if (depth > 0) depth -= 1;
            }
            if (i != args.args.len and (args.args[i] != ',' or depth != 0)) continue;
            const elem_ty = std.mem.trim(u8, args.args[start..i], " \t\r\n");
            if (elem_ty.len == 0 or gc_scalar_slot_wasm_type(self.tokens, elem_ty, self.ctx.value_enums) == null) return error.UnsupportedGcSyncType;
            try elements.append(self.allocator, elem_ty);
            start = i + 1;
        }
        return elements.toOwnedSlice(self.allocator);
    }

    fn emit_tuple_destructure_assignment(self: *BodyEmitter, start_idx: usize, end_idx: usize) anyerror!bool {
        var owned_types = std.ArrayList([]const u8).empty;
        defer {
            for (owned_types.items) |owned| self.allocator.free(owned);
            owned_types.deinit(self.allocator);
        }
        const binding = (try codegen_body.typed_tuple_destructure_binding(
            self.allocator,
            self.tokens,
            start_idx,
            end_idx,
            self.ctx,
            &owned_types,
        )) orelse return false;
        const elements = try self.scalar_tuple_element_types(binding.ty);
        defer self.allocator.free(elements);
        if (binding.eq_idx + 1 >= end_idx) return error.UnsupportedGcSyncStatement;

        const value_start = binding.eq_idx + 1;
        if (self.if_value_parts(value_start, end_idx)) |parts| {
            try self.emit_scalar_tuple_if(parts, binding.ty);
        } else {
            try self.emit_scalar_tuple_branch(value_start, end_idx, binding.ty, elements);
        }

        const first_name_idx = binding.pattern_open + 1;
        var after_names_idx = first_name_idx;
        for (elements, 0..) |_, element_idx| {
            const name_idx = first_name_idx + element_idx * 2;
            if (name_idx >= binding.pattern_close or self.tokens[name_idx].kind != .ident) return error.GcSyncArityMismatch;
            if (element_idx + 1 < elements.len and !tok_eq(self.tokens[name_idx + 1], ",")) return error.GcSyncArityMismatch;
            after_names_idx = name_idx + 1;
        }
        if (after_names_idx < binding.pattern_close and tok_eq(self.tokens[after_names_idx], ",")) after_names_idx += 1;
        if (after_names_idx != binding.pattern_close) return error.GcSyncArityMismatch;

        var element_idx = elements.len;
        while (element_idx > 0) {
            element_idx -= 1;
            const name_idx = first_name_idx + element_idx * 2;
            const name = self.tokens[name_idx].lexeme;
            const local_name = find_local_name(self.locals.locals.items, name) orelse return error.UnknownGcSyncLocal;
            const local_ty = find_local_type(self.locals.locals.items, name) orelse return error.UnknownGcSyncLocal;
            try ensure_compatible(elements[element_idx], local_ty);
            try self.append_fmt("    local.set ${[name]s}\n", .{ .name = local_name });
        }
        return true;
    }

    fn emit_if_value_branch(self: *BodyEmitter, start: usize, end: usize, expected: []const u8) anyerror!void {
        if (!tok_eq(self.tokens[start], "{")) {
            _ = try self.emit_expr(start, end, expected);
            return;
        }
        const close_idx = find_matching_in_range(self.tokens, start, "{", "}", end) catch return error.UnsupportedGcSyncExpression;
        if (close_idx + 1 != end or close_idx <= start + 1) return error.UnsupportedGcSyncExpression;
        var value_start = close_idx - 1;
        while (value_start > start + 1 and self.tokens[value_start - 1].line == self.tokens[value_start].line) value_start -= 1;
        var deferred = std.ArrayList(DeferredCall).empty;
        defer deferred.deinit(self.allocator);
        _ = try self.emit_body(start + 1, value_start, null, &deferred, false);
        _ = try self.emit_expr(value_start, close_idx, expected);
        try self.emit_deferred(deferred.items);
    }

    const IfValueParts = struct { cond_start: usize, cond_end: usize, then_start: usize, then_end: usize, else_start: usize, else_end: usize };

    fn if_value_parts(self: *BodyEmitter, start: usize, end: usize) ?IfValueParts {
        if (start + 1 >= end or !tok_eq(self.tokens[start], "if")) return null;
        const cond_end = self.if_atom_end(start + 1, end) orelse return null;
        const then_start = cond_end;
        const then_end = self.if_atom_end(then_start, end) orelse return null;
        if (then_end >= end or !tok_eq(self.tokens[then_end], "else")) return null;
        const else_start = then_end + 1;
        const else_end = self.if_atom_end(else_start, end) orelse return null;
        return .{ .cond_start = start + 1, .cond_end = cond_end, .then_start = then_start, .then_end = then_end, .else_start = else_start, .else_end = else_end };
    }

    fn if_atom_end(self: *BodyEmitter, start: usize, end: usize) ?usize {
        if (start >= end) return null;
        if (tok_eq(self.tokens[start], "if")) {
            const nested = self.if_value_parts(start, end) orelse return null;
            return nested.else_end;
        }
        if (tok_eq(self.tokens[start], "{")) return (find_matching_in_range(self.tokens, start, "{", "}", end) catch return null) + 1;
        if (tok_eq(self.tokens[start], ".") and start + 1 < end and tok_eq(self.tokens[start + 1], "{")) return (find_matching_in_range(self.tokens, start + 1, "{", "}", end) catch return null) + 1;
        if (tok_eq(self.tokens[start], "(")) return (find_matching_in_range(self.tokens, start, "(", ")", end) catch return null) + 1;
        if (tok_eq(self.tokens[start], "@") and start + 2 < end and tok_eq(self.tokens[start + 2], "(")) {
            return (find_matching_in_range(self.tokens, start + 2, "(", ")", end) catch return null) + 1;
        }
        if (self.tokens[start].kind == .ident and start + 1 < end and tok_eq(self.tokens[start + 1], "(")) {
            return (find_matching_in_range(self.tokens, start + 1, "(", ")", end) catch return null) + 1;
        }
        if (self.tokens[start].kind == .ident and start + 1 < end and tok_eq(self.tokens[start + 1], "<")) {
            const close_angle = find_matching_in_range(self.tokens, start + 1, "<", ">", end) catch return null;
            if (close_angle + 1 < end and tok_eq(self.tokens[close_angle + 1], "{")) return (find_matching_in_range(self.tokens, close_angle + 1, "{", "}", end) catch return null) + 1;
        }
        return start + 1;
    }

    fn emit_deferred(self: *BodyEmitter, deferred: []const DeferredCall) !void {
        var idx = deferred.len;
        while (idx > 0) {
            idx -= 1;
            const call = deferred[idx];
            if (call.condition_site_idx) |site_idx| {
                const flag_name = try conditional_defer_flag_name(self.allocator, site_idx);
                defer self.allocator.free(flag_name);
                try self.append_fmt("    local.get ${[name]s}\n    if\n", .{ .name = flag_name });
            }
            if (call.cleanup_is_block) {
                var block_defers = std.ArrayList(DeferredCall).empty;
                defer block_defers.deinit(self.allocator);
                _ = try self.emit_body(call.start_idx + 1, call.end_idx, null, &block_defers, true);
            } else {
                const result_ty = try self.emit_expr(call.start_idx, call.end_idx, null);
                try self.emit_result_drops(call.start_idx, call.end_idx, result_ty);
            }
            if (call.condition_site_idx != null) try self.append_static("    end\n");
        }
    }

    fn emit_result_drops(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: []const u8) !void {
        if (std.mem.eql(u8, result_ty, "nil")) return;
        var count: usize = 1;
        if (self.gc_host_route) |route| {
            if (route.plan.direction == .lift and
                std.mem.eql(u8, self.tokens[trim_parens(self.tokens, start_idx, end_idx).start].lexeme, route.host_import.source_alias))
            {
                count = marshal_wat.sync_scalar_record_leaf_count(route.plan) catch 1;
            }
        }
        for (0..count) |_| try self.append_static("    drop\n");
    }

    fn emit_return(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!void {
        try self.emit_deferred(deferred.items);
        if (start_idx + 1 == end_idx) {
            if (result_ty != null) return error.MissingGcSyncReturn;
            try self.append_static("    return\n");
            return;
        }
        if (self.scalar_union_result_layout()) |union_layout| {
            try self.emit_scalar_union_result_values(start_idx + 1, end_idx, union_layout);
            try self.append_static("    return\n");
            return;
        }
        if (self.has_inline_scalar_struct_result()) {
            try self.emit_inline_struct_result_values(start_idx + 1, end_idx, self.result_struct.?);
            try self.append_static("    return\n");
            return;
        }
        if (self.result_items.len == 1 and self.result_items[0].union_layout != null) {
            if (find_gc_payload_union(self.gc_payload_unions, self.result_items[0].ty)) |payload_union| {
                if (!try self.emit_managed_union_value(start_idx + 1, end_idx, payload_union)) return error.UnsupportedGcSyncExpression;
                try self.append_static("    return\n");
                return;
            }
        }
        if (self.result_tys.len > 1) {
            try self.emit_multi_result_return(start_idx + 1, end_idx);
            return;
        }
        if (result_ty) |ty| if (gc_adapter.is_admitted_managed_type_with_layouts(ty, self.gc_structs, self.gc_layouts)) try self.append_static("    ;; gc-root return_value\n");
        const actual = try self.emit_expr(start_idx + 1, end_idx, result_ty);
        if (result_ty == null) {
            if (!std.mem.eql(u8, actual, "nil")) return error.UnexpectedGcSyncReturn;
            try self.append_static("    return\n");
            return;
        }
        if (std.mem.eql(u8, actual, "nil")) return error.UnexpectedGcSyncReturn;
        try self.append_static("    return\n");
    }

    fn emit_if(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!void {
        const open_idx = find_top_level_block_open(self.tokens, start_idx + 1, end_idx) orelse return error.UnsupportedGcSyncControl;
        const close_idx = find_matching_in_range(self.tokens, open_idx, "{", "}", end_idx) catch return error.UnsupportedGcSyncControl;
        if (close_idx >= end_idx) return error.UnsupportedGcSyncControl;
        _ = try self.emit_expr(start_idx + 1, open_idx, "bool");
        try self.append_static("    if\n");
        const previous_guard = self.active_guard_branch;
        self.active_guard_branch = self.parse_guard_is_condition(start_idx + 1, open_idx) orelse previous_guard;
        _ = try self.emit_body(open_idx + 1, close_idx, result_ty, deferred, true);
        self.active_guard_branch = previous_guard;
        if (close_idx + 1 < end_idx and tok_eq(self.tokens[close_idx + 1], "else")) {
            try self.append_static("    else\n");
            if (close_idx + 2 < end_idx and tok_eq(self.tokens[close_idx + 2], "if")) {
                // Keep nested else-if lowering on the same typed GC path.
                // The recursive emitter remains bounded by the enclosing
                // statement range and preserves one branch-join marker per
                // nested decision.
                try self.emit_if(close_idx + 2, end_idx, result_ty, deferred);
            } else {
                const else_open = find_top_level_block_open(self.tokens, close_idx + 2, end_idx) orelse return error.UnsupportedGcSyncControl;
                const else_close = find_matching_in_range(self.tokens, else_open, "{", "}", end_idx) catch return error.UnsupportedGcSyncControl;
                if (else_close + 1 != end_idx) return error.UnsupportedGcSyncControl;
                self.active_guard_branch = previous_guard;
                _ = try self.emit_body(else_open + 1, else_close, result_ty, deferred, true);
                self.active_guard_branch = previous_guard;
            }
        }
        try self.append_block(4,
            \\end
            \\;; gc-root branch_join
            \\
        );
    }

    fn emit_guard_return(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!bool {
        const return_idx = find_top_level_token(self.tokens, start_idx + 1, end_idx, "return") orelse return false;
        if (return_idx == start_idx + 1) return error.UnsupportedGcSyncControl;
        _ = try self.emit_expr(start_idx + 1, return_idx, "bool");
        try self.append_static("    if\n");
        const previous_guard = self.active_guard_branch;
        self.active_guard_branch = self.parse_guard_is_condition(start_idx + 1, return_idx);
        defer self.active_guard_branch = previous_guard;
        try self.emit_return(return_idx, end_idx, result_ty, deferred);
        try self.append_guard_is_narrowing(start_idx + 1, return_idx);
        try self.append_block(4,
            \\end
            \\;; gc-root guard_join
            \\
        );
        return true;
    }

    fn parse_guard_is_condition(self: *BodyEmitter, start_idx: usize, end_idx: usize) ?GuardBranch {
        if (start_idx + 7 != end_idx or !tok_eq(self.tokens[start_idx], "@") or
            !tok_eq(self.tokens[start_idx + 1], "is") or !tok_eq(self.tokens[start_idx + 2], "(") or
            self.tokens[start_idx + 3].kind != .ident or !tok_eq(self.tokens[start_idx + 4], ",") or
            self.tokens[start_idx + 5].kind != .ident or !tok_eq(self.tokens[start_idx + 6], ")")) return null;
        const union_name = self.tokens[start_idx + 3].lexeme;
        if (find_union_local(self.locals.union_locals.items, union_name) == null) return null;
        return .{ .union_name = union_name, .wanted = self.tokens[start_idx + 5].lexeme };
    }

    fn append_guard_is_narrowing(self: *BodyEmitter, start_idx: usize, end_idx: usize) !void {
        const guard = self.parse_guard_is_condition(start_idx, end_idx) orelse return;
        const union_local = find_union_local(self.locals.union_locals.items, guard.union_name) orelse return;
        const wanted = guard.wanted;
        var remaining: ?[]const u8 = null;
        for (union_local.layout.branches) |branch| {
            if (std.mem.eql(u8, public_decl_name(branch.ty), public_decl_name(wanted))) continue;
            if (branch.payload_len != 1) return;
            if (remaining != null) return;
            remaining = union_local.layout.payload_tys[branch.payload_start];
        }
        if (remaining) |ty| try self.locals.append_narrowed_union_local(self.allocator, union_local, ty);
    }

    fn emit_guard_loop_control(self: *BodyEmitter, start_idx: usize, end_idx: usize, deferred: []const DeferredCall) anyerror!bool {
        const break_idx = find_top_level_token(self.tokens, start_idx + 1, end_idx, "break");
        const continue_idx = find_top_level_token(self.tokens, start_idx + 1, end_idx, "continue");
        const control_idx = break_idx orelse continue_idx orelse return false;
        _ = try self.emit_expr(start_idx + 1, control_idx, "bool");
        try self.append_static("    if\n");
        const frame = try self.loop_control_frame(control_idx, end_idx);
        try self.emit_deferred(deferred[frame.defer_count..]);
        if (break_idx != null) {
            try self.append_fmt("    br ${[label]s}\n", .{ .label = frame.break_label });
        } else {
            try self.append_fmt("    br ${[label]s}\n", .{ .label = frame.continue_label });
        }
        try self.append_static("    end\n");
        return true;
    }

    fn emit_collection_loop(self: *BodyEmitter, start_idx: usize, header: CollectionLoopHeader, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) !void {
        if (header.source_is_expr) return error.UnsupportedGcSyncProducer;
        const array_name = try self.list_array_name(header.source_ty);
        const index_local = try std.fmt.allocPrint(self.allocator, "__loop_index_{d}", .{start_idx});
        defer self.allocator.free(index_local);
        const break_label = try self.next_label("collection_break");
        defer self.allocator.free(break_label);
        const body_label = try self.next_label("collection_body");
        defer self.allocator.free(body_label);
        const continue_label = try self.next_label("collection_continue");
        defer self.allocator.free(continue_label);

        const previous_break = self.active_break_label;
        const previous_loop = self.active_loop_label;
        self.active_break_label = break_label;
        self.active_loop_label = continue_label;
        defer {
            self.active_break_label = previous_break;
            self.active_loop_label = previous_loop;
        }
        try self.loop_stack.append(self.allocator, .{
            .source_label = codegen_control_flow.label_for_loop_start(self.tokens, start_idx),
            .break_label = break_label,
            .continue_label = continue_label,
            .defer_count = deferred.items.len,
        });
        defer _ = self.loop_stack.pop();

        try self.append_fmt_block(4,
            \\;; gc-loop-collection
            \\i32.const 0
            \\local.set ${[index]s}
            \\block ${[break_label]s}
            \\loop ${[body_label]s}
            \\
        , .{ .index = index_local, .break_label = break_label, .body_label = body_label });
        try self.append_fmt_block(4,
            \\local.get ${[index]s}
            \\local.get ${[source]s}
            \\ref.as_non_null
            \\array.len
            \\i32.ge_u
            \\br_if ${[break_label]s}
            \\
        , .{ .index = index_local, .source = header.source_name, .break_label = break_label });

        if (header.index_name) |index_name| {
            try self.append_fmt_block(4,
                \\local.get ${[index]s}
                \\local.set ${[name]s}
                \\
            , .{ .index = index_local, .name = index_name });
        }
        if (header.value_name) |value_name| {
            try self.append_fmt_block(4,
                \\local.get ${[source]s}
                \\ref.as_non_null
                \\local.get ${[index]s}
                \\{[op]s} {[array]s}
                \\local.set ${[name]s}
                \\
            , .{
                .source = header.source_name,
                .index = index_local,
                .op = gc_array_get_op(array_name),
                .array = array_name,
                .name = value_name,
            });
        }
        try self.append_fmt("    block ${[label]s}\n", .{ .label = continue_label });
        _ = try self.emit_body(header.open_brace + 1, header.close_brace, result_ty, deferred, true);
        try self.append_fmt_block(4,
            \\end
            \\local.get ${[index]s}
            \\i32.const 1
            \\i32.add
            \\local.set ${[next_index]s}
            \\br ${[body]s}
            \\end
            \\end
            \\
        , .{ .index = index_local, .next_index = index_local, .body = body_label });
    }

    fn emit_loop(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall)) anyerror!void {
        const open_idx = find_top_level_block_open(self.tokens, start_idx + 1, end_idx) orelse return error.UnsupportedGcSyncControl;
        const close_idx = find_matching_in_range(self.tokens, open_idx, "{", "}", end_idx) catch return error.UnsupportedGcSyncControl;
        if (close_idx + 1 != end_idx) return error.UnsupportedGcSyncControl;
        const break_label = try self.next_label("break");
        defer self.allocator.free(break_label);
        const loop_label = try self.next_label("loop");
        defer self.allocator.free(loop_label);
        const previous_break = self.active_break_label;
        const previous_loop = self.active_loop_label;
        self.active_break_label = break_label;
        self.active_loop_label = loop_label;
        defer {
            self.active_break_label = previous_break;
            self.active_loop_label = previous_loop;
        }
        try self.loop_stack.append(self.allocator, .{
            .source_label = codegen_control_flow.label_for_loop_start(self.tokens, start_idx),
            .break_label = break_label,
            .continue_label = loop_label,
            .defer_count = deferred.items.len,
        });
        defer _ = self.loop_stack.pop();
        try self.append_fmt_block(4,
            \\block ${[break_label]s}
            \\loop ${[loop_label]s}
            \\
        , .{ .break_label = break_label, .loop_label = loop_label });
        const saw_return = try self.emit_body(open_idx + 1, close_idx, result_ty, deferred, true);
        // A source loop repeats when its body falls through.  A direct return
        // already terminates the enclosing function, so no back-edge is
        // needed on that path.
        if (!saw_return) try self.append_fmt("    br ${[label]s}\n", .{ .label = loop_label });
        try self.append_block(4,
            \\end
            \\end
            \\;; gc-root loop_join
            \\
        );
    }

    fn emit_assignment(self: *BodyEmitter, start_idx: usize, end_idx: usize) !void {
        if (start_idx >= end_idx or self.tokens[start_idx].kind != .ident) return error.UnsupportedGcSyncStatement;
        const eq_idx = find_top_level_token(self.tokens, start_idx + 1, end_idx, "=") orelse return error.UnsupportedGcSyncStatement;
        const expr_start = eq_idx + 1;
        if (expr_start >= end_idx) return error.UnsupportedGcSyncStatement;
        if (codegen_body.is_discard_assignment(self.tokens, start_idx, end_idx)) {
            const discard_range = trim_parens(self.tokens, expr_start, end_idx);
            if (discard_range.start >= discard_range.end or
                discard_range.end == discard_range.start + 1 or
                codegen_storage_layout.is_storage_agg_literal_expr(self.tokens, discard_range.start, discard_range.end)) return;
            const result_ty = try self.emit_expr(expr_start, end_idx, null);
            try self.emit_result_drops(expr_start, end_idx, result_ty);
            return;
        }
        if (find_struct_local(self.locals.struct_locals.items, self.tokens[start_idx].lexeme)) |struct_local| {
            if (self.inline_scalar_struct_shape(struct_local.ty) != null) {
                try self.emit_inline_struct_assignment(struct_local.name, struct_local.ty, expr_start, end_idx);
                return;
            }
            if (gc_adapter.is_gc_sync_tuple_text_bytes(struct_local.ty)) {
                if (try self.emit_tuple_text_bytes_assignment(struct_local.name, expr_start, end_idx, struct_local.ty)) return;
                return error.UnsupportedGcSyncExpression;
            }
            if (type_name.is_tuple_type_name(struct_local.ty)) {
                if (!tok_eq(self.tokens[expr_start], "if")) return error.UnsupportedGcSyncType;
                const elements = try self.scalar_tuple_element_types(struct_local.ty);
                defer self.allocator.free(elements);
                if (self.if_value_parts(expr_start, end_idx)) |parts| {
                    try self.emit_scalar_tuple_if(parts, struct_local.ty);
                } else {
                    try self.emit_scalar_tuple_conditional_assignment(expr_start, end_idx, struct_local, elements);
                    return;
                }
                var index = elements.len;
                while (index > 0) {
                    index -= 1;
                    const field = try self.tuple_field_local(struct_local.name, @intCast(index));
                    try self.append_fmt("    local.set ${[name]s}\n", .{ .name = field });
                }
                return;
            }
        }
        var inferred_binding = false;
        for (self.locals.locals.items) |local| {
            if (std.mem.eql(u8, local.name, self.tokens[start_idx].lexeme)) {
                inferred_binding = local.origin == .fresh_local;
                break;
            }
        }
        const is_binding = eq_idx > start_idx + 1 or inferred_binding;
        var target_name: []const u8 = undefined;
        var target_ty: []const u8 = undefined;
        var managed_target = false;
        if (find_union_local(self.locals.union_locals.items, self.tokens[start_idx].lexeme)) |union_local| {
            target_name = union_local.name;
            target_ty = union_local.layout.source_ty;
            if (is_gc_scalar_union_layout(self.tokens, union_local.layout)) {
                try self.emit_scalar_union_value(expr_start, end_idx, union_local.layout);
                try self.store_scalar_union_local(union_local, union_local.layout);
                return;
            }
            managed_target = find_gc_payload_union(self.gc_payload_unions, target_ty) != null;
        } else {
            target_name = find_local_name(self.locals.locals.items, self.tokens[start_idx].lexeme) orelse {
                return error.UnknownGcSyncLocal;
            };
            target_ty = find_local_type(self.locals.locals.items, self.tokens[start_idx].lexeme) orelse return error.UnknownGcSyncLocal;
            managed_target = gc_adapter.is_admitted_managed_type_with_layouts(target_ty, self.gc_structs, self.gc_layouts);
        }
        if (tok_eq(self.tokens[expr_start], "if") and self.if_value_parts(expr_start, end_idx) == null) {
            const cond_start = expr_start + 1;
            const cond_end = self.if_atom_end(cond_start, end_idx) orelse return error.UnsupportedGcSyncExpression;
            if (cond_end >= end_idx) return error.UnsupportedGcSyncExpression;
            const cond_ty = try self.emit_expr(cond_start, cond_end, "bool");
            try ensure_compatible("bool", cond_ty);
            try self.append_static("    if\n");
            _ = try self.emit_expr(cond_end, end_idx, target_ty);
            try self.append_fmt("    local.set ${[name]s}\n    end\n", .{ .name = target_name });
            return;
        }
        if (managed_target and !is_binding) try self.append_fmt("    ;; gc-root overwrite ${[name]s}\n", .{ .name = target_name });
        _ = try self.emit_expr(expr_start, end_idx, target_ty);
        try self.append_fmt("    local.set ${[name]s}\n", .{ .name = target_name });
        if (managed_target and is_binding) try self.append_fmt("    ;; gc-root local_bind ${[name]s}\n", .{ .name = target_name });
        if (inferred_binding) {
            for (self.locals.locals.items) |*local| {
                if (std.mem.eql(u8, local.name, target_name)) {
                    local.origin = .unknown;
                    break;
                }
            }
        }
    }

    fn emit_scalar_tuple_conditional_assignment(
        self: *BodyEmitter,
        if_start: usize,
        end_idx: usize,
        target: StructLocal,
        elements: []const []const u8,
    ) anyerror!void {
        const cond_start = if_start + 1;
        const cond_end = self.if_atom_end(cond_start, end_idx) orelse return error.UnsupportedGcSyncExpression;
        if (cond_end >= end_idx) return error.UnsupportedGcSyncExpression;

        const cond_ty = try self.emit_expr(cond_start, cond_end, "bool");
        try ensure_compatible("bool", cond_ty);
        try self.append_static("    if\n");
        try self.emit_scalar_tuple_branch(cond_end, end_idx, target.ty, elements);

        var index = elements.len;
        while (index > 0) {
            index -= 1;
            const field = try self.tuple_field_local(target.name, @intCast(index));
            try self.append_fmt("    local.set ${[name]s}\n", .{ .name = field });
        }
        try self.append_static("    end\n");
    }

    fn emit_body(self: *BodyEmitter, start_idx: usize, end_idx: usize, result_ty: ?[]const u8, deferred: *std.ArrayList(DeferredCall), cleanup_on_exit: bool) anyerror!bool {
        const inherited_defer_count = deferred.items.len;
        var i = start_idx;
        var saw_return = false;
        while (i < end_idx) {
            const stmt_end = find_stmt_end(self.tokens, i, end_idx);
            if (stmt_end <= i) return error.UnsupportedGcSyncStatement;
            if (conditional_defer_range(self.tokens, i, stmt_end)) |conditional| {
                _ = try self.emit_expr(conditional.condition_start, conditional.condition_end, "bool");
                const flag_name = try conditional_defer_flag_name(self.allocator, i);
                defer self.allocator.free(flag_name);
                try self.append_fmt("    local.set ${[name]s}\n", .{ .name = flag_name });
                try deferred.append(self.allocator, .{
                    .start_idx = conditional.cleanup_start,
                    .end_idx = conditional.cleanup_end,
                    .condition_site_idx = i,
                    .cleanup_is_block = conditional.cleanup_is_block,
                });
            } else if (tok_eq(self.tokens[i], "if")) {
                if (!try self.emit_guard_loop_control(i, stmt_end, deferred.items) and
                    !try self.emit_guard_return(i, stmt_end, result_ty, deferred))
                {
                    try self.emit_if(i, stmt_end, result_ty, deferred);
                }
            } else if (tok_eq(self.tokens[i], "match")) {
                try self.emit_match_statement(i, stmt_end, result_ty, deferred);
            } else if (tok_eq(self.tokens[i], "loop")) {
                if (codegen_body.field_reflection_loop_header(self.tokens, i, stmt_end, self.ctx, self.locals) != null) {
                    try self.emit_field_reflection_loop(i, stmt_end, result_ty, deferred);
                } else if (codegen_body.collection_loop_header(self.tokens, i, stmt_end, self.ctx, self.locals)) |header| {
                    try self.emit_collection_loop(i, header, result_ty, deferred);
                } else if (codegen_body.recv_loop_header(self.tokens, i, stmt_end, self.ctx, self.locals) != null) {
                    return error.UnsupportedGcSyncExpression;
                } else {
                    try self.emit_loop(i, stmt_end, result_ty, deferred);
                }
            } else if (tok_eq(self.tokens[i], "defer")) {
                if (i + 1 >= stmt_end) return error.UnsupportedGcSyncStatement;
                if (tok_eq(self.tokens[i + 1], "{")) {
                    const close = find_matching_in_range(self.tokens, i + 1, "{", "}", stmt_end) catch return error.UnsupportedGcSyncStatement;
                    try deferred.append(self.allocator, .{ .start_idx = i + 1, .end_idx = close, .cleanup_is_block = true });
                } else {
                    try deferred.append(self.allocator, .{ .start_idx = i + 1, .end_idx = stmt_end });
                }
            } else if (tok_eq(self.tokens[i], "return")) {
                try self.emit_return(i, stmt_end, result_ty, deferred);
                saw_return = true;
                break;
            } else if (tok_eq(self.tokens[i], "break")) {
                const frame = try self.loop_control_frame(i, stmt_end);
                try self.emit_deferred(deferred.items[frame.defer_count..]);
                deferred.shrinkRetainingCapacity(inherited_defer_count);
                try self.append_fmt("    br ${[label]s}\n", .{ .label = frame.break_label });
            } else if (tok_eq(self.tokens[i], "continue")) {
                const frame = try self.loop_control_frame(i, stmt_end);
                try self.emit_deferred(deferred.items[frame.defer_count..]);
                deferred.shrinkRetainingCapacity(inherited_defer_count);
                try self.append_fmt("    br ${[label]s}\n", .{ .label = frame.continue_label });
            } else if (tok_eq(self.tokens[i], "#") and i + 1 < stmt_end and self.tokens[i + 1].kind == .ident) {
                // A label declaration belongs to the following loop and has
                // no direct WAT instruction of its own.
            } else if (try self.emit_tuple_destructure_assignment(i, stmt_end)) {
                // Tuple positional binding emitted into its declared locals.
            } else if (self.tokens[i].kind == .ident and find_top_level_token(self.tokens, i + 1, stmt_end, "=") != null) {
                const eq_idx = find_top_level_token(self.tokens, i + 1, stmt_end, "=") orelse return error.UnsupportedGcSyncStatement;
                if (find_top_level_token(self.tokens, i, eq_idx, ",") != null) {
                    try self.emit_multi_result_assignment(i, stmt_end);
                } else {
                    try self.emit_assignment(i, stmt_end);
                }
            } else {
                const result = try self.emit_expr(i, stmt_end, null);
                try self.emit_result_drops(i, stmt_end, result);
            }
            i = stmt_end;
        }
        if (!saw_return and cleanup_on_exit) {
            try self.emit_deferred(deferred.items[inherited_defer_count..]);
            deferred.shrinkRetainingCapacity(inherited_defer_count);
        }
        return saw_return;
    }
};

fn is_supported_type(ty: []const u8) bool {
    return gc_adapter.is_supported_type(ty);
}

fn match_union_branch(layout: codegen_union_layout.UnionLayout, ty: []const u8) ?codegen_union_layout.UnionBranch {
    for (layout.branches) |branch| {
        if (std.mem.eql(u8, branch.ty, ty)) return branch;
    }
    return null;
}

fn is_bounded_multi_result_type(ty: []const u8) bool {
    return type_name.is_core_wasm_scalar(ty) or std.mem.eql(u8, ty, "[u8]");
}

fn value_enum_carrier(value_enums: []const ValueEnumDecl, ty: []const u8) ?[]const u8 {
    for (value_enums) |decl| {
        if (std.mem.eql(u8, decl.name, ty)) return decl.carrier;
    }
    return null;
}

fn is_bounded_multi_result_type_with_layouts(
    tokens: []const lexer.Token,
    ty: []const u8,
    layouts: []const gc_layout.GcStructLayout,
    value_enums: []const ValueEnumDecl,
) bool {
    return is_bounded_multi_result_type(ty) or is_gc_scalar_slot_type(tokens, ty, value_enums) or find_gc_layout(layouts, ty) != null;
}

fn is_supported_type_with_layouts(
    ty: []const u8,
    structs: []const gc_representation.StructShape,
    layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
) bool {
    if (is_inline_scalar_struct_type(structs, ty)) return true;
    _ = gc_adapter.classify_admitted_type_with_layouts_and_unions_and_arrays(ty, structs, layouts, payload_unions, managed_arrays) catch return false;
    return true;
}

fn is_inline_scalar_struct_type(structs: []const gc_representation.StructShape, ty: []const u8) bool {
    const shape = for (structs) |candidate| {
        if (std.mem.eql(u8, candidate.name, ty)) break candidate;
    } else return false;

    const rep = gc_representation.classify_type(ty, structs, &.{}) catch return false;
    if (rep != .inline_value) return false;
    for (shape.fields) |field| {
        if (is_inline_scalar_struct_type(structs, field.ty)) continue;
        if (!type_name.is_core_wasm_scalar(field.ty)) return false;
    }
    return shape.fields.len != 0;
}

fn is_tuple_storage_type(ty: []const u8) bool {
    const element_ty = type_name.storage_elem_type_from_name(ty) orelse return false;
    return type_name.is_tuple_type_name(element_ty);
}

fn collect_wasi_resource_names(allocator: std.mem.Allocator, tokens: []const lexer.Token, out: *std.ArrayList([]const u8)) !void {
    var i: usize = 0;
    while (i + 4 < tokens.len) : (i += 1) {
        if (tokens[i].kind != .ident or !tok_eq(tokens[i + 1], "=") or
            !tok_eq(tokens[i + 2], "@") or !tok_eq(tokens[i + 3], "wasi_resource")) continue;
        for (out.items) |existing| {
            if (std.mem.eql(u8, existing, tokens[i].lexeme)) break;
        } else {
            try out.append(allocator, tokens[i].lexeme);
        }
        i = find_line_end(tokens, i);
        if (i == 0) break;
        i -= 1;
    }
}

fn tokens_have_host_func_binding(tokens: []const lexer.Token) bool {
    for (tokens, 0..) |token, index| {
        if (!tok_eq(token, "@") or index + 3 >= tokens.len) continue;
        if (tokens[index + 1].kind == .ident and
            std.mem.eql(u8, tokens[index + 1].lexeme, "host_func")) return true;
    }
    return false;
}

fn materialize_gc_generic_struct_decls(
    allocator: std.mem.Allocator,
    structs: *std.ArrayList(StructDecl),
    functions: []const FuncDecl,
) anyerror!void {
    var building = std.ArrayList([]const u8).empty;
    defer building.deinit(allocator);

    for (functions) |func| {
        if (func.is_generic_template) continue;
        for (func.params) |param| {
            try materialize_gc_generic_type(allocator, structs, param.ty, &building);
        }
        for (func.results) |result| {
            try materialize_gc_generic_type(allocator, structs, result, &building);
        }
        for (func.result_items) |item| {
            try materialize_gc_generic_type(allocator, structs, item.ty, &building);
        }
    }
}

fn materialize_gc_generic_type(
    allocator: std.mem.Allocator,
    structs: *std.ArrayList(StructDecl),
    ty: []const u8,
    building: *std.ArrayList([]const u8),
) anyerror!void {
    if (type_name.storage_elem_type_from_name(ty)) |elem_ty| {
        return materialize_gc_generic_type(allocator, structs, elem_ty, building);
    }

    const args = generic_type_args_range(ty) orelse return;
    const decl = find_struct_decl(structs.items, args.base);
    if (decl == null or decl.?.type_params.len == 0) {
        return materialize_gc_generic_type_args(allocator, structs, args.args, building);
    }
    if (find_exact_struct_decl(structs.items, ty) != null) return;
    for (building.items) |active| {
        if (std.mem.eql(u8, active, ty)) return error.UnsupportedGcSyncAggregate;
    }

    try building.append(allocator, ty);
    defer _ = building.pop();

    var owned_types = std.ArrayList([]const u8).empty;
    errdefer {
        for (owned_types.items) |owned| allocator.free(owned);
        owned_types.deinit(allocator);
    }
    var bindings = std.ArrayList(codegen_model.GenericTypeBinding).empty;
    defer bindings.deinit(allocator);
    if (!try bind_struct_type_args(allocator, decl.?, ty, &bindings, &owned_types)) {
        return error.UnsupportedGcSyncAggregate;
    }

    var fields = std.ArrayList(StructField).empty;
    errdefer fields.deinit(allocator);
    for (decl.?.fields) |field| {
        const field_ty = try substitute_generic_type_owned(allocator, field.ty, bindings.items, &owned_types);
        try materialize_gc_generic_type(allocator, structs, field_ty, building);
        try fields.append(allocator, .{
            .name = field.name,
            .ty = field_ty,
            .default_start = field.default_start,
            .default_end = field.default_end,
        });
    }

    const owned_field_types = try owned_types.toOwnedSlice(allocator);
    errdefer {
        for (owned_field_types) |owned| allocator.free(owned);
        allocator.free(owned_field_types);
    }
    const concrete_fields = try fields.toOwnedSlice(allocator);
    errdefer allocator.free(concrete_fields);
    try structs.append(allocator, .{
        .name = ty,
        .type_params = &.{},
        .fields = concrete_fields,
        .layout_source = null,
        .owned_types = owned_field_types,
        .tokens = decl.?.tokens,
    });
    fields = .empty;
    owned_types = .empty;
}

fn materialize_gc_generic_type_args(
    allocator: std.mem.Allocator,
    structs: *std.ArrayList(StructDecl),
    args: []const u8,
    building: *std.ArrayList([]const u8),
) anyerror!void {
    var arg_start: usize = 0;
    while (arg_start < args.len) {
        const arg_end = type_name.find_top_level_type_separator_from(args, arg_start, ',') orelse args.len;
        if (arg_start == arg_end) return error.UnsupportedGcSyncAggregate;
        try materialize_gc_generic_type(allocator, structs, args[arg_start..arg_end], building);
        if (arg_end == args.len) return;
        arg_start = arg_end + 1;
    }
}

fn find_exact_struct_decl(structs: []const StructDecl, name: []const u8) ?StructDecl {
    for (structs) |decl| {
        if (std.mem.eql(u8, decl.name, name)) return decl;
    }
    return null;
}

fn emit_gc_host_support_declarations(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    route: *const GcSyncHostWitRoute,
) !void {
    if (try is_pure_scalar_record_plan(route.plan)) {
        const canonical = try marshal_module.canonical_import_for_plan(allocator, route.plan.descriptor);
        defer allocator.free(canonical.module);
        try marshal_module.emit_sync_marshal_gc_support(allocator, out, route.plan, .{
            .direction = route.plan.direction,
            .function_name = route.host_import.alias,
            .input_local = "input",
            .realloc_name = "cabi_realloc",
            .canonical_call_name = "__gc_canonical_call",
            .canonical_import_module = canonical.module,
            .canonical_import_name = canonical.name,
        });
        return;
    }
    const canonical = try marshal_module.canonical_import_for_plan(allocator, route.plan.descriptor);
    defer allocator.free(canonical.module);
    try marshal_module.emit_sync_marshal_gc_support(allocator, out, route.plan, .{
        .direction = route.plan.direction,
        .function_name = route.host_import.alias,
        .input_local = "input",
        .realloc_name = "cabi_realloc",
        .canonical_call_name = "__gc_canonical_call",
        .canonical_import_module = canonical.module,
        .canonical_import_name = canonical.name,
    });
}

fn emit_gc_host_support_functions(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    route: *const GcSyncHostWitRoute,
) !void {
    if (try is_pure_scalar_record_plan(route.plan)) {
        const scalar_bridge = try marshal_wat.emit_sync_scalar_record_bridge_function(allocator, route.plan, .{
            .function_name = route.host_import.alias,
            .input_local = "input",
            .realloc_name = "cabi_realloc",
            .canonical_call_name = "__gc_canonical_call",
            .root_type_name = route.host_import.result orelse route.host_import.params[0],
        });
        defer allocator.free(scalar_bridge);
        try out.appendSlice(allocator, scalar_bridge);
        return;
    }
    const root_type_name = if (is_list_tuple_plan(route.plan))
        "do_list_tuple_array"
    else switch (route.plan.direction) {
        .lower => if (route.host_import.params.len == 1)
            route.host_import.params[0]
        else
            return error.UnsupportedGcSyncCall,
        .lift => route.host_import.result orelse return error.UnsupportedGcSyncCall,
    };
    const function_wat = try marshal_wat.emit_sync_marshal_function(allocator, route.plan, .{
        .function_name = route.host_import.alias,
        .input_local = "input",
        .realloc_name = "cabi_realloc",
        .canonical_call_name = "__gc_canonical_call",
        .root_type_name = root_type_name,
    });
    defer allocator.free(function_wat);
    try out.appendSlice(allocator, function_wat);
}

fn is_list_tuple_plan(plan: *const marshal_plan.SyncValuePlan) bool {
    return plan.root.kind == .list and plan.root.children.len == 1 and
        plan.root.children[0].kind == .tuple;
}

fn is_pure_scalar_record_plan(plan: *const marshal_plan.SyncValuePlan) !bool {
    if (plan.root.kind != .record or plan.root.children.len == 0) return false;
    return is_pure_scalar_record_node(&plan.root);
}

fn is_pure_scalar_record_node(node: *const marshal_plan.MarshalNode) bool {
    return switch (node.kind) {
        .scalar => node.measured != null and node.measured.?.core_type != null,
        .record => node.children.len != 0 and blk: {
            for (node.children) |*child| if (!is_pure_scalar_record_node(child)) break :blk false;
            break :blk true;
        },
        else => false,
    };
}

fn append_wasm_type(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    ty: []const u8,
    structs: []const gc_representation.StructShape,
    layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
) !void {
    try gc_adapter.append_wasm_type_for_with_unions_and_arrays(allocator, out, ty, structs, layouts, payload_unions, managed_arrays);
}

fn append_fmt(allocator: std.mem.Allocator, out: *std.ArrayList(u8), comptime fmt: []const u8, args: anytype) !void {
    try generated_text.append_fmt(allocator, out, fmt, args);
}

fn append_lowered_wat_name(allocator: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8) !void {
    for (name) |ch| {
        if ((ch >= 'a' and ch <= 'z') or (ch >= 'A' and ch <= 'Z') or (ch >= '0' and ch <= '9')) {
            try out.append(allocator, std.ascii.toLower(ch));
        } else {
            try out.append(allocator, '_');
        }
    }
}

fn find_gc_layout(layouts: []const gc_layout.GcStructLayout, name: []const u8) ?gc_layout.GcStructLayout {
    for (layouts) |layout| if (std.mem.eql(u8, layout.name, name)) return layout;
    return null;
}

fn find_gc_payload_union(layouts: []const gc_layout.GcPayloadUnionLayout, name: []const u8) ?gc_layout.GcPayloadUnionLayout {
    for (layouts) |layout| if (std.mem.eql(u8, layout.source_ty, name)) return layout;
    return null;
}

fn collect_inline_payload_union_layout(tokens: []const lexer.Token, layout: codegen_union_layout.UnionLayout) ?gc_layout.GcPayloadUnionLayout {
    var unit_case: ?[]const u8 = null;
    var unit_tag: u32 = 0;
    var managed_case: ?[]const u8 = null;
    var managed_tag: u32 = 0;
    var managed_payload_index: u32 = 0;
    var scalar_case: ?[]const u8 = null;
    var scalar_tag: u32 = 0;
    var scalar_payload_index: u32 = 0;
    for (layout.branches) |branch| {
        if (branch.payload_len == 0) {
            if (unit_case != null) return null;
            unit_case = branch.ty;
            unit_tag = @intCast(branch.tag);
            continue;
        }
        if (branch.payload_len != 1 or branch.payload_start >= layout.payload_tys.len) return null;
        const payload_ty = layout.payload_tys[branch.payload_start];
        if (std.mem.eql(u8, payload_ty, "[u8]")) {
            if (managed_case != null) return null;
            managed_case = branch.ty;
            managed_tag = @intCast(branch.tag);
            managed_payload_index = @intCast(branch.payload_start);
            continue;
        }
        if (is_error_like_type(tokens, payload_ty)) {
            if (scalar_case != null) return null;
            scalar_case = branch.ty;
            scalar_tag = @intCast(branch.tag);
            scalar_payload_index = @intCast(branch.payload_start);
            continue;
        }
        return null;
    }
    if (managed_case == null or (unit_case == null and scalar_case == null)) return null;
    return .{
        .name = "do_union",
        .source_ty = layout.source_ty,
        .unit_case = unit_case orelse "",
        .managed_case = managed_case.?,
        .unit_tag = unit_tag,
        .managed_tag = managed_tag,
        .payload_tys = layout.payload_tys,
        .managed_payload_index = managed_payload_index,
        .scalar_case = scalar_case,
        .scalar_tag = scalar_tag,
        .scalar_payload_index = scalar_payload_index,
    };
}

fn is_gc_scalar_slot_type(tokens: []const lexer.Token, ty: []const u8, value_enums: []const ValueEnumDecl) bool {
    return type_name.is_core_wasm_scalar(ty) or is_error_like_type(tokens, ty) or value_enum_carrier(value_enums, ty) != null;
}

fn gc_scalar_slot_wasm_type(tokens: []const lexer.Token, ty: []const u8, value_enums: []const ValueEnumDecl) ?[]const u8 {
    if (type_name.is_core_wasm_scalar(ty)) return payload_wat.wasm_type(ty);
    if (is_error_like_type(tokens, ty)) return "i32";
    if (value_enum_carrier(value_enums, ty)) |carrier| return payload_wat.wasm_type(carrier);
    return null;
}

fn is_gc_scalar_union_layout(tokens: []const lexer.Token, layout: codegen_union_layout.UnionLayout) bool {
    if (layout.branches.len < 2) return false;
    for (layout.payload_tys) |payload_ty| {
        if (!is_gc_scalar_slot_type(tokens, payload_ty, &.{})) return false;
    }
    return true;
}

fn union_tag_local_name_from_locals(locals: []const codegen_model.Local, base: []const u8) ?[]const u8 {
    var suffix_buf: [32]u8 = undefined;
    const suffix = std.fmt.bufPrint(&suffix_buf, ".__union_tag", .{}) catch return null;
    for (locals) |local| {
        if (local.name.len != base.len + suffix.len) continue;
        if (!std.mem.startsWith(u8, local.name, base)) continue;
        if (!std.mem.eql(u8, local.name[base.len..], suffix)) continue;
        return local.name;
    }
    return null;
}

fn find_gc_field(layout: gc_layout.GcStructLayout, name: []const u8) ?gc_layout.GcFieldLayout {
    for (layout.fields) |field| if (std.mem.eql(u8, public_decl_name(field.name), name)) return field;
    return null;
}

fn append_root_point_name(point: gc_roots.RootPoint) []const u8 {
    return switch (point) {
        .local_bind => "local_bind",
        .overwrite => "overwrite",
        .branch_join => "branch_join",
        .loop_join => "loop_join",
        .return_value => "return_value",
        .suspend_frame => "suspend_frame",
        .resume_frame => "resume_frame",
        .cancel_frame => "cancel_frame",
        .terminal => "terminal",
    };
}

fn append_function_signature(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    func: FuncDecl,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
) !void {
    try append_fmt(allocator, out, "  (func ${[name]s}", .{ .name = func.name });
    for (func.params) |param| {
        if (param.callback != null) return error.UnsupportedGcSyncCallback;
        const param_ty = func_param_abi_type(param);
        if (is_inline_scalar_struct_type(structs, param_ty)) {
            try append_inline_scalar_param_signature(allocator, out, func.tokens, structs, value_enums, param.name, param_ty);
            continue;
        }
        if ((!is_supported_type_with_layouts(param_ty, structs, layouts, payload_unions, managed_arrays) and
            !is_gc_scalar_slot_type(func.tokens, param_ty, value_enums)) or std.mem.eql(u8, param_ty, "nil")) return error.UnsupportedGcSyncType;
        try append_fmt(allocator, out, " (param ${[name]s} ", .{ .name = param.name });
        if (gc_scalar_slot_wasm_type(func.tokens, param_ty, value_enums)) |wasm_ty| {
            try out.appendSlice(allocator, wasm_ty);
        } else {
            try append_wasm_type(allocator, out, param_ty, structs, layouts, payload_unions, managed_arrays);
        }
        try out.append(allocator, ')');
    }
    const result_payload_union = if (func.result_union) |union_layout|
        find_gc_payload_union(payload_unions, union_layout.source_ty)
    else
        null;
    if (result_payload_union) |payload_union| {
        try out.appendSlice(allocator, " (result ");
        try append_wasm_type(allocator, out, payload_union.source_ty, structs, layouts, payload_unions, managed_arrays);
        try out.append(allocator, ')');
    } else if (func.results.len > 1) {
        for (func.results) |result| {
            if (!is_bounded_multi_result_type_with_layouts(func.tokens, result, layouts, value_enums)) return error.UnsupportedGcSyncResult;
        }
        try out.appendSlice(allocator, " (result");
        for (func.results) |result| {
            try out.appendSlice(allocator, " ");
            if (gc_scalar_slot_wasm_type(func.tokens, result, value_enums)) |wasm_ty| {
                try out.appendSlice(allocator, wasm_ty);
            } else {
                try append_wasm_type(allocator, out, result, structs, layouts, payload_unions, managed_arrays);
            }
        }
        try out.append(allocator, ')');
    } else if (func.results.len == 1) {
        if ((!is_supported_type_with_layouts(func.results[0], structs, layouts, payload_unions, managed_arrays) and
            !is_gc_scalar_slot_type(func.tokens, func.results[0], value_enums)) or std.mem.eql(u8, func.results[0], "nil")) return error.UnsupportedGcSyncType;
        try out.appendSlice(allocator, " (result ");
        if (gc_scalar_slot_wasm_type(func.tokens, func.results[0], value_enums)) |wasm_ty| {
            try out.appendSlice(allocator, wasm_ty);
        } else {
            try append_wasm_type(allocator, out, func.results[0], structs, layouts, payload_unions, managed_arrays);
        }
        try out.append(allocator, ')');
    }
    try out.appendSlice(allocator, "\n");
}

fn append_inline_scalar_param_signature(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tokens: []const lexer.Token,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    base_name: []const u8,
    ty: []const u8,
) !void {
    const shape = for (structs) |candidate| {
        if (std.mem.eql(u8, candidate.name, ty)) break candidate;
    } else return error.UnsupportedGcSyncType;
    for (shape.fields) |field| {
        const field_name = try std.fmt.allocPrint(allocator, "{[base]s}.{[field]s}", .{
            .base = base_name,
            .field = public_decl_name(field.name),
        });
        defer allocator.free(field_name);
        if (is_inline_scalar_struct_type(structs, field.ty)) {
            try append_inline_scalar_param_signature(allocator, out, tokens, structs, value_enums, field_name, field.ty);
            continue;
        }
        const wasm_ty = gc_scalar_slot_wasm_type(tokens, field.ty, value_enums) orelse return error.UnsupportedGcSyncType;
        try append_fmt(allocator, out, " (param ${[name]s} {[wasm_ty]s})", .{ .name = field_name, .wasm_ty = wasm_ty });
    }
}

fn append_inline_scalar_param_locals(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    locals: *LocalSet,
    base_name: []const u8,
    ty: []const u8,
) !void {
    const shape = for (structs) |candidate| {
        if (std.mem.eql(u8, candidate.name, ty)) break candidate;
    } else return error.UnsupportedGcSyncType;
    _ = try locals.append_struct_local_with_origin(allocator, base_name, ty, false, .param_or_import);
    for (shape.fields) |field| {
        const field_name = try std.fmt.allocPrint(allocator, "{[base]s}.{[field]s}", .{
            .base = base_name,
            .field = public_decl_name(field.name),
        });
        try locals.owned_names.append(allocator, field_name);
        if (is_inline_scalar_struct_type(structs, field.ty)) {
            try append_inline_scalar_param_locals(allocator, tokens, structs, value_enums, locals, field_name, field.ty);
        } else if (gc_scalar_slot_wasm_type(tokens, field.ty, value_enums) != null) {
            try locals.append_borrowed_local_with_origin(allocator, field_name, field.ty, false, .param_or_import);
        } else {
            return error.UnsupportedGcSyncType;
        }
    }
}

fn append_func_params(
    allocator: std.mem.Allocator,
    func: FuncDecl,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    locals: *LocalSet,
) !void {
    for (func.params) |param| {
        if (param.callback != null) return error.UnsupportedGcSyncCallback;
        const param_ty = func_param_abi_type(param);
        if (is_inline_scalar_struct_type(structs, param_ty)) {
            try append_inline_scalar_param_locals(allocator, func.tokens, structs, value_enums, locals, param.name, param_ty);
        } else {
            try locals.append_borrowed_local_with_origin(allocator, param.name, param_ty, false, .param_or_import);
        }
    }
}

fn is_gc_union_component_local(locals: *const LocalSet, name: []const u8) bool {
    for (locals.union_locals.items) |union_local| {
        if (!std.mem.startsWith(u8, name, union_local.name)) continue;
        const suffix = name[union_local.name.len..];
        if (std.mem.startsWith(u8, suffix, ".__union_payload_") or std.mem.eql(u8, suffix, ".__union_tag")) return true;
    }
    return false;
}

fn is_gc_scalar_union_component_local(tokens: []const lexer.Token, locals: *const LocalSet, name: []const u8) bool {
    for (locals.union_locals.items) |union_local| {
        if (!is_gc_scalar_union_layout(tokens, union_local.layout)) continue;
        if (!std.mem.startsWith(u8, name, union_local.name)) continue;
        const suffix = name[union_local.name.len..];
        if (std.mem.startsWith(u8, suffix, ".__union_payload_") or std.mem.eql(u8, suffix, ".__union_tag")) return true;
    }
    return false;
}

fn append_gc_root_locals(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    locals: *const LocalSet,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
    out: *std.ArrayList(gc_roots.RootLocal),
) !void {
    for (locals.locals.items) |local| {
        if (is_unneeded_compiler_local(local.name)) continue;
        if (is_gc_union_component_local(locals, local.name)) continue;
        if ((!is_supported_type_with_layouts(local.ty, structs, layouts, payload_unions, managed_arrays) and
            !is_gc_scalar_slot_type(tokens, local.ty, value_enums)) or std.mem.eql(u8, local.ty, "nil")) return error.UnsupportedGcSyncType;
        if (is_gc_scalar_slot_type(tokens, local.ty, value_enums)) continue;
        const rep = (try gc_adapter.classify_admitted_type_with_layouts_and_unions_and_arrays(local.ty, structs, layouts, payload_unions, managed_arrays)).rep;
        try out.append(allocator, .{ .name = local.name, .rep = rep, .bind_at_entry = local.origin == .param_or_import });
    }
    for (locals.union_locals.items) |union_local| {
        if (is_gc_scalar_union_layout(tokens, union_local.layout)) continue;
        const rep = (try gc_adapter.classify_admitted_type_with_layouts_and_unions_and_arrays(union_local.layout.source_ty, structs, layouts, payload_unions, managed_arrays)).rep;
        try out.append(allocator, .{ .name = union_local.name, .rep = rep, .bind_at_entry = union_local.origin == .param_or_import });
    }
}

fn append_gc_locals(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    tokens: []const lexer.Token,
    locals: *const LocalSet,
    structs: []const gc_representation.StructShape,
    value_enums: []const ValueEnumDecl,
    layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
    gc_list_temps: GcListTemps,
) !void {
    for (locals.locals.items) |local| {
        const scalar_union_component = is_gc_scalar_union_component_local(tokens, locals, local.name);
        if (is_unneeded_compiler_local(local.name) and !scalar_union_component) continue;
        if (!local.emit_decl) continue;
        if (is_gc_union_component_local(locals, local.name)) {
            var keep_scalar_component = false;
            for (locals.union_locals.items) |union_local| {
                if (!is_gc_scalar_union_layout(tokens, union_local.layout)) continue;
                if (std.mem.startsWith(u8, local.name, union_local.name)) {
                    keep_scalar_component = true;
                    break;
                }
            }
            if (!keep_scalar_component) continue;
        }
        if ((!is_supported_type_with_layouts(local.ty, structs, layouts, payload_unions, managed_arrays) and
            !is_gc_scalar_slot_type(tokens, local.ty, value_enums)) or std.mem.eql(u8, local.ty, "nil")) return error.UnsupportedGcSyncType;
        try append_fmt(allocator, out, INDENT ++ "(local ${[name]s} ", .{ .name = local.name });
        if (gc_scalar_slot_wasm_type(tokens, local.ty, value_enums)) |wasm_ty| {
            try out.appendSlice(allocator, wasm_ty);
        } else {
            try append_wasm_type(allocator, out, local.ty, structs, layouts, payload_unions, managed_arrays);
        }
        try out.appendSlice(allocator, ")\n");
    }
    for (locals.union_locals.items) |union_local| {
        if (is_gc_scalar_union_layout(tokens, union_local.layout)) continue;
        if (!is_supported_type_with_layouts(union_local.layout.source_ty, structs, layouts, payload_unions, managed_arrays)) return error.UnsupportedGcSyncType;
        try append_fmt(allocator, out, INDENT ++ "(local ${[name]s} ", .{ .name = union_local.name });
        try append_wasm_type(allocator, out, union_local.layout.source_ty, structs, layouts, payload_unions, managed_arrays);
        try out.appendSlice(allocator, ")\n");
    }
    for (layouts) |layout| {
        if (is_inline_gc_layout(layout)) continue;
        try out.appendSlice(allocator, INDENT ++ "(local $__gc_nested_");
        try append_lowered_wat_name(allocator, out, layout.name);
        try out.appendSlice(allocator, " (ref null $");
        try append_lowered_wat_name(allocator, out, layout.name);
        try out.appendSlice(allocator, "))\n");
    }
    try append_fmt(allocator, out, "    (local ${[bytes_next_name]s} (ref null $do_u8))\n", .{ .bytes_next_name = gc_list_temps.bytes_next_name });
    for (gc_layout.scalar_array_specs, 0..) |spec, index| {
        if (gc_list_temps.has_scalar_arrays[index]) {
            try append_fmt(allocator, out, "    (local ${[index]s} (ref null {[array_name]s}))\n", .{ .index = gc_list_temps.scalar_next_names[index], .array_name = spec.array_name });
        }
    }
    for (managed_arrays, 0..) |managed_array, index| {
        try append_fmt(allocator, out, "    (local ${[index]s} (ref null {[array_name]s}))\n", .{ .index = gc_list_temps.managed_next_names[index], .array_name = managed_array.array_name });
    }
    try append_fmt(allocator, out, "    (local ${[length_name]s} i32)\n", .{ .length_name = gc_list_temps.length_name });

    const batch_value_types = gc_batch_set_value_types(tokens, locals.locals.items);
    if (batch_value_types.bytes) {
        try append_fmt(allocator, out, "    (local ${[name]s} i32)\n", .{ .name = gc_list_temps.bytes_value_name });
    }
    for (gc_layout.scalar_array_specs, 0..) |spec, index| {
        if (!batch_value_types.scalar[index]) continue;
        const wasm_ty = gc_scalar_slot_wasm_type(tokens, spec.elem_ty, value_enums) orelse return error.UnsupportedGcSyncType;
        try append_fmt(allocator, out, "    (local ${[name]s} {[type]s})\n", .{
            .name = gc_list_temps.scalar_value_names[index],
            .type = wasm_ty,
        });
    }

    var needs_numeric_select_temps = false;
    var token_idx: usize = 0;
    while (token_idx + 2 < tokens.len) : (token_idx += 1) {
        if (!tok_eq(tokens[token_idx], "@") or tokens[token_idx + 1].kind != .ident or
            !codegen_names.is_memory_load_name(tokens[token_idx + 1].lexeme)) continue;
        try append_fmt(allocator, out, "    (local $__gc_load_bytes_{[index]d} (ref null $do_u8))\n", .{ .index = token_idx });
        try append_fmt(allocator, out, "    (local $__gc_load_offset_{[index]d} i32)\n", .{ .index = token_idx });
    }
    token_idx = 0;
    while (token_idx + 1 < tokens.len) : (token_idx += 1) {
        if (!tok_eq(tokens[token_idx], "@") or tokens[token_idx + 1].kind != .ident) continue;
        if (tok_eq(tokens[token_idx + 1], "abs") or tok_eq(tokens[token_idx + 1], "min") or tok_eq(tokens[token_idx + 1], "max")) {
            needs_numeric_select_temps = true;
            break;
        }
    }
    if (needs_numeric_select_temps) {
        try append_static_local(allocator, out, "__gc_numeric_i32_abs", "i32");
        try append_static_local(allocator, out, "__gc_numeric_i64_abs", "i64");
        try append_static_local(allocator, out, "__gc_numeric_i32_left", "i32");
        try append_static_local(allocator, out, "__gc_numeric_i32_right", "i32");
        try append_static_local(allocator, out, "__gc_numeric_i64_left", "i64");
        try append_static_local(allocator, out, "__gc_numeric_i64_right", "i64");
    }
}

fn append_static_local(allocator: std.mem.Allocator, out: *std.ArrayList(u8), name: []const u8, wasm_ty: []const u8) !void {
    try generated_text.append_fmt(allocator, out, "    (local ${[name]s} {[wasm_ty]s})\n", .{ .name = name, .wasm_ty = wasm_ty });
}

fn append_conditional_defer_locals(allocator: std.mem.Allocator, out: *std.ArrayList(u8), tokens: []const lexer.Token, start_idx: usize, end_idx: usize) !void {
    var i = start_idx;
    while (i < end_idx) : (i += 1) {
        if (!tok_eq(tokens[i], "defer")) continue;
        const stmt_end = find_stmt_end(tokens, i, end_idx);
        if (stmt_end <= i) continue;
        if (conditional_defer_range(tokens, i, stmt_end) == null) continue;
        const flag_name = try conditional_defer_flag_name(allocator, i);
        defer allocator.free(flag_name);
        try append_fmt(allocator, out, INDENT ++ "(local ${[name]s} i32)\n", .{ .name = flag_name });
    }
}

fn is_inline_gc_layout(layout: gc_layout.GcStructLayout) bool {
    if (layout.fields.len == 0) return false;
    for (layout.fields) |field| {
        if (field.rep != .inline_value) return false;
    }
    return true;
}

fn is_unneeded_compiler_local(name: []const u8) bool {
    // The shared body collector still reserves legacy storage/packing temps.
    // GC emission does not use them, but collection-loop locals are emitted by
    // the GC body emitter and must remain declared here.
    return codegen_context.is_compiler_local_name(name) and
        !std.mem.startsWith(u8, name, "__loop_") and
        !std.mem.startsWith(u8, name, "__field_");
}

const GcBatchSetValueTypes = struct {
    bytes: bool,
    scalar: [gc_layout.scalar_array_specs.len]bool,
};

fn gc_batch_set_value_types(tokens: []const lexer.Token, locals: []const codegen_model.Local) GcBatchSetValueTypes {
    var result: GcBatchSetValueTypes = .{ .bytes = false, .scalar = @splat(false) };
    var token_idx: usize = 0;
    while (token_idx + 2 < tokens.len) : (token_idx += 1) {
        if (!tok_eq(tokens[token_idx], "@") or !tok_eq(tokens[token_idx + 1], "set") or
            !tok_eq(tokens[token_idx + 2], "(")) continue;
        const close_idx = find_matching_in_range(tokens, token_idx + 2, "(", ")", tokens.len) catch continue;
        const target_start = token_idx + 3;
        const target_end = find_arg_end(tokens, target_start, close_idx);
        if (target_end != target_start + 1 or tokens[target_start].kind != .ident or
            target_end + 2 >= close_idx or !tok_eq(tokens[target_end + 1], ".") or
            !tok_eq(tokens[target_end + 2], "{")) continue;
        const selector_close = find_matching_in_range(tokens, target_end + 2, "{", "}", close_idx) catch continue;
        const selector_end = find_arg_end(tokens, target_end + 1, close_idx);
        if (selector_close + 1 != selector_end) continue;
        const list_ty = find_local_type(locals, tokens[target_start].lexeme) orelse continue;
        if (std.mem.eql(u8, list_ty, "[u8]")) {
            result.bytes = true;
            continue;
        }
        for (gc_layout.scalar_array_specs, 0..) |spec, index| {
            if (std.mem.eql(u8, list_ty, spec.list_ty)) result.scalar[index] = true;
        }
    }
    return result;
}

fn choose_gc_list_temps(
    allocator: std.mem.Allocator,
    locals: []const codegen_model.Local,
    scalar_arrays: [gc_layout.scalar_array_specs.len]bool,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
) !GcListTemps {
    var suffix: usize = 0;
    while (true) : (suffix += 1) {
        const bytes_next_name = if (suffix == 0)
            try allocator.dupe(u8, "__gc_list_next")
        else
            try std.fmt.allocPrint(allocator, "__gc_list_next_{d}", .{suffix});
        errdefer allocator.free(bytes_next_name);
        const bytes_value_name = if (suffix == 0)
            try allocator.dupe(u8, "__gc_set_u8_value")
        else
            try std.fmt.allocPrint(allocator, "__gc_set_u8_value_{d}", .{suffix});
        errdefer allocator.free(bytes_value_name);
        var scalar_next_names: [gc_layout.scalar_array_specs.len][]u8 = undefined;
        var allocated: usize = 0;
        errdefer for (scalar_next_names[0..allocated]) |name| allocator.free(name);
        for (gc_layout.scalar_array_specs, 0..) |spec, index| {
            scalar_next_names[index] = if (suffix == 0)
                try std.fmt.allocPrint(allocator, "__gc_{s}_list_next", .{spec.elem_ty})
            else
                try std.fmt.allocPrint(allocator, "__gc_{s}_list_next_{d}", .{ spec.elem_ty, suffix });
            allocated += 1;
        }
        var scalar_value_names: [gc_layout.scalar_array_specs.len][]u8 = undefined;
        var value_allocated: usize = 0;
        errdefer for (scalar_value_names[0..value_allocated]) |name| allocator.free(name);
        for (gc_layout.scalar_array_specs, 0..) |spec, index| {
            scalar_value_names[index] = if (suffix == 0)
                try std.fmt.allocPrint(allocator, "__gc_set_{s}_value", .{spec.elem_ty})
            else
                try std.fmt.allocPrint(allocator, "__gc_set_{s}_value_{d}", .{ spec.elem_ty, suffix });
            value_allocated += 1;
        }
        const managed_next_names = try allocator.alloc([]u8, managed_arrays.len);
        var managed_allocated: usize = 0;
        errdefer {
            for (managed_next_names[0..managed_allocated]) |name| allocator.free(name);
            allocator.free(managed_next_names);
        }
        for (managed_arrays, 0..) |_, index| {
            managed_next_names[index] = if (suffix == 0)
                try std.fmt.allocPrint(allocator, "__gc_managed_list_next_{d}", .{index})
            else
                try std.fmt.allocPrint(allocator, "__gc_managed_list_next_{d}_{d}", .{ index, suffix });
            managed_allocated += 1;
        }
        const length_name = if (suffix == 0)
            try allocator.dupe(u8, "__gc_list_length")
        else
            try std.fmt.allocPrint(allocator, "__gc_list_length_{d}", .{suffix});
        errdefer allocator.free(length_name);
        var collision = has_wat_local_name(locals, bytes_next_name) or has_wat_local_name(locals, bytes_value_name) or
            has_wat_local_name(locals, length_name);
        for (scalar_next_names) |name| collision = collision or has_wat_local_name(locals, name);
        for (scalar_value_names) |name| collision = collision or has_wat_local_name(locals, name);
        for (managed_next_names) |name| collision = collision or has_wat_local_name(locals, name);
        if (!collision) {
            return .{
                .bytes_next_name = bytes_next_name,
                .bytes_value_name = bytes_value_name,
                .scalar_next_names = scalar_next_names,
                .scalar_value_names = scalar_value_names,
                .has_scalar_arrays = scalar_arrays,
                .managed_next_names = managed_next_names,
                .length_name = length_name,
            };
        }
        allocator.free(bytes_next_name);
        allocator.free(bytes_value_name);
        for (scalar_next_names) |name| allocator.free(name);
        for (scalar_value_names) |name| allocator.free(name);
        for (managed_next_names) |name| allocator.free(name);
        allocator.free(managed_next_names);
        allocator.free(length_name);
    }
}

fn has_wat_local_name(locals: []const codegen_model.Local, name: []const u8) bool {
    for (locals) |local| if (std.mem.eql(u8, local.name, name)) return true;
    return false;
}

fn emit_func(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    func: FuncDecl,
    functions: []const FuncDecl,
    base_ctx: CodegenContext,
    gc_structs: []const gc_representation.StructShape,
    gc_layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
    scalar_arrays: [gc_layout.scalar_array_specs.len]bool,
    gc_host_route: ?*const GcSyncHostWitRoute,
    allow_text_len: bool,
) !void {
    try append_function_signature(allocator, out, func, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays);
    var func_ctx = base_ctx;
    func_ctx.type_bindings = func.type_bindings;
    func_ctx.callback_bindings = func.callback_bindings;
    var locals = LocalSet{};
    defer locals.deinit(allocator);
    try append_func_params(allocator, func, gc_structs, base_ctx.value_enums, &locals);
    try codegen_body.collect_body_locals(allocator, func.tokens, func.body_start, func.body_end, func_ctx, &locals);
    const gc_list_temps = try choose_gc_list_temps(allocator, locals.locals.items, scalar_arrays, managed_arrays);
    defer gc_list_temps.deinit(allocator);

    var root_locals = std.ArrayList(gc_roots.RootLocal).empty;
    defer root_locals.deinit(allocator);
    try append_gc_root_locals(allocator, func.tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, &root_locals);
    const root_plan = try gc_roots.build_root_plan(allocator, root_locals.items, .synchronous);
    defer gc_roots.deinit_root_plan(allocator, root_plan);

    try append_gc_locals(allocator, out, func.tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, gc_list_temps);
    try append_conditional_defer_locals(allocator, out, func.tokens, func.body_start, func.body_end);
    for (root_plan.slots) |slot| {
        if (slot.bind_at_entry) try append_fmt(allocator, out, "    ;; gc-root {[point]s} ${[name]s}\n", .{ .point = append_root_point_name(slot.point), .name = slot.name });
    }

    var loop_stack = std.ArrayList(GcLoopFrame).empty;
    defer loop_stack.deinit(allocator);
    var emitter = BodyEmitter{ .allocator = allocator, .tokens = func.tokens, .functions = functions, .gc_structs = gc_structs, .gc_layouts = gc_layouts, .gc_payload_unions = payload_unions, .gc_managed_arrays = managed_arrays, .locals = &locals, .result_tys = func.results, .result_items = func.result_items, .result_struct = func.result_struct, .ctx = func_ctx, .out = out, .gc_list_temps = gc_list_temps, .loop_stack = &loop_stack, .gc_host_route = gc_host_route, .allow_text_len = allow_text_len };
    var deferred = std.ArrayList(DeferredCall).empty;
    defer deferred.deinit(allocator);
    if (func.arrow) {
        if (emitter.scalar_union_result_layout()) |union_layout| {
            try emitter.emit_scalar_union_result_values(func.body_start, func.body_end, union_layout);
            try out.appendSlice(allocator, "    return\n");
        } else if (emitter.has_inline_scalar_struct_result()) {
            try emitter.emit_inline_struct_result_values(func.body_start, func.body_end, func.result_struct.?);
            try out.appendSlice(allocator, "    return\n");
        } else if (func.results.len > 1) {
            try emitter.emit_multi_result_return(func.body_start, func.body_end);
        } else {
            if (func.results.len != 1) return error.UnsupportedGcSyncResult;
            _ = try emitter.emit_expr(func.body_start, func.body_end, func.results[0]);
            try out.appendSlice(allocator, "    return\n");
        }
    } else {
        const result_ty = if (func.result_union) |union_layout| union_layout.source_ty else if (func.results.len == 1) func.results[0] else null;
        const saw_return = try emitter.emit_body(func.body_start, func.body_end, result_ty, &deferred, true);
        if (result_ty != null and !saw_return) try out.appendSlice(allocator, "    unreachable\n");
    }
    try out.appendSlice(allocator, "  )\n");
}

fn emit_test_func(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(u8),
    test_decl: TestDecl,
    index: usize,
    tokens: []const lexer.Token,
    functions: []const FuncDecl,
    base_ctx: CodegenContext,
    gc_structs: []const gc_representation.StructShape,
    gc_layouts: []const gc_layout.GcStructLayout,
    payload_unions: []const gc_layout.GcPayloadUnionLayout,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
    scalar_arrays: [gc_layout.scalar_array_specs.len]bool,
    gc_host_route: ?*const GcSyncHostWitRoute,
    allow_text_len: bool,
) !void {
    try wat_function_body.emit_compiled_test_open(allocator, out, index, test_decl.name_lexeme);

    var locals = LocalSet{};
    defer locals.deinit(allocator);
    try codegen_body.collect_body_locals(allocator, tokens, test_decl.body_start, test_decl.body_end, base_ctx, &locals);
    const gc_list_temps = try choose_gc_list_temps(allocator, locals.locals.items, scalar_arrays, managed_arrays);
    defer gc_list_temps.deinit(allocator);

    var root_locals = std.ArrayList(gc_roots.RootLocal).empty;
    defer root_locals.deinit(allocator);
    try append_gc_root_locals(allocator, tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, &root_locals);
    const root_plan = try gc_roots.build_root_plan(allocator, root_locals.items, .synchronous);
    defer gc_roots.deinit_root_plan(allocator, root_plan);

    try append_gc_locals(allocator, out, tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, gc_list_temps);
    try append_conditional_defer_locals(allocator, out, tokens, test_decl.body_start, test_decl.body_end);
    for (root_plan.slots) |slot| {
        if (slot.bind_at_entry) try append_fmt(allocator, out, "    ;; gc-root {[point]s} ${[name]s}\n", .{ .point = append_root_point_name(slot.point), .name = slot.name });
    }

    var loop_stack = std.ArrayList(GcLoopFrame).empty;
    defer loop_stack.deinit(allocator);
    var emitter = BodyEmitter{
        .allocator = allocator,
        .tokens = tokens,
        .functions = functions,
        .gc_structs = gc_structs,
        .gc_layouts = gc_layouts,
        .gc_payload_unions = payload_unions,
        .gc_managed_arrays = managed_arrays,
        .locals = &locals,
        .result_tys = &.{},
        .result_items = &.{},
        .result_struct = null,
        .ctx = base_ctx,
        .out = out,
        .gc_list_temps = gc_list_temps,
        .loop_stack = &loop_stack,
        .gc_host_route = gc_host_route,
        .allow_text_len = allow_text_len,
    };
    var deferred = std.ArrayList(DeferredCall).empty;
    defer deferred.deinit(allocator);
    _ = try emitter.emit_body(test_decl.body_start, test_decl.body_end, null, &deferred, true);
    try out.appendSlice(allocator, "    unreachable\n");
    try wat_function_body.emit_func_close(allocator, out);
    try wat_function_body.emit_compiled_test_export(allocator, out, index);
}

fn emit_start(allocator: std.mem.Allocator, out: *std.ArrayList(u8), tokens: []const lexer.Token, functions: []const FuncDecl, base_ctx: CodegenContext, gc_structs: []const gc_representation.StructShape, gc_layouts: []const gc_layout.GcStructLayout, payload_unions: []const gc_layout.GcPayloadUnionLayout, managed_arrays: []const gc_layout.GcManagedArrayLayout, scalar_arrays: [gc_layout.scalar_array_specs.len]bool, gc_host_route: ?*const GcSyncHostWitRoute, allow_text_len: bool) !void {
    const start_idx = find_start_func(tokens) orelse return;
    const close_params = try find_matching(tokens, start_idx + 1, "(", ")");
    const open_body = find_top_level_block_open(tokens, close_params + 1, tokens.len) orelse return error.UnsupportedGcSyncControl;
    const close_body = try find_matching(tokens, open_body, "{", "}");

    var locals = LocalSet{};
    defer locals.deinit(allocator);
    try codegen_body.collect_body_locals(allocator, tokens, open_body + 1, close_body, base_ctx, &locals);
    for (locals.struct_locals.items) |local| {
        if (type_name.is_tuple_type_name(local.ty) and !tuple_local_is_if_initialized(tokens, local.name)) {
            return error.UnknownGcSyncLocal;
        }
    }
    const gc_list_temps = try choose_gc_list_temps(allocator, locals.locals.items, scalar_arrays, managed_arrays);
    defer gc_list_temps.deinit(allocator);
    var root_locals = std.ArrayList(gc_roots.RootLocal).empty;
    defer root_locals.deinit(allocator);
    try append_gc_root_locals(allocator, tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, &root_locals);
    const root_plan = try gc_roots.build_root_plan(allocator, root_locals.items, .synchronous);
    defer gc_roots.deinit_root_plan(allocator, root_plan);

    try out.appendSlice(allocator, "  (func $_start\n");
    try append_gc_locals(allocator, out, tokens, &locals, gc_structs, base_ctx.value_enums, gc_layouts, payload_unions, managed_arrays, gc_list_temps);
    try append_conditional_defer_locals(allocator, out, tokens, open_body + 1, close_body);
    for (root_plan.slots) |slot| if (slot.bind_at_entry) try append_fmt(allocator, out, "    ;; gc-root {[point]s} ${[name]s}\n", .{ .point = append_root_point_name(slot.point), .name = slot.name });
    var loop_stack = std.ArrayList(GcLoopFrame).empty;
    defer loop_stack.deinit(allocator);
    var emitter = BodyEmitter{ .allocator = allocator, .tokens = tokens, .functions = functions, .gc_structs = gc_structs, .gc_layouts = gc_layouts, .gc_payload_unions = payload_unions, .gc_managed_arrays = managed_arrays, .locals = &locals, .result_tys = &.{}, .result_items = &.{}, .result_struct = null, .ctx = base_ctx, .out = out, .gc_list_temps = gc_list_temps, .loop_stack = &loop_stack, .gc_host_route = gc_host_route, .allow_text_len = allow_text_len };
    var deferred = std.ArrayList(DeferredCall).empty;
    defer deferred.deinit(allocator);
    _ = try emitter.emit_body(open_body + 1, close_body, null, &deferred, true);
    try generated_text.append_block(allocator, out, 2,
        \\  )
        \\  (export "_start" (func $_start))
        \\
    );
}

fn tuple_local_is_if_initialized(tokens: []const lexer.Token, local_name: []const u8) bool {
    var i: usize = 0;
    while (i < tokens.len) : (i += 1) {
        if (!codegen_tokens.is_line_start(tokens, i) or tokens[i].kind != .ident or
            !std.mem.eql(u8, tokens[i].lexeme, local_name)) continue;
        const stmt_end = find_stmt_end(tokens, i, tokens.len);
        const eq_idx = find_top_level_token(tokens, i + 1, stmt_end, "=") orelse continue;
        if (eq_idx <= i + 1 or eq_idx + 1 >= stmt_end) continue;
        if (tok_eq(tokens[eq_idx + 1], "if")) return true;
    }
    return false;
}

fn emit_gc_wat_for_supported_program_with_tests(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
    test_decls: []const TestDecl,
    gc_host_route: ?*const GcSyncHostWitRoute,
    allow_text_len: bool,
) ![]u8 {
    // Generic instance collection walks nested field-reflection bodies through
    // the late-bound collector callbacks. The production GC API can be called
    // directly, so install the two collection hooks at this boundary instead
    // of relying on the legacy pipeline's global setup side effect.
    codegen_callbacks.install_collect_body_locals(codegen_body.collect_body_locals);
    codegen_callbacks.install_collect_body_locals_with_mode(codegen_body.collect_body_locals_with_mode);
    if (tokens.len == 0) return error.UnsupportedGcSyncProgram;
    if (module_graph) |graph| {
        // Component/WIT and host bindings need their canonical ABI marshalling
        // path. Plain synchronous `@lib` imports remain admitted below. The
        // compiled-test route additionally admits only env scalar host imports
        // so module-scoped host alias tests retain their existing contract;
        // production builds still fail closed at this boundary.
        const root = if (test_decls.len == 0) codegen_imports.ReachabilityRoot.start else codegen_imports.ReachabilityRoot.tests;
        if (try codegen_imports.graph_has_reachable_host_or_wit_binding(allocator, tokens, graph, root) and
            gc_host_route == null and test_decls.len == 0)
        {
            return error.UnsupportedGcSyncModuleGraph;
        }
    }
    if (gc_host_route != null and !tokens_have_host_func_binding(tokens)) return error.UnsupportedGcSyncModuleGraph;

    var structs = std.ArrayList(StructDecl).empty;
    defer {
        codegen_model.free_struct_decls(allocator, structs.items);
        structs.deinit(allocator);
    }
    try codegen_collect_structs.collect_struct_decls(allocator, tokens, &structs);
    if (module_graph) |graph| {
        try codegen_collect_structs.collect_imported_struct_decls(allocator, tokens, graph, &structs);
    }
    var resource_names = std.ArrayList([]const u8).empty;
    defer resource_names.deinit(allocator);
    collect_wasi_resource_names(allocator, tokens, &resource_names) catch return error.UnsupportedGcSyncAggregate;
    var source_struct_layouts = std.ArrayList(StructLayout).empty;
    defer {
        codegen_model.free_struct_layouts(allocator, source_struct_layouts.items);
        source_struct_layouts.deinit(allocator);
    }
    try codegen_collect_structs.collect_struct_layouts(allocator, structs.items, &source_struct_layouts);
    const struct_layouts = source_struct_layouts.items;
    var payload_enums = std.ArrayList(PayloadEnumDecl).empty;
    defer {
        codegen_model.free_payload_enum_decls(allocator, payload_enums.items);
        payload_enums.deinit(allocator);
    }
    try codegen_collect_declarations.collect_payload_enum_decls(allocator, tokens, &payload_enums);
    if (module_graph) |graph| {
        try codegen_collect_declarations.collect_imported_payload_enum_decls(allocator, tokens, graph, &payload_enums);
    }
    var value_enums = std.ArrayList(ValueEnumDecl).empty;
    defer {
        codegen_model.free_value_enum_decls(allocator, value_enums.items);
        value_enums.deinit(allocator);
    }
    try codegen_collect_declarations.collect_value_enum_decls(allocator, tokens, &value_enums);
    if (module_graph) |graph| {
        try codegen_collect_declarations.collect_imported_value_enum_decls(allocator, tokens, graph, &value_enums);
    }
    var functions = std.ArrayList(FuncDecl).empty;
    defer {
        codegen_model.free_func_decls(allocator, functions.items);
        functions.deinit(allocator);
    }
    const imported_alias_ctx: ?ImportedAliasContext = if (module_graph) |graph|
        if (find_root_module_index(graph.modules, tokens)) |idx| ImportedAliasContext{ .graph = graph, .module_idx = idx } else null
    else
        null;
    try codegen_collect_functions.collect_gc_sync_func_decls(allocator, tokens, structs.items, struct_layouts, payload_enums.items, imported_alias_ctx, &functions);
    if (module_graph) |graph| {
        try codegen_collect_functions.collect_direct_gc_sync_imported_func_decls(
            allocator,
            tokens,
            graph,
            structs.items,
            struct_layouts,
            payload_enums.items,
            if (test_decls.len == 0) codegen_imports.ReachabilityRoot.start else codegen_imports.ReachabilityRoot.tests,
            &functions,
        );
    }
    var generic_string_data = StringDataContext{};
    defer generic_string_data.deinit(allocator);
    const generic_result = if (test_decls.len != 0)
        codegen_gc_generics.collect_generic_func_instances_for_tests(
            allocator,
            tokens,
            test_decls,
            structs.items,
            value_enums.items,
            payload_enums.items,
            struct_layouts,
            &.{},
            &.{},
            &generic_string_data,
            &.{},
            imported_alias_ctx,
            &functions,
        )
    else
        codegen_gc_generics.collect_generic_func_instances_for_start(
            allocator,
            tokens,
            structs.items,
            value_enums.items,
            payload_enums.items,
            struct_layouts,
            &.{},
            &.{},
            &generic_string_data,
            &.{},
            imported_alias_ctx,
            &functions,
        );
    generic_result catch |err| switch (err) {
        // The generic collector also prepares payload-enum parameter locals.
        // A malformed payload is therefore observed here before the typed GC
        // union gate below. Preserve the public GC boundary and distinguish
        // the generic-substitution case from an ordinary malformed union.
        error.NoMatchingCall => {
            for (functions.items) |func| {
                if (func.is_generic_template) return error.UnsupportedGcSyncGenericUnion;
            }
            return error.UnsupportedGcSyncUnionPayload;
        },
        else => return err,
    };
    try materialize_gc_generic_struct_decls(allocator, &structs, functions.items);

    var gc_decl_view = std.ArrayList(StructDecl).empty;
    defer gc_decl_view.deinit(allocator);
    for (structs.items) |decl| {
        if (decl.type_params.len == 0) try gc_decl_view.append(allocator, decl);
    }
    const gc_structs = try gc_model_adapter.collect_struct_shapes(allocator, gc_decl_view.items);
    defer gc_model_adapter.deinit_struct_shapes(allocator, gc_structs);
    var gc_layouts = std.ArrayList(gc_layout.GcStructLayout).empty;
    defer {
        for (gc_layouts.items) |layout| gc_model_adapter.deinit_struct_layout(allocator, layout);
        gc_layouts.deinit(allocator);
    }
    for (gc_decl_view.items) |decl| {
        const layout = gc_model_adapter.collect_struct_layout(allocator, decl, gc_decl_view.items, resource_names.items) catch |err| switch (err) {
            error.ResourceInManagedAggregate, error.UnsupportedGcAggregate, error.UnknownType => return error.UnsupportedGcSyncAggregate,
            else => return err,
        };
        if (layout.fields.len == 0) return error.UnsupportedGcSyncAggregate;
        try gc_layouts.append(allocator, layout);
    }
    var managed_arrays = std.ArrayList(gc_layout.GcManagedArrayLayout).empty;
    defer managed_arrays.deinit(allocator);
    defer gc_layout.deinit_managed_array_layouts(allocator, managed_arrays.items);
    try collect_gc_managed_array_layouts(allocator, tokens, functions.items, gc_structs, gc_layouts.items, &managed_arrays);
    for (functions.items) |func| {
        if (!func.is_generic_template and func.type_bindings.len != 0) {
            try validate_gc_sync_generic_bindings(func, gc_structs, gc_layouts.items, resource_names.items, payload_enums.items, managed_arrays.items);
        }
    }
    var payload_unions = std.ArrayList(gc_layout.GcPayloadUnionLayout).empty;
    defer payload_unions.deinit(allocator);
    for (payload_enums.items) |decl| {
        const payload_union = gc_layout.collect_payload_union_layout(decl.name, decl.cases) catch |err| switch (err) {
            error.UnsupportedGcSyncUnionArms => return error.UnsupportedGcSyncUnionArms,
            error.UnsupportedGcSyncUnionPayload => return error.UnsupportedGcSyncUnionPayload,
        };
        try payload_unions.append(allocator, payload_union);
    }
    for (functions.items) |func| {
        if (func.result_union) |union_layout| {
            if (collect_inline_payload_union_layout(func.tokens, union_layout)) |payload_union| {
                var already_present = false;
                for (payload_unions.items) |existing| {
                    if (std.mem.eql(u8, existing.source_ty, payload_union.source_ty)) {
                        already_present = true;
                        break;
                    }
                    if (std.mem.eql(u8, existing.name, payload_union.name)) return error.UnsupportedGcSyncUnionArms;
                }
                if (!already_present) try payload_unions.append(allocator, payload_union);
            }
        }
    }
    for (functions.items, 0..) |func, idx| {
        if (func.is_generic_template) continue;
        for (functions.items[0..idx]) |previous| {
            if (std.mem.eql(u8, previous.name, func.name)) return error.UnsupportedGcSyncOverload;
        }
        if (func.is_async or func.contains_await) return error.UnsupportedGcSyncAsync;
        for (func.params) |param| {
            if (is_tuple_storage_type(param.ty)) return error.UnsupportedGcSyncTupleStorage;
            if (std.mem.eql(u8, param.ty, "nil") or
                (!is_supported_type_with_layouts(param.ty, gc_structs, gc_layouts.items, payload_unions.items, managed_arrays.items) and
                    !is_gc_scalar_slot_type(func.tokens, param.ty, value_enums.items))) return error.UnsupportedGcSyncType;
        }
        for (func.results) |result| {
            if (is_tuple_storage_type(result)) return error.UnsupportedGcSyncTupleStorage;
            if (std.mem.eql(u8, result, "nil") or
                (!is_supported_type_with_layouts(result, gc_structs, gc_layouts.items, payload_unions.items, managed_arrays.items) and
                    !is_gc_scalar_slot_type(func.tokens, result, value_enums.items))) return error.UnsupportedGcSyncType;
        }
        try validate_gc_sync_tuple_admission(func);
    }
    for (functions.items) |template| {
        if (!template.is_generic_template) continue;
        var resolved = false;
        for (functions.items) |func| {
            if (!func.is_generic_template and func.type_bindings.len != 0 and
                std.mem.eql(u8, func.source_name, template.source_name))
            {
                resolved = true;
                break;
            }
        }
        if (!resolved) return error.UnsupportedGcSyncGenericUnresolved;
    }
    if (resource_names.items.len != 0) return error.UnsupportedGcSyncAggregate;

    const has_linear_memory_intrinsic = program_uses_linear_memory_intrinsic(tokens, module_graph);
    const has_linear_memory_grow = program_uses_linear_memory_grow(tokens, module_graph);

    var reachable_core_import_modules = std.ArrayList([]const lexer.Token).empty;
    defer reachable_core_import_modules.deinit(allocator);
    for (functions.items) |func| {
        if (module_tokens_equal(func.tokens, tokens)) continue;
        try reachable_core_import_modules.append(allocator, func.tokens);
    }

    var core_imports = std.ArrayList(CoreImport).empty;
    defer {
        codegen_core_imports.free_core_imports(allocator, core_imports.items);
        core_imports.deinit(allocator);
    }
    try codegen_core_imports.collect_for_program(
        allocator,
        tokens,
        module_graph,
        reachable_core_import_modules.items,
        &core_imports,
    );

    var env_host_imports = std.ArrayList(HostImport).empty;
    defer {
        codegen_host_imports.free_host_imports(allocator, env_host_imports.items);
        env_host_imports.deinit(allocator);
    }
    if (test_decls.len != 0) {
        try codegen_host_imports.collect_env_host_imports(allocator, tokens, &env_host_imports);
        if (module_graph) |graph| {
            try codegen_host_imports.collect_env_host_imports_from_modules(
                allocator,
                graph.modules,
                tokens,
                &env_host_imports,
            );
        }
        for (env_host_imports.items) |host| {
            if (!is_gc_sync_scalar_env_host_import(host)) return error.UnsupportedGcSyncModuleGraph;
        }
    }

    var string_data = StringDataContext{};
    defer string_data.deinit(allocator);
    const base_ctx = CodegenContext{
        .functions = functions.items,
        .structs = structs.items,
        .struct_layouts = struct_layouts,
        .value_enums = value_enums.items,
        .payload_enums = payload_enums.items,
        .host_imports = if (gc_host_route) |route|
            if (env_host_imports.items.len == 0)
                @as([]const codegen_model.HostImport, &.{route.host_import})
            else
                env_host_imports.items
        else
            env_host_imports.items,
        .core_imports = core_imports.items,
        .wasi_imports = &.{},
        .string_data = &string_data,
        .entry_tokens = tokens,
        .modules = if (module_graph) |graph| @as([]const imports.ModuleRecord, graph.modules) else &.{},
        .imported_alias_ctx = imported_alias_ctx,
        .gc_sync = true,
    };

    var out = std.ArrayList(u8).empty;
    errdefer out.deinit(allocator);
    try out.appendSlice(allocator, "(module\n");
    try append_fmt(allocator, &out, "  ;; gc-sync source_len={[source_len]d} token_count={[token_count]d}\n", .{ .source_len = program.source_len, .token_count = program.token_count });
    if (env_host_imports.items.len != 0) try wat_component_metadata.emit_host_imports(allocator, &out, env_host_imports.items);
    try codegen_core_imports.emit_imports(allocator, &out, core_imports.items);
    if (has_linear_memory_intrinsic) try out.appendSlice(allocator, "  (memory (export \"memory\") 0)\n");
    const has_tuple_text_bytes = has_gc_sync_tuple_text_bytes(functions.items) or test_decls.len != 0;
    var scalar_arrays = has_gc_sync_scalar_arrays(tokens, functions.items, gc_layouts.items);
    if (test_decls.len != 0) scalar_arrays = @splat(true);
    try runtime_gc_prelude.emit_gc_sync_types(allocator, &out, gc_layouts.items, payload_unions.items, has_tuple_text_bytes, scalar_arrays, managed_arrays.items);
    if (gc_host_route) |route| try emit_gc_host_support_declarations(allocator, &out, route);
    try runtime_gc_prelude.emit_gc_sync_helpers(allocator, &out);
    if (gc_host_route) |route| try emit_gc_host_support_functions(allocator, &out, route);
    if (has_linear_memory_grow) try emit_linear_memory_grow_helper(allocator, &out);
    for (functions.items) |func| {
        if (!func.is_generic_template) {
            emit_func(allocator, &out, func, functions.items, base_ctx, gc_structs, gc_layouts.items, payload_unions.items, managed_arrays.items, scalar_arrays, gc_host_route, allow_text_len) catch |err| {
                std.debug.print("DBG emit {s} {s}\n", .{ func.name, @errorName(err) });
                return err;
            };
        }
    }
    if (test_decls.len != 0) {
        for (test_decls, 0..) |test_decl, index| {
            try emit_test_func(allocator, &out, test_decl, index, tokens, functions.items, base_ctx, gc_structs, gc_layouts.items, payload_unions.items, managed_arrays.items, scalar_arrays, gc_host_route, allow_text_len);
        }
        try wat_function_body.emit_test_start_func(allocator, &out, test_decls.len);
    } else {
        try emit_start(allocator, &out, tokens, functions.items, base_ctx, gc_structs, gc_layouts.items, payload_unions.items, managed_arrays.items, scalar_arrays, gc_host_route, allow_text_len);
    }
    try out.appendSlice(allocator, ")\n");
    return out.toOwnedSlice(allocator);
}

pub fn emit_gc_wat_for_supported_program(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
) ![]u8 {
    return emit_gc_wat_for_supported_program_with_tests(allocator, program, tokens, module_graph, &.{}, null, false);
}

pub fn emit_gc_wat_for_supported_program_with_host_route(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
    gc_host_route: *const GcSyncHostWitRoute,
) ![]u8 {
    return emit_gc_wat_for_supported_program_with_tests(allocator, program, tokens, module_graph, &.{}, gc_host_route, false);
}

pub fn emit_gc_wat_for_supported_tests(
    allocator: std.mem.Allocator,
    program: parser.Program,
    tokens: []const lexer.Token,
    module_graph: ?*const imports.ModuleGraph,
) ![]u8 {
    const test_decls = try test_runner.collect_top_level_tests(allocator, tokens);
    defer allocator.free(test_decls);
    if (test_decls.len == 0) return error.NoTestDecl;
    return emit_gc_wat_for_supported_program_with_tests(allocator, program, tokens, module_graph, test_decls, null, true);
}

/// Only these errors mean that a source shape is outside the temporary GC
/// admission surface. Unexpected failures must propagate instead of silently
/// selecting the ARC transition emitter.
pub fn is_gc_sync_admission_rejection(err: anyerror) bool {
    return switch (err) {
        error.GcSyncArityMismatch,
        error.GcSyncTypeMismatch,
        error.MissingGcSyncReturn,
        error.NoMatchingCall,
        error.ResourceInManagedAggregate,
        error.UnsupportedLowering,
        error.UnexpectedGcSyncReturn,
        error.UnknownGcSyncLocal,
        error.UnknownType,
        error.UnsupportedGcAggregate,
        error.UnsupportedGcSyncAggregate,
        error.UnsupportedGcSyncAsync,
        error.UnsupportedGcSyncCall,
        error.UnsupportedGcSyncCallback,
        error.UnsupportedGcSyncControl,
        error.UnsupportedGcSyncExpression,
        error.UnsupportedGcSyncGenericResource,
        error.UnsupportedGcSyncGenericUnion,
        error.UnsupportedGcSyncGenericUnresolved,
        error.UnsupportedGcSyncModuleGraph,
        error.UnsupportedGcSyncOverload,
        error.UnsupportedGcSyncProducer,
        error.UnsupportedGcSyncProgram,
        error.UnsupportedGcSyncResult,
        error.UnsupportedGcSyncStatement,
        error.UnsupportedGcSyncTupleStorage,
        error.UnsupportedGcSyncType,
        error.UnsupportedGcSyncUnionArms,
        error.UnsupportedGcSyncUnionConstructor,
        error.UnsupportedGcSyncUnionPayload,
        error.UnionPayloadRequiresNarrowing,
        => true,
        else => false,
    };
}

fn validate_gc_sync_generic_bindings(
    func: FuncDecl,
    gc_structs: []const gc_representation.StructShape,
    gc_layouts: []const gc_layout.GcStructLayout,
    resource_names: []const []const u8,
    payload_enums: []const PayloadEnumDecl,
    managed_arrays: []const gc_layout.GcManagedArrayLayout,
) !void {
    for (func.type_bindings) |binding| {
        for (resource_names) |resource_name| {
            if (std.mem.eql(u8, resource_name, binding.ty)) return error.UnsupportedGcSyncGenericResource;
        }
        var is_payload_union = false;
        for (payload_enums) |payload_enum| {
            if (!std.mem.eql(u8, payload_enum.name, binding.ty)) continue;
            _ = gc_layout.collect_payload_union_layout(payload_enum.name, payload_enum.cases) catch return error.UnsupportedGcSyncGenericUnion;
            is_payload_union = true;
            break;
        }
        if (is_payload_union) continue;
        if (!is_supported_type_with_layouts(binding.ty, gc_structs, gc_layouts, &.{}, managed_arrays)) return error.UnsupportedGcSyncGenericUnresolved;
    }
}

fn has_gc_sync_tuple_text_bytes(functions: []const FuncDecl) bool {
    for (functions) |func| {
        for (func.params) |param| if (gc_adapter.is_gc_sync_tuple_text_bytes(param.ty)) return true;
        for (func.results) |result| if (gc_adapter.is_gc_sync_tuple_text_bytes(result)) return true;
    }
    return false;
}

fn has_gc_sync_scalar_arrays(
    tokens: []const lexer.Token,
    functions: []const FuncDecl,
    layouts: []const gc_layout.GcStructLayout,
) [gc_layout.scalar_array_specs.len]bool {
    var result: [gc_layout.scalar_array_specs.len]bool = @splat(false);
    for (gc_layout.scalar_array_specs, 0..) |spec, index| {
        for (functions) |func| {
            for (func.params) |param| {
                if (std.mem.eql(u8, param.ty, spec.list_ty)) result[index] = true;
            }
            for (func.results) |value| {
                if (std.mem.eql(u8, value, spec.list_ty)) result[index] = true;
            }
            var i: usize = func.body_start;
            while (i + 2 < func.body_end and i + 2 < func.tokens.len) : (i += 1) {
                if (tok_eq(func.tokens[i], "[") and tok_eq(func.tokens[i + 1], spec.elem_ty) and tok_eq(func.tokens[i + 2], "]")) result[index] = true;
            }
        }
        for (layouts) |layout| {
            for (layout.fields) |field| {
                if (std.mem.eql(u8, field.ty, spec.list_ty)) result[index] = true;
            }
        }
        var token_index: usize = 0;
        while (token_index + 2 < tokens.len) : (token_index += 1) {
            if (tok_eq(tokens[token_index], "[") and
                tokens[token_index + 1].kind == .ident and
                std.mem.eql(u8, tokens[token_index + 1].lexeme, spec.elem_ty) and
                tok_eq(tokens[token_index + 2], "]"))
            {
                result[index] = true;
                break;
            }
        }
    }
    return result;
}

fn collect_gc_managed_array_layouts(
    allocator: std.mem.Allocator,
    tokens: []const lexer.Token,
    functions: []const FuncDecl,
    structs: []const gc_representation.StructShape,
    layouts: []const gc_layout.GcStructLayout,
    out: *std.ArrayList(gc_layout.GcManagedArrayLayout),
) !void {
    for (layouts) |struct_layout| {
        for (struct_layout.fields) |field| {
            try collect_gc_managed_array_layout(allocator, field.ty, structs, out);
        }
    }
    for (functions) |func| {
        for (func.params) |param| try collect_gc_managed_array_layout(allocator, param.ty, structs, out);
        for (func.results) |result| try collect_gc_managed_array_layout(allocator, result, structs, out);
    }

    // Local declarations are collected from the token stream because they are
    // not part of FuncDecl signatures. Reconstruct complete bracketed type
    // ranges so nested managed lists receive both outer and inner layouts.
    var index: usize = 0;
    while (index + 2 < tokens.len) : (index += 1) {
        if (!tok_eq(tokens[index], "[")) continue;
        const close_idx = codegen_tokens.find_matching_in_range(tokens, index, "[", "]", tokens.len) catch continue;
        if (close_idx <= index + 1) continue;
        var list_ty = std.ArrayList(u8).empty;
        defer list_ty.deinit(allocator);
        for (tokens[index .. close_idx + 1]) |token| try list_ty.appendSlice(allocator, token.lexeme);
        try collect_gc_managed_array_layout(allocator, list_ty.items, structs, out);
        index = close_idx;
    }
}

fn collect_gc_managed_array_layout(
    allocator: std.mem.Allocator,
    list_ty: []const u8,
    structs: []const gc_representation.StructShape,
    out: *std.ArrayList(gc_layout.GcManagedArrayLayout),
) !void {
    if (!gc_adapter.is_managed_list_type(list_ty, structs)) return;
    const elem_ty = type_name.storage_elem_type_from_name(list_ty) orelse return error.UnsupportedGcSyncType;
    if (type_name.is_storage_type_name(elem_ty)) try collect_gc_managed_array_layout(allocator, elem_ty, structs, out);
    for (out.items) |existing| {
        if (std.mem.eql(u8, existing.list_ty, list_ty)) return;
    }

    const owned_list_ty = try allocator.dupe(u8, list_ty);
    errdefer allocator.free(owned_list_ty);
    const owned_elem_ty = try allocator.dupe(u8, elem_ty);
    errdefer allocator.free(owned_elem_ty);
    const array_name = try gc_layout.alloc_managed_array_type_name(allocator, elem_ty);
    errdefer allocator.free(array_name);
    for (out.items) |existing| {
        if (std.mem.eql(u8, existing.array_name, array_name)) return error.UnsupportedGcSyncType;
    }
    try out.append(allocator, .{ .list_ty = owned_list_ty, .elem_ty = owned_elem_ty, .array_name = array_name });
}

fn has_gc_sync_u32_array(functions: []const FuncDecl, layouts: []const gc_layout.GcStructLayout) bool {
    for (functions) |func| {
        for (func.params) |param| {
            if (std.mem.eql(u8, param.ty, "[u32]")) return true;
        }
        for (func.results) |result| {
            if (std.mem.eql(u8, result, "[u32]")) return true;
        }
    }
    for (layouts) |layout| {
        for (layout.fields) |field| {
            if (std.mem.eql(u8, field.ty, "[u32]")) return true;
        }
    }
    for (functions) |func| {
        var i: usize = func.body_start;
        while (i + 2 < func.body_end and i + 2 < func.tokens.len) : (i += 1) {
            if (tok_eq(func.tokens[i], "[") and tok_eq(func.tokens[i + 1], "u32") and tok_eq(func.tokens[i + 2], "]")) return true;
        }
    }
    return false;
}

fn validate_gc_sync_tuple_admission(func: FuncDecl) !void {
    var uses_tuple = false;
    for (func.params) |param| uses_tuple = uses_tuple or gc_adapter.is_gc_sync_tuple_text_bytes(param.ty);
    for (func.results) |result| uses_tuple = uses_tuple or gc_adapter.is_gc_sync_tuple_text_bytes(result);
    if (!uses_tuple) return;
    if (!is_gc_sync_tuple_text_bytes_rewrite(func)) return error.UnsupportedGcSyncType;
}

fn is_gc_sync_tuple_text_bytes_rewrite(func: FuncDecl) bool {
    if (func.params.len != 1 or func.results.len != 1) return false;
    if (!gc_adapter.is_gc_sync_tuple_text_bytes(func.params[0].ty) or !gc_adapter.is_gc_sync_tuple_text_bytes(func.results[0])) return false;
    const tokens = func.tokens;
    var expr_start = func.body_start;
    if (!func.arrow) {
        if (expr_start >= func.body_end or !tok_eq(tokens[expr_start], "return")) return false;
        expr_start += 1;
    }
    const end_idx = func.body_end;
    if (expr_start + 8 >= end_idx or !tok_eq(tokens[expr_start], "Tuple") or !tok_eq(tokens[expr_start + 1], "<")) return false;
    const close_angle = find_matching_in_range(tokens, expr_start + 1, "<", ">", end_idx) catch return false;
    if (close_angle != expr_start + 7 or !tok_eq(tokens[expr_start + 2], "text") or !tok_eq(tokens[expr_start + 3], ",") or !tok_eq(tokens[expr_start + 4], "[") or !tok_eq(tokens[expr_start + 5], "u8") or !tok_eq(tokens[expr_start + 6], "]")) return false;
    if (close_angle + 1 >= end_idx or !tok_eq(tokens[close_angle + 1], "{")) return false;
    const close_brace = find_matching_in_range(tokens, close_angle + 1, "{", "}", end_idx) catch return false;
    if (close_brace + 1 != end_idx) return false;
    const first_end = find_arg_end(tokens, close_angle + 2, close_brace);
    if (first_end >= close_brace or !tok_eq(tokens[first_end], ",")) return false;
    if (!is_gc_sync_tuple_get(tokens, func.params[0].name, close_angle + 2, first_end, "0")) return false;
    const second_start = first_end + 1;
    return is_gc_sync_tuple_bytes_set(tokens, func.params[0].name, second_start, close_brace);
}

fn is_gc_sync_tuple_get(tokens: []const lexer.Token, receiver_name: []const u8, start_idx: usize, end_idx: usize, index: []const u8) bool {
    if (start_idx + 3 >= end_idx or !tok_eq(tokens[start_idx], "@") or !tok_eq(tokens[start_idx + 1], "get") or !tok_eq(tokens[start_idx + 2], "(")) return false;
    const close_idx = find_matching_in_range(tokens, start_idx + 2, "(", ")", end_idx) catch return false;
    return close_idx + 1 == end_idx and tok_eq(tokens[start_idx + 3], receiver_name) and tok_eq(tokens[start_idx + 4], ",") and tok_eq(tokens[start_idx + 5], index) and tok_eq(tokens[start_idx + 6], ")");
}

fn is_gc_sync_tuple_bytes_set(tokens: []const lexer.Token, receiver_name: []const u8, start_idx: usize, end_idx: usize) bool {
    if (start_idx + 5 >= end_idx or !tok_eq(tokens[start_idx], "@") or !tok_eq(tokens[start_idx + 1], "set") or !tok_eq(tokens[start_idx + 2], "(")) return false;
    const close_idx = find_matching_in_range(tokens, start_idx + 2, "(", ")", end_idx) catch return false;
    if (close_idx + 1 != end_idx) return false;
    const receiver_end = find_arg_end(tokens, start_idx + 3, close_idx);
    if (!is_gc_sync_tuple_get(tokens, receiver_name, start_idx + 3, receiver_end, "1")) return false;
    const index_start = receiver_end + 1;
    const index_end = find_arg_end(tokens, index_start, close_idx);
    const value_start = index_end + 1;
    return index_end < close_idx and tok_eq(tokens[index_end], ",") and value_start + 1 == close_idx and tok_eq(tokens[index_start], "0") and tok_eq(tokens[value_start], "65");
}

fn emit_test_source(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    return emit_gc_wat_for_supported_program_with_tests(allocator, program, tokens, null, &.{}, null, true);
}

fn emit_compiled_test_source(allocator: std.mem.Allocator, source: []const u8) ![]u8 {
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    return emit_gc_wat_for_supported_tests(allocator, program, tokens, null);
}

test "GC sync lowers scalar error union branch values" {
    const source =
        \\FileError error = FileMissing | FileDenied
        \\read_code(kind i32) -> i32 | FileError | nil {
        \\    if @eq(kind, 0) return nil
        \\    if @eq(kind, 1) return 42
        \\    return FileDenied
        \\}
        \\start() {
        \\    result i32 | FileError | nil = read_code(2)
        \\    if @is(result, FileError) return
        \\    if @eq(result, nil) return
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $read_code (param $kind i32) (result i32 i32 i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 42") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $result.__union_tag") != null);
}

test "GC sync lowers a compiled test calling an imported managed identity" {
    const source =
        \\helper = @lib("./helper.do", helper)
        \\test "compiled imported text identity" {
        \\    value text = "hello"
        \\    alias text = helper(value)
        \\    if @eq(alias, "hello") return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);

    const imported_source =
        \\helper(value text) -> text {
        \\    return value
        \\}
    ;
    const imported_tokens = try lexer.tokenize(allocator, imported_source);
    defer allocator.free(imported_tokens);
    var modules = [_]imports.ModuleRecord{
        .{ .path = "./compiled-imported-test.do", .source = null, .owns_source = false, .tokens = tokens, .owns_tokens = false },
        .{ .path = "./helper.do", .source = null, .owns_source = false, .tokens = imported_tokens, .owns_tokens = false },
    };
    var graph = imports.ModuleGraph{ .allocator = allocator, .dep_root = "", .modules = modules[0..] };
    const wat = try emit_gc_wat_for_supported_tests(allocator, program, tokens, &graph);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $helper") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an imported scalar constant" {
    const source =
        \\min_value = @lib("math.do", _i8_min)
        \\
        \\start() {
        \\    value i32 = min_value
        \\    return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);

    const imported_source =
        \\_i8_min i8 = -128
        \\_other i8 = 0
    ;
    const imported_tokens = try lexer.tokenize(allocator, imported_source);
    defer allocator.free(imported_tokens);
    var modules = [_]imports.ModuleRecord{
        .{ .path = "main.do", .source = null, .owns_source = false, .tokens = tokens, .owns_tokens = false },
        .{ .path = "lib/math.do", .source = null, .owns_source = false, .tokens = imported_tokens, .owns_tokens = false },
    };
    var graph = imports.ModuleGraph{ .allocator = allocator, .dep_root = "", .modules = modules[0..] };
    const wat = try emit_gc_wat_for_supported_program(allocator, program, tokens, &graph);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const -128") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync compiled test return nil emits a normal return" {
    const source =
        \\test "compiled return nil" {
        \\    return nil
        \\}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "  ;; compiled-test 0 \"compiled return nil\"\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "    return\n    unreachable\n") != null);
}

test "GC sync narrows a managed union payload through its GC field" {
    const source =
        \\GuardError error = Bad
        \\copy(value [u8]) -> [u8] | GuardError {
        \\    return value
        \\}
        \\test "managed union narrowing" {
        \\    input [u8] = .{1, 2}
        \\    value = copy(input)
        \\    if @is(value, GuardError) return
        \\    expected [u8] = .{1, 2}
        \\    if @eq(value, expected) return
        \\}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $do_union $bytes") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $value.__union_payload_0") == null);
}

test "GC sync lowers a compiled test through a generic managed identity" {
    const source =
        \\Box {
        \\    value [u8]
        \\    tag i32
        \\}
        \\
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\
        \\relay(box Box, next [u8]) -> Box {
        \\    _ = next
        \\    return identity(box)
        \\}
        \\
        \\start() {}
        \\
        \\test "compiled generic managed identity preserves value" {
        \\    original [u8] = "abc"
        \\    next [u8] = "def"
        \\    box Box = Box{value = original, tag = 7}
        \\    updated Box = relay(box, next)
        \\    if @and(@eq(@get(updated, .value), original), @eq(@get(updated, .tag), 7)) return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    const wat = try emit_gc_wat_for_supported_tests(allocator, program, tokens, null);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $identity__Box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $identity__Box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync materializes a concrete generic struct parameter" {
    const source =
        \\#T
        \\Box {
        \\    value T
        \\}
        \\
        \\accept(box Box<i32>) -> i32 {
        \\    return 1
        \\}
        \\
        \\test "compiled generic struct param type" {
        \\    return
        \\}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $accept (param $box.value i32) (result i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync materializes a concrete multi-parameter generic struct result" {
    const source =
        \\#K
        \\#V
        \\Pair {
        \\    .keys [K]
        \\    .vals [V]
        \\}
        \\
        \\#K
        \\#V
        \\pair_from_parts(ks [K], vs [V]) -> Pair<K, V> {
        \\    return Pair<K, V>{keys = ks, vals = vs}
        \\}
        \\
        \\#K
        \\#V
        \\empty_pair(key K, value V) -> Pair<K, V> {
        \\    _ = key
        \\    _ = value
        \\    ks [K] = .{}
        \\    vs [V] = .{}
        \\    return pair_from_parts(ks, vs)
        \\}
        \\
        \\test "compiled generic struct result nested call" {
        \\    key [u8] = ""
        \\    value i32 = 0
        \\    pair Pair<[u8], i32> = empty_pair(key, value)
        \\    _ = pair
        \\    return
        \\}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $empty_pair") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects managed-element list updates before WAT emission" {
    const source =
        \\Box {
        \\    value text
        \\}
        \\replace(values [Box], value Box) -> [Box] {
        \\    return @set(values, 0, value)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers compiled storage alias set while preserving the old list" {
    const source =
        \\test "compiled storage alias set keeps old value" {
        \\    data [u8] = "abc"
        \\    alias [u8] = data
        \\    next [u8] = @set(data, 1, 90)
        \\
        \\    ok bool = true
        \\    ok = @and(ok, @eq(@get(alias, 1), 98))
        \\    ok = @and(ok, @eq(@get(next, 1), 90))
        \\    ok = @and(ok, @eq(@len(alias), 3))
        \\    ok = @and(ok, @eq(@len(next), 3))
        \\    if ok return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    const modules = try allocator.alloc(imports.ModuleRecord, 1);
    modules[0] = .{
        .path = try allocator.dupe(u8, "compiled-alias.do"),
        .source = null,
        .owns_source = false,
        .tokens = tokens,
        .owns_tokens = false,
    };
    var graph = imports.ModuleGraph{
        .allocator = allocator,
        .dep_root = "",
        .modules = modules,
    };
    defer graph.deinit();
    const wat = try emit_gc_wat_for_supported_tests(allocator, program, tokens, &graph);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_u8 $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get_u $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_u8") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "if (result i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers compiled managed struct alias set while preserving the old field" {
    const source =
        \\Box {
        \\    value [u8]
        \\    tag i32
        \\}
        \\
        \\test "compiled managed struct alias set preserves other field" {
        \\    value [u8] = "abc"
        \\    tag i32 = 7
        \\    next [u8] = "def"
        \\    box Box = Box{value = value, tag = tag}
        \\    alias Box = box
        \\    box = @set(box, .value, next)
        \\
        \\    alias_value [u8] = @get(alias, .value)
        \\    alias_tag i32 = @get(alias, .tag)
        \\    box_value [u8] = @get(box, .value)
        \\    box_tag i32 = @get(box, .tag)
        \\
        \\    ok bool = true
        \\    ok = @and(ok, @eq(alias_value, "abc"))
        \\    ok = @and(ok, @eq(alias_tag, 7))
        \\    ok = @and(ok, @eq(box_value, "def"))
        \\    ok = @and(ok, @eq(box_tag, 7))
        \\    if ok return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    const modules = try allocator.alloc(imports.ModuleRecord, 1);
    modules[0] = .{
        .path = try allocator.dupe(u8, "compiled-managed-struct-alias.do"),
        .source = null,
        .owns_source = false,
        .tokens = tokens,
        .owns_tokens = false,
    };
    var graph = imports.ModuleGraph{
        .allocator = allocator,
        .dep_root = "",
        .modules = modules,
    };
    defer graph.deinit();
    const wat = try emit_gc_wat_for_supported_tests(allocator, program, tokens, &graph);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $__gc_bytes_eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get_u $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_u8") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "if (result i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers compiled managed tuple rebuild while preserving old payload" {
    const source =
        \\test "compiled managed tuple rebuild preserves old payload" {
        \\    old [u8] = "abc"
        \\    pair Tuple<text, [u8]> = Tuple<text, [u8]>{"tag", old}
        \\    next [u8] = @set(old, 0, 65)
        \\    updated Tuple<text, [u8]> = Tuple<text, [u8]>{@get(pair, 0), next}
        \\
        \\    original [u8] = @get(pair, 1)
        \\    changed [u8] = @get(updated, 1)
        \\    ok bool = @and(@eq(original, "abc"), @eq(changed, "Abc"))
        \\    if ok return
        \\}
    ;
    const allocator = std.testing.allocator;
    const tokens = try lexer.tokenize(allocator, source);
    defer allocator.free(tokens);
    var program = try parser.parse_program(allocator, tokens, source.len);
    defer program.deinit(allocator);
    const modules = try allocator.alloc(imports.ModuleRecord, 1);
    modules[0] = .{
        .path = try allocator.dupe(u8, "compiled-managed-tuple.do"),
        .source = null,
        .owns_source = false,
        .tokens = tokens,
        .owns_tokens = false,
    };
    var graph = imports.ModuleGraph{
        .allocator = allocator,
        .dep_root = "",
        .modules = modules,
    };
    defer graph.deinit();
    const wat = try emit_gc_wat_for_supported_tests(allocator, program, tokens, &graph);
    defer allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $pair.0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $pair.1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $updated.0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $updated.1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $tuple_text_bytes") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $__gc_bytes_eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an i16 list literal through a typed GC array" {
    const source =
        \\make() -> [i16] {
        \\    return .{7, 12, 17}
        \\}
        \\start() {}
    ;
    codegen_callbacks.install_collect_body_locals(codegen_body.collect_body_locals);
    codegen_callbacks.install_collect_body_locals_with_mode(codegen_body.collect_body_locals_with_mode);
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_i16 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_i16))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_i16 3") != null);
}

test "GC sync lowers a u32 list literal through a typed GC array" {
    const source =
        \\make() -> [u32] {
        \\    return .{7, 12, 17}
        \\}
        \\start() {}
    ;
    codegen_callbacks.install_collect_body_locals(codegen_body.collect_body_locals);
    codegen_callbacks.install_collect_body_locals_with_mode(codegen_body.collect_body_locals_with_mode);
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u32 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_u32))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_u32 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an immutable u32 list update through a typed GC array" {
    const source =
        \\update(input [u32]) -> [u32] {
        \\    return @set(input, 1, 65)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_u32 $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_u32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an i16 list literal and immutable update through a typed GC array" {
    const source =
        \\make() -> [i16] {
        \\    return .{7, 12, 17}
        \\}
        \\update(input [i16]) -> [i16] {
        \\    return @set(input, 1, 65)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_i16 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_i16 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_i16 $do_i16") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_i16") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an i32 list literal and immutable update through a typed GC array" {
    const source =
        \\make() -> [i32] {
        \\    return .{7, 12, 17}
        \\}
        \\update(input [i32]) -> [i32] {
        \\    return @set(input, 1, 65)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_i32 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_i32 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_i32 $do_i32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_i32") != null);
}

test "GC sync lowers a bool list literal through a typed GC array" {
    const source =
        \\make() -> [bool] {
        \\    return .{true, false}
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_bool (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_bool 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 1\n    i32.const 0") != null);
}

test "GC sync lowers an i64 list literal and immutable update through a typed GC array" {
    const source =
        \\make() -> [i64] {
        \\    return .{7, 12, 17}
        \\}
        \\update(input [i64]) -> [i64] {
        \\    return @set(input, 1, 65)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_i64 (array (mut i64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_i64 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_i64 $do_i64") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_i64") != null);
}

test "GC sync lowers float list literals through typed GC arrays" {
    const source =
        \\make_f32() -> [f32] {
        \\    return .{1.5, 2.25}
        \\}
        \\make_f64() -> [f64] {
        \\    return .{1.5, 2.25}
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_f32 (array (mut f32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_f64 (array (mut f64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_f32 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_f64 2") != null);
}

test "GC sync lowers float list updates through typed GC arrays" {
    const source =
        \\update_f32(input [f32]) -> [f32] {
        \\    return @set(input, 1, 3.5)
        \\}
        \\update_f64(input [f64]) -> [f64] {
        \\    return @set(input, 1, 3.5)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_f32 $do_f32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_f32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_f64 $do_f64") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_f64") != null);
}

test "GC sync lowers remaining scalar list types through typed GC arrays" {
    const source =
        \\make_i8() -> [i8] {
        \\    return .{7, 12, 17}
        \\}
        \\make_u16() -> [u16] {
        \\    return .{7, 12, 17}
        \\}
        \\make_u64() -> [u64] {
        \\    return .{7, 12, 17}
        \\}
        \\make_isize() -> [isize] {
        \\    return .{7, 12, 17}
        \\}
        \\make_usize() -> [usize] {
        \\    return .{7, 12, 17}
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_i8 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u16 (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u64 (array (mut i64)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_isize (array (mut i32)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_usize (array (mut i32)))") != null);
}

test "GC sync rejects managed multi-value put before WAT emission" {
    const source =
        \\Box {
        \\    value i32
        \\}
        \\append(values [Box], first Box, second Box) -> [Box] {
        \\    return @put(values, first, second)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers bool multi-value put through a typed GC array" {
    const source =
        \\append(values [bool], first bool, second bool) -> [bool] {
        \\    return @put(values, first, second)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_bool $do_bool") != null);
    try std.testing.expect(std.mem.count(u8, wat, "array.set $do_bool") == 2);
}

test "GC sync lowers a managed struct multi-result carrier" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\make_boxes() -> Box, Box {
        \\    left_text [u8] = "left"
        \\    right_text [u8] = "right"
        \\    left Box = Box{value = left_text}
        \\    right Box = Box{value = right_text}
        \\    return left, right
        \\}
        \\start() {
        \\    first_text [u8] = "first"
        \\    second_text [u8] = "second"
        \\    first Box = Box{value = first_text}
        \\    second Box = Box{value = second_text}
        \\    first, second = make_boxes()
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $make_boxes (result (ref null $box) (ref null $box))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make_boxes\n    local.set $second\n    local.set $first") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a managed list put through a typed GC array" {
    const source =
        \\Box {
        \\    value [u8]
        \\    tag i32
        \\}
        \\append(boxes [Box], next Box) -> [Box] {
        \\    return @put(boxes, next)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_default $do_list_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_list_box $do_list_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_list_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a nested byte-list put through typed GC arrays" {
    const source =
        \\append(rows [[u8]], row [u8]) -> [[u8]] {
        \\    return @put(rows, row)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_list_u8 (array (mut (ref null $do_u8)))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_default $do_list_list_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_list_list_u8 $do_list_list_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_list_list_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects nested call-produced managed field replacement" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\seed() -> [u8] {
        \\    return .{1, 2}
        \\}
        \\make(value [u8]) -> [u8] {
        \\    return value
        \\}
        \\replace(box Box) -> Box {
        \\    return @set(box, .value, make(seed()))
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncProducer, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a multi-result managed field producer" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\make() -> [u8], i32 {
        \\    return .{1, 2}, 7
        \\}
        \\replace(box Box) -> Box {
        \\    return @set(box, .value, make())
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncProducer, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a mismatched managed field producer" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\make() -> text {
        \\    return "value"
        \\}
        \\replace(box Box) -> Box {
        \\    return @set(box, .value, make())
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncProducer, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers a direct call-produced managed field replacement" {
    const source =
        \\Box {
        \\    value [u8]
        \\    tag i32
        \\}
        \\make() -> [u8] {
        \\    return .{1, 2}
        \\}
        \\replace(box Box) -> Box {
        \\    return @set(box, .value, make())
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; gc-root call_result") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a direct call-produced managed text field replacement" {
    const source =
        \\Box {
        \\    value text
        \\    tag i32
        \\}
        \\make_text() -> text {
        \\    return "fresh"
        \\}
        \\replace(box Box) -> Box {
        \\    return @set(box, .value, make_text())
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; gc-root call_result") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a direct managed field getter producer" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\replace(box Box, other Box) -> Box {
        \\    return @set(box, .value, @get(other, .value))
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a pure payload union through a typed GC carrier" {
    const source =
        \\Message = Empty | Bytes([u8])
        \\rewrite(value Message, bytes [u8]) -> Message {
        \\    return Bytes(bytes)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $message (struct") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $tag i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $bytes (ref null $do_u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $value (ref null $message))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $message))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $message") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $message\n    return") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an anonymous managed union call compared with nil" {
    const source =
        \\LoadError error = Bad
        \\maybe(data [u8], ok bool) -> [u8] | LoadError | nil {
        \\    if ok return data
        \\    return nil
        \\}
        \\start() {
        \\    data [u8] = "abc"
        \\    if @eq(maybe(data, false), nil) return
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_union") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $bytes (ref null $do_u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $do_union $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 0\n    i32.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a payload-union result through a typed local" {
    const source =
        \\Message = Empty | Bytes([u8])
        \\make(value [u8]) -> Message {
        \\    return Bytes(value)
        \\}
        \\forward(value [u8]) -> Message {
        \\    out Message = make(value)
        \\    return out
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $out (ref null $message))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make\n    ;; gc-root call_result\n    local.set $out") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $out\n    return") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects payload union with more than one managed arm" {
    const source =
        \\Message = Empty | Bytes([u8]) | Text(text)
        \\rewrite(value Message, bytes [u8], text_value text) -> Message {
        \\    return Bytes(bytes)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncUnionArms, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects payload union with non-byte payload" {
    const source =
        \\Message = Empty | File(File)
        \\rewrite(value Message, file File) -> Message {
        \\    return File(file)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncUnionPayload, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects payload union with unresolved payload" {
    const source =
        \\Message = Empty | Unknown(Missing)
        \\rewrite(value Message, missing Missing) -> Message {
        \\    return Unknown(missing)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncUnionPayload, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects payload union with scalar plus managed payload slots" {
    const source =
        \\Message = Empty | Pair(Tuple<i32, [u8]>)
        \\rewrite(value Message, pair Tuple<i32, [u8]>) -> Message {
        \\    return Pair(pair)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncUnionPayload, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers direct text identity and literal rebuild with typed references" {
    const source =
        \\identity(value text) -> text {
        \\    return value
        \\}
        \\rebuild() -> text {
        \\    return "hello"
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $value (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 5\n    i32.const 104\n    i32.const 101\n    array.new_fixed $do_u8 5") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an inferred text body binding with a local root" {
    const source =
        \\make() -> text {
        \\    value = "hello"
        \\    return value
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $value (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.set $value\n    ;; gc-root local_bind $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $value\n    return") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an inferred text compiled-test binding" {
    const source =
        \\test "inferred text" {
        \\    value = "hello"
        \\    return
        \\}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $value (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "gc-root local_bind $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync omits an unused u32 array type from text-only programs" {
    const source =
        \\identity(value text) -> text {
        \\    return value
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$do_u32") == null);
}

test "GC sync lowers managed text through a parsed branch join" {
    const source =
        \\choose(flag bool, left text, right text) -> text {
        \\    if flag {
        \\        return left
        \\    }
        \\    return right
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $choose") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(ref null $do_text)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; gc-root branch_join") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "if\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a guard return with an expression" {
    const source =
        \\identity(value [u8]) -> [u8] {
        \\    return value
        \\}
        \\choose(value [u8], ok bool) -> [u8] {
        \\    if ok return identity(value)
        \\    return value
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $choose") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "    if\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $identity") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers scalar add sub and mul intrinsics" {
    const source =
        \\adjust(value i32) -> i32 {
        \\    next i32 = @add(value, 1)
        \\    product i32 = @mul(next, 2)
        \\    return @sub(product, 1)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.add") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.mul") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.sub") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers managed text through a parsed loop" {
    const source =
        \\repeat(left text) -> text {
        \\    loop {
        \\        return left
        \\    }
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; gc-root loop_join") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "loop $__gc_loop_") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync emits a back-edge for a falling-through loop" {
    const source =
        \\append_until_end(bytes [u8]) -> [u8] {
        \\    out [u8] = .{}
        \\    i usize = 0
        \\    loop {
        \\        if @eq(i, @len(bytes)) return out
        \\        out = @put(out, @get(bytes, i))
        \\        i = @add(i, 1)
        \\    }
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "br $__gc_loop_") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "unreachable\n  )") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers managed text with parsed defer cleanup" {
    const source =
        \\noop() {}
        \\finish(value text) -> text {
        \\    defer noop()
        \\    return value
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $noop") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rebuilds a struct for direct text field replacement" {
    const source =
        \\Message {
        \\    body text
        \\    tag i32
        \\}
        \\replace(message Message, body text) -> Message {
        \\    return @set(message, .body, body)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $body (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $message $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $message") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a managed struct constructor with a byte-list field" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\make(bytes [u8]) -> Box {
        \\    return Box{value = bytes}
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers recursive managed struct calls with inferred construction" {
    const source =
        \\Box {
        \\    data [u8]
        \\}
        \\step_box(n i32, box Box) -> Box {
        \\    if @eq(n, 0) return box
        \\    next i32 = @sub(n, 1)
        \\    return step_box(next, box)
        \\}
        \\start() {
        \\    box Box = .{data = "a"}
        \\    out Box = step_box(2, box)
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $step_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers scalar collection loops through typed GC arrays" {
    const source =
        \\take(xs [i32]) -> i32 {
        \\    return @len(xs)
        \\}
        \\start() {
        \\    xs [i32] = .{1, 2}
        \\    loop value, index = xs {
        \\        n i32 = take(xs)
        \\        if @eq(index, 0) break
        \\    }
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, ";; gc-loop-collection") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.len") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_i32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers managed-element collection loops through typed GC arrays" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\take(box Box) -> i32 {
        \\    value [u8] = @get(box, .value)
        \\    return @len(value)
        \\}
        \\start() {
        \\    bytes [u8] = "abc"
        \\    one Box = Box{value = bytes}
        \\    boxes [Box] = .{one}
        \\    count i32 = @len(boxes)
        \\    first Box = @get(boxes, 0)
        \\    loop item, index = boxes {
        \\        n i32 = take(item)
        \\        if @eq(index, 0) break
        \\    }
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_list_box 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_list_box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a text-element list through a typed GC array" {
    const source =
        \\make_texts() -> [text] {
        \\    first text = "a"
        \\    texts [text] = .{first, "bc"}
        \\    count usize = @len(texts)
        \\    selected text = @get(texts, 0)
        \\    loop item, index = texts {
        \\        if @eq(index, 0) break
        \\    }
        \\    return texts
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_list_text 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_list_text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a nested byte-list through typed GC arrays" {
    const source =
        \\make_nested() -> [[u8]] {
        \\    first [u8] = .{1, 2, 3}
        \\    nested [[u8]] = .{first}
        \\    count i32 = @len(nested)
        \\    row [u8] = @get(nested, 0)
        \\    loop item, index = nested {
        \\        size i32 = @len(item)
        \\        if @eq(index, 0) break
        \\    }
        \\    return nested
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_list_list_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_list_list_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a pure scalar struct error union" {
    const source =
        \\LoadError error = Bad
        \\Point {
        \\    x usize
        \\    y usize
        \\}
        \\make(data [u8]) -> Point | LoadError {
        \\    n usize = @len(data)
        \\    point Point = Point{x = n, y = n}
        \\    return point
        \\}
        \\pass(data [u8]) -> Point | LoadError {
        \\    return make(data)
        \\}
        \\start() {
        \\    result = pass("abc")
        \\    if @is(result, LoadError) return
        \\    if @is(result, Point) return
        \\    return
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $make (param $data (ref null $do_u8)) (result i32 i32 i32 i32)") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 2\n    i32.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rebuilds a struct for a scalar-list managed field replacement" {
    const source =
        \\Box {
        \\    flags [bool]
        \\    tag i32
        \\}
        \\replace(box Box, flags [bool]) -> Box {
        \\    return @set(box, .flags, flags)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $flags (ref null $do_bool))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an exact nested byte-list update inside a struct field" {
    const source =
        \\Box {
        \\    value [u8]
        \\    tag i32
        \\}
        \\rewrite(box Box, index usize, scalar u8) -> Box {
        \\    return @set(box, .value, @set(@get(box, .value), index, scalar))
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_u8 $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.set $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rebuilds a struct for float scalar-list managed field replacements" {
    const source =
        \\F32Box {
        \\    values [f32]
        \\    tag i32
        \\}
        \\F64Box {
        \\    values [f64]
        \\    tag i32
        \\}
        \\replace_f32(box F32Box, values [f32]) -> F32Box {
        \\    return @set(box, .values, values)
        \\}
        \\replace_f64(box F64Box, values [f64]) -> F64Box {
        \\    return @set(box, .values, values)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $values (ref null $do_f32))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $values (ref null $do_f64))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $f32box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $f64box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rebuilds a nested managed struct field from a direct local" {
    const source =
        \\Inner {
        \\    value [u8]
        \\}
        \\Outer {
        \\    inner Inner
        \\    tag i32
        \\}
        \\replace(outer Outer, inner Inner) -> Outer {
        \\    return @set(outer, .inner, inner)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(type $inner ") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(field $inner (ref null $inner))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync gets a nested managed struct field as its declared type" {
    const source =
        \\Inner {
        \\    value [u8]
        \\}
        \\Outer {
        \\    inner Inner
        \\}
        \\get_inner(outer Outer) -> Inner {
        \\    return @get(outer, .inner)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $inner))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects a nested managed struct producer before WAT emission" {
    const source =
        \\Inner {
        \\    value [u8]
        \\}
        \\Outer {
        \\    inner Inner
        \\}
        \\identity(inner Inner) -> Inner {
        \\    return inner
        \\}
        \\replace(outer Outer, inner Inner) -> Outer {
        \\    return @set(outer, .inner, identity(inner))
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncProducer, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers a one-level nested managed field getter" {
    const source =
        \\Inner {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Outer {
        \\    inner Inner
        \\    id i32
        \\}
        \\read_tag(outer Outer) -> i32 {
        \\    return @get(outer, .inner, .tag)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers static field reflection getter through typed struct access" {
    const source =
        \\User {
        \\    name text
        \\}
        \\take_name(user User) -> text {
        \\    loop field = fields(User) {
        \\        if @eq(@field_name(field), "name") {
        \\            return @field_get(user, field)
        \\        }
        \\    }
        \\    return ""
        \\}
        \\start() {
        \\    user User = User{name = "amy"}
        \\    name text = take_name(user)
        \\    return
        \\}
    ;
    codegen_callbacks.install_collect_body_locals(codegen_body.collect_body_locals);
    codegen_callbacks.install_collect_body_locals_with_mode(codegen_body.collect_body_locals_with_mode);
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $user (ref null $user))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $user $name") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "field-reflect-gc type=User") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers an inferred live-source field reflection getter" {
    const source =
        \\User {
        \\    name text
        \\    id i32
        \\}
        \\take_name(user User) -> text {
        \\    loop field = fields(User) {
        \\        if @eq(@field_name(field), "name") {
        \\            got = @field_get(user, field)
        \\            id i32 = @get(user, .id)
        \\            if @eq(id, 0) return ""
        \\            return got
        \\        }
        \\    }
        \\    return ""
        \\}
        \\start() {}
    ;
    codegen_callbacks.install_collect_body_locals(codegen_body.collect_body_locals);
    codegen_callbacks.install_collect_body_locals_with_mode(codegen_body.collect_body_locals_with_mode);
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $__field_23_0_got (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "gc-root overwrite $__field_23_0_got") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $user $name") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "field-reflect-gc type=User") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rebuilds a one-level nested managed scalar field" {
    const source =
        \\Inner {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Outer {
        \\    inner Inner
        \\    id i32
        \\}
        \\update(outer Outer) -> Outer {
        \\    return @set(outer, .inner, .tag, 9)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync keeps direct scalar field setters on the single-level path" {
    const source =
        \\Box {
        \\    tag i32
        \\    value [u8]
        \\}
        \\update(box Box) -> Box {
        \\    return @set(box, .tag, 9)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $box $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

fn append_nested_path_test_source(allocator: std.mem.Allocator, source: *std.ArrayList(u8), depth: usize, missing_terminal: bool) !void {
    for (0..depth + 1) |index| {
        const declaration = try std.fmt.allocPrint(allocator, "Level{d} {{\n", .{index});
        defer allocator.free(declaration);
        try source.appendSlice(allocator, declaration);
        if (index < depth) {
            const child = try std.fmt.allocPrint(allocator, "    child Level{d}\n", .{index + 1});
            defer allocator.free(child);
            try source.appendSlice(allocator, child);
        } else {
            try source.appendSlice(allocator, "    payload [u8]\n");
        }
        try source.appendSlice(allocator, "    tag i32\n}\n");
    }

    try source.appendSlice(allocator, "read_path(top Level0) -> i32 {\n    return @get(top");
    for (0..depth) |_| try source.appendSlice(allocator, ", .child");
    try source.appendSlice(allocator, if (missing_terminal) ", .missing)\n}\n" else ", .tag)\n}\n");

    try source.appendSlice(allocator, "write_path(top Level0) -> Level0 {\n    return @set(top");
    for (0..depth) |_| try source.appendSlice(allocator, ", .child");
    try source.appendSlice(allocator, if (missing_terminal) ", .missing, 7)\n}\n" else ", .tag, 7)\n}\n");
    try source.appendSlice(allocator, "start() {}\n");
}

test "GC sync lowers nested managed scalar paths without a depth cap" {
    for ([_]usize{ 6, 12 }) |depth| {
        var source = std.ArrayList(u8).empty;
        defer source.deinit(std.testing.allocator);
        try append_nested_path_test_source(std.testing.allocator, &source, depth, false);

        const wat = try emit_test_source(std.testing.allocator, source.items);
        defer std.testing.allocator.free(wat);
        for (0..depth) |index| {
            const child_read = try std.fmt.allocPrint(std.testing.allocator, "struct.get $level{d} $child", .{index});
            defer std.testing.allocator.free(child_read);
            try std.testing.expect(std.mem.indexOf(u8, wat, child_read) != null);
        }
        const terminal_read = try std.fmt.allocPrint(std.testing.allocator, "struct.get $level{d} $tag", .{depth});
        defer std.testing.allocator.free(terminal_read);
        try std.testing.expect(std.mem.indexOf(u8, wat, terminal_read) != null);
        const expected_struct_news = depth + 1;
        try std.testing.expectEqual(expected_struct_news, std.mem.count(u8, wat, "struct.new $level"));
        try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
    }
}

test "GC sync rejects a missing terminal field at arbitrary nested depth" {
    var source = std.ArrayList(u8).empty;
    defer source.deinit(std.testing.allocator);
    try append_nested_path_test_source(std.testing.allocator, &source, 12, true);
    try std.testing.expectError(error.UnsupportedGcSyncExpression, emit_test_source(std.testing.allocator, source.items));
}

test "GC sync lowers a five-level nested managed scalar field" {
    const source =
        \\Core {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Leaf {
        \\    core Core
        \\    tag i32
        \\}
        \\Middle {
        \\    leaf Leaf
        \\    tag i32
        \\}
        \\Inner {
        \\    middle Middle
        \\    tag i32
        \\}
        \\Outer {
        \\    inner Inner
        \\    tag i32
        \\}
        \\Top {
        \\    outer Outer
        \\    tag i32
        \\}
        \\update(top Top) -> Top {
        \\    return @set(top, .outer, .inner, .middle, .leaf, .core, .tag, 13)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $top $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $middle $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $core") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $core") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $top") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync gets a five-level nested managed scalar field" {
    const source =
        \\Core {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Leaf {
        \\    core Core
        \\    tag i32
        \\}
        \\Middle {
        \\    leaf Leaf
        \\    tag i32
        \\}
        \\Inner {
        \\    middle Middle
        \\    tag i32
        \\}
        \\Outer {
        \\    inner Inner
        \\    tag i32
        \\}
        \\Top {
        \\    outer Outer
        \\    tag i32
        \\}
        \\read_value(top Top) -> i32 {
        \\    return @get(top, .outer, .inner, .middle, .leaf, .core, .tag)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $top $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $middle $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $core") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $core $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a two-level nested managed scalar field" {
    const source =
        \\Leaf {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Inner {
        \\    leaf Leaf
        \\    tag i32
        \\}
        \\Outer {
        \\    inner Inner
        \\    tag i32
        \\}
        \\update(outer Outer) -> Outer {
        \\    return @set(outer, .inner, .leaf, .tag, 9)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync gets a two-level nested managed field" {
    const source =
        \\Leaf {
        \\    value [u8]
        \\}
        \\Inner {
        \\    leaf Leaf
        \\}
        \\Outer {
        \\    inner Inner
        \\}
        \\read_value(outer Outer) -> [u8] {
        \\    return @get(outer, .inner, .leaf, .value)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a three-level nested managed field" {
    const source =
        \\Leaf {
        \\    value [u8]
        \\    tag i32
        \\}
        \\Middle {
        \\    leaf Leaf
        \\}
        \\Inner {
        \\    middle Middle
        \\}
        \\Outer {
        \\    inner Inner
        \\}
        \\update(outer Outer) -> Outer {
        \\    return @set(outer, .inner, .middle, .leaf, .tag, 9)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $middle $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $outer") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync gets a three-level nested managed field" {
    const source =
        \\Leaf {
        \\    value [u8]
        \\}
        \\Middle {
        \\    leaf Leaf
        \\}
        \\Inner {
        \\    middle Middle
        \\}
        \\Outer {
        \\    inner Inner
        \\}
        \\read_value(outer Outer) -> [u8] {
        \\    return @get(outer, .inner, .middle, .leaf, .value)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $outer $inner") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $inner $middle") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $middle $leaf") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $leaf $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a byte-list literal through a typed local" {
    const source =
        \\make() -> [u8] {
        \\    value [u8] = .{7, 12, 17}
        \\    return value
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $value (ref null $do_u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_u8 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a string literal in a byte-list result context" {
    const source =
        \\make() -> [u8] {
        \\    return "abc"
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.new_fixed $do_u8 3") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_text") == null);
}

test "GC sync lowers scalar-list get through a typed GC array" {
    const source =
        \\first(xs [i32]) -> i32 {
        \\    return @get(xs, 0)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.get $do_i32") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync admits one direct call returning a classified managed value" {
    const source =
        \\make() -> [u8] {
        \\    return .{1, 2, 3}
        \\}
        \\relay() -> [u8] {
        \\    return make()
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $make") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $do_u8))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a Tuple text byte-list persistent update" {
    const source =
        \\rewrite(pair Tuple<text, [u8]>) -> Tuple<text, [u8]> {
        \\    return Tuple<text, [u8]>{@get(pair, 0), @set(@get(pair, 1), 0, 65)}
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $pair (ref null $tuple_text_bytes))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(result (ref null $tuple_text_bytes))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $tuple_text_bytes $text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_u8 $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $tuple_text_bytes") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects tuple identity outside the admitted persistent rewrite" {
    const source =
        \\identity(pair Tuple<text, [u8]>) -> Tuple<text, [u8]> {
        \\    return pair
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a nonzero tuple byte-list update index" {
    const source =
        \\rewrite(pair Tuple<text, [u8]>) -> Tuple<text, [u8]> {
        \\    return Tuple<text, [u8]>{@get(pair, 0), @set(@get(pair, 1), 1, 65)}
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a local tuple outside the admitted rewrite" {
    const source =
        \\start() {
        \\    pair Tuple<text, [u8]> = Tuple<text, [u8]>{"hi", .{1, 2}}
        \\    _ = pair
        \\}
    ;
    try std.testing.expectError(error.UnknownGcSyncLocal, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects Tuple storage with a dedicated boundary" {
    const source =
        \\identity(values [Tuple<text, [u8]>]) -> [Tuple<text, [u8]>] {
        \\    return values
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncTupleStorage, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a missing managed child before WAT" {
    const source =
        \\Outer {
        \\    child Missing
        \\}
        \\identity(value Outer) -> Outer {
        \\    return value
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncAggregate, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a direct managed struct cycle before WAT" {
    const source =
        \\A {
        \\    next B
        \\}
        \\B {
        \\    next A
        \\}
        \\identity(value A) -> A {
        \\    return value
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncAggregate, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a resource field from a managed aggregate" {
    const source =
        \\Ticket = @wasi_resource("do:gc/ticket", { .id i64 })
        \\Envelope {
        \\    ticket Ticket
        \\}
        \\identity(value Envelope) -> Envelope {
        \\    return value
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncAggregate, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a standalone WASI resource declaration" {
    const source =
        \\Ticket = @wasi_resource("do:gc/ticket", { .id i64 })
        \\identity(value i32) -> i32 {
        \\    return value
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncAggregate, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers one resolved generic managed identity" {
    const source =
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\relay(input text) -> text {
        \\    return identity(input)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $identity__text (param $value (ref null $do_text)) (result (ref null $do_text))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $identity__text") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $identity (param") == null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a resolved generic managed field update" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\#T
        \\update(box T, next [u8]) -> T {
        \\    return @set(box, .value, next)
        \\}
        \\relay(box Box, next [u8]) -> Box {
        \\    return update(box, next)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $update__Box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(param $box (ref null $box))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $update__Box") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a resolved generic payload-union identity" {
    const source =
        \\Choice = Empty | Bytes([u8])
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\relay(value Choice) -> Choice {
        \\    return identity(value)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(func $identity__Choice (param $value (ref null $choice)) (result (ref null $choice))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $identity__Choice") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers a resolved generic payload-union typed local" {
    const source =
        \\Choice = Empty | Bytes([u8])
        \\#T
        \\identity(value T) -> T {
        \\    out T = value
        \\    return out
        \\}
        \\relay(value Choice) -> Choice {
        \\    return identity(value)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "(local $out (ref null $choice))") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $identity__Choice") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects an unresolved generic binding before WAT" {
    const source =
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncGenericUnresolved, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a resource generic binding before WAT" {
    const source =
        \\Ticket = @wasi_resource("do:gc/ticket", { .id i64 })
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\relay(value Ticket) -> Ticket {
        \\    return identity(value)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncGenericResource, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a generic union binding before WAT" {
    const source =
        \\Choice = TextValue(text) | BytesValue([u8])
        \\#T
        \\identity(value T) -> T {
        \\    return value
        \\}
        \\relay(value Choice) -> Choice {
        \\    return identity(value)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncGenericUnion, emit_test_source(std.testing.allocator, source));
}

test "GC sync lowers len for admitted managed values" {
    const source =
        \\text_len(value text) -> usize {
        \\    return @len(value)
        \\}
        \\bytes_len(value [u8]) -> usize {
        \\    return @len(value)
        \\}
        \\scalar_len(value [i16]) -> usize {
        \\    return @len(value)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $do_text $length") != null);
    try std.testing.expect(std.mem.count(u8, wat, "array.len") >= 2);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers eq for admitted scalar values" {
    const source =
        \\eq_i64(value i64) -> bool {
        \\    return @eq(value, 7)
        \\}
        \\eq_f32(value f32) -> bool {
        \\    return @eq(value, 1.5)
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i64.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "f32.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync lowers eq for an error branch inside a scalar union" {
    const source =
        \\CError error = InvalidHandle | CallFailed
        \\call_c(ptr i32) -> i32 | CError {
        \\    if @eq(ptr, 0) return InvalidHandle
        \\    return CallFailed
        \\}
        \\check() -> nil {
        \\    value = call_c(0)
        \\    if @eq(value, InvalidHandle) return
        \\    return
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $value.__union_tag\n    i32.const 2\n    i32.eq\n    local.get $value.__union_payload_1\n    i32.const 1\n    i32.eq\n    i32.and") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync reads a scalar struct union field after is narrowing" {
    const source =
        \\LoadError error = Bad
        \\Point {
        \\    x usize
        \\    y usize
        \\}
        \\make(data [u8]) -> Point | LoadError {
        \\    n usize = @len(data)
        \\    point Point = Point{x = n, y = n}
        \\    return point
        \\}
        \\test "scalar struct union field narrowing" {
        \\    data [u8] = .{1, 2, 3}
        \\    result = make(data)
        \\    if @is(result, Point) {
        \\        value usize = @get(result, .x)
        \\        if @eq(value, 3) return
        \\    }
        \\}
        \\start() {}
    ;
    const wat = try emit_compiled_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $result.__union_payload_0") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync rejects a floating literal when eq expects bool" {
    const source =
        \\same(flag bool) -> bool {
        \\    return @eq(flag, 1.5)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.GcSyncTypeMismatch, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects a floating literal when eq expects an integer" {
    const source =
        \\same(value i32) -> bool {
        \\    return @eq(value, 1.5)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.GcSyncTypeMismatch, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects an integer literal outside its scalar range" {
    const source =
        \\same(value i8) -> bool {
        \\    return @eq(value, 128)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.GcSyncTypeMismatch, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects len for an unadmitted managed aggregate" {
    const source =
        \\Box {
        \\    value [u8]
        \\}
        \\length(value Box) -> usize {
        \\    return @len(value)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects eq for managed references" {
    const source =
        \\Box {
        \\    value text
        \\}
        \\same(left Box, right Box) -> bool {
        \\    return @eq(left, right)
        \\}
        \\start() {}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncType, emit_test_source(std.testing.allocator, source));
}

test "GC sync rejects recv loop before WAT" {
    const source =
        \\start() {
        \\    ch [i32] = .{1, 2}
        \\    loop value, count = recv(ch) {
        \\        if @eq(count, 1) continue
        \\        if @eq(value, 2) break
        \\    }
        \\    return
        \\}
    ;
    try std.testing.expectError(error.UnsupportedGcSyncExpression, emit_test_source(std.testing.allocator, source));
}

test "GC sync admits a managed byte union with a scalar error payload" {
    const source =
        \\GuardError error = Bad
        \\copy_until_end(bytes [u8]) -> [u8] | GuardError {
        \\    out [u8] = .{}
        \\    return out
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_union") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync forwards a narrowed scalar error into a managed union result" {
    const source =
        \\CrossError error = Bad
        \\parse_digit(byte u8) -> u16 | CrossError {
        \\    return Bad
        \\}
        \\forward_error(byte u8) -> [u8] | CrossError {
        \\    out [u8] = .{}
        \\    parsed = parse_digit(byte)
        \\    if @is(parsed, CrossError) return parsed
        \\    return out
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "func $forward_error") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $parsed.__union_payload_1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_union") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "__arc_") == null);
}

test "GC sync tests a managed union tag without scalar flattening" {
    const source =
        \\GuardError error = Bad
        \\make() -> [u8] | GuardError {
        \\    out [u8] = .{}
        \\    return out
        \\}
        \\has_error() -> bool {
        \\    value = make()
        \\    if @is(value, GuardError) return true
        \\    return false
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.get $do_union $tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 2") != null);
}

test "GC sync admits a dynamic byte-list put in a managed union producer" {
    const source =
        \\GuardError error = Bad
        \\copy_until_end(bytes [u8]) -> [u8] | GuardError {
        \\    out [u8] = .{}
        \\    i usize = 0
        \\    loop {
        \\        if @eq(i, @len(bytes)) return out
        \\        out = @put(out, @get(bytes, i))
        \\        i = @add(i, 1)
        \\    }
        \\}
        \\start() {}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "array.copy $do_u8 $do_u8") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "struct.new $do_union") != null);
}

test "GC sync lowers a value match with literal arms and wildcard" {
    const source =
        \\start() {
        \\    value u8 = 2
        \\    result u8 = match value {
        \\        1 => 10
        \\        2 => @eq(value, 2) -> 20
        \\        _ => 30
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.and") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 30") != null);
}

test "GC sync lowers a statement match with literal arms and wildcard" {
    const source =
        \\done(value u8) -> nil {
        \\    return
        \\}
        \\start() {
        \\    value u8 = 2
        \\    match value {
        \\        1 => done(value)
        \\        _ => done(value)
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.eq") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $done") != null);
}

test "GC sync lowers a named match predicate" {
    const source =
        \\is_two(value u8) -> bool {
        \\    return @eq(value, 2)
        \\}
        \\start() {
        \\    value u8 = 2
        \\    result u8 = match value {
        \\        is_two -> 10
        \\        _ => 20
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $is_two") != null);
}

test "GC sync passes explicit match predicate environment" {
    const source =
        \\is_value(value u8, wanted u8) -> bool {
        \\    return @eq(value, wanted)
        \\}
        \\start() {
        \\    value u8 = 2
        \\    result u8 = match value {
        \\        is_value(2) -> 10
        \\        _ => 20
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "call $is_value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 2") != null);
}

test "GC sync binds a scalar value pattern inside its arm" {
    const source =
        \\start() {
        \\    value u8 = 2
        \\    result u8 = match value {
        \\        (number u8) => @eq(number, 2) -> number
        \\        _ => 30
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "local.get $value") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 30") != null);
}

test "GC sync matches a value-enum branch" {
    const source =
        \\Color u8 = Red(1) | Blue(2)
        \\start() {
        \\    value Color = Blue
        \\    result u8 = match value {
        \\        Red => 10
        \\        _ => 20
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.const 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "i32.eq") != null);
}

test "GC sync narrows a union type pattern in match" {
    const source =
        \\start() {
        \\    value u8 | nil = nil
        \\    value = 2
        \\    result u8 = match value {
        \\        (number u8) => number
        \\        _ => 0
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$value.__union_tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$value.__union_payload_0") != null);
}

test "GC sync matches a nil union branch" {
    const source =
        \\start() {
        \\    value u8 | nil = nil
        \\    result u8 = match value {
        \\        nil => 0
        \\        _ => 1
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$value.__union_tag") != null);
}

test "GC sync matches an error-enum branch inside a union" {
    const source =
        \\Failure error = Bad | Other
        \\start() {
        \\    value u8 | Failure = Bad
        \\    result u8 = match value {
        \\        Bad => 1
        \\        _ => 0
        \\    }
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$value.__union_tag") != null);
    try std.testing.expect(std.mem.indexOf(u8, wat, "$value.__union_payload_0") != null);
}

test "GC sync applies one scalar replacement to multiple array indexes" {
    const source =
        \\start() {
        \\    values [u8] = .{1, 2, 3}
        \\    changed [u8] = @set(values, .{0, 2}, 9)
        \\}
    ;
    const wat = try emit_test_source(std.testing.allocator, source);
    defer std.testing.allocator.free(wat);
    try std.testing.expectEqual(@as(usize, 1), std.mem.count(u8, wat, "array.copy $do_u8 $do_u8"));
    try std.testing.expectEqual(@as(usize, 2), std.mem.count(u8, wat, "array.set $do_u8"));
}
