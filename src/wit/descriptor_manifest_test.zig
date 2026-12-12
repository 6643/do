const std = @import("std");
const manifest = @import("descriptor_manifest.zig");

const valid_source =
    "{\"schema\":1,\"toolchain\":\"wasm-tools 1.255.0\",\"descriptors\":[" ++
    "{\"id\":\"wasi:random/random.get-random-bytes@0.3.0-rc-2025-09-16/lift\"," ++
    "\"source\":\"src/build/p3_wit/random.wit\",\"world_source\":\"src/build/p3_wit/world.wit\"," ++
    "\"package\":\"wasi:random@0.3.0-rc-2025-09-16\",\"world\":\"imports\"," ++
    "\"interface\":\"random\",\"member\":\"get-random-bytes\",\"direction\":\"lift\"," ++
    "\"params\":[\"u64\"],\"result\":\"list<u8>\"," ++
    "\"source_sha256\":\"sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa\"," ++
    "\"canonical_import\":{\"module\":\"wasi:random/random@0.3.0-rc-2025-09-16\",\"name\":\"get-random-bytes\"}}]}";

const measured_layout_prefix =
    "\"measured_layout\":{\"kind\":\"record\",\"byte_size\":12,\"alignment\":4," ++
    "\"fields\":[" ++
    "{\"name\":\"code\",\"offset\":0,\"byte_size\":4,\"alignment\":4}," ++
    "{\"name\":\"label\",\"offset\":4,\"byte_size\":8,\"alignment\":4}]," ++
    "\"children\":[" ++
    "{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":4,\"alignment\":4,\"core_type\":\"i32\"}," ++
    "{\"kind\":\"text\",\"pointer_offset\":0,\"length_offset\":4,\"byte_size\":8,\"alignment\":4," ++
    "\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}]}," ++ "\"canonical_import\":";

const map_measured_layout_prefix =
    "\"measured_layout\":{\"kind\":\"map\",\"byte_size\":8,\"alignment\":4," ++
    "\"pointer_offset\":0,\"length_offset\":4,\"element_byte_size\":8," ++
    "\"element_stride\":8,\"element_alignment\":4," ++
    "\"key\":{\"offset\":0,\"byte_size\":4,\"alignment\":4}," ++
    "\"value\":{\"offset\":4,\"byte_size\":4,\"alignment\":4}," ++
    "\"capacity\":2,\"accepted_lengths\":[0,1,2]," ++
    "\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}," ++
    "\"canonical_import\":";

const tuple_measured_layout_prefix =
    "\"measured_layout\":{\"kind\":\"tuple\",\"byte_size\":12,\"alignment\":4," ++
    "\"fields\":[" ++
    "{\"offset\":0,\"byte_size\":4,\"alignment\":4," ++
    "\"indirect\":{\"core_words\":[\"i32\",\"i64\"],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}}," ++
    "{\"offset\":4,\"byte_size\":8,\"alignment\":4}]," ++
    "\"children\":[" ++
    "{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":4,\"alignment\":4,\"core_type\":\"i32\"}," ++
    "{\"kind\":\"byte_list\",\"byte_size\":8,\"alignment\":4," ++
    "\"pointer_offset\":0,\"length_offset\":4,\"element_byte_size\":1," ++
    "\"element_stride\":1,\"element_alignment\":1,\"capacity\":8," ++
    "\"accepted_lengths\":[0,1,8],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}]," ++
    "\"indirect\":{\"core_words\":[\"i32\"],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}}," ++
    "\"canonical_import\":";

const record_field_indirect_layout_prefix =
    "\"measured_layout\":{\"kind\":\"record\",\"byte_size\":24,\"alignment\":8," ++
    "\"fields\":[" ++
    "{\"name\":\"value\",\"offset\":0,\"byte_size\":8,\"alignment\":8," ++
    "\"indirect\":{\"core_words\":[\"i32\",\"i64\"],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}}," ++
    "{\"name\":\"tail\",\"offset\":8,\"byte_size\":8,\"alignment\":8}]," ++
    "\"children\":[" ++
    "{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":8,\"alignment\":8,\"core_type\":\"i64\"}," ++
    "{\"kind\":\"scalar\",\"offset\":8,\"byte_size\":8,\"alignment\":8,\"core_type\":\"i64\"}]," ++
    "\"indirect\":{\"core_words\":[\"i32\"],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}}," ++
    "\"canonical_import\":";

fn source_with_measurement(allocator: std.mem.Allocator, prefix: []const u8) ![]u8 {
    return std.mem.replaceOwned(u8, allocator, valid_source, "\"canonical_import\":", prefix);
}

test "descriptor manifest decodes a measured record layout" {
    const source = try source_with_measurement(std.testing.allocator, measured_layout_prefix);
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(std.testing.allocator, source);
    defer parsed.deinit(std.testing.allocator);
    const layout = parsed.document.descriptors[0].measured_layout orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(manifest.MeasurementKind.record, layout.kind);
    try std.testing.expectEqual(@as(u32, 12), layout.byte_size);
    try std.testing.expectEqual(@as(usize, 2), layout.fields.len);
    try std.testing.expectEqualStrings("label", layout.fields[1].name);
    try std.testing.expectEqual(@as(usize, 2), layout.children.len);
    try std.testing.expectEqualStrings("i32", layout.children[0].core_type.?);
}

test "descriptor manifest preserves record field indirect measurements" {
    const source = try source_with_measurement(std.testing.allocator, record_field_indirect_layout_prefix);
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(std.testing.allocator, source);
    defer parsed.deinit(std.testing.allocator);
    const layout = parsed.document.descriptors[0].measured_layout orelse return error.TestUnexpectedResult;
    try std.testing.expect(layout.fields[0].indirect != null);
    try std.testing.expectEqual(@as(usize, 2), layout.fields[0].indirect.?.core_words.len);
    try std.testing.expectEqualStrings("i64", layout.fields[0].indirect.?.core_words[1]);
    try std.testing.expect(layout.indirect != null);
}

test "descriptor manifest rejects a measured child count drift" {
    const malformed = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        measured_layout_prefix,
        ",\"children\":[{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":4,\"alignment\":4,\"core_type\":\"i32\"},{\"kind\":\"text\",\"pointer_offset\":0,\"length_offset\":4,\"byte_size\":8,\"alignment\":4,\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\"}]},",
        ",\"children\":[{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":4,\"alignment\":4,\"core_type\":\"i32\"}]},",
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(malformed);
    const source = try source_with_measurement(std.testing.allocator, malformed);
    defer std.testing.allocator.free(source);
    try std.testing.expectError(error.DescriptorMeasurementInvalid, manifest.parse(std.testing.allocator, source));
}

test "descriptor manifest decodes a map measurement" {
    const source = try source_with_measurement(std.testing.allocator, map_measured_layout_prefix);
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(std.testing.allocator, source);
    defer parsed.deinit(std.testing.allocator);
    const layout = parsed.document.descriptors[0].measured_layout orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(manifest.MeasurementKind.map, layout.kind);
    try std.testing.expectEqual(@as(u32, 8), layout.byte_size);
    try std.testing.expectEqual(@as(u32, 0), layout.map_key.?.offset);
    try std.testing.expectEqual(@as(u32, 4), layout.map_value.?.offset);
    try std.testing.expectEqual(@as(usize, 3), layout.accepted_lengths.len);
}

test "descriptor manifest decodes an indirect Tuple byte-list measurement" {
    const source = try source_with_measurement(std.testing.allocator, tuple_measured_layout_prefix);
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(std.testing.allocator, source);
    defer parsed.deinit(std.testing.allocator);
    const layout = parsed.document.descriptors[0].measured_layout orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(manifest.MeasurementKind.tuple, layout.kind);
    try std.testing.expectEqual(@as(usize, 2), layout.tuple_fields.len);
    try std.testing.expect(layout.tuple_fields[0].indirect != null);
    try std.testing.expectEqual(@as(usize, 2), layout.tuple_fields[0].indirect.?.core_words.len);
    try std.testing.expectEqualStrings("i64", layout.tuple_fields[0].indirect.?.core_words[1]);
    try std.testing.expectEqual(@as(u32, 4), layout.tuple_fields[1].offset);
    try std.testing.expectEqual(manifest.MeasurementKind.byte_list, layout.children[1].kind);
    try std.testing.expectEqual(@as(usize, 1), layout.indirect.?.core_words.len);
    try std.testing.expectEqualStrings("i32", layout.indirect.?.core_words[0]);
}

test "repository descriptor manifest parses the indirect Tuple lift" {
    const source = try std.Io.Dir.cwd().readFileAlloc(
        std.testing.io,
        "../docs/wit/gc_descriptor_manifest.json",
        std.testing.allocator,
        .limited(1024 * 1024),
    );
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(
        std.testing.allocator,
        source,
    );
    defer parsed.deinit(std.testing.allocator);
    const descriptor = try parsed.find_descriptor("demo:marshal-tuple-list-lift/api.receive@1.0.0/lift");
    const layout = descriptor.measured_layout orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(manifest.MeasurementKind.tuple, layout.kind);
    try std.testing.expectEqual(@as(usize, 1), layout.indirect.?.core_words.len);
    try std.testing.expectEqualStrings("i32", layout.indirect.?.core_words[0]);
}

test "descriptor manifest rejects a map measurement without value facts" {
    const malformed = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        map_measured_layout_prefix,
        "\"value\":{\"offset\":4,\"byte_size\":4,\"alignment\":4},",
        "",
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(malformed);
    const source = try source_with_measurement(std.testing.allocator, malformed);
    defer std.testing.allocator.free(source);
    try std.testing.expectError(error.DescriptorMeasurementInvalid, manifest.parse(std.testing.allocator, source));
}

test "descriptor manifest rejects an invalid measured allocation action" {
    const malformed = std.mem.replaceOwned(u8, std.testing.allocator, measured_layout_prefix, "cabi_realloc", "malloc") catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(malformed);
    const source = try source_with_measurement(std.testing.allocator, malformed);
    defer std.testing.allocator.free(source);
    try std.testing.expectError(error.DescriptorMeasurementInvalid, manifest.parse(std.testing.allocator, source));
}

test "descriptor manifest parses a bounded WIT record" {
    var parsed = try manifest.parse(std.testing.allocator, valid_source);
    defer parsed.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(u32, 1), parsed.document.schema);
    try std.testing.expectEqualStrings("wasm-tools 1.255.0", parsed.document.toolchain);
    try std.testing.expectEqual(@as(usize, 1), parsed.document.descriptors.len);
    const descriptor = parsed.document.descriptors[0];
    try std.testing.expectEqualStrings("imports", descriptor.world);
    try std.testing.expectEqualStrings("list<u8>", descriptor.result);
}

test "descriptor manifest parses an explicit map pair-list ABI shape" {
    const source = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        valid_source,
        "\"source_sha256\":",
        "\"map_abi\":{\"key\":\"string\",\"value\":\"u32\",\"representation\":\"pair-list\"},\"source_sha256\":",
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(source);
    var parsed = try manifest.parse(std.testing.allocator, source);
    defer parsed.deinit(std.testing.allocator);
    const map_abi = parsed.document.descriptors[0].map_abi orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("string", map_abi.key);
    try std.testing.expectEqualStrings("u32", map_abi.value);
    try std.testing.expectEqualStrings("pair-list", map_abi.representation);
}

test "descriptor manifest rejects a non-scalar map key" {
    const source = std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        valid_source,
        "\"source_sha256\":",
        "\"map_abi\":{\"key\":\"list<u8>\",\"value\":\"u32\",\"representation\":\"pair-list\"},\"source_sha256\":",
    ) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(source);
    try std.testing.expectError(error.DescriptorMapInvalid, manifest.parse(std.testing.allocator, source));
}

test "descriptor manifest rejects duplicate ids" {
    const duplicate = std.mem.replaceOwned(u8, std.testing.allocator, valid_source, "}]}", "},{\"id\":\"wasi:random/random.get-random-bytes@0.3.0-rc-2025-09-16/lift\"}]}") catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(duplicate);
    try std.testing.expectError(error.DuplicateDescriptorId, manifest.parse(std.testing.allocator, duplicate));
}

test "descriptor manifest rejects traversal paths" {
    const escaped = std.mem.replaceOwned(u8, std.testing.allocator, valid_source, "src/build/p3_wit/random.wit", "../random.wit") catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(escaped);
    try std.testing.expectError(error.DescriptorPathInvalid, manifest.parse(std.testing.allocator, escaped));
}

test "descriptor manifest rejects invalid source hashes" {
    const invalid = std.mem.replaceOwned(u8, std.testing.allocator, valid_source, "sha256:aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "sha256:bad") catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
    };
    defer std.testing.allocator.free(invalid);
    try std.testing.expectError(error.DescriptorHashInvalid, manifest.parse(std.testing.allocator, invalid));
}

test "descriptor manifest lookup rejects unknown ids" {
    var parsed = try manifest.parse(std.testing.allocator, valid_source);
    defer parsed.deinit(std.testing.allocator);
    try std.testing.expectError(error.DescriptorNotFound, parsed.find_descriptor("missing"));
}
