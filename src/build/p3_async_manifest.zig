const std = @import("std");
const p3_http_wit_manifest = @import("p3_http_wit_manifest.zig");
const p3_filesystem_wit_manifest = @import("p3_filesystem_wit_manifest.zig");
const wit_abi_layout = @import("wit_abi_layout.zig");
const wit_abi_types = @import("wit_abi_types.zig");
const marshal_types = @import("codegen_component_marshal_types.zig");

pub const Descriptor = struct {
    locator: []const u8,
    member: []const u8,
    effect: []const u8,
    params: []const []const u8,
    result: []const u8,
    resource: ?[]const u8,
    wit_sha256: ?[]const u8,
    canonical: Canonical,
    wit: Wit,
};

pub const LoweringShape = union(enum) {
    scalar_unit: ScalarUnitShape,
    async_host_scalar_argument: ScalarUnitShape,
    async_map_u32_u32: AsyncMapShape,
    unit_result_tag: void,
    scalar_result: ScalarResultShape,
    filesystem_get_type: FilesystemGetTypeShape,
    filesystem_get_flags: FilesystemGetFlagsShape,
    filesystem_sync: FilesystemSyncShape,
    filesystem_set_size: FilesystemSetSizeShape,
    filesystem_sync_data: FilesystemSyncDataShape,
    filesystem_advise: FilesystemAdviseShape,
    filesystem_metadata_hash: FilesystemMetadataHashShape,
    filesystem_metadata_hash_at: FilesystemMetadataHashAtShape,
    filesystem_open_at: FilesystemOpenAtShape,
    filesystem_stat: FilesystemStatShape,
    filesystem_stat_at: FilesystemStatAtShape,
    future_owned_resource: FutureOwnedCanonical,
    resource_result_2word: ResourceResult2WordShape,
    resource_result_nested: ResourceResultNestedShape,
    http_resource_result: HttpResourceResultShape,
    http_request_constructor: HttpRequestConstructorShape,
    http_stream_reader: HttpStreamReaderShape,
    stream_reader_acquire: StreamReaderShape,
    filesystem_byte_stream_reader: FilesystemByteStreamReaderShape,
    record_stream_reader: RecordStreamReaderShape,
    record_resource_list_stream_reader: RecordResourceListStreamShape,
    owned_record_stream_producer: OwnedRecordStreamProducerShape,
    record_resource_mixed_stream_producer: MixedOwnedRecordStreamProducerShape,
    record_resource_pair_stream_producer: OwnedRecordPairStreamProducerShape,
    record_resource_triple_stream_producer: OwnedRecordTripleStreamProducerShape,
    record_resource_nested_stream_producer: OwnedRecordNestedStreamProducerShape,
    record_resource_pair_parameterized_stream_producer: ParameterizedOwnedRecordPairStreamProducerShape,
    record_resource_list_owned_record_stream_producer: ListOwnedRecordStreamProducerShape,
    recursive_record_stream_producer: RecursiveRecordStreamProducerShape,
    record_resource_two_list_owned_record_stream_producer: TwoListOwnedRecordStreamProducerShape,
    record_resource_list_stream_producer: RecordResourceListStreamProducerShape,
    record_resource_list_stream_dynamic_producer: RecordResourceListStreamProducerShape,
    record_resource_list_stream_batched_producer: RecordResourceListStreamProducerShape,
    scalar_list_stream_producer: ScalarListStreamProducerShape,
    variant_resource_stream_reader: VariantResourceStreamShape,
    stream_writer: StreamWriterShape,
    filesystem_byte_stream_writer: FilesystemByteStreamWriterShape,
};

/// ABI facts for the one private async `map<u32, u32>` admission slice.
/// Keeping this shape distinct from scalar async descriptors prevents the
/// generic async matcher from accepting arbitrary map layouts.
pub const AsyncMapShape = struct {
    source_param: []const u8,
    source_result: []const u8,
};

/// ABI facts observed for a record-valued stream that is intentionally not
/// admitted to lowering yet. Keep this separate from LoweringShape so the
/// manifest can preserve evidence without widening the compiler surface.
pub const UnsupportedShape = union(enum) {
    record_stream_reader: RecordStreamReaderShape,
};

pub const RecordStreamReaderShape = struct {
    element: []const u8,
    stream_index: usize,
    future_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    future: FutureCanonical,
    record_layout: ?RecordLayout = null,
};

/// ABI facts for the one registered `stream<list<resource-entry>>` slice.
/// This is deliberately distinct from record streams: the list allocation and
/// per-element ownership transfer have their own bounded cleanup contract.
pub const RecordResourceListStreamShape = struct {
    element: []const u8,
    stream_index: usize,
    future_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    future: FutureCanonical,
    record_layout: RecordLayout,
    list_layout: ListResourceLayout,
};

pub const RecordResourceListStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    list_layout: ListResourceLayout,
    producer: ProducerCanonical,
};

pub const ListOwnedRecordStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    record_list_layout: RecordListLayout,
    producer: ProducerCanonical,
};

pub const RecursiveRecordStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    producer: ProducerCanonical,
};

pub const RecursiveProducerMeasurement = struct {
    details_byte_size: u32,
    details_alignment: u32,
    details_pairs_offset: u32,
    details_pairs_byte_size: u32,
    map: wit_abi_layout.MapLayoutMeasurement,
    tuple: wit_abi_layout.TupleMeasurement,
    list: wit_abi_layout.ListLayoutMeasurement,
};

pub const RecursivePayloadResourceAction = struct {
    path: []const []const u8,
    resource: []const u8,
    drop_import: []const u8,
};

pub const RecursivePayloadCanonical = struct {
    source_type: wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    resource_actions: []const RecursivePayloadResourceAction,
};

/// ABI facts for the private `stream<two-list-entry>` producer. The record has
/// two independent scalar-list backing spans plus one owned ticket; keep this
/// shape distinct from the single-list route so admission cannot widen to an
/// arbitrary number of list fields.
pub const TwoListOwnedRecordStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

/// ABI facts for the private direct `stream<resource-entry>` producer. This
/// shape intentionally excludes list metadata: a single record is transferred
/// directly through the stream and owns exactly one ticket field.
pub const OwnedRecordStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

/// ABI facts for the private mixed `stream<mixed-entry>` producer. The record
/// keeps one ordinary scalar field separate from one owned resource leaf.
pub const MixedOwnedRecordStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

/// ABI facts for the private direct `stream<resource-pair>` producer. This is
/// intentionally a separate shape from the single-owned-field producer so
/// admission cannot widen to arbitrary owned records.
pub const OwnedRecordPairStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

pub const OwnedRecordTripleStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

/// ABI facts for the private fixed one-level nested `stream<outer>` producer.
/// The canonical slot is flattened, but the source ownership path remains
/// `outer.inner.ticket` and is validated separately from the core layout.
pub const OwnedRecordNestedStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ProducerCanonical,
};

/// ABI facts for the private parameterized direct `stream<resource-pair>`
/// producer. Keep its producer metadata separate from the static pair route so
/// an explicit seed-parameter contract cannot widen the static validator.
pub const ParameterizedOwnedRecordPairStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    record_layout: RecordLayout,
    producer: ParameterizedOwnedRecordPairProducerCanonical,
};

/// ABI facts for the private `stream<list<u32>>` probe. This is intentionally
/// scalar-only: it has neither resource ownership nor record layout metadata.
pub const ScalarListStreamProducerShape = struct {
    element: []const u8,
    stream_index: usize,
    method: StreamOperation,
    stream: StreamCanonical,
    list_layout: ScalarListLayout,
    producer: ScalarListProducerCanonical,
};

/// ABI facts for the private `stream<event>` probe. Unlike the general stream
/// records, this probe only imports the read/drop operations that were
/// measured by the hand-written canonical WAT.
pub const VariantResourceStreamShape = struct {
    element: []const u8,
    stream_index: usize,
    future_index: usize,
    stream_read: StreamOperation,
    stream_drop_readable: StreamOperation,
    future_read: StreamOperation,
    future_drop_readable: StreamOperation,
    ticket_drop_import: []const u8,
    event: VariantEventLayout,
};

pub const VariantEventLayout = struct {
    tag_offset: u32,
    payload_offset: u32,
    byte_size: u32,
    alignment: u32,
    variants: []const VariantEventBranch,
};

pub const VariantEventBranch = struct {
    name: []const u8,
    tag: u32,
    payload: ?[]const u8,
};

const VariantStreamCanonical = struct {
    element: []const u8,
    read: StreamOperation,
    drop_readable: StreamOperation,
};

const VariantFutureCanonical = struct {
    read: StreamOperation,
    drop_readable: StreamOperation,
};

pub const ListResourceLayout = struct {
    result_pointer_offset: u32,
    result_length_offset: u32,
    element_stride: u32,
    ticket_offset: u32,
    max_items: u32,
};

pub const RecordListLayout = struct {
    pointer_offset: u32,
    length_offset: u32,
    element_stride: u32,
    max_items: u32,
};

pub const ScalarListLayout = struct {
    result_pointer_offset: u32,
    result_length_offset: u32,
    element_stride: u32,
    max_items: u32,
};

pub const ProducerCanonical = struct {
    source_module: []const u8,
    source_import_name: []const u8,
    source_core_params: []const []const u8,
    source_core_results: []const []const u8,
    resource_drop_import: []const u8,
    stream_capacity: u32,
    terminal: []const u8,
    runtime_count_param: ?[]const u8 = null,
    runtime_max: ?u32 = null,
    runtime_mode_param: ?[]const u8 = null,
    mode_admission: ?ProducerModeAdmission = null,
    mode_error_codes: []const ProducerModeErrorCode = &.{},
    batch_count: ?u32 = null,
    batch_lengths: ?[]const u32 = null,
};

pub const ProducerModeAdmission = union(enum) {
    reject_values: []const u32,
    max_value: u32,
    allow_values: []const u32,
};

pub const ProducerErrorCode = enum(u32) { io = 0, pipe = 1, invalid_mode = 2 };

pub const ProducerModeErrorCode = struct {
    mode: u32,
    error_code: ProducerErrorCode,
};

pub const ProducerCancellation = struct {
    before_write_modes: []const u32 = &.{},
    after_write_modes: []const u32 = &.{},
    result: enum { ok, pipe } = .pipe,

    pub fn deinit(self: ProducerCancellation, allocator: std.mem.Allocator) void {
        if (self.before_write_modes.len != 0) allocator.free(self.before_write_modes);
        if (self.after_write_modes.len != 0) allocator.free(self.after_write_modes);
    }
};

pub const ProducerEntryRole = enum {
    mode,
    count,
    left_seed,
    middle_seed,
    right_seed,
};

pub const ProducerEntryParam = struct {
    role: ProducerEntryRole,
    name: []const u8,
    core_type: []const u8,
};

pub const ProducerOutputScalar = union(enum) {
    literal: struct { core_type: []const u8, bits: u64 },
    parameter: []const u8,
    index: void,
    add: ProducerOutputBinary,
    multiply: ProducerOutputBinary,
    conditional: ProducerOutputConditional,
};

pub const ProducerOutputBinary = struct {
    left: *const ProducerOutputScalar,
    right: *const ProducerOutputScalar,
};

pub const ProducerOutputConditional = struct {
    parameter: []const u8,
    equals: u64,
    when_true: *const ProducerOutputScalar,
    when_false: *const ProducerOutputScalar,
};

pub const ProducerOutputLength = union(enum) {
    fixed: u32,
    parameter: []const u8,
    batch_length: u32,
    expression: ProducerOutputScalar,
};

pub const ProducerOutputField = struct {
    name: []const u8,
    value: *const ProducerOutputNode,
};

pub const ProducerOutputSourceCall = struct {
    result_type: []const u8,
    arguments: []const ProducerOutputScalar,
};

pub const ProducerOutputVariant = struct {
    case_name: []const u8,
    payload: ?*const ProducerOutputNode,
};

pub const ProducerOutputList = struct {
    length: ProducerOutputLength,
    element: *const ProducerOutputNode,
};

pub const ProducerOutputStreamSequence = struct {
    writes: []const *const ProducerOutputNode,
};

pub const ProducerOutputNode = union(enum) {
    source_call: ProducerOutputSourceCall,
    scalar: ProducerOutputScalar,
    record: []const ProducerOutputField,
    tuple: []const *const ProducerOutputNode,
    variant: ProducerOutputVariant,
    list: ProducerOutputList,
    stream_sequence: ProducerOutputStreamSequence,
};

pub const ParameterizedOwnedRecordPairProducerCanonical = struct {
    source_module: []const u8,
    source_import_name: []const u8,
    source_core_params: []const []const u8,
    source_core_results: []const []const u8,
    resource_drop_import: []const u8,
    stream_capacity: u32,
    terminal: []const u8,
    runtime_mode_param: []const u8,
    mode_admission: ?ProducerModeAdmission = null,
    left_seed_param: []const u8,
    right_seed_param: []const u8,
    producer_core_params: []const []const u8,
    producer_core_results: []const []const u8,
};

pub const ScalarListProducerCanonical = struct {
    stream_capacity: u32,
    runtime_count_param: []const u8,
    runtime_max: u32,
    control_modes: []const u32 = &.{},
    terminal: []const u8,
};

pub const RecordField = struct {
    name: []const u8,
    core_type: []const u8,
    offset: u32,
};

pub const RecordOwnership = enum {
    none,
    own,
    borrow,
};

pub const RecordNestedPathSegment = struct {
    name: []const u8,
    source_type: []const u8,
};

pub const RecordNestedOwnedLeaf = struct {
    name: []const u8,
    source_type: []const u8,
    storage_name: []const u8,
    resource: []const u8,
    drop_import: []const u8,
};

pub const RecordNestedOwnedPath = struct {
    segments: []const RecordNestedPathSegment,
    leaf: RecordNestedOwnedLeaf,
};

pub const RecordSourceField = struct {
    name: []const u8,
    source_type: []const u8,
    storage: []const []const u8,
    ownership: RecordOwnership = .none,
    resource: ?[]const u8 = null,
    drop_import: ?[]const u8 = null,
    nested_path: ?RecordNestedOwnedPath = null,
};

pub const RecordLayout = struct {
    name: []const u8,
    byte_size: u32,
    alignment: u32 = 4,
    fields: []const RecordField,
    source_fields: []const RecordSourceField,

    pub fn field_offset(self: RecordLayout, name: []const u8) ?u32 {
        for (self.fields) |field| {
            if (std.mem.eql(u8, field.name, name)) return field.offset;
        }
        return null;
    }
};

pub const ScalarUnitShape = struct {
    source_param: []const u8,
    core_param: []const u8,
};

pub const ScalarResultShape = struct {
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
};

/// The one admitted filesystem descriptor method. Its resource receiver has a
/// two-word async-lower call (handle plus completion context), so it cannot be
/// represented by the ordinary numeric scalar-result shape above.
pub const FilesystemGetTypeShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The pinned `descriptor.get-flags` method has a byte-sized canonical
/// result-area payload while its flat task-return payload is promoted to i32.
/// Keep this shape separate from get-type so the emitter cannot reuse the
/// wrong result width or variant encoding.
pub const FilesystemGetFlagsShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The pinned `descriptor.sync` slice has a unit Ok arm and an error-code Err
/// arm. Keep its facts separate from get-type so neither emitter can inherit
/// the other's payload layout accidentally.
pub const FilesystemSyncShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The pinned `descriptor.set-size` slice carries one `u64` argument in
/// addition to the resource receiver. Keep it separate from `descriptor.sync`
/// even though both return unit/error-code, because their method ABI and frame
/// ownership differ.
pub const FilesystemSetSizeShape = struct {
    receiver: []const u8,
    size: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The pinned `descriptor.sync-data` slice has the same measured flat Result
/// width as `descriptor.sync`, but remains a separate capability so method
/// identity and future ABI drift cannot cross-contaminate emitters.
pub const FilesystemSyncDataShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The pinned `descriptor.advise` slice carries two `u64` range arguments
/// and an advice enum through the measured direct async-lower ABI.
pub const FilesystemAdviseShape = struct {
    receiver: []const u8,
    offset: []const u8,
    length: []const u8,
    advice: []const u8,
    source_result: []const u8,
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
    resource_drop_import: []const u8,
};

/// The private `descriptor.metadata-hash` slice returns a two-word record.
/// Keep its exact record and task-return layout separate from `stat` because
/// the result-area tag and payload offsets are method-specific.
pub const FilesystemMetadataHashShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    record_layout: RecordLayout,
    resource_drop_import: []const u8,
};

/// The private `descriptor.metadata-hash-at` slice adds the measured
/// path-flags and UTF-8 string inputs to the two-word metadata-hash result.
/// Keep the source parameter identities here so its emitter cannot consume
/// the descriptor-only metadata-hash ABI by accident.
pub const FilesystemMetadataHashAtShape = struct {
    receiver: []const u8,
    path_flags: []const u8,
    path: []const u8,
    source_result: []const u8,
    record_layout: RecordLayout,
    resource_drop_import: []const u8,
};

/// The private `descriptor.stat-at` slice combines the measured path lowering
/// with the canonical descriptor-stat record returned by `descriptor.stat`.
/// Keep it separate from both descriptor-only stat and metadata-hash-at so a
/// method-specific emitter cannot silently consume the wrong call ABI.
pub const FilesystemStatAtShape = struct {
    receiver: []const u8,
    path_flags: []const u8,
    path: []const u8,
    source_result: []const u8,
    record_layout: RecordLayout,
    resource_drop_import: []const u8,
};

/// The private `descriptor.open-at` slice uses the indirect async method ABI
/// because its receiver plus four logical arguments exceed the four-flat
/// parameter limit. The result is a two-word resource/error completion.
pub const FilesystemOpenAtShape = struct {
    receiver: []const u8,
    path_flags: []const u8,
    path: []const u8,
    open_flags: []const u8,
    descriptor_flags: []const u8,
    source_result: []const u8,
    resource_drop_import: []const u8,
};

/// The private descriptor.stat slice has a record result with three optional
/// datetime payloads. Keep its measured record layout separate from the
/// scalar filesystem Result shapes so a scalar emitter cannot consume it.
pub const FilesystemStatShape = struct {
    receiver: []const u8,
    source_result: []const u8,
    record_layout: RecordLayout,
    resource_drop_import: []const u8,
};

pub const ScalarResultSource = struct {
    ok: []const u8,
    err: []const u8,
};

pub const FutureOwnedCanonical = struct {
    resource: []const u8,
    payload_offset: u32,
    resource_offset: u32,
    presence_offset: u32,
    drop_import: []const u8,
};

pub const ResourceResult2WordShape = struct {
    source_param: []const u8,
    resource: []const u8,
};

pub const ResourceResultLayout = struct {
    result_tag_offset: u32,
    result_payload_offset: u32,
    result_byte_size: u32,
    result_alignment: u32,
    list_pointer_offset: u32,
    list_length_offset: u32,
    list_ticket_offset: u32,
    list_element_byte_size: u32,
    list_element_alignment: u32,
    list_element_stride: u32,
    list_capacity: u32,
    accepted_lengths: []const u32,
    list_allocation: wit_abi_layout.AllocationAction,
    list_free: wit_abi_layout.FreeAction,
    error_resource: []const u8,
    error_drop_import: []const u8,
};

pub const ResourceResultNestedShape = struct {
    source_param: []const u8,
    source_result: []const u8,
    request_resource: []const u8,
    response_resource: []const u8,
    error_resource: []const u8,
    error_drop_import: []const u8,
    result_layout: ResourceResultLayout,
    record_layout: RecordLayout,
};

/// The pinned wasi:http client Result uses a resource handle on the Ok arm and
/// a seven-word error payload in the task-return callback. The shape is kept
/// internal to the HTTP component emitter; it is not a public Do Result ABI.
pub const HttpResourceResultShape = struct {
    source_param: []const u8,
    request_resource: []const u8,
    response_resource: []const u8,
    completion_words: usize,
};

pub const HttpRequestConstructorShape = struct {
    trailers_future: FutureCanonical,
    transmission_future: FutureCanonical,
};

pub const HttpStreamReaderShape = struct {
    source_param: []const u8,
    resource: []const u8,
    element: []const u8,
    future_new: StreamOperation,
    future_write: StreamOperation,
    future_read: StreamOperation,
    read: StreamOperation,
    drop_readable: StreamOperation,
    future_drop_readable: StreamOperation,
    future_drop_writable: StreamOperation,
};

pub const StreamWriterShape = struct {
    element: []const u8,
    new: StreamOperation,
    cancel_read: StreamOperation,
    cancel_write: StreamOperation,
    drop_readable: StreamOperation,
    drop_writable: StreamOperation,
    read: StreamOperation,
    write: StreamOperation,
};

pub const StreamReaderShape = struct {
    element: []const u8,
    read: StreamOperation,
    drop_readable: StreamOperation,
    future_drop_readable: StreamOperation,
};

/// ABI facts for the private synchronous filesystem byte reader. The method
/// returns stream/future handles through a result area, unlike the async
/// read-directory method and the parameter-free CLI stdin reader.
pub const FilesystemByteStreamReaderShape = struct {
    method: StreamOperation,
    stream: StreamCanonical,
    future: FutureCanonical,
};

/// ABI facts for the private asynchronous filesystem byte writer. The
/// descriptor method consumes a writable byte stream and returns its
/// completion through the component async task-return path.
pub const FilesystemByteStreamWriterShape = struct {
    receiver: []const u8,
    offset: []const u8,
    source_result: []const u8,
    method: StreamOperation,
    stream: StreamCanonical,
    resource_drop_import: []const u8,
};

pub const StreamOperation = struct {
    import_name: []const u8,
    core_params: []const []const u8,
    core_results: []const []const u8,
};

pub fn lowering_shape(descriptor: Descriptor) ?LoweringShape {
    if (std.mem.eql(u8, descriptor.effect, "http-stream-reader")) {
        if (valid_http_stream_reader_descriptor(descriptor)) |shape| return .{ .http_stream_reader = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "stream-reader")) {
        if (valid_stream_reader_descriptor(descriptor)) |shape| return .{ .stream_reader_acquire = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "filesystem-byte-stream-reader")) {
        if (valid_filesystem_byte_stream_reader_descriptor(descriptor)) |shape| return .{ .filesystem_byte_stream_reader = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "filesystem-byte-stream-writer")) {
        if (valid_filesystem_byte_stream_writer_descriptor(descriptor)) |shape| return .{ .filesystem_byte_stream_writer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-stream-reader")) {
        if (valid_record_stream_reader_descriptor(descriptor)) |shape| return .{ .record_stream_reader = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-reader")) {
        if (valid_record_resource_list_stream_reader_descriptor(descriptor)) |shape| return .{ .record_resource_list_stream_reader = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-stream-producer")) {
        if (valid_owned_record_stream_producer_descriptor(descriptor)) |shape| return .{ .owned_record_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-mixed-stream-producer")) {
        if (valid_mixed_owned_record_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_mixed_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-pair-stream-producer")) {
        if (valid_owned_record_pair_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_pair_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-triple-stream-producer")) {
        if (valid_owned_record_triple_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_triple_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-nested-stream-producer")) {
        if (valid_owned_record_nested_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_nested_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-pair-parameterized-stream-producer")) {
        if (valid_parameterized_owned_record_pair_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_pair_parameterized_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-list-owned-record-stream-producer")) {
        if (valid_record_resource_list_owned_record_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_list_owned_record_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "recursive-record-stream-producer")) {
        if (valid_recursive_record_stream_producer_descriptor(descriptor)) |shape| return .{ .recursive_record_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-two-list-owned-record-stream-producer")) {
        if (valid_two_list_owned_record_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_two_list_owned_record_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-producer")) {
        if (valid_record_resource_list_stream_producer_descriptor(descriptor)) |shape| return .{ .record_resource_list_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-dynamic-producer")) {
        if (valid_record_resource_list_stream_dynamic_producer_descriptor(descriptor)) |shape| return .{ .record_resource_list_stream_dynamic_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-batched-producer")) {
        if (valid_record_resource_list_stream_batched_producer_descriptor(descriptor)) |shape| return .{ .record_resource_list_stream_batched_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "scalar-list-stream-producer")) {
        if (valid_scalar_list_stream_producer_descriptor(descriptor)) |shape| return .{ .scalar_list_stream_producer = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "variant-resource-stream-reader")) {
        if (valid_variant_resource_stream_reader_descriptor(descriptor)) |shape| return .{ .variant_resource_stream_reader = shape };
        return null;
    }

    if (std.mem.eql(u8, descriptor.effect, "stream-writer")) {
        const stream = descriptor.canonical.stream orelse return null;
        if (!valid_stream_writer_descriptor(descriptor, stream)) return null;
        return .{ .stream_writer = .{
            .element = stream.element,
            .new = stream.new,
            .cancel_read = stream.cancel_read,
            .cancel_write = stream.cancel_write,
            .drop_readable = stream.drop_readable,
            .drop_writable = stream.drop_writable,
            .read = stream.read,
            .write = stream.write,
        } };
    }

    if (valid_http_request_constructor_descriptor(descriptor)) {
        return .{ .http_request_constructor = .{
            .trailers_future = descriptor.canonical.future_input.?,
            .transmission_future = descriptor.canonical.future.?,
        } };
    }

    if (std.mem.eql(u8, descriptor.effect, "future-owned-resource")) {
        const owned = descriptor.canonical.future_owned orelse return null;
        if (!std.mem.eql(u8, descriptor.locator, "do:future-owned-canonical/source@0.1.0") or
            !std.mem.eql(u8, descriptor.member, "read") or
            descriptor.params.len != 0 or
            !std.mem.eql(u8, descriptor.result, "Ticket") or
            descriptor.resource != null or
            descriptor.wit_sha256 == null or
            !std.mem.eql(u8, descriptor.wit_sha256.?, "99e2f7d3b836a0bff011a32d5dd3a48c78805746e514ca65df5ad86e1bca1bd4") or
            !std.mem.eql(u8, descriptor.wit.package, "do:future-owned-canonical@0.1.0") or
            !std.mem.eql(u8, descriptor.wit.interface, "source") or
            !std.mem.eql(u8, descriptor.wit.operation, "read") or
            !std.mem.eql(u8, descriptor.wit.world, "future-owned-canonical") or
            descriptor.wit.parameter.len != 0 or
            descriptor.canonical.core_params.len != 0 or
            descriptor.canonical.core_results.len != 0 or
            descriptor.canonical.completion_params.len != 0 or
            !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
            !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:future-owned-canonical/source@0.1.0") or
            !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]read") or
            !std.mem.eql(u8, owned.resource, "ticket") or
            owned.payload_offset != 12 or
            owned.resource_offset != 16 or
            owned.presence_offset != 20 or
            !std.mem.eql(u8, owned.drop_import, "[resource-drop]ticket")) return null;
        return .{ .future_owned_resource = owned };
    }

    if (std.mem.eql(u8, descriptor.effect, "async-host-scalar-argument")) {
        if (!valid_async_host_scalar_argument_descriptor(descriptor)) return null;
        return .{ .async_host_scalar_argument = .{
            .source_param = descriptor.params[0],
            .core_param = descriptor.canonical.core_params[0],
        } };
    }

    if (std.mem.eql(u8, descriptor.effect, "async-map-u32-u32")) {
        if (!valid_async_map_u32_u32_descriptor(descriptor)) return null;
        return .{ .async_map_u32_u32 = .{
            .source_param = descriptor.params[0],
            .source_result = descriptor.result,
        } };
    }

    if (!std.mem.eql(u8, descriptor.effect, "async") or !std.mem.eql(u8, descriptor.canonical.completion, "task-return")) return null;

    if (descriptor.params.len == 1 and
        descriptor.resource == null and
        std.mem.eql(u8, descriptor.result, "nil") and
        descriptor.canonical.core_params.len == 1 and
        is_core_scalar(descriptor.canonical.core_params[0]) and
        descriptor.canonical.core_results.len == 0 and
        descriptor.canonical.completion_params.len == 0)
    {
        return .{ .scalar_unit = .{
            .source_param = descriptor.params[0],
            .core_param = descriptor.canonical.core_params[0],
        } };
    }

    if (descriptor.params.len == 0 and
        descriptor.resource == null and
        std.mem.eql(u8, descriptor.result, "Result<nil,nil>") and
        all_i32(descriptor.canonical.core_params, 1) and
        all_i32(descriptor.canonical.core_results, 1) and
        all_i32(descriptor.canonical.completion_params, 1))
    {
        return .{ .unit_result_tag = {} };
    }

    if (descriptor.params.len == 1 and
        descriptor.resource == null and
        descriptor.canonical.result_payload != null and
        scalar_result_layout_matches(descriptor))
    {
        const payload = descriptor.canonical.result_payload.?;
        return .{ .scalar_result = .{
            .source_result = descriptor.result,
            .tag = payload.tag,
            .ok = payload.ok,
            .err = payload.err,
        } };
    }

    if (valid_filesystem_sync_descriptor(descriptor)) |shape| {
        return .{ .filesystem_sync = shape };
    }

    if (valid_filesystem_set_size_descriptor(descriptor)) |shape| {
        return .{ .filesystem_set_size = shape };
    }

    if (valid_filesystem_sync_data_descriptor(descriptor)) |shape| {
        return .{ .filesystem_sync_data = shape };
    }

    if (valid_filesystem_advise_descriptor(descriptor)) |shape| {
        return .{ .filesystem_advise = shape };
    }

    if (valid_filesystem_metadata_hash_descriptor(descriptor)) |shape| {
        return .{ .filesystem_metadata_hash = shape };
    }

    if (valid_filesystem_metadata_hash_at_descriptor(descriptor)) |shape| {
        return .{ .filesystem_metadata_hash_at = shape };
    }

    if (valid_filesystem_open_at_descriptor(descriptor)) |shape| {
        return .{ .filesystem_open_at = shape };
    }

    if (valid_filesystem_stat_at_descriptor(descriptor)) |shape| {
        return .{ .filesystem_stat_at = shape };
    }

    if (valid_filesystem_stat_descriptor(descriptor)) |shape| {
        return .{ .filesystem_stat = shape };
    }

    if (valid_filesystem_get_flags_descriptor(descriptor)) |shape| {
        return .{ .filesystem_get_flags = shape };
    }

    if (valid_filesystem_get_type_descriptor(descriptor)) |shape| {
        return .{ .filesystem_get_type = shape };
    }

    if (valid_resource_result_nested_descriptor(descriptor)) |shape| {
        return .{ .resource_result_nested = shape };
    }

    if (descriptor.params.len == 1 and
        descriptor.resource != null and
        is_result_type(descriptor.result) and
        all_i32(descriptor.canonical.core_params, 2) and
        all_i32(descriptor.canonical.core_results, 2) and
        all_i32(descriptor.canonical.completion_params, 2))
    {
        return .{ .resource_result_2word = .{
            .source_param = descriptor.params[0],
            .resource = descriptor.resource.?,
        } };
    }

    if (valid_http_resource_result_descriptor(descriptor)) {
        return .{ .http_resource_result = .{
            .source_param = descriptor.params[0],
            .request_resource = descriptor.resource.?,
            .response_resource = "response",
            .completion_words = descriptor.canonical.completion_params.len,
        } };
    }

    return null;
}

fn valid_resource_result_nested_descriptor(descriptor: Descriptor) ?ResourceResultNestedShape {
    const result_layout = descriptor.canonical.resource_result_layout orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "do:resource-probe-owned-error-nested/http@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "send") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "HttpRequest") or
        !std.mem.eql(u8, descriptor.result, "Result<ResponseEnvelope,HttpErrorResource>") or
        descriptor.resource == null or
        !std.mem.eql(u8, descriptor.resource.?, "request") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "cfe2d468c195a74a1abad5ef589eb372a953664888e7ac0615c5b886b74f1089") or
        !std.mem.eql(u8, descriptor.wit.package, "do:resource-probe-owned-error-nested@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "http") or
        !std.mem.eql(u8, descriptor.wit.operation, "send") or
        !std.mem.eql(u8, descriptor.wit.world, "nested-owned-error-result-probe") or
        !std.mem.eql(u8, descriptor.wit.parameter, "request") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{ "i32", "i32", "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32", "i32", "i32" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.record_list_layout != null or
        descriptor.canonical.producer != null or
        descriptor.canonical.parameterized_owned_record_pair_producer != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.stream != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, descriptor.locator) or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]send") or
        !valid_resource_result_record_layout(record_layout) or
        result_layout.result_tag_offset != 0 or
        result_layout.result_payload_offset != 4 or
        result_layout.result_byte_size != 16 or
        result_layout.result_alignment != 4 or
        result_layout.list_pointer_offset != 0 or
        result_layout.list_length_offset != 4 or
        result_layout.list_ticket_offset != 0 or
        result_layout.list_element_byte_size != 4 or
        result_layout.list_element_alignment != 4 or
        result_layout.list_element_stride != 4 or
        result_layout.list_capacity != 3 or
        !std.mem.eql(u32, result_layout.accepted_lengths, &.{ 0, 1, 3 }) or
        result_layout.list_allocation != .cabi_realloc or
        result_layout.list_free != .cabi_realloc or
        !std.mem.eql(u8, result_layout.error_resource, "error-resource") or
        !std.mem.eql(u8, result_layout.error_drop_import, "[resource-drop]error-resource")) return null;

    const response_resource = record_layout.source_fields[1].resource orelse return null;
    return .{
        .source_param = descriptor.params[0],
        .source_result = descriptor.result,
        .request_resource = descriptor.resource.?,
        .response_resource = response_resource,
        .error_resource = result_layout.error_resource,
        .error_drop_import = result_layout.error_drop_import,
        .result_layout = result_layout,
        .record_layout = record_layout,
    };
}

fn valid_resource_result_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "response-envelope") or
        layout.byte_size != 12 or
        layout.alignment != 4 or
        layout.fields.len != 2 or
        layout.source_fields.len != 2 or
        !record_field_matches(layout.fields[0], "values", "i32", 0) or
        !record_field_matches(layout.fields[1], "response", "i32", 8)) return false;

    const values = layout.source_fields[0];
    const response = layout.source_fields[1];
    return std.mem.eql(u8, values.name, "values") and
        std.mem.eql(u8, values.source_type, "list<u32>") and
        values.storage.len == 1 and
        std.mem.eql(u8, values.storage[0], "values") and
        values.ownership == .none and
        values.resource == null and
        values.drop_import == null and
        values.nested_path == null and
        std.mem.eql(u8, response.name, "response") and
        std.mem.eql(u8, response.source_type, "response") and
        response.storage.len == 1 and
        std.mem.eql(u8, response.storage[0], "response") and
        response.ownership == .own and
        response.resource != null and
        std.mem.eql(u8, response.resource.?, "response") and
        response.drop_import != null and
        std.mem.eql(u8, response.drop_import.?, "[resource-drop]response") and
        response.nested_path == null;
}

fn valid_async_host_scalar_argument_descriptor(descriptor: Descriptor) bool {
    return std.mem.eql(u8, descriptor.locator, "do:async-call-arg-probe/host@0.1.0") and
        std.mem.eql(u8, descriptor.member, "work") and
        std.mem.eql(u8, descriptor.effect, "async-host-scalar-argument") and
        descriptor.params.len == 1 and
        std.mem.eql(u8, descriptor.params[0], "u32") and
        std.mem.eql(u8, descriptor.result, "nil") and
        descriptor.resource == null and
        descriptor.wit_sha256 != null and
        std.mem.eql(u8, descriptor.wit_sha256.?, "b9f5f8355e87231317ec05cccf692ee465c6f339bd509640aedc196e58f81e61") and
        equal_core_types(descriptor.canonical.core_params, &.{"i32"}) and
        descriptor.canonical.core_results.len == 0 and
        descriptor.canonical.completion_params.len == 0 and
        std.mem.eql(u8, descriptor.canonical.completion, "task-return") and
        std.mem.eql(u8, descriptor.canonical.async_import_module, "do:async-call-arg-probe/host@0.1.0") and
        std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]work") and
        std.mem.eql(u8, descriptor.wit.package, "do:async-call-arg-probe@0.1.0") and
        std.mem.eql(u8, descriptor.wit.interface, "host") and
        std.mem.eql(u8, descriptor.wit.operation, "work") and
        std.mem.eql(u8, descriptor.wit.world, "probe") and
        std.mem.eql(u8, descriptor.wit.parameter, "value");
}

fn valid_async_map_u32_u32_descriptor(descriptor: Descriptor) bool {
    return std.mem.eql(u8, descriptor.locator, "demo:map-async-probe/api@0.1.0") and
        std.mem.eql(u8, descriptor.member, "submit") and
        std.mem.eql(u8, descriptor.effect, "async-map-u32-u32") and
        descriptor.params.len == 1 and
        std.mem.eql(u8, descriptor.params[0], "HashMap<u32, u32>") and
        std.mem.eql(u8, descriptor.result, "u32") and
        descriptor.resource == null and
        descriptor.wit_sha256 != null and
        std.mem.eql(u8, descriptor.wit_sha256.?, "821f5a1d20b600284efca10ad78f16e64d3ca5f42df566d4f045ef5b5348d3a0") and
        equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i32" }) and
        equal_core_types(descriptor.canonical.core_results, &.{"i32"}) and
        equal_core_types(descriptor.canonical.completion_params, &.{"i32"}) and
        std.mem.eql(u8, descriptor.canonical.completion, "task-return") and
        std.mem.eql(u8, descriptor.canonical.async_import_module, "demo:map-async-probe/api@0.1.0") and
        std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]submit") and
        std.mem.eql(u8, descriptor.wit.package, "demo:map-async-probe@0.1.0") and
        std.mem.eql(u8, descriptor.wit.interface, "api") and
        std.mem.eql(u8, descriptor.wit.operation, "submit") and
        std.mem.eql(u8, descriptor.wit.world, "probe") and
        std.mem.eql(u8, descriptor.wit.parameter, "values") and
        descriptor.canonical.result_payload == null and
        descriptor.canonical.result_area_payload == null and
        descriptor.canonical.future_owned == null and
        descriptor.canonical.record_layout == null and
        descriptor.canonical.list_resource_layout == null and
        descriptor.canonical.producer == null and
        descriptor.canonical.parameterized_owned_record_pair_producer == null and
        descriptor.canonical.scalar_list_layout == null and
        descriptor.canonical.scalar_list_producer == null and
        descriptor.canonical.stream == null and
        descriptor.canonical.future_input == null and
        descriptor.canonical.future == null and
        descriptor.canonical.variant_stream == null and
        descriptor.canonical.variant_future == null and
        descriptor.canonical.event_layout == null and
        descriptor.canonical.ticket_drop_import == null;
}

fn valid_filesystem_get_type_descriptor(descriptor: Descriptor) ?FilesystemGetTypeShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.get-type") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<descriptor-type,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.get-type") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.get-type") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        !equal_core_types(payload.ok, &.{"i32"}) or
        !equal_core_types(payload.err, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .tag = payload.tag,
        .ok = payload.ok,
        .err = payload.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_get_flags_descriptor(descriptor: Descriptor) ?FilesystemGetFlagsShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.get-flags") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<descriptor-flags,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.get-flags") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.get-flags") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    const result_area = descriptor.canonical.result_area_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        !equal_core_types(payload.ok, &.{"i32"}) or
        !equal_core_types(payload.err, &.{"i32"}) or
        !std.mem.eql(u8, result_area.tag, "u8") or
        !equal_core_types(result_area.ok, &.{"u8"}) or
        !equal_core_types(result_area.err, &.{"u8"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .tag = result_area.tag,
        .ok = result_area.ok,
        .err = result_area.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_sync_descriptor(descriptor: Descriptor) ?FilesystemSyncShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.sync") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.sync") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.sync") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        payload.ok.len != 0 or
        !equal_core_types(payload.err, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .tag = payload.tag,
        .ok = payload.ok,
        .err = payload.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_set_size_descriptor(descriptor: Descriptor) ?FilesystemSetSizeShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.set-size") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 2 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "filesize") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i64", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.set-size") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.set-size") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        payload.ok.len != 0 or
        !equal_core_types(payload.err, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .size = descriptor.params[1],
        .source_result = descriptor.result,
        .tag = payload.tag,
        .ok = payload.ok,
        .err = payload.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_sync_data_descriptor(descriptor: Descriptor) ?FilesystemSyncDataShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.sync-data") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.sync-data") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.sync-data") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        payload.ok.len != 0 or
        !equal_core_types(payload.err, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .tag = payload.tag,
        .ok = payload.ok,
        .err = payload.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_advise_descriptor(descriptor: Descriptor) ?FilesystemAdviseShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.advise") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 4 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "filesize") or
        !std.mem.eql(u8, descriptor.params[2], "filesize") or
        !std.mem.eql(u8, descriptor.params[3], "advice") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i64", "i64", "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.advise") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.advise") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const payload = descriptor.canonical.result_payload orelse return null;
    if (!std.mem.eql(u8, payload.tag, "i32") or
        payload.ok.len != 0 or
        !equal_core_types(payload.err, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .offset = descriptor.params[1],
        .length = descriptor.params[2],
        .advice = descriptor.params[3],
        .source_result = descriptor.result,
        .tag = payload.tag,
        .ok = payload.ok,
        .err = payload.err,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_metadata_hash_descriptor(descriptor: Descriptor) ?FilesystemMetadataHashShape {
    const record_layout = descriptor.canonical.record_layout orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.metadata-hash") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<metadata-hash-value,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i64", "i64" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.metadata-hash") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.metadata-hash") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0 or
        !valid_filesystem_metadata_hash_record_layout(record_layout)) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .record_layout = record_layout,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_metadata_hash_at_descriptor(descriptor: Descriptor) ?FilesystemMetadataHashAtShape {
    const record_layout = descriptor.canonical.record_layout orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.metadata-hash-at") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 3 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "path-flags") or
        !std.mem.eql(u8, descriptor.params[2], "string") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<metadata-hash-value,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i32", "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i64", "i64" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.metadata-hash-at") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.metadata-hash-at") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0 or
        !valid_filesystem_metadata_hash_record_layout(record_layout)) return null;

    return .{
        .receiver = descriptor.params[0],
        .path_flags = descriptor.params[1],
        .path = descriptor.params[2],
        .source_result = descriptor.result,
        .record_layout = record_layout,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_open_at_descriptor(descriptor: Descriptor) ?FilesystemOpenAtShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.open-at") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 5 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "path-flags") or
        !std.mem.eql(u8, descriptor.params[2], "string") or
        !std.mem.eql(u8, descriptor.params[3], "open-flags") or
        !std.mem.eql(u8, descriptor.params[4], "descriptor-flags") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<descriptor,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.open-at") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.open-at") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    return .{
        .receiver = descriptor.params[0],
        .path_flags = descriptor.params[1],
        .path = descriptor.params[2],
        .open_flags = descriptor.params[3],
        .descriptor_flags = descriptor.params[4],
        .source_result = descriptor.result,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_stat_at_descriptor(descriptor: Descriptor) ?FilesystemStatAtShape {
    const record_layout = descriptor.canonical.record_layout orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.stat-at") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 3 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "path-flags") or
        !std.mem.eql(u8, descriptor.params[2], "string") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<descriptor-stat,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i32", "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32", "i64", "i64", "i32", "i64", "i32", "i32", "i64", "i32", "i32", "i64", "i32" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.stat-at") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.stat-at") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0 or
        !valid_filesystem_stat_record_layout(record_layout)) return null;

    return .{
        .receiver = descriptor.params[0],
        .path_flags = descriptor.params[1],
        .path = descriptor.params[2],
        .source_result = descriptor.result,
        .record_layout = record_layout,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_metadata_hash_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "metadata-hash-value") or
        layout.byte_size != 16 or layout.fields.len != 2 or layout.source_fields.len != 2) return false;
    const expected_fields = [_]RecordField{
        .{ .name = "lower", .core_type = "i64", .offset = 0 },
        .{ .name = "upper", .core_type = "i64", .offset = 8 },
    };
    for (expected_fields, 0..) |expected, index| {
        const actual = layout.fields[index];
        if (!std.mem.eql(u8, actual.name, expected.name) or
            !std.mem.eql(u8, actual.core_type, expected.core_type) or
            actual.offset != expected.offset) return false;
    }
    const expected_source = [_]RecordSourceField{
        .{ .name = "lower", .source_type = "u64", .storage = &.{"lower"} },
        .{ .name = "upper", .source_type = "u64", .storage = &.{"upper"} },
    };
    for (expected_source, 0..) |expected, index| {
        const actual = layout.source_fields[index];
        if (!std.mem.eql(u8, actual.name, expected.name) or
            !std.mem.eql(u8, actual.source_type, expected.source_type) or
            actual.storage.len != expected.storage.len or
            !std.mem.eql(u8, actual.storage[0], expected.storage[0]) or
            actual.ownership != .none or actual.resource != null or
            actual.drop_import != null or actual.nested_path != null) return false;
    }
    return true;
}

fn valid_filesystem_stat_descriptor(descriptor: Descriptor) ?FilesystemStatShape {
    const record_layout = descriptor.canonical.record_layout orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.stat") or
        !std.mem.eql(u8, descriptor.effect, "async") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<descriptor-stat,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32", "i64", "i64", "i32", "i64", "i32", "i32", "i64", "i32", "i32", "i64", "i32" }) or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.stat") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.stat") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0 or
        !valid_filesystem_stat_record_layout(record_layout)) return null;

    return .{
        .receiver = descriptor.params[0],
        .source_result = descriptor.result,
        .record_layout = record_layout,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_filesystem_stat_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "descriptor-stat") or layout.byte_size != 96 or layout.fields.len != 12 or layout.source_fields.len != 12) return false;
    const expected_fields = [_]RecordField{
        .{ .name = "type", .core_type = "i32", .offset = 0 },
        .{ .name = "link_count", .core_type = "i64", .offset = 8 },
        .{ .name = "size", .core_type = "i64", .offset = 16 },
        .{ .name = "access_presence", .core_type = "i32", .offset = 24 },
        .{ .name = "access_seconds", .core_type = "i64", .offset = 32 },
        .{ .name = "access_nanoseconds", .core_type = "i32", .offset = 40 },
        .{ .name = "modification_presence", .core_type = "i32", .offset = 48 },
        .{ .name = "modification_seconds", .core_type = "i64", .offset = 56 },
        .{ .name = "modification_nanoseconds", .core_type = "i32", .offset = 64 },
        .{ .name = "change_presence", .core_type = "i32", .offset = 72 },
        .{ .name = "change_seconds", .core_type = "i64", .offset = 80 },
        .{ .name = "change_nanoseconds", .core_type = "i32", .offset = 88 },
    };
    const expected_sources = [_]struct { name: []const u8, source_type: []const u8, storage: []const []const u8 }{
        .{ .name = "type", .source_type = "descriptor-type", .storage = &.{"type"} },
        .{ .name = "link_count", .source_type = "u64", .storage = &.{"link_count"} },
        .{ .name = "size", .source_type = "u64", .storage = &.{"size"} },
        .{ .name = "access_presence", .source_type = "u8", .storage = &.{"access_presence"} },
        .{ .name = "access_seconds", .source_type = "i64", .storage = &.{"access_seconds"} },
        .{ .name = "access_nanoseconds", .source_type = "u32", .storage = &.{"access_nanoseconds"} },
        .{ .name = "modification_presence", .source_type = "u8", .storage = &.{"modification_presence"} },
        .{ .name = "modification_seconds", .source_type = "i64", .storage = &.{"modification_seconds"} },
        .{ .name = "modification_nanoseconds", .source_type = "u32", .storage = &.{"modification_nanoseconds"} },
        .{ .name = "change_presence", .source_type = "u8", .storage = &.{"change_presence"} },
        .{ .name = "change_seconds", .source_type = "i64", .storage = &.{"change_seconds"} },
        .{ .name = "change_nanoseconds", .source_type = "u32", .storage = &.{"change_nanoseconds"} },
    };
    for (expected_fields, 0..) |expected, index| {
        const actual = layout.fields[index];
        if (!std.mem.eql(u8, actual.name, expected.name) or
            !std.mem.eql(u8, actual.core_type, expected.core_type) or
            actual.offset != expected.offset) return false;
        const source = layout.source_fields[index];
        if (!std.mem.eql(u8, source.name, expected_sources[index].name) or
            !std.mem.eql(u8, source.source_type, expected_sources[index].source_type) or
            source.storage.len != 1 or
            !std.mem.eql(u8, source.storage[0], expected_sources[index].storage[0]) or
            source.ownership != .none or source.resource != null or source.drop_import != null or source.nested_path != null) return false;
    }
    return true;
}

pub fn unsupported_shape(descriptor: Descriptor) ?UnsupportedShape {
    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.read-directory") or
        !std.mem.eql(u8, descriptor.effect, "stream-reader") or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<directory-entry>,future<result<_,error-code>>>") or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        descriptor.canonical.completion_params.len != 0 or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.read-directory") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.read-directory") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0) return null;

    const stream = descriptor.canonical.stream orelse return null;
    const future = descriptor.canonical.future orelse return null;
    if (!std.mem.eql(u8, stream.element, "directory-entry") or
        !valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        future.new == null or
        !valid_stream_operation(future.new.?, &.{}, &.{"i64"}) or
        future.cancel_read == null or
        !valid_stream_operation(future.cancel_read.?, &.{"i32"}, &.{"i32"}) or
        future.cancel_write == null or
        !valid_stream_operation(future.cancel_write.?, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{}) or
        future.drop_writable == null or
        !valid_stream_operation(future.drop_writable.?, &.{"i32"}, &.{}) or
        future.read == null or
        !valid_stream_operation(future.read.?, &.{ "i32", "i32" }, &.{"i32"}) or
        future.write == null or
        !valid_stream_operation(future.write.?, &.{ "i32", "i32" }, &.{"i32"})) return null;

    return .{ .record_stream_reader = .{
        .element = stream.element,
        .stream_index = 0,
        .future_index = 1,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .future = future,
    } };
}

pub const Canonical = struct {
    core_params: []const []const u8,
    core_results: []const []const u8,
    completion_params: []const []const u8,
    completion: []const u8,
    result_payload: ?ResultPayload,
    result_area_payload: ?ResultAreaPayload = null,
    resource_result_layout: ?ResourceResultLayout = null,
    future_owned: ?FutureOwnedCanonical = null,
    error_variants: []const ErrorVariantPayload = &.{},
    record_layout: ?RecordLayout = null,
    list_resource_layout: ?ListResourceLayout = null,
    record_list_layout: ?RecordListLayout = null,
    recursive_producer_measurement: ?RecursiveProducerMeasurement = null,
    recursive_payload: ?RecursivePayloadCanonical = null,
    output_construction: ?ProducerOutputNode = null,
    producer: ?ProducerCanonical = null,
    producer_entry_params: []const ProducerEntryParam = &.{},
    producer_cancellation: ProducerCancellation = .{},
    producer_markers: []const []const u8 = &.{},
    parameterized_owned_record_pair_producer: ?ParameterizedOwnedRecordPairProducerCanonical = null,
    scalar_list_layout: ?ScalarListLayout = null,
    scalar_list_producer: ?ScalarListProducerCanonical = null,
    async_import_module: []const u8,
    async_import_name: []const u8,
    stream: ?StreamCanonical = null,
    future_input: ?FutureCanonical = null,
    future: ?FutureCanonical = null,
    variant_stream: ?VariantStreamCanonical = null,
    variant_future: ?VariantFutureCanonical = null,
    event_layout: ?VariantEventLayout = null,
    ticket_drop_import: ?[]const u8 = null,
};

pub const FutureCanonical = struct {
    new: ?StreamOperation = null,
    write: ?StreamOperation = null,
    read: ?StreamOperation = null,
    cancel_read: ?StreamOperation = null,
    cancel_write: ?StreamOperation = null,
    drop_readable: StreamOperation,
    drop_writable: ?StreamOperation = null,
};

pub const StreamCanonical = struct {
    element: []const u8,
    new: StreamOperation,
    cancel_read: StreamOperation,
    cancel_write: StreamOperation,
    drop_readable: StreamOperation,
    drop_writable: StreamOperation,
    read: StreamOperation,
    write: StreamOperation,
};

pub const ResultPayload = struct {
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
};

/// Result-area storage facts are distinct from flat task-return words. The
/// Component ABI may promote a narrow canonical payload (for example flags
/// `u8`) when it invokes the task-return callback.
pub const ResultAreaPayload = struct {
    tag: []const u8,
    ok: []const []const u8,
    err: []const []const u8,
};

pub const ErrorVariantFieldKind = enum {
    optional_string,
    optional_u8,
    optional_u16,
    optional_u32,
    optional_u64,
    field_size_payload,
    optional_field_size_payload,
};

pub const ErrorVariantField = struct {
    name: []const u8,
    kind: ErrorVariantFieldKind,
    core_words: []const []const u8,
    offset: u32,
};

pub const ErrorVariantPayload = struct {
    variant: []const u8,
    discriminant: u32,
    byte_size: u32,
    fields: []const ErrorVariantField,
};

pub const Wit = struct {
    package: []const u8,
    interface: []const u8,
    operation: []const u8,
    world: []const u8,
    parameter: []const u8,
};

pub const Registry = struct {
    descriptors: []Descriptor,

    pub fn load(allocator: std.mem.Allocator, json: []const u8) !Registry {
        var parsed = std.json.parseFromSlice(std.json.Value, allocator, json, .{}) catch return error.InvalidP3AsyncManifest;
        defer parsed.deinit();

        const root = object_value(parsed.value) orelse return error.InvalidP3AsyncManifest;
        if (unsigned_value(root.get("schema")) != 1) return error.InvalidP3AsyncManifest;
        _ = string_value(root.get("wit_sha256")) orelse return error.InvalidP3AsyncManifest;
        const descriptor_values = array_value(root.get("descriptors")) orelse return error.InvalidP3AsyncManifest;

        var descriptors = try std.ArrayList(Descriptor).initCapacity(allocator, descriptor_values.items.len);
        errdefer {
            for (descriptors.items) |descriptor| free_descriptor(allocator, descriptor);
            descriptors.deinit(allocator);
        }

        for (descriptor_values.items) |descriptor_value| {
            const descriptor = try parse_descriptor(allocator, descriptor_value);
            errdefer free_descriptor(allocator, descriptor);
            if (contains_descriptor(descriptors.items, descriptor.locator, descriptor.member)) return error.InvalidP3AsyncManifest;
            try descriptors.append(allocator, descriptor);
        }

        return .{ .descriptors = try descriptors.toOwnedSlice(allocator) };
    }

    pub fn deinit(self: *Registry, allocator: std.mem.Allocator) void {
        free_descriptors(allocator, self.descriptors);
        self.* = undefined;
    }

    pub fn find(self: Registry, locator: []const u8, member: []const u8) ?Descriptor {
        for (self.descriptors) |descriptor| {
            if (std.mem.eql(u8, descriptor.locator, locator) and std.mem.eql(u8, descriptor.member, member)) return descriptor;
        }
        return null;
    }
};

fn parse_descriptor(allocator: std.mem.Allocator, value: std.json.Value) !Descriptor {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (object.get("cancel") != null) return error.InvalidP3AsyncManifest;
    const canonical = try parse_canonical(allocator, object.get("canonical"));
    errdefer free_canonical(allocator, canonical);
    const wit = try parse_wit(allocator, object.get("wit"));
    errdefer free_wit(allocator, wit);
    const effect = string_value(object.get("effect")) orelse return error.InvalidP3AsyncManifest;
    if (!std.mem.eql(u8, effect, "async") and
        !std.mem.eql(u8, effect, "async-host-scalar-argument") and
        !std.mem.eql(u8, effect, "async-map-u32-u32") and
        !std.mem.eql(u8, effect, "future-owned-resource") and
        !std.mem.eql(u8, effect, "http-request-constructor") and
        !std.mem.eql(u8, effect, "http-stream-reader") and
        !std.mem.eql(u8, effect, "stream-reader") and
        !std.mem.eql(u8, effect, "filesystem-byte-stream-reader") and
        !std.mem.eql(u8, effect, "record-stream-reader") and
        !std.mem.eql(u8, effect, "record-resource-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-mixed-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-pair-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-triple-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-nested-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-pair-parameterized-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-list-owned-record-stream-producer") and
        !std.mem.eql(u8, effect, "recursive-record-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-two-list-owned-record-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-list-stream-reader") and
        !std.mem.eql(u8, effect, "record-resource-list-stream-producer") and
        !std.mem.eql(u8, effect, "record-resource-list-stream-dynamic-producer") and
        !std.mem.eql(u8, effect, "record-resource-list-stream-batched-producer") and
        !std.mem.eql(u8, effect, "scalar-list-stream-producer") and
        !std.mem.eql(u8, effect, "variant-resource-stream-reader") and
        !std.mem.eql(u8, effect, "stream-writer") and
        !std.mem.eql(u8, effect, "filesystem-byte-stream-writer")) return error.InvalidP3AsyncManifest;
    const owned_params = try duplicate_params(allocator, array_value(object.get("params")) orelse return error.InvalidP3AsyncManifest);
    errdefer {
        for (owned_params) |param| allocator.free(param);
        allocator.free(owned_params);
    }
    const resource = try parse_resource(object.get("resource"));
    const locator = try duplicate_required(allocator, object.get("locator"));
    errdefer allocator.free(locator);
    const member = try duplicate_required(allocator, object.get("member"));
    errdefer allocator.free(member);
    const owned_effect = try allocator.dupe(u8, effect);
    errdefer allocator.free(owned_effect);
    const result = try duplicate_required(allocator, object.get("result"));
    errdefer allocator.free(result);
    const owned_resource = if (resource) |name| try allocator.dupe(u8, name) else null;
    errdefer if (owned_resource) |name| allocator.free(name);
    const wit_sha256 = try duplicate_optional_sha256(allocator, object.get("wit_sha256"));
    errdefer if (wit_sha256) |hash| allocator.free(hash);

    return .{
        .locator = locator,
        .member = member,
        .effect = owned_effect,
        .params = owned_params,
        .result = result,
        .resource = owned_resource,
        .wit_sha256 = wit_sha256,
        .canonical = canonical,
        .wit = wit,
    };
}

fn parse_canonical(allocator: std.mem.Allocator, value: ?std.json.Value) !Canonical {
    const canonical = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const core_params = try duplicate_params(allocator, array_value(canonical.get("core_params")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, core_params);
    const core_results = try duplicate_params(allocator, array_value(canonical.get("core_results")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, core_results);
    const completion_params = if (canonical.get("completion_params")) |completion_value|
        try duplicate_params(allocator, array_value(completion_value) orelse return error.InvalidP3AsyncManifest)
    else
        try allocator.alloc([]const u8, 0);
    errdefer free_string_list(allocator, completion_params);
    const result_payload = if (canonical.get("result_payload") != null)
        try parse_result_payload(allocator, canonical.get("result_payload"))
    else
        null;
    errdefer if (result_payload) |payload| free_result_payload(allocator, payload);
    const result_area_payload = if (canonical.get("result_area_payload") != null)
        try parse_result_area_payload(allocator, canonical.get("result_area_payload"))
    else
        null;
    errdefer if (result_area_payload) |payload| free_result_area_payload(allocator, payload);
    const resource_result_layout = if (canonical.get("resource_result_layout") != null)
        try parse_resource_result_layout(allocator, canonical.get("resource_result_layout").?)
    else
        null;
    errdefer if (resource_result_layout) |layout| free_resource_result_layout(allocator, layout);
    const future_owned = if (canonical.get("future_owned")) |owned_value|
        try parse_future_owned_canonical(allocator, owned_value)
    else
        null;
    errdefer if (future_owned) |owned| free_future_owned_canonical(allocator, owned);
    const record_layout = if (canonical.get("record_layout")) |layout_value|
        try parse_record_layout(allocator, layout_value)
    else
        null;
    errdefer if (record_layout) |layout| free_record_layout(allocator, layout);
    const list_resource_layout = if (canonical.get("list_resource_layout")) |layout_value|
        try parse_list_resource_layout(layout_value)
    else
        null;
    const record_list_layout = if (canonical.get("record_list_layout")) |layout_value|
        try parse_record_list_layout(layout_value)
    else
        null;
    const recursive_producer_measurement = if (canonical.get("recursive_producer_measurement")) |measurement_value|
        try parse_recursive_producer_measurement(allocator, measurement_value)
    else
        null;
    errdefer if (recursive_producer_measurement) |measurement| free_recursive_producer_measurement(allocator, measurement);
    const recursive_payload = if (canonical.get("recursive_payload")) |payload_value|
        try parse_recursive_payload(allocator, payload_value)
    else
        null;
    errdefer if (recursive_payload) |payload| free_recursive_payload(allocator, payload);
    const output_construction = if (canonical.get("output_construction")) |output_value|
        try parse_producer_output_node(allocator, output_value, 0)
    else
        null;
    errdefer if (output_construction) |output| free_producer_output_node(allocator, output);
    const producer = if (canonical.get("producer")) |producer_value|
        try parse_producer_canonical(allocator, producer_value, recursive_payload != null)
    else
        null;
    errdefer if (producer) |value_to_free| free_producer_canonical(allocator, value_to_free);
    const producer_entry_params = try parse_producer_entry_params(allocator, canonical.get("producer_entry_params"));
    errdefer free_producer_entry_params(allocator, producer_entry_params);
    const producer_cancellation = if (canonical.get("producer_cancellation")) |cancellation_value|
        try parse_producer_cancellation(allocator, cancellation_value)
    else
        ProducerCancellation{};
    errdefer producer_cancellation.deinit(allocator);
    const producer_markers = if (canonical.get("producer_markers")) |raw|
        try duplicate_params(allocator, array_value(raw) orelse return error.InvalidP3AsyncManifest)
    else
        &.{};
    errdefer if (producer_markers.len != 0) free_string_list(allocator, producer_markers);
    for (producer_markers) |marker| if (!valid_producer_marker(marker)) return error.InvalidP3AsyncManifest;
    if ((producer_cancellation.before_write_modes.len != 0 or producer_cancellation.after_write_modes.len != 0) and
        producer_entry_params.len == 0) return error.InvalidP3AsyncManifest;
    if (producer_markers.len != 0 and producer_entry_params.len == 0) return error.InvalidP3AsyncManifest;
    const parameterized_owned_record_pair_producer = if (canonical.get("parameterized_owned_record_pair_producer")) |producer_value|
        try parse_parameterized_owned_record_pair_producer_canonical(allocator, producer_value)
    else
        null;
    errdefer if (parameterized_owned_record_pair_producer) |value_to_free| free_parameterized_owned_record_pair_producer_canonical(allocator, value_to_free);
    const scalar_list_layout = if (canonical.get("scalar_list_layout")) |layout_value|
        try parse_scalar_list_layout(layout_value)
    else
        null;
    const scalar_list_producer = if (canonical.get("scalar_list_producer")) |producer_value|
        try parse_scalar_list_producer_canonical(allocator, producer_value)
    else
        null;
    errdefer if (scalar_list_producer) |value_to_free| free_scalar_list_producer_canonical(allocator, value_to_free);
    const completion = string_value(canonical.get("completion")) orelse return error.InvalidP3AsyncManifest;
    if (!std.mem.eql(u8, completion, "task-return") and
        !std.mem.eql(u8, completion, "result-area") and
        !std.mem.eql(u8, completion, "none")) return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, completion, "task-return")) {
        for (completion_params) |param| {
            if (!is_core_scalar(param)) return error.InvalidP3AsyncManifest;
        }
    } else if (completion_params.len != 0) return error.InvalidP3AsyncManifest;
    const error_variants = if (canonical.get("error_variants")) |error_variants_value|
        try parse_error_variants(allocator, error_variants_value, completion, completion_params)
    else
        try allocator.alloc(ErrorVariantPayload, 0);
    errdefer free_error_variants(allocator, error_variants);
    if (canonical.get("operation_token") != null) return error.InvalidP3AsyncManifest;
    const owned_completion = try allocator.dupe(u8, completion);
    errdefer allocator.free(owned_completion);
    const async_import_module = try duplicate_required(allocator, canonical.get("async_import_module"));
    errdefer allocator.free(async_import_module);
    if (async_import_module.len == 0) return error.InvalidP3AsyncManifest;
    const async_import_name = try duplicate_required(allocator, canonical.get("async_import_name"));
    errdefer allocator.free(async_import_name);
    if (async_import_name.len == 0) return error.InvalidP3AsyncManifest;
    const event_layout = if (canonical.get("event_layout")) |event_value|
        try parse_variant_event_layout(allocator, event_value)
    else
        null;
    errdefer if (event_layout) |layout| free_variant_event_layout(allocator, layout);
    const ticket_drop_import = if (event_layout != null)
        try duplicate_required(allocator, canonical.get("ticket_drop_import"))
    else
        null;
    errdefer if (ticket_drop_import) |import_name| allocator.free(import_name);
    const variant_stream = if (event_layout != null)
        try parse_variant_stream_canonical(allocator, canonical.get("stream"))
    else
        null;
    errdefer if (variant_stream) |value_to_free| free_variant_stream_canonical(allocator, value_to_free);
    const variant_future = if (event_layout != null)
        try parse_variant_future_canonical(allocator, canonical.get("future"))
    else
        null;
    errdefer if (variant_future) |value_to_free| free_variant_future_canonical(allocator, value_to_free);
    const stream = if (event_layout == null) if (canonical.get("stream")) |stream_value|
        try parse_stream_canonical(allocator, stream_value)
    else
        null else null;
    errdefer if (stream) |value_to_free| free_stream_canonical(allocator, value_to_free);
    const future_input = if (canonical.get("future_input")) |future_value|
        try parse_future_canonical(allocator, future_value)
    else
        null;
    errdefer if (future_input) |value_to_free| free_future_canonical(allocator, value_to_free);
    const future = if (canonical.get("future")) |future_value|
        try parse_future_canonical(allocator, future_value)
    else
        null;
    errdefer if (future) |value_to_free| free_future_canonical(allocator, value_to_free);
    return .{
        .core_params = core_params,
        .core_results = core_results,
        .completion_params = completion_params,
        .completion = owned_completion,
        .result_payload = result_payload,
        .result_area_payload = result_area_payload,
        .resource_result_layout = resource_result_layout,
        .future_owned = future_owned,
        .error_variants = error_variants,
        .record_layout = record_layout,
        .list_resource_layout = list_resource_layout,
        .record_list_layout = record_list_layout,
        .recursive_producer_measurement = recursive_producer_measurement,
        .recursive_payload = recursive_payload,
        .output_construction = output_construction,
        .producer = producer,
        .producer_entry_params = producer_entry_params,
        .producer_cancellation = producer_cancellation,
        .producer_markers = producer_markers,
        .parameterized_owned_record_pair_producer = parameterized_owned_record_pair_producer,
        .scalar_list_layout = scalar_list_layout,
        .scalar_list_producer = scalar_list_producer,
        .async_import_module = async_import_module,
        .async_import_name = async_import_name,
        .stream = stream,
        .future_input = future_input,
        .future = future,
        .variant_stream = variant_stream,
        .variant_future = variant_future,
        .event_layout = event_layout,
        .ticket_drop_import = ticket_drop_import,
    };
}

fn parse_list_resource_layout(value: std.json.Value) !ListResourceLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const pointer_offset = unsigned_value(object.get("result_pointer_offset")) orelse return error.InvalidP3AsyncManifest;
    const length_offset = unsigned_value(object.get("result_length_offset")) orelse return error.InvalidP3AsyncManifest;
    const element_stride = unsigned_value(object.get("element_stride")) orelse return error.InvalidP3AsyncManifest;
    const ticket_offset = unsigned_value(object.get("ticket_offset")) orelse return error.InvalidP3AsyncManifest;
    const max_items = unsigned_value(object.get("max_items")) orelse return error.InvalidP3AsyncManifest;
    if (pointer_offset > std.math.maxInt(u32) or
        length_offset > std.math.maxInt(u32) or
        element_stride > std.math.maxInt(u32) or
        ticket_offset > std.math.maxInt(u32) or
        max_items > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    return .{
        .result_pointer_offset = @intCast(pointer_offset),
        .result_length_offset = @intCast(length_offset),
        .element_stride = @intCast(element_stride),
        .ticket_offset = @intCast(ticket_offset),
        .max_items = @intCast(max_items),
    };
}

fn parse_record_list_layout(value: std.json.Value) !RecordListLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "pointer_offset", "length_offset", "element_stride", "max_items" })) {
        return error.InvalidP3AsyncManifest;
    }
    const pointer_offset = unsigned_value(object.get("pointer_offset")) orelse return error.InvalidP3AsyncManifest;
    const length_offset = unsigned_value(object.get("length_offset")) orelse return error.InvalidP3AsyncManifest;
    const element_stride = unsigned_value(object.get("element_stride")) orelse return error.InvalidP3AsyncManifest;
    const max_items = unsigned_value(object.get("max_items")) orelse return error.InvalidP3AsyncManifest;
    if (pointer_offset > std.math.maxInt(u32) or
        length_offset > std.math.maxInt(u32) or
        element_stride > std.math.maxInt(u32) or
        max_items > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;

    const pointer: u32 = @intCast(pointer_offset);
    const length: u32 = @intCast(length_offset);
    if (pointer % 4 != 0 or length % 4 != 0 or
        element_stride == 0 or max_items == 0 or
        (@as(u64, pointer) < @as(u64, length) + 4 and
            @as(u64, length) < @as(u64, pointer) + 4)) return error.InvalidP3AsyncManifest;
    return .{
        .pointer_offset = pointer,
        .length_offset = length,
        .element_stride = @intCast(element_stride),
        .max_items = @intCast(max_items),
    };
}

fn parse_scalar_list_layout(value: std.json.Value) !ScalarListLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "result_pointer_offset", "result_length_offset", "element_stride", "max_items" })) {
        return error.InvalidP3AsyncManifest;
    }
    const pointer_offset = unsigned_value(object.get("result_pointer_offset")) orelse return error.InvalidP3AsyncManifest;
    const length_offset = unsigned_value(object.get("result_length_offset")) orelse return error.InvalidP3AsyncManifest;
    const element_stride = unsigned_value(object.get("element_stride")) orelse return error.InvalidP3AsyncManifest;
    const max_items = unsigned_value(object.get("max_items")) orelse return error.InvalidP3AsyncManifest;
    if (pointer_offset > std.math.maxInt(u32) or
        length_offset > std.math.maxInt(u32) or
        element_stride > std.math.maxInt(u32) or
        max_items > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    return .{
        .result_pointer_offset = @intCast(pointer_offset),
        .result_length_offset = @intCast(length_offset),
        .element_stride = @intCast(element_stride),
        .max_items = @intCast(max_items),
    };
}

fn parse_recursive_producer_measurement(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) !RecursiveProducerMeasurement {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "details_byte_size", "details_alignment", "details_pairs_offset", "details_pairs_byte_size", "map", "tuple", "list" })) {
        return error.InvalidP3AsyncManifest;
    }
    return .{
        .details_byte_size = try required_u32_value(object.get("details_byte_size")),
        .details_alignment = try required_u32_value(object.get("details_alignment")),
        .details_pairs_offset = try required_u32_value(object.get("details_pairs_offset")),
        .details_pairs_byte_size = try required_u32_value(object.get("details_pairs_byte_size")),
        .map = try parse_recursive_map_measurement(allocator, object.get("map") orelse return error.InvalidP3AsyncManifest),
        .tuple = try parse_recursive_tuple_measurement(allocator, object.get("tuple") orelse return error.InvalidP3AsyncManifest),
        .list = try parse_recursive_list_measurement(allocator, object.get("list") orelse return error.InvalidP3AsyncManifest),
    };
}

fn parse_producer_output_node(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!ProducerOutputNode {
    if (depth > 64) return error.InvalidP3AsyncManifest;
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;

    if (std.mem.eql(u8, kind, "stream_sequence")) {
        if (!object_has_only_fields(object, &.{ "kind", "writes" })) return error.InvalidP3AsyncManifest;
        const values = array_value(object.get("writes")) orelse return error.InvalidP3AsyncManifest;
        if (values.items.len == 0 or values.items.len > 64) return error.InvalidP3AsyncManifest;
        const writes = try allocator.alloc(*const ProducerOutputNode, values.items.len);
        var initialized: usize = 0;
        errdefer free_producer_output_nodes_prefix(allocator, writes, initialized);
        for (values.items, 0..) |item, index| {
            writes[index] = try parse_producer_output_node_ptr(allocator, item, depth + 1);
            initialized += 1;
        }
        return .{ .stream_sequence = .{ .writes = writes } };
    }

    if (std.mem.eql(u8, kind, "source_call")) {
        if (!object_has_only_fields(object, &.{ "kind", "result_type", "arguments" })) return error.InvalidP3AsyncManifest;
        const result_type = string_value(object.get("result_type")) orelse return error.InvalidP3AsyncManifest;
        if (result_type.len == 0) return error.InvalidP3AsyncManifest;
        const values = array_value(object.get("arguments")) orelse return error.InvalidP3AsyncManifest;
        const arguments = try allocator.alloc(ProducerOutputScalar, values.items.len);
        var initialized: usize = 0;
        errdefer {
            for (arguments[0..initialized]) |argument| free_producer_output_scalar(allocator, argument);
            allocator.free(arguments);
        }
        for (values.items, 0..) |item, index| {
            arguments[index] = try parse_producer_output_scalar(allocator, item, depth + 1);
            initialized += 1;
        }
        const owned_result_type = try allocator.dupe(u8, result_type);
        return .{ .source_call = .{ .result_type = owned_result_type, .arguments = arguments } };
    }

    if (std.mem.eql(u8, kind, "scalar")) {
        if (!object_has_only_fields(object, &.{ "kind", "value" })) return error.InvalidP3AsyncManifest;
        return .{ .scalar = try parse_producer_output_scalar(allocator, object.get("value") orelse return error.InvalidP3AsyncManifest, depth + 1) };
    }

    if (std.mem.eql(u8, kind, "record")) {
        if (!object_has_only_fields(object, &.{ "kind", "fields" })) return error.InvalidP3AsyncManifest;
        const values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
        const fields = try allocator.alloc(ProducerOutputField, values.items.len);
        var initialized: usize = 0;
        errdefer free_producer_output_fields_prefix(allocator, fields, initialized);
        for (values.items, 0..) |item, index| {
            const field_object = object_value(item) orelse return error.InvalidP3AsyncManifest;
            if (!object_has_only_fields(field_object, &.{ "name", "value" })) return error.InvalidP3AsyncManifest;
            const name = string_value(field_object.get("name")) orelse return error.InvalidP3AsyncManifest;
            if (name.len == 0) return error.InvalidP3AsyncManifest;
            for (fields[0..initialized]) |previous| {
                if (std.mem.eql(u8, previous.name, name)) return error.InvalidP3AsyncManifest;
            }
            const owned_name = try allocator.dupe(u8, name);
            errdefer allocator.free(owned_name);
            const child = try parse_producer_output_node_ptr(allocator, field_object.get("value") orelse return error.InvalidP3AsyncManifest, depth + 1);
            fields[index] = .{ .name = owned_name, .value = child };
            initialized += 1;
        }
        return .{ .record = fields };
    }

    if (std.mem.eql(u8, kind, "tuple")) {
        if (!object_has_only_fields(object, &.{ "kind", "elements" })) return error.InvalidP3AsyncManifest;
        const values = array_value(object.get("elements")) orelse return error.InvalidP3AsyncManifest;
        const elements = try allocator.alloc(*const ProducerOutputNode, values.items.len);
        var initialized: usize = 0;
        errdefer free_producer_output_nodes_prefix(allocator, elements, initialized);
        for (values.items, 0..) |item, index| {
            elements[index] = try parse_producer_output_node_ptr(allocator, item, depth + 1);
            initialized += 1;
        }
        return .{ .tuple = elements };
    }

    if (std.mem.eql(u8, kind, "variant")) {
        if (!object_has_only_fields(object, &.{ "kind", "case", "payload" })) return error.InvalidP3AsyncManifest;
        const case_name = string_value(object.get("case")) orelse return error.InvalidP3AsyncManifest;
        if (case_name.len == 0) return error.InvalidP3AsyncManifest;
        const payload_value = object.get("payload") orelse return error.InvalidP3AsyncManifest;
        const payload = switch (payload_value) {
            .null => null,
            else => try parse_producer_output_node_ptr(allocator, payload_value, depth + 1),
        };
        errdefer if (payload) |node| free_producer_output_node_ptr(allocator, node);
        return .{ .variant = .{ .case_name = try allocator.dupe(u8, case_name), .payload = payload } };
    }

    if (std.mem.eql(u8, kind, "list")) {
        if (!object_has_only_fields(object, &.{ "kind", "length", "element" })) return error.InvalidP3AsyncManifest;
        const length = try parse_producer_output_length(allocator, object.get("length") orelse return error.InvalidP3AsyncManifest);
        errdefer free_producer_output_length(allocator, length);
        const element = try parse_producer_output_node_ptr(allocator, object.get("element") orelse return error.InvalidP3AsyncManifest, depth + 1);
        errdefer free_producer_output_node_ptr(allocator, element);
        return .{ .list = .{ .length = length, .element = element } };
    }

    return error.InvalidP3AsyncManifest;
}

fn parse_producer_output_node_ptr(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!*const ProducerOutputNode {
    const node = try allocator.create(ProducerOutputNode);
    errdefer allocator.destroy(node);
    node.* = try parse_producer_output_node(allocator, value, depth);
    return node;
}

fn parse_producer_output_scalar(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!ProducerOutputScalar {
    if (depth > 64) return error.InvalidP3AsyncManifest;
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, kind, "literal")) {
        if (!object_has_only_fields(object, &.{ "kind", "core_type", "bits" })) return error.InvalidP3AsyncManifest;
        const core_type = string_value(object.get("core_type")) orelse return error.InvalidP3AsyncManifest;
        if (!is_core_scalar(core_type)) return error.InvalidP3AsyncManifest;
        const bits = unsigned_value(object.get("bits")) orelse return error.InvalidP3AsyncManifest;
        const owned_core_type = try allocator.dupe(u8, core_type);
        errdefer allocator.free(owned_core_type);
        return .{ .literal = .{
            .core_type = owned_core_type,
            .bits = bits,
        } };
    }
    if (std.mem.eql(u8, kind, "parameter")) {
        if (!object_has_only_fields(object, &.{ "kind", "name" })) return error.InvalidP3AsyncManifest;
        const name = string_value(object.get("name")) orelse return error.InvalidP3AsyncManifest;
        if (name.len == 0) return error.InvalidP3AsyncManifest;
        return .{ .parameter = try allocator.dupe(u8, name) };
    }
    if (std.mem.eql(u8, kind, "index")) {
        if (!object_has_only_fields(object, &.{"kind"})) return error.InvalidP3AsyncManifest;
        return .{ .index = {} };
    }
    if (std.mem.eql(u8, kind, "add") or std.mem.eql(u8, kind, "multiply")) {
        if (!object_has_only_fields(object, &.{ "kind", "left", "right" })) return error.InvalidP3AsyncManifest;
        const left = try parse_producer_output_scalar_ptr(allocator, object.get("left") orelse return error.InvalidP3AsyncManifest, depth + 1);
        errdefer free_producer_output_scalar_ptr(allocator, left);
        const right = try parse_producer_output_scalar_ptr(allocator, object.get("right") orelse return error.InvalidP3AsyncManifest, depth + 1);
        errdefer free_producer_output_scalar_ptr(allocator, right);
        if (std.mem.eql(u8, kind, "add")) return .{ .add = .{ .left = left, .right = right } };
        return .{ .multiply = .{ .left = left, .right = right } };
    }
    if (std.mem.eql(u8, kind, "conditional")) {
        if (!object_has_only_fields(object, &.{ "kind", "parameter", "equals", "when_true", "when_false" })) {
            return error.InvalidP3AsyncManifest;
        }
        const parameter = string_value(object.get("parameter")) orelse return error.InvalidP3AsyncManifest;
        if (parameter.len == 0) return error.InvalidP3AsyncManifest;
        const when_true = try parse_producer_output_scalar_ptr(
            allocator,
            object.get("when_true") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_producer_output_scalar_ptr(allocator, when_true);
        const when_false = try parse_producer_output_scalar_ptr(
            allocator,
            object.get("when_false") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_producer_output_scalar_ptr(allocator, when_false);
        return .{ .conditional = .{
            .parameter = try allocator.dupe(u8, parameter),
            .equals = unsigned_value(object.get("equals")) orelse return error.InvalidP3AsyncManifest,
            .when_true = when_true,
            .when_false = when_false,
        } };
    }
    return error.InvalidP3AsyncManifest;
}

fn parse_producer_output_scalar_ptr(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!*const ProducerOutputScalar {
    const expression = try allocator.create(ProducerOutputScalar);
    errdefer allocator.destroy(expression);
    expression.* = try parse_producer_output_scalar(allocator, value, depth);
    return expression;
}

fn parse_producer_output_length(allocator: std.mem.Allocator, value: std.json.Value) anyerror!ProducerOutputLength {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, kind, "fixed")) {
        if (!object_has_only_fields(object, &.{ "kind", "value" })) return error.InvalidP3AsyncManifest;
        return .{ .fixed = try required_u32_value(object.get("value")) };
    }
    if (std.mem.eql(u8, kind, "parameter")) {
        if (!object_has_only_fields(object, &.{ "kind", "name" })) return error.InvalidP3AsyncManifest;
        const name = string_value(object.get("name")) orelse return error.InvalidP3AsyncManifest;
        if (name.len == 0) return error.InvalidP3AsyncManifest;
        return .{ .parameter = try allocator.dupe(u8, name) };
    }
    if (std.mem.eql(u8, kind, "batch_length")) {
        if (!object_has_only_fields(object, &.{ "kind", "index" })) return error.InvalidP3AsyncManifest;
        return .{ .batch_length = try required_u32_value(object.get("index")) };
    }
    if (std.mem.eql(u8, kind, "expression")) {
        if (!object_has_only_fields(object, &.{ "kind", "value" })) return error.InvalidP3AsyncManifest;
        return .{ .expression = try parse_producer_output_scalar(
            allocator,
            object.get("value") orelse return error.InvalidP3AsyncManifest,
            0,
        ) };
    }
    return error.InvalidP3AsyncManifest;
}

fn parse_recursive_payload(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) !RecursivePayloadCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "source_type", "measured", "resource_actions" })) {
        return error.InvalidP3AsyncManifest;
    }

    var source_type = try parse_recursive_payload_type(allocator, object.get("source_type") orelse return error.InvalidP3AsyncManifest, 0);
    errdefer source_type.deinit();
    const measured = try parse_recursive_payload_node(allocator, object.get("measured") orelse return error.InvalidP3AsyncManifest, 0);
    errdefer free_recursive_payload_node(allocator, measured);
    const resource_actions = try parse_recursive_payload_resource_actions(
        allocator,
        object.get("resource_actions") orelse return error.InvalidP3AsyncManifest,
    );
    errdefer free_recursive_payload_actions(allocator, resource_actions);

    try validate_recursive_payload(allocator, &source_type, measured, resource_actions);
    return .{
        .source_type = source_type,
        .measured = measured,
        .resource_actions = resource_actions,
    };
}

fn parse_recursive_payload_type(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!wit_abi_types.AbiType {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;

    if (std.mem.eql(u8, kind, "scalar")) {
        if (!object_has_only_fields(object, &.{ "kind", "scalar" })) return error.InvalidP3AsyncManifest;
        const scalar_name = string_value(object.get("scalar")) orelse return error.InvalidP3AsyncManifest;
        const scalar = std.meta.stringToEnum(wit_abi_types.ScalarKind, scalar_name) orelse return error.InvalidP3AsyncManifest;
        return wit_abi_types.AbiType.scalar(allocator, scalar);
    }
    if (std.mem.eql(u8, kind, "text")) {
        if (!object_has_only_fields(object, &.{"kind"})) return error.InvalidP3AsyncManifest;
        return wit_abi_types.AbiType.text(allocator);
    }
    if (std.mem.eql(u8, kind, "resource")) {
        if (!object_has_only_fields(object, &.{ "kind", "name", "mode" })) return error.InvalidP3AsyncManifest;
        const name = string_value(object.get("name")) orelse return error.InvalidP3AsyncManifest;
        const mode = parse_resource_mode(object.get("mode")) catch return error.InvalidP3AsyncManifest;
        return wit_abi_types.AbiType.resource(allocator, name, mode) catch |err| return invalid_manifest_or_oom(err);
    }
    if (std.mem.eql(u8, kind, "option")) {
        if (!object_has_only_fields(object, &.{ "kind", "value" })) return error.InvalidP3AsyncManifest;
        var option_value = try parse_recursive_payload_type(
            allocator,
            object.get("value") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        defer option_value.deinit();
        return wit_abi_types.AbiType.option(allocator, &option_value) catch |err| return invalid_manifest_or_oom(err);
    }
    if (std.mem.eql(u8, kind, "result")) {
        if (!object_has_only_fields(object, &.{ "kind", "ok", "err" })) return error.InvalidP3AsyncManifest;
        var ok_type = try parse_recursive_payload_type(allocator, object.get("ok") orelse return error.InvalidP3AsyncManifest, depth + 1);
        defer ok_type.deinit();
        var error_type = try parse_recursive_payload_type(allocator, object.get("err") orelse return error.InvalidP3AsyncManifest, depth + 1);
        defer error_type.deinit();
        return wit_abi_types.AbiType.result(allocator, &ok_type, &error_type) catch |err| return invalid_manifest_or_oom(err);
    }
    if (std.mem.eql(u8, kind, "list")) {
        if (!object_has_only_fields(object, &.{ "kind", "element" })) return error.InvalidP3AsyncManifest;
        var element = try parse_recursive_payload_type(allocator, object.get("element") orelse return error.InvalidP3AsyncManifest, depth + 1);
        defer element.deinit();
        return wit_abi_types.AbiType.list(allocator, &element) catch |err| return invalid_manifest_or_oom(err);
    }
    if (std.mem.eql(u8, kind, "map")) {
        if (!object_has_only_fields(object, &.{ "kind", "key", "value" })) return error.InvalidP3AsyncManifest;
        var key = try parse_recursive_payload_type(allocator, object.get("key") orelse return error.InvalidP3AsyncManifest, depth + 1);
        defer key.deinit();
        var map_value = try parse_recursive_payload_type(allocator, object.get("value") orelse return error.InvalidP3AsyncManifest, depth + 1);
        defer map_value.deinit();
        return wit_abi_types.AbiType.map(allocator, &key, &map_value) catch |err| return invalid_manifest_or_oom(err);
    }
    if (std.mem.eql(u8, kind, "tuple")) {
        if (!object_has_only_fields(object, &.{ "kind", "elements" })) return error.InvalidP3AsyncManifest;
        const elements = array_value(object.get("elements")) orelse return error.InvalidP3AsyncManifest;
        return parse_recursive_tuple_type(allocator, elements, depth);
    }
    if (std.mem.eql(u8, kind, "record")) {
        if (!object_has_only_fields(object, &.{ "kind", "fields" })) return error.InvalidP3AsyncManifest;
        const fields = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
        return parse_recursive_record_type(allocator, fields, depth);
    }
    if (std.mem.eql(u8, kind, "variant")) {
        if (!object_has_only_fields(object, &.{ "kind", "cases" })) return error.InvalidP3AsyncManifest;
        const cases = array_value(object.get("cases")) orelse return error.InvalidP3AsyncManifest;
        return parse_recursive_variant_type(allocator, cases, depth);
    }
    return error.InvalidP3AsyncManifest;
}

fn parse_recursive_tuple_type(
    allocator: std.mem.Allocator,
    elements: std.json.Array,
    depth: usize,
) anyerror!wit_abi_types.AbiType {
    if (elements.items.len == 0) return error.InvalidP3AsyncManifest;
    const types = try allocator.alloc(wit_abi_types.AbiType, elements.items.len);
    var initialized: usize = 0;
    defer {
        for (types[0..initialized]) |*item| item.deinit();
        allocator.free(types);
    }
    for (elements.items, 0..) |value, index| {
        types[index] = try parse_recursive_payload_type(allocator, value, depth + 1);
        initialized += 1;
    }

    const pointers = try allocator.alloc(*const wit_abi_types.AbiType, types.len);
    defer allocator.free(pointers);
    for (types, 0..) |*item, index| pointers[index] = item;
    return wit_abi_types.AbiType.tuple(allocator, pointers) catch |err| return invalid_manifest_or_oom(err);
}

fn parse_recursive_record_type(
    allocator: std.mem.Allocator,
    fields: std.json.Array,
    depth: usize,
) anyerror!wit_abi_types.AbiType {
    if (fields.items.len == 0) return error.InvalidP3AsyncManifest;
    const types = try allocator.alloc(wit_abi_types.AbiType, fields.items.len);
    var initialized: usize = 0;
    defer {
        for (types[0..initialized]) |*item| item.deinit();
        allocator.free(types);
    }
    const specs = try allocator.alloc(wit_abi_types.FieldSpec, fields.items.len);
    defer allocator.free(specs);
    for (fields.items, 0..) |value, index| {
        const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(object, &.{ "name", "type" })) return error.InvalidP3AsyncManifest;
        const name = string_value(object.get("name")) orelse return error.InvalidP3AsyncManifest;
        if (name.len == 0) return error.InvalidP3AsyncManifest;
        types[index] = try parse_recursive_payload_type(allocator, object.get("type") orelse return error.InvalidP3AsyncManifest, depth + 1);
        initialized += 1;
        specs[index] = .{ .name = name, .value = &types[index] };
    }
    return wit_abi_types.AbiType.record(allocator, specs) catch |err| return invalid_manifest_or_oom(err);
}

fn parse_recursive_variant_type(
    allocator: std.mem.Allocator,
    cases: std.json.Array,
    depth: usize,
) anyerror!wit_abi_types.AbiType {
    if (cases.items.len == 0) return error.InvalidP3AsyncManifest;

    const specs = try allocator.alloc(wit_abi_types.VariantSpec, cases.items.len);
    defer allocator.free(specs);
    const payload_types = try allocator.alloc(wit_abi_types.AbiType, cases.items.len);
    defer allocator.free(payload_types);
    const has_payload = try allocator.alloc(bool, cases.items.len);
    defer allocator.free(has_payload);
    @memset(has_payload, false);
    defer for (payload_types, has_payload) |*payload, present| {
        if (present) payload.deinit();
    };

    for (cases.items, 0..) |case_value, index| {
        const object = object_value(case_value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(object, &.{ "name", "tag", "payload" })) return error.InvalidP3AsyncManifest;
        const name = string_value(object.get("name")) orelse return error.InvalidP3AsyncManifest;
        if (name.len == 0) return error.InvalidP3AsyncManifest;
        const tag = try required_u32_value(object.get("tag"));
        const payload_value = object.get("payload") orelse return error.InvalidP3AsyncManifest;
        const payload: ?*const wit_abi_types.AbiType = switch (payload_value) {
            .null => null,
            else => blk: {
                payload_types[index] = try parse_recursive_payload_type(allocator, payload_value, depth + 1);
                has_payload[index] = true;
                break :blk &payload_types[index];
            },
        };
        specs[index] = .{ .tag = tag, .name = name, .payload = payload };
    }

    return wit_abi_types.AbiType.variant(allocator, specs) catch |err| return invalid_manifest_or_oom(err);
}

fn parse_resource_mode(value: ?std.json.Value) !wit_abi_types.ResourceMode {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    return std.meta.stringToEnum(wit_abi_types.ResourceMode, text) orelse error.InvalidP3AsyncManifest;
}

fn invalid_manifest_or_oom(err: anyerror) anyerror {
    return if (err == error.OutOfMemory) error.OutOfMemory else error.InvalidP3AsyncManifest;
}

fn parse_recursive_payload_resource_actions(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) ![]const RecursivePayloadResourceAction {
    const values = array_value(value) orelse return error.InvalidP3AsyncManifest;
    const actions = try allocator.alloc(RecursivePayloadResourceAction, values.items.len);
    var initialized: usize = 0;
    errdefer free_recursive_payload_actions_prefix(allocator, actions, initialized);

    for (values.items, 0..) |action_value, index| {
        const object = object_value(action_value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(object, &.{ "path", "resource", "drop_import" })) return error.InvalidP3AsyncManifest;
        const path = try parse_recursive_payload_path(allocator, object.get("path") orelse return error.InvalidP3AsyncManifest);
        errdefer free_recursive_payload_path(allocator, path);
        const resource = try duplicate_required(allocator, object.get("resource"));
        errdefer allocator.free(resource);
        const drop_import = try duplicate_required(allocator, object.get("drop_import"));
        errdefer allocator.free(drop_import);
        if (resource.len == 0 or drop_import.len == 0) return error.InvalidP3AsyncManifest;
        actions[index] = .{ .path = path, .resource = resource, .drop_import = drop_import };
        initialized += 1;
    }
    return actions;
}

fn parse_recursive_payload_path(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) ![]const []const u8 {
    const values = array_value(value) orelse return error.InvalidP3AsyncManifest;
    const path = try allocator.alloc([]const u8, values.items.len);
    var initialized: usize = 0;
    errdefer free_recursive_payload_path_prefix(allocator, path, initialized);
    for (values.items, 0..) |value_item, index| {
        const segment = string_value(value_item) orelse return error.InvalidP3AsyncManifest;
        if (segment.len == 0) return error.InvalidP3AsyncManifest;
        path[index] = try allocator.dupe(u8, segment);
        initialized += 1;
    }
    return path;
}

fn free_recursive_payload_actions(allocator: std.mem.Allocator, actions: []const RecursivePayloadResourceAction) void {
    free_recursive_payload_actions_prefix(allocator, actions, actions.len);
}

fn free_recursive_payload_actions_prefix(
    allocator: std.mem.Allocator,
    actions: []const RecursivePayloadResourceAction,
    initialized: usize,
) void {
    for (actions[0..initialized]) |action| {
        free_recursive_payload_path(allocator, action.path);
        allocator.free(action.resource);
        allocator.free(action.drop_import);
    }
    allocator.free(actions);
}

fn free_recursive_payload_path(allocator: std.mem.Allocator, path: []const []const u8) void {
    free_recursive_payload_path_prefix(allocator, path, path.len);
}

fn free_recursive_payload_path_prefix(
    allocator: std.mem.Allocator,
    path: []const []const u8,
    initialized: usize,
) void {
    for (path[0..initialized]) |segment| allocator.free(segment);
    allocator.free(path);
}

fn parse_recursive_payload_node(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!marshal_types.MeasuredNode {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;
    const slot_indirect = try parse_recursive_optional_indirect(allocator, object.get("slot_indirect"));
    errdefer free_recursive_indirect(allocator, slot_indirect);

    if (std.mem.eql(u8, kind, "scalar")) {
        if (!object_has_only_fields(object, &.{ "kind", "offset", "byte_size", "alignment", "core_type", "slot_indirect" })) {
            return error.InvalidP3AsyncManifest;
        }
        return .{
            .layout = .{ .scalar = .{
                .offset = try required_u32_value(object.get("offset")),
                .byte_size = try required_u32_value(object.get("byte_size")),
                .alignment = try required_u32_value(object.get("alignment")),
                .core_type = try parse_recursive_core_word(object.get("core_type")),
            } },
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "text")) {
        if (!object_has_only_fields(object, &.{ "kind", "pointer_offset", "length_offset", "byte_size", "alignment", "allocation", "free", "slot_indirect" })) {
            return error.InvalidP3AsyncManifest;
        }
        return .{
            .layout = .{ .text = .{
                .pointer_offset = try required_u32_value(object.get("pointer_offset")),
                .length_offset = try required_u32_value(object.get("length_offset")),
                .byte_size = try required_u32_value(object.get("byte_size")),
                .alignment = try required_u32_value(object.get("alignment")),
                .allocation = try parse_allocation_action(object.get("allocation")),
                .free = try parse_free_action(object.get("free")),
            } },
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "list")) {
        if (!object_has_only_fields(object, &.{
            "kind",             "pointer_offset",    "length_offset", "element_byte_size",
            "element_stride",   "element_alignment", "ticket_offset", "capacity",
            "accepted_lengths", "allocation",        "free",          "element",
            "slot_indirect",
        })) return error.InvalidP3AsyncManifest;
        const measurement = try parse_recursive_payload_list_measurement(allocator, object);
        errdefer allocator.free(measurement.accepted_lengths);
        const child = try parse_recursive_payload_node(
            allocator,
            object.get("element") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_recursive_payload_node(allocator, child);
        const children = try allocator.alloc(marshal_types.MeasuredNode, 1);
        children[0] = child;
        return .{
            .layout = .{ .list = measurement },
            .children = children,
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "byte_list")) {
        if (!object_has_only_fields(object, &.{
            "kind",           "pointer_offset",    "length_offset", "element_byte_size",
            "element_stride", "element_alignment", "capacity",      "accepted_lengths",
            "allocation",     "free",              "element",       "slot_indirect",
        })) return error.InvalidP3AsyncManifest;
        const measurement = try parse_recursive_payload_byte_list_measurement(allocator, object);
        errdefer allocator.free(measurement.accepted_lengths);
        const child = try parse_recursive_payload_node(
            allocator,
            object.get("element") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_recursive_payload_node(allocator, child);
        const children = try allocator.alloc(marshal_types.MeasuredNode, 1);
        children[0] = child;
        return .{
            .layout = .{ .byte_list = measurement },
            .children = children,
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "map")) {
        if (!object_has_only_fields(object, &.{
            "kind",           "pointer_offset",    "length_offset", "element_byte_size",
            "element_stride", "element_alignment", "capacity",      "accepted_lengths",
            "allocation",     "free",              "key",           "value",
            "slot_indirect",
        })) return error.InvalidP3AsyncManifest;
        const accepted_lengths = try duplicate_u32_list(
            allocator,
            array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest,
        );
        errdefer allocator.free(accepted_lengths);
        const key = try parse_recursive_payload_map_field(
            allocator,
            object.get("key") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer {
            free_recursive_indirect(allocator, key.measurement.indirect);
            free_recursive_payload_node(allocator, key.node);
        }
        const map_value = try parse_recursive_payload_map_field(
            allocator,
            object.get("value") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer {
            free_recursive_indirect(allocator, map_value.measurement.indirect);
            free_recursive_payload_node(allocator, map_value.node);
        }
        const children = try allocator.alloc(marshal_types.MeasuredNode, 2);
        errdefer allocator.free(children);
        children[0] = key.node;
        children[1] = map_value.node;
        const measurement = wit_abi_layout.MapLayoutMeasurement{
            .pointer_offset = try required_u32_value(object.get("pointer_offset")),
            .length_offset = try required_u32_value(object.get("length_offset")),
            .element_byte_size = try required_u32_value(object.get("element_byte_size")),
            .element_stride = try required_u32_value(object.get("element_stride")),
            .element_alignment = try required_u32_value(object.get("element_alignment")),
            .key = key.measurement,
            .value = map_value.measurement,
            .capacity = try required_u32_value(object.get("capacity")),
            .accepted_lengths = accepted_lengths,
            .allocation = try parse_allocation_action(object.get("allocation")),
            .free = try parse_free_action(object.get("free")),
        };
        return .{
            .layout = .{ .map = measurement },
            .children = children,
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "variant")) {
        if (!object_has_only_fields(object, &.{ "kind", "tag_offset", "payload_offset", "byte_size", "alignment", "indirect", "cases", "slot_indirect" })) {
            return error.InvalidP3AsyncManifest;
        }
        const measurement = try parse_recursive_payload_variant_measurement(allocator, object, depth);
        return .{
            .layout = .{ .variant = measurement.layout },
            .children = measurement.children,
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "tuple")) {
        if (!object_has_only_fields(object, &.{ "kind", "byte_size", "alignment", "indirect", "fields", "slot_indirect" })) {
            return error.InvalidP3AsyncManifest;
        }
        const measurement = try parse_recursive_payload_tuple_measurement(allocator, object, depth);
        errdefer free_recursive_payload_layout(allocator, .{ .tuple = measurement.layout });
        return .{
            .layout = .{ .tuple = measurement.layout },
            .children = measurement.children,
            .slot_indirect = slot_indirect,
        };
    }
    if (std.mem.eql(u8, kind, "record")) {
        if (!object_has_only_fields(object, &.{ "kind", "byte_size", "alignment", "indirect", "fields", "slot_indirect" })) {
            return error.InvalidP3AsyncManifest;
        }
        const measurement = try parse_recursive_payload_record_measurement(allocator, object, depth);
        errdefer free_recursive_payload_layout(allocator, .{ .record = measurement.layout });
        return .{
            .layout = .{ .record = measurement.layout },
            .children = measurement.children,
            .slot_indirect = slot_indirect,
        };
    }
    return error.InvalidP3AsyncManifest;
}

const RecursivePayloadVariantMeasurement = struct {
    layout: wit_abi_layout.VariantMeasurement,
    children: []marshal_types.MeasuredNode,
};

fn parse_recursive_payload_variant_measurement(
    allocator: std.mem.Allocator,
    object: std.json.ObjectMap,
    depth: usize,
) !RecursivePayloadVariantMeasurement {
    const values = array_value(object.get("cases")) orelse return error.InvalidP3AsyncManifest;
    if (values.items.len == 0) return error.InvalidP3AsyncManifest;

    const cases = try allocator.alloc(wit_abi_layout.VariantCaseMeasurement, values.items.len);
    var initialized_cases: usize = 0;
    errdefer {
        for (cases[0..initialized_cases]) |case| allocator.free(case.name);
        allocator.free(cases);
    }

    var children = std.ArrayList(marshal_types.MeasuredNode).empty;
    errdefer {
        for (children.items) |child| free_recursive_payload_node(allocator, child);
        children.deinit(allocator);
    }

    for (values.items, 0..) |value, index| {
        const case_object = object_value(value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(case_object, &.{ "name", "tag", "payload_required", "payload", "node" })) {
            return error.InvalidP3AsyncManifest;
        }
        const name = try duplicate_required(allocator, case_object.get("name"));
        errdefer allocator.free(name);
        const tag = try required_u32_value(case_object.get("tag"));
        const payload_required = switch (case_object.get("payload_required") orelse return error.InvalidP3AsyncManifest) {
            .bool => |required| required,
            else => return error.InvalidP3AsyncManifest,
        };
        const payload_value = case_object.get("payload") orelse return error.InvalidP3AsyncManifest;
        const payload: ?wit_abi_layout.PayloadMeasurement = switch (payload_value) {
            .null => null,
            .object => |payload_object| blk: {
                if (!object_has_only_fields(payload_object, &.{ "offset", "byte_size", "alignment", "core_type" })) {
                    return error.InvalidP3AsyncManifest;
                }
                break :blk .{
                    .offset = try required_u32_value(payload_object.get("offset")),
                    .byte_size = try required_u32_value(payload_object.get("byte_size")),
                    .alignment = try required_u32_value(payload_object.get("alignment")),
                    .core_type = try parse_recursive_core_word(payload_object.get("core_type")),
                };
            },
            else => return error.InvalidP3AsyncManifest,
        };
        const node_value = case_object.get("node") orelse return error.InvalidP3AsyncManifest;
        if (payload) |measurement| {
            if (!payload_required) return error.InvalidP3AsyncManifest;
            const child = try parse_recursive_payload_node(allocator, node_value, depth + 1);
            errdefer free_recursive_payload_node(allocator, child);
            try children.append(allocator, child);
            _ = measurement;
        } else if (payload_required) {
            return error.InvalidP3AsyncManifest;
        } else if (node_value != .null) {
            return error.InvalidP3AsyncManifest;
        }
        cases[index] = .{
            .name = name,
            .tag = tag,
            .payload_required = payload_required,
            .payload = payload,
        };
        initialized_cases += 1;
    }

    const tag_offset = try required_u32_value(object.get("tag_offset"));
    const payload_offset = try required_u32_value(object.get("payload_offset"));
    const byte_size = try required_u32_value(object.get("byte_size"));
    const alignment = try required_u32_value(object.get("alignment"));
    const indirect = try parse_recursive_optional_indirect(allocator, object.get("indirect"));
    errdefer free_recursive_indirect(allocator, indirect);
    const owned_children = try children.toOwnedSlice(allocator);
    return .{
        .layout = .{
            .tag_offset = tag_offset,
            .payload_offset = payload_offset,
            .byte_size = byte_size,
            .alignment = alignment,
            .indirect = indirect,
            .cases = cases,
        },
        .children = owned_children,
    };
}

fn parse_recursive_payload_list_measurement(
    allocator: std.mem.Allocator,
    object: std.json.ObjectMap,
) !wit_abi_layout.ListLayoutMeasurement {
    const accepted_lengths = try duplicate_u32_list(
        allocator,
        array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer allocator.free(accepted_lengths);
    return .{
        .pointer_offset = try required_u32_value(object.get("pointer_offset")),
        .length_offset = try required_u32_value(object.get("length_offset")),
        .element_byte_size = try required_u32_value(object.get("element_byte_size")),
        .element_stride = try required_u32_value(object.get("element_stride")),
        .element_alignment = try required_u32_value(object.get("element_alignment")),
        .ticket_offset = try required_u32_value(object.get("ticket_offset")),
        .capacity = try required_u32_value(object.get("capacity")),
        .accepted_lengths = accepted_lengths,
        .allocation = try parse_allocation_action(object.get("allocation")),
        .free = try parse_free_action(object.get("free")),
    };
}

fn parse_recursive_payload_byte_list_measurement(
    allocator: std.mem.Allocator,
    object: std.json.ObjectMap,
) !wit_abi_layout.ByteListLayoutMeasurement {
    const accepted_lengths = try duplicate_u32_list(
        allocator,
        array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer allocator.free(accepted_lengths);
    return .{
        .pointer_offset = try required_u32_value(object.get("pointer_offset")),
        .length_offset = try required_u32_value(object.get("length_offset")),
        .element_byte_size = try required_u32_value(object.get("element_byte_size")),
        .element_stride = try required_u32_value(object.get("element_stride")),
        .element_alignment = try required_u32_value(object.get("element_alignment")),
        .capacity = try required_u32_value(object.get("capacity")),
        .accepted_lengths = accepted_lengths,
        .allocation = try parse_allocation_action(object.get("allocation")),
        .free = try parse_free_action(object.get("free")),
    };
}

const RecursivePayloadMapField = struct {
    measurement: wit_abi_layout.MapFieldMeasurement,
    node: marshal_types.MeasuredNode,
};

fn parse_recursive_payload_map_field(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    depth: usize,
) anyerror!RecursivePayloadMapField {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "offset", "byte_size", "alignment", "indirect", "node" })) {
        return error.InvalidP3AsyncManifest;
    }
    const indirect = try parse_recursive_optional_indirect(allocator, object.get("indirect"));
    errdefer free_recursive_indirect(allocator, indirect);
    const node = try parse_recursive_payload_node(
        allocator,
        object.get("node") orelse return error.InvalidP3AsyncManifest,
        depth,
    );
    errdefer free_recursive_payload_node(allocator, node);
    return .{
        .measurement = .{
            .offset = try required_u32_value(object.get("offset")),
            .byte_size = try required_u32_value(object.get("byte_size")),
            .alignment = try required_u32_value(object.get("alignment")),
            .indirect = indirect,
        },
        .node = node,
    };
}

const RecursivePayloadTupleMeasurement = struct {
    layout: wit_abi_layout.TupleMeasurement,
    children: []const marshal_types.MeasuredNode,
};

fn parse_recursive_payload_tuple_measurement(
    allocator: std.mem.Allocator,
    object: std.json.ObjectMap,
    depth: usize,
) anyerror!RecursivePayloadTupleMeasurement {
    const indirect = try parse_recursive_optional_indirect(allocator, object.get("indirect"));
    errdefer free_recursive_indirect(allocator, indirect);
    const values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
    const fields = try allocator.alloc(wit_abi_layout.TupleFieldMeasurement, values.items.len);
    var initialized: usize = 0;
    errdefer {
        for (fields[0..initialized]) |field| free_recursive_indirect(allocator, field.indirect);
        allocator.free(fields);
    }
    const children = try allocator.alloc(marshal_types.MeasuredNode, values.items.len);
    var children_initialized: usize = 0;
    errdefer {
        for (children[0..children_initialized]) |child| free_recursive_payload_node(allocator, child);
        allocator.free(children);
    }

    for (values.items, 0..) |field_value, index| {
        const field_object = object_value(field_value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(field_object, &.{ "offset", "byte_size", "alignment", "indirect", "node" })) {
            return error.InvalidP3AsyncManifest;
        }
        const field_indirect = try parse_recursive_optional_indirect(allocator, field_object.get("indirect"));
        errdefer free_recursive_indirect(allocator, field_indirect);
        const child = try parse_recursive_payload_node(
            allocator,
            field_object.get("node") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_recursive_payload_node(allocator, child);
        fields[index] = .{
            .offset = try required_u32_value(field_object.get("offset")),
            .byte_size = try required_u32_value(field_object.get("byte_size")),
            .alignment = try required_u32_value(field_object.get("alignment")),
            .indirect = field_indirect,
        };
        children[index] = child;
        initialized += 1;
        children_initialized += 1;
    }
    return .{
        .layout = .{
            .byte_size = try required_u32_value(object.get("byte_size")),
            .alignment = try required_u32_value(object.get("alignment")),
            .fields = fields,
            .indirect = indirect,
        },
        .children = children,
    };
}

const RecursivePayloadRecordMeasurement = struct {
    layout: wit_abi_layout.RecordMeasurement,
    children: []const marshal_types.MeasuredNode,
};

fn parse_recursive_payload_record_measurement(
    allocator: std.mem.Allocator,
    object: std.json.ObjectMap,
    depth: usize,
) anyerror!RecursivePayloadRecordMeasurement {
    const indirect = try parse_recursive_optional_indirect(allocator, object.get("indirect"));
    errdefer free_recursive_indirect(allocator, indirect);
    const values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
    const fields = try allocator.alloc(wit_abi_layout.FieldMeasurement, values.items.len);
    var initialized: usize = 0;
    errdefer {
        for (fields[0..initialized]) |field| {
            allocator.free(field.name);
            free_recursive_indirect(allocator, field.indirect);
        }
        allocator.free(fields);
    }
    const children = try allocator.alloc(marshal_types.MeasuredNode, values.items.len);
    var children_initialized: usize = 0;
    errdefer {
        for (children[0..children_initialized]) |child| free_recursive_payload_node(allocator, child);
        allocator.free(children);
    }

    for (values.items, 0..) |field_value, index| {
        const field_object = object_value(field_value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(field_object, &.{ "name", "offset", "byte_size", "alignment", "indirect", "node" })) {
            return error.InvalidP3AsyncManifest;
        }
        const name_value = string_value(field_object.get("name")) orelse return error.InvalidP3AsyncManifest;
        if (name_value.len == 0) return error.InvalidP3AsyncManifest;
        const name = try allocator.dupe(u8, name_value);
        errdefer allocator.free(name);
        const field_indirect = try parse_recursive_optional_indirect(allocator, field_object.get("indirect"));
        errdefer free_recursive_indirect(allocator, field_indirect);
        const child = try parse_recursive_payload_node(
            allocator,
            field_object.get("node") orelse return error.InvalidP3AsyncManifest,
            depth + 1,
        );
        errdefer free_recursive_payload_node(allocator, child);
        fields[index] = .{
            .name = name,
            .offset = try required_u32_value(field_object.get("offset")),
            .byte_size = try required_u32_value(field_object.get("byte_size")),
            .alignment = try required_u32_value(field_object.get("alignment")),
            .indirect = field_indirect,
        };
        children[index] = child;
        initialized += 1;
        children_initialized += 1;
    }
    return .{
        .layout = .{
            .byte_size = try required_u32_value(object.get("byte_size")),
            .alignment = try required_u32_value(object.get("alignment")),
            .fields = fields,
            .indirect = indirect,
        },
        .children = children,
    };
}

fn parse_recursive_optional_indirect(
    allocator: std.mem.Allocator,
    value: ?std.json.Value,
) !?wit_abi_layout.IndirectMeasurement {
    const actual = value orelse return null;
    if (actual == .null) return null;
    const object = object_value(actual) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "core_words", "allocation", "free" })) return error.InvalidP3AsyncManifest;
    const raw_words = array_value(object.get("core_words")) orelse return error.InvalidP3AsyncManifest;
    if (raw_words.items.len == 0) return error.InvalidP3AsyncManifest;
    const words = try allocator.alloc(wit_abi_layout.CoreWord, raw_words.items.len);
    errdefer allocator.free(words);
    for (raw_words.items, words) |raw_word, *word| word.* = try parse_recursive_core_word(raw_word);
    const allocation = try parse_allocation_action(object.get("allocation"));
    const free = try parse_free_action(object.get("free"));
    if (allocation == .none or free == .none) return error.InvalidP3AsyncManifest;
    return .{ .core_words = words, .allocation = allocation, .free = free };
}

fn parse_recursive_core_word(value: ?std.json.Value) !wit_abi_layout.CoreWord {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    return std.meta.stringToEnum(wit_abi_layout.CoreWord, text) orelse error.InvalidP3AsyncManifest;
}

fn validate_recursive_payload(
    allocator: std.mem.Allocator,
    source_type: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    resource_actions: []const RecursivePayloadResourceAction,
) !void {
    try validate_recursive_payload_layout(allocator, source_type, measured);

    if (recursive_resource_count(source_type) != resource_actions.len) return error.InvalidP3AsyncManifest;
    for (resource_actions, 0..) |action, index| {
        for (resource_actions[0..index]) |previous| {
            if (same_recursive_path(previous.path, action.path)) return error.InvalidP3AsyncManifest;
        }
        const resource_type = recursive_type_at_path(source_type, action.path) orelse return error.InvalidP3AsyncManifest;
        if (resource_type.kind() != .resource or
            resource_type.resource_mode() != .own or
            !std.mem.eql(u8, resource_type.resource_name() orelse return error.InvalidP3AsyncManifest, action.resource) or
            !record_drop_import_matches(action.drop_import, action.resource))
        {
            return error.InvalidP3AsyncManifest;
        }
    }
}

pub fn validate_recursive_payload_layout(
    allocator: std.mem.Allocator,
    source_type: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
) !void {
    source_type.validate() catch return error.InvalidP3AsyncManifest;
    try validate_recursive_payload_node(allocator, source_type, measured, 0);
}

pub fn validate_recursive_payload_canonical(
    allocator: std.mem.Allocator,
    payload: *const RecursivePayloadCanonical,
) !void {
    try validate_recursive_payload(allocator, &payload.source_type, payload.measured, payload.resource_actions);
}

fn validate_recursive_payload_node(
    allocator: std.mem.Allocator,
    source: *const wit_abi_types.AbiType,
    measured: marshal_types.MeasuredNode,
    depth: usize,
) !void {
    if (measured.slot_indirect) |indirect| try validate_recursive_indirect(indirect);

    switch (source.kind()) {
        .scalar => {
            const scalar = switch (measured.layout) {
                .scalar => |facts| facts,
                else => return error.InvalidP3AsyncManifest,
            };
            var plan = wit_abi_layout.LayoutPlan.scalar(
                allocator,
                source,
                .{
                    .offset = scalar.offset,
                    .byte_size = scalar.byte_size,
                    .alignment = scalar.alignment,
                    .core_type = scalar.core_type,
                },
            ) catch |err| return invalid_manifest_or_oom(err);
            defer plan.deinit();
            if (measured.children.len != 0) return error.InvalidP3AsyncManifest;
        },
        .resource => {
            const scalar = switch (measured.layout) {
                .scalar => |facts| facts,
                else => return error.InvalidP3AsyncManifest,
            };
            if (scalar.core_type != .i32 or scalar.byte_size != 4 or scalar.alignment != 4 or scalar.offset % 4 != 0 or
                measured.children.len != 0) return error.InvalidP3AsyncManifest;
        },
        .text => {
            const text = switch (measured.layout) {
                .text => |facts| facts,
                else => return error.InvalidP3AsyncManifest,
            };
            _ = wit_abi_layout.TextLayoutPlan.init(allocator, source, text) catch |err| return invalid_manifest_or_oom(err);
            if (measured.children.len != 0) return error.InvalidP3AsyncManifest;
        },
        .list => {
            const element = source.list_element() orelse return error.InvalidP3AsyncManifest;
            if (measured.children.len != 1) return error.InvalidP3AsyncManifest;
            const child = measured.children[0];
            switch (measured.layout) {
                .list => |facts| {
                    var plan = wit_abi_layout.ListLayoutPlan.init_generic(allocator, source, facts) catch |err|
                        return invalid_manifest_or_oom(err);
                    defer plan.deinit();
                    try validate_recursive_element_slot(facts.element_byte_size, facts.element_alignment, child);
                },
                .byte_list => |facts| {
                    var plan = wit_abi_layout.ByteListLayoutPlan.init(allocator, source, facts) catch |err|
                        return invalid_manifest_or_oom(err);
                    defer plan.deinit();
                    try validate_recursive_element_slot(facts.element_byte_size, facts.element_alignment, child);
                },
                else => return error.InvalidP3AsyncManifest,
            }
            try validate_recursive_payload_node(allocator, element, child, depth + 1);
        },
        .map => {
            const key = source.map_key() orelse return error.InvalidP3AsyncManifest;
            const map_value = source.map_value() orelse return error.InvalidP3AsyncManifest;
            const facts = switch (measured.layout) {
                .map => |layout| layout,
                else => return error.InvalidP3AsyncManifest,
            };
            var plan = wit_abi_layout.MapLayoutPlan.init(allocator, source, facts) catch |err|
                return invalid_manifest_or_oom(err);
            defer plan.deinit();
            if (measured.children.len != 2) return error.InvalidP3AsyncManifest;
            try validate_recursive_field_slot(facts.key.byte_size, facts.key.alignment, facts.key.indirect, measured.children[0]);
            try validate_recursive_field_slot(facts.value.byte_size, facts.value.alignment, facts.value.indirect, measured.children[1]);
            try validate_recursive_payload_node(allocator, key, measured.children[0], depth + 1);
            try validate_recursive_payload_node(allocator, map_value, measured.children[1], depth + 1);
        },
        .record => {
            const facts = switch (measured.layout) {
                .record => |layout| layout,
                else => return error.InvalidP3AsyncManifest,
            };
            var plan = wit_abi_layout.LayoutPlan.record(allocator, source, facts) catch |err|
                return invalid_manifest_or_oom(err);
            defer plan.deinit();
            const field_count = source.record_field_count() orelse return error.InvalidP3AsyncManifest;
            if (measured.children.len != field_count or facts.fields.len != field_count) return error.InvalidP3AsyncManifest;
            try validate_non_overlapping_record_fields(facts.fields);
            for (0..field_count) |index| {
                const field = source.record_field_at(index) orelse return error.InvalidP3AsyncManifest;
                const measured_field = facts.fields[index];
                if (!std.mem.eql(u8, field.name, measured_field.name)) return error.InvalidP3AsyncManifest;
                try validate_recursive_field_slot(
                    measured_field.byte_size,
                    measured_field.alignment,
                    measured_field.indirect,
                    measured.children[index],
                );
                try validate_recursive_payload_node(allocator, field.value, measured.children[index], depth + 1);
            }
        },
        .tuple => {
            const facts = switch (measured.layout) {
                .tuple => |layout| layout,
                else => return error.InvalidP3AsyncManifest,
            };
            var plan = wit_abi_layout.LayoutPlan.tuple(allocator, source, facts) catch |err|
                return invalid_manifest_or_oom(err);
            defer plan.deinit();
            const field_count = source.tuple_element_count() orelse return error.InvalidP3AsyncManifest;
            if (measured.children.len != field_count or facts.fields.len != field_count) return error.InvalidP3AsyncManifest;
            for (0..field_count) |index| {
                const child_type = source.tuple_element_at(index) orelse return error.InvalidP3AsyncManifest;
                const field = facts.fields[index];
                try validate_recursive_field_slot(field.byte_size, field.alignment, field.indirect, measured.children[index]);
                try validate_recursive_payload_node(allocator, child_type, measured.children[index], depth + 1);
            }
        },
        .option, .result, .variant => {
            const facts = switch (measured.layout) {
                .variant => |layout| layout,
                else => return error.InvalidP3AsyncManifest,
            };
            var plan = wit_abi_layout.LayoutPlan.variant(allocator, source, facts) catch |err|
                return invalid_manifest_or_oom(err);
            defer plan.deinit();
            var child_index: usize = 0;
            const case_count = switch (source.kind()) {
                .option, .result => 2,
                .variant => source.variant_case_count() orelse return error.InvalidP3AsyncManifest,
                else => return error.InvalidP3AsyncManifest,
            };
            for (0..case_count) |index| {
                const payload = recursive_variant_payload(source, index) orelse continue;
                if (child_index >= measured.children.len) return error.InvalidP3AsyncManifest;
                const payload_layout = facts.cases[index].payload orelse return error.InvalidP3AsyncManifest;
                const child = measured.children[child_index];
                try validate_recursive_element_slot(payload_layout.byte_size, payload_layout.alignment, child);
                try validate_recursive_payload_node(allocator, payload, child, depth + 1);
                child_index += 1;
            }
            if (child_index != measured.children.len) return error.InvalidP3AsyncManifest;
        },
        .unit => return error.InvalidP3AsyncManifest,
    }
}

fn validate_recursive_element_slot(
    byte_size: u32,
    alignment: u32,
    child: marshal_types.MeasuredNode,
) !void {
    const slot_size, const slot_alignment = try recursive_physical_size_alignment(child);
    if (byte_size != slot_size or alignment != slot_alignment) return error.InvalidP3AsyncManifest;
}

fn validate_recursive_field_slot(
    byte_size: u32,
    alignment: u32,
    indirect: ?wit_abi_layout.IndirectMeasurement,
    child: marshal_types.MeasuredNode,
) !void {
    if (child.slot_indirect != null) return error.InvalidP3AsyncManifest;
    if (indirect) |facts| {
        try validate_recursive_indirect(facts);
        if (byte_size != 4 or alignment != 4) return error.InvalidP3AsyncManifest;
        return;
    }
    const slot_size, const slot_alignment = try recursive_physical_size_alignment(child);
    if (byte_size != slot_size or alignment != slot_alignment) return error.InvalidP3AsyncManifest;
}

fn recursive_physical_size_alignment(node: marshal_types.MeasuredNode) !struct { u32, u32 } {
    if (node.slot_indirect != null) return .{ 4, 4 };
    return switch (node.layout) {
        .scalar => |facts| .{ facts.byte_size, facts.alignment },
        .text => |facts| .{ facts.byte_size, facts.alignment },
        .list, .byte_list, .map => .{ 8, 4 },
        .record => |facts| .{ facts.byte_size, facts.alignment },
        .tuple => |facts| .{ facts.byte_size, facts.alignment },
        .variant => |facts| .{ facts.byte_size, facts.alignment },
    };
}

fn validate_recursive_indirect(indirect: wit_abi_layout.IndirectMeasurement) !void {
    if (indirect.core_words.len == 0 or indirect.allocation == .none or indirect.free == .none) {
        return error.InvalidP3AsyncManifest;
    }
}

fn validate_non_overlapping_record_fields(fields: []const wit_abi_layout.FieldMeasurement) !void {
    for (fields, 0..) |field, index| {
        const field_end = @as(u64, field.offset) + field.byte_size;
        for (fields[0..index]) |previous| {
            const previous_end = @as(u64, previous.offset) + previous.byte_size;
            if (@as(u64, field.offset) < previous_end and @as(u64, previous.offset) < field_end) {
                return error.InvalidP3AsyncManifest;
            }
        }
    }
}

fn recursive_resource_count(source: *const wit_abi_types.AbiType) usize {
    return switch (source.kind()) {
        .resource => 1,
        .list => recursive_resource_count(source.list_element().?),
        .map => recursive_resource_count(source.map_key().?) + recursive_resource_count(source.map_value().?),
        .option => if (source.option_value()) |payload| recursive_resource_count(payload) else 0,
        .result => (if (source.result_ok()) |payload| recursive_resource_count(payload) else 0) +
            (if (source.result_err()) |payload| recursive_resource_count(payload) else 0),
        .variant => blk: {
            var count: usize = 0;
            for (0..source.variant_case_count().?) |index| {
                if (source.variant_case_at(index).?.payload) |payload| count += recursive_resource_count(payload);
            }
            break :blk count;
        },
        .tuple => blk: {
            var count: usize = 0;
            for (0..source.tuple_element_count().?) |index| count += recursive_resource_count(source.tuple_element_at(index).?);
            break :blk count;
        },
        .record => blk: {
            var count: usize = 0;
            for (0..source.record_field_count().?) |index| count += recursive_resource_count(source.record_field_at(index).?.value);
            break :blk count;
        },
        .unit, .scalar, .text => 0,
    };
}

fn recursive_variant_payload(source: *const wit_abi_types.AbiType, index: usize) ?*const wit_abi_types.AbiType {
    return switch (source.kind()) {
        .option => if (index == 1) source.option_value() else null,
        .result => if (index == 0) source.result_ok() else if (index == 1) source.result_err() else null,
        .variant => source.variant_case_at(index).?.payload,
        else => null,
    };
}

fn recursive_type_at_path(
    source: *const wit_abi_types.AbiType,
    path: []const []const u8,
) ?*const wit_abi_types.AbiType {
    var current = source;
    for (path) |segment| {
        current = switch (current.kind()) {
            .list => if (std.mem.eql(u8, segment, "element")) current.list_element() orelse return null else return null,
            .map => if (std.mem.eql(u8, segment, "key"))
                current.map_key() orelse return null
            else if (std.mem.eql(u8, segment, "value"))
                current.map_value() orelse return null
            else
                return null,
            .option => if (std.mem.eql(u8, segment, "some")) current.option_value() orelse return null else return null,
            .result => if (std.mem.eql(u8, segment, "ok"))
                current.result_ok() orelse return null
            else if (std.mem.eql(u8, segment, "err"))
                current.result_err() orelse return null
            else
                return null,
            .variant => blk: {
                const count = current.variant_case_count() orelse return null;
                var payload: ?*const wit_abi_types.AbiType = null;
                for (0..count) |index| {
                    const variant_case = current.variant_case_at(index) orelse continue;
                    if (std.mem.eql(u8, variant_case.name, segment)) {
                        payload = variant_case.payload;
                        break;
                    }
                }
                break :blk payload orelse return null;
            },
            .tuple => blk: {
                const index = std.fmt.parseInt(usize, segment, 10) catch return null;
                break :blk current.tuple_element_at(index) orelse return null;
            },
            .record => blk: {
                const count = current.record_field_count() orelse return null;
                var field_value: ?*const wit_abi_types.AbiType = null;
                for (0..count) |index| {
                    const field = current.record_field_at(index) orelse continue;
                    if (std.mem.eql(u8, field.name, segment)) {
                        field_value = field.value;
                        break;
                    }
                }
                break :blk field_value orelse return null;
            },
            else => return null,
        };
    }
    return current;
}

fn same_recursive_path(lhs: []const []const u8, rhs: []const []const u8) bool {
    if (lhs.len != rhs.len) return false;
    for (lhs, rhs) |left, right| {
        if (!std.mem.eql(u8, left, right)) return false;
    }
    return true;
}

fn parse_recursive_map_measurement(allocator: std.mem.Allocator, value: std.json.Value) !wit_abi_layout.MapLayoutMeasurement {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "pointer_offset", "length_offset", "element_byte_size", "element_stride", "element_alignment", "key", "value", "capacity", "accepted_lengths", "allocation", "free" })) {
        return error.InvalidP3AsyncManifest;
    }
    const accepted_lengths = try duplicate_u32_list(allocator, array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest);
    errdefer allocator.free(accepted_lengths);
    return .{
        .pointer_offset = try required_u32_value(object.get("pointer_offset")),
        .length_offset = try required_u32_value(object.get("length_offset")),
        .element_byte_size = try required_u32_value(object.get("element_byte_size")),
        .element_stride = try required_u32_value(object.get("element_stride")),
        .element_alignment = try required_u32_value(object.get("element_alignment")),
        .key = try parse_recursive_map_field(object.get("key") orelse return error.InvalidP3AsyncManifest),
        .value = try parse_recursive_map_field(object.get("value") orelse return error.InvalidP3AsyncManifest),
        .capacity = try required_u32_value(object.get("capacity")),
        .accepted_lengths = accepted_lengths,
        .allocation = try parse_allocation_action(object.get("allocation")),
        .free = try parse_free_action(object.get("free")),
    };
}

fn parse_recursive_map_field(value: std.json.Value) !wit_abi_layout.MapFieldMeasurement {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "offset", "byte_size", "alignment" })) return error.InvalidP3AsyncManifest;
    return .{
        .offset = try required_u32_value(object.get("offset")),
        .byte_size = try required_u32_value(object.get("byte_size")),
        .alignment = try required_u32_value(object.get("alignment")),
    };
}

fn parse_recursive_tuple_measurement(allocator: std.mem.Allocator, value: std.json.Value) !wit_abi_layout.TupleMeasurement {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "byte_size", "alignment", "fields" })) return error.InvalidP3AsyncManifest;
    const values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
    const fields = try allocator.alloc(wit_abi_layout.TupleFieldMeasurement, values.items.len);
    errdefer allocator.free(fields);
    for (values.items, fields) |field_value, *field| {
        const field_object = object_value(field_value) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(field_object, &.{ "offset", "byte_size", "alignment" })) return error.InvalidP3AsyncManifest;
        field.* = .{
            .offset = try required_u32_value(field_object.get("offset")),
            .byte_size = try required_u32_value(field_object.get("byte_size")),
            .alignment = try required_u32_value(field_object.get("alignment")),
        };
    }
    return .{
        .byte_size = try required_u32_value(object.get("byte_size")),
        .alignment = try required_u32_value(object.get("alignment")),
        .fields = fields,
    };
}

fn parse_recursive_list_measurement(allocator: std.mem.Allocator, value: std.json.Value) !wit_abi_layout.ListLayoutMeasurement {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "pointer_offset", "length_offset", "element_byte_size", "element_stride", "element_alignment", "ticket_offset", "capacity", "accepted_lengths", "allocation", "free" })) {
        return error.InvalidP3AsyncManifest;
    }
    const accepted_lengths = try duplicate_u32_list(allocator, array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest);
    errdefer allocator.free(accepted_lengths);
    return .{
        .pointer_offset = try required_u32_value(object.get("pointer_offset")),
        .length_offset = try required_u32_value(object.get("length_offset")),
        .element_byte_size = try required_u32_value(object.get("element_byte_size")),
        .element_stride = try required_u32_value(object.get("element_stride")),
        .element_alignment = try required_u32_value(object.get("element_alignment")),
        .ticket_offset = try required_u32_value(object.get("ticket_offset")),
        .capacity = try required_u32_value(object.get("capacity")),
        .accepted_lengths = accepted_lengths,
        .allocation = try parse_allocation_action(object.get("allocation")),
        .free = try parse_free_action(object.get("free")),
    };
}

fn parse_scalar_list_producer_canonical(allocator: std.mem.Allocator, value: std.json.Value) !ScalarListProducerCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "stream_capacity", "runtime_count_param", "runtime_max", "control_modes", "terminal" })) {
        return error.InvalidP3AsyncManifest;
    }
    const stream_capacity = unsigned_value(object.get("stream_capacity")) orelse return error.InvalidP3AsyncManifest;
    const runtime_max = unsigned_value(object.get("runtime_max")) orelse return error.InvalidP3AsyncManifest;
    if (stream_capacity > std.math.maxInt(u32) or runtime_max > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    const runtime_count_param = try duplicate_required(allocator, object.get("runtime_count_param"));
    errdefer allocator.free(runtime_count_param);
    const control_modes = if (object.get("control_modes")) |raw|
        try duplicate_u32_list(allocator, array_value(raw) orelse return error.InvalidP3AsyncManifest)
    else
        &.{};
    errdefer if (control_modes.len != 0) allocator.free(control_modes);
    const terminal = try duplicate_required(allocator, object.get("terminal"));
    errdefer allocator.free(terminal);
    if (runtime_count_param.len == 0 or terminal.len == 0) return error.InvalidP3AsyncManifest;
    return .{
        .stream_capacity = @intCast(stream_capacity),
        .runtime_count_param = runtime_count_param,
        .runtime_max = @intCast(runtime_max),
        .control_modes = control_modes,
        .terminal = terminal,
    };
}

fn parse_producer_canonical(allocator: std.mem.Allocator, value: std.json.Value, measured_payload: bool) !ProducerCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{
        "source_module",
        "source_import_name",
        "source_core_params",
        "source_core_results",
        "resource_drop_import",
        "stream_capacity",
        "terminal",
        "runtime_count_param",
        "runtime_max",
        "runtime_mode_param",
        "mode_admission",
        "mode_error_codes",
        "batch_count",
        "batch_lengths",
    })) return error.InvalidP3AsyncManifest;
    const source_module = try duplicate_required(allocator, object.get("source_module"));
    errdefer allocator.free(source_module);
    const source_import_name = try duplicate_required(allocator, object.get("source_import_name"));
    errdefer allocator.free(source_import_name);
    const source_core_params = try duplicate_params(allocator, array_value(object.get("source_core_params")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, source_core_params);
    const source_core_results = try duplicate_params(allocator, array_value(object.get("source_core_results")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, source_core_results);
    const resource_drop_import = try duplicate_required(allocator, object.get("resource_drop_import"));
    errdefer allocator.free(resource_drop_import);
    const stream_capacity = unsigned_value(object.get("stream_capacity")) orelse return error.InvalidP3AsyncManifest;
    if (stream_capacity > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    const terminal = try duplicate_required(allocator, object.get("terminal"));
    errdefer allocator.free(terminal);
    const runtime_count_param = if (object.get("runtime_count_param")) |raw| blk: {
        const value_text = string_value(raw) orelse return error.InvalidP3AsyncManifest;
        if (value_text.len == 0) return error.InvalidP3AsyncManifest;
        break :blk try allocator.dupe(u8, value_text);
    } else null;
    errdefer if (runtime_count_param) |value_text| allocator.free(value_text);
    const runtime_max = if (object.get("runtime_max")) |raw| blk: {
        const value_number = unsigned_value(raw) orelse return error.InvalidP3AsyncManifest;
        if (value_number > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        break :blk @as(?u32, @intCast(value_number));
    } else null;
    const runtime_mode_param = if (object.get("runtime_mode_param")) |raw| blk: {
        const value_text = string_value(raw) orelse return error.InvalidP3AsyncManifest;
        if (value_text.len == 0) return error.InvalidP3AsyncManifest;
        break :blk try allocator.dupe(u8, value_text);
    } else null;
    errdefer if (runtime_mode_param) |value_text| allocator.free(value_text);
    const mode_admission = try parse_producer_mode_admission(allocator, object.get("mode_admission"));
    errdefer free_producer_mode_admission(allocator, mode_admission);
    const mode_error_codes = try parse_producer_mode_error_codes(allocator, object.get("mode_error_codes"));
    errdefer if (mode_error_codes.len != 0) allocator.free(mode_error_codes);
    const batch_count = if (object.get("batch_count")) |raw| blk: {
        const value_number = unsigned_value(raw) orelse return error.InvalidP3AsyncManifest;
        if (value_number > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        break :blk @as(?u32, @intCast(value_number));
    } else null;
    const batch_lengths = if (object.get("batch_lengths")) |raw| blk: {
        break :blk try duplicate_u32_list(allocator, array_value(raw) orelse return error.InvalidP3AsyncManifest);
    } else null;
    errdefer if (batch_lengths) |values| allocator.free(values);
    if (source_module.len == 0 or source_import_name.len == 0 or (!measured_payload and resource_drop_import.len == 0) or terminal.len == 0) {
        return error.InvalidP3AsyncManifest;
    }
    if (mode_admission != null and runtime_mode_param == null) return error.InvalidP3AsyncManifest;
    for (source_core_params) |param| if (!is_core_scalar(param)) return error.InvalidP3AsyncManifest;
    for (source_core_results) |result| if (!is_core_scalar(result)) return error.InvalidP3AsyncManifest;
    return .{
        .source_module = source_module,
        .source_import_name = source_import_name,
        .source_core_params = source_core_params,
        .source_core_results = source_core_results,
        .resource_drop_import = resource_drop_import,
        .stream_capacity = @intCast(stream_capacity),
        .terminal = terminal,
        .runtime_count_param = runtime_count_param,
        .runtime_max = runtime_max,
        .runtime_mode_param = runtime_mode_param,
        .mode_admission = mode_admission,
        .mode_error_codes = mode_error_codes,
        .batch_count = batch_count,
        .batch_lengths = batch_lengths,
    };
}

fn parse_producer_mode_admission(allocator: std.mem.Allocator, value: ?std.json.Value) !?ProducerModeAdmission {
    const raw = value orelse return null;
    const object = object_value(raw) orelse return error.InvalidP3AsyncManifest;
    const kind = string_value(object.get("kind")) orelse return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, kind, "reject_values")) {
        if (!object_has_only_fields(object, &.{ "kind", "values" })) return error.InvalidP3AsyncManifest;
        const values = try duplicate_u32_list(allocator, array_value(object.get("values")) orelse return error.InvalidP3AsyncManifest);
        errdefer allocator.free(values);
        if (values.len == 0 or !unique_u32_values(values)) return error.InvalidP3AsyncManifest;
        return .{ .reject_values = values };
    }
    if (std.mem.eql(u8, kind, "max_value")) {
        if (!object_has_only_fields(object, &.{ "kind", "value" })) return error.InvalidP3AsyncManifest;
        const value_number = unsigned_value(object.get("value")) orelse return error.InvalidP3AsyncManifest;
        if (value_number > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        return .{ .max_value = @intCast(value_number) };
    }
    if (std.mem.eql(u8, kind, "allow_values")) {
        if (!object_has_only_fields(object, &.{ "kind", "values" })) return error.InvalidP3AsyncManifest;
        const values = try duplicate_u32_list(allocator, array_value(object.get("values")) orelse return error.InvalidP3AsyncManifest);
        errdefer allocator.free(values);
        if (values.len == 0 or !unique_u32_values(values)) return error.InvalidP3AsyncManifest;
        return .{ .allow_values = values };
    }
    return error.InvalidP3AsyncManifest;
}

fn unique_u32_values(values: []const u32) bool {
    for (values, 0..) |value, index| {
        for (values[0..index]) |previous| if (previous == value) return false;
    }
    return true;
}

fn free_producer_mode_admission(allocator: std.mem.Allocator, admission: ?ProducerModeAdmission) void {
    if (admission) |value| switch (value) {
        .reject_values => |values| allocator.free(values),
        .max_value => {},
        .allow_values => |values| allocator.free(values),
    };
}

fn parse_producer_mode_error_codes(
    allocator: std.mem.Allocator,
    value: ?std.json.Value,
) ![]const ProducerModeErrorCode {
    const raw_modes = if (value) |raw| array_value(raw) orelse return error.InvalidP3AsyncManifest else null;
    const modes = raw_modes orelse return &.{};
    if (modes.items.len > 32) return error.InvalidP3AsyncManifest;
    const parsed_modes = try allocator.alloc(ProducerModeErrorCode, modes.items.len);
    errdefer allocator.free(parsed_modes);
    for (modes.items, 0..) |raw_mode, index| {
        const object = object_value(raw_mode) orelse return error.InvalidP3AsyncManifest;
        if (!object_has_only_fields(object, &.{ "mode", "error" })) return error.InvalidP3AsyncManifest;
        const mode_value = unsigned_value(object.get("mode")) orelse return error.InvalidP3AsyncManifest;
        if (mode_value > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        const error_text = string_value(object.get("error")) orelse return error.InvalidP3AsyncManifest;
        const error_code: ProducerErrorCode = if (std.mem.eql(u8, error_text, "io"))
            .io
        else if (std.mem.eql(u8, error_text, "pipe"))
            .pipe
        else if (std.mem.eql(u8, error_text, "invalid-mode"))
            .invalid_mode
        else
            return error.InvalidP3AsyncManifest;
        for (parsed_modes[0..index]) |previous| {
            if (previous.mode == mode_value) return error.InvalidP3AsyncManifest;
        }
        parsed_modes[index] = .{ .mode = @intCast(mode_value), .error_code = error_code };
    }
    return parsed_modes;
}

fn parse_producer_cancellation(allocator: std.mem.Allocator, value: std.json.Value) !ProducerCancellation {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{ "before_write_modes", "after_write_modes", "result" })) {
        return error.InvalidP3AsyncManifest;
    }
    const before = if (object.get("before_write_modes")) |raw|
        try duplicate_u32_list(allocator, array_value(raw) orelse return error.InvalidP3AsyncManifest)
    else
        &.{};
    errdefer if (before.len != 0) allocator.free(before);
    const after = if (object.get("after_write_modes")) |raw|
        try duplicate_u32_list(allocator, array_value(raw) orelse return error.InvalidP3AsyncManifest)
    else
        &.{};
    errdefer if (after.len != 0) allocator.free(after);

    if (!valid_cancel_mode_sets(before, after)) return error.InvalidP3AsyncManifest;
    var cancellation = ProducerCancellation{ .before_write_modes = before, .after_write_modes = after };
    if (object.get("result")) |result| {
        cancellation.result = std.meta.stringToEnum(@TypeOf(cancellation.result), string_value(result) orelse
            return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    }
    return cancellation;
}

fn valid_cancel_mode_sets(before: []const u32, after: []const u32) bool {
    for (before, 0..) |mode, index| {
        for (before[0..index]) |previous| if (previous == mode) return false;
        for (after) |after_mode| if (after_mode == mode) return false;
    }
    for (after, 0..) |mode, index| {
        for (after[0..index]) |previous| if (previous == mode) return false;
    }
    return true;
}

fn valid_producer_marker(value: []const u8) bool {
    if (!std.mem.startsWith(u8, value, "[producer-") or std.mem.indexOfScalar(u8, value, ']') == null) return false;
    for (value) |character| if (character == '\n' or character == '\r') return false;
    return true;
}

fn parse_producer_entry_params(allocator: std.mem.Allocator, value: ?std.json.Value) ![]ProducerEntryParam {
    const raw_params = if (value) |raw|
        array_value(raw) orelse return error.InvalidP3AsyncManifest
    else
        return try allocator.alloc(ProducerEntryParam, 0);
    const params = try allocator.alloc(ProducerEntryParam, raw_params.items.len);
    var initialized: usize = 0;
    errdefer {
        free_producer_entry_params(allocator, params[0..initialized]);
        allocator.free(params);
    }

    for (raw_params.items) |raw_param| {
        const object = object_value(raw_param) orelse return error.InvalidP3AsyncManifest;
        const role_text = string_value(object.get("role")) orelse return error.InvalidP3AsyncManifest;
        const role = std.meta.stringToEnum(ProducerEntryRole, role_text) orelse return error.InvalidP3AsyncManifest;
        const name = try duplicate_required(allocator, object.get("name"));
        errdefer allocator.free(name);
        const core_type = try duplicate_required(allocator, object.get("core_type"));
        errdefer allocator.free(core_type);
        if (name.len == 0 or !is_core_scalar(core_type)) return error.InvalidP3AsyncManifest;
        for (params[0..initialized]) |previous| {
            if (previous.role == role or std.mem.eql(u8, previous.name, name)) return error.InvalidP3AsyncManifest;
        }
        params[initialized] = .{ .role = role, .name = name, .core_type = core_type };
        initialized += 1;
    }
    return params;
}

fn parse_parameterized_owned_record_pair_producer_canonical(
    allocator: std.mem.Allocator,
    value: std.json.Value,
) !ParameterizedOwnedRecordPairProducerCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{
        "source_module",
        "source_import_name",
        "source_core_params",
        "source_core_results",
        "resource_drop_import",
        "stream_capacity",
        "terminal",
        "runtime_mode_param",
        "mode_admission",
        "left_seed_param",
        "right_seed_param",
        "producer_core_params",
        "producer_core_results",
    })) return error.InvalidP3AsyncManifest;

    const source_module = try duplicate_required(allocator, object.get("source_module"));
    errdefer allocator.free(source_module);
    const source_import_name = try duplicate_required(allocator, object.get("source_import_name"));
    errdefer allocator.free(source_import_name);
    const source_core_params = try duplicate_params(
        allocator,
        array_value(object.get("source_core_params")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer free_string_list(allocator, source_core_params);
    const source_core_results = try duplicate_params(
        allocator,
        array_value(object.get("source_core_results")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer free_string_list(allocator, source_core_results);
    const resource_drop_import = try duplicate_required(allocator, object.get("resource_drop_import"));
    errdefer allocator.free(resource_drop_import);
    const raw_stream_capacity = unsigned_value(object.get("stream_capacity")) orelse return error.InvalidP3AsyncManifest;
    if (raw_stream_capacity > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    const terminal = try duplicate_required(allocator, object.get("terminal"));
    errdefer allocator.free(terminal);
    const runtime_mode_param = try duplicate_required(allocator, object.get("runtime_mode_param"));
    errdefer allocator.free(runtime_mode_param);
    const mode_admission = try parse_producer_mode_admission(allocator, object.get("mode_admission"));
    errdefer free_producer_mode_admission(allocator, mode_admission);
    const left_seed_param = try duplicate_required(allocator, object.get("left_seed_param"));
    errdefer allocator.free(left_seed_param);
    const right_seed_param = try duplicate_required(allocator, object.get("right_seed_param"));
    errdefer allocator.free(right_seed_param);
    const producer_core_params = try duplicate_params(
        allocator,
        array_value(object.get("producer_core_params")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer free_string_list(allocator, producer_core_params);
    const producer_core_results = try duplicate_params(
        allocator,
        array_value(object.get("producer_core_results")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer free_string_list(allocator, producer_core_results);

    if (source_module.len == 0 or source_import_name.len == 0 or resource_drop_import.len == 0 or
        terminal.len == 0 or runtime_mode_param.len == 0 or left_seed_param.len == 0 or right_seed_param.len == 0)
    {
        return error.InvalidP3AsyncManifest;
    }
    for (source_core_params) |param| if (!is_core_scalar(param)) return error.InvalidP3AsyncManifest;
    for (source_core_results) |result| if (!is_core_scalar(result)) return error.InvalidP3AsyncManifest;
    for (producer_core_params) |param| if (!is_core_scalar(param)) return error.InvalidP3AsyncManifest;
    for (producer_core_results) |result| if (!is_core_scalar(result)) return error.InvalidP3AsyncManifest;

    return .{
        .source_module = source_module,
        .source_import_name = source_import_name,
        .source_core_params = source_core_params,
        .source_core_results = source_core_results,
        .resource_drop_import = resource_drop_import,
        .stream_capacity = @intCast(raw_stream_capacity),
        .terminal = terminal,
        .runtime_mode_param = runtime_mode_param,
        .mode_admission = mode_admission,
        .left_seed_param = left_seed_param,
        .right_seed_param = right_seed_param,
        .producer_core_params = producer_core_params,
        .producer_core_results = producer_core_results,
    };
}

fn parse_future_owned_canonical(allocator: std.mem.Allocator, value: std.json.Value) !FutureOwnedCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const resource = try duplicate_required(allocator, object.get("resource"));
    errdefer allocator.free(resource);
    const payload_offset = unsigned_value(object.get("payload_offset")) orelse return error.InvalidP3AsyncManifest;
    const resource_offset = unsigned_value(object.get("resource_offset")) orelse return error.InvalidP3AsyncManifest;
    const presence_offset = unsigned_value(object.get("presence_offset")) orelse return error.InvalidP3AsyncManifest;
    if (payload_offset > std.math.maxInt(u32) or
        resource_offset > std.math.maxInt(u32) or
        presence_offset > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    const drop_import = try duplicate_required(allocator, object.get("drop_import"));
    errdefer allocator.free(drop_import);
    if (resource.len == 0 or drop_import.len == 0) return error.InvalidP3AsyncManifest;
    return .{
        .resource = resource,
        .payload_offset = @intCast(payload_offset),
        .resource_offset = @intCast(resource_offset),
        .presence_offset = @intCast(presence_offset),
        .drop_import = drop_import,
    };
}

fn parse_future_canonical(allocator: std.mem.Allocator, value: std.json.Value) !FutureCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const new = try parse_optional_stream_operation(allocator, object.get("new"));
    errdefer if (new) |operation| free_stream_operation(allocator, operation);
    const write = try parse_optional_stream_operation(allocator, object.get("write"));
    errdefer if (write) |operation| free_stream_operation(allocator, operation);
    const read = try parse_optional_stream_operation(allocator, object.get("read"));
    errdefer if (read) |operation| free_stream_operation(allocator, operation);
    const cancel_read = try parse_optional_stream_operation(allocator, object.get("cancel_read"));
    errdefer if (cancel_read) |operation| free_stream_operation(allocator, operation);
    const cancel_write = try parse_optional_stream_operation(allocator, object.get("cancel_write"));
    errdefer if (cancel_write) |operation| free_stream_operation(allocator, operation);
    const drop_readable = try parse_stream_operation(allocator, object.get("drop_readable"));
    errdefer free_stream_operation(allocator, drop_readable);
    const drop_writable = try parse_optional_stream_operation(allocator, object.get("drop_writable"));
    errdefer if (drop_writable) |operation| free_stream_operation(allocator, operation);
    return .{
        .new = new,
        .write = write,
        .read = read,
        .cancel_read = cancel_read,
        .cancel_write = cancel_write,
        .drop_readable = drop_readable,
        .drop_writable = drop_writable,
    };
}

fn parse_optional_stream_operation(allocator: std.mem.Allocator, value: ?std.json.Value) !?StreamOperation {
    if (value) |operation_value| return try parse_stream_operation(allocator, operation_value);
    return null;
}

fn parse_stream_canonical(allocator: std.mem.Allocator, value: std.json.Value) !StreamCanonical {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const element = try duplicate_required(allocator, object.get("element"));
    errdefer allocator.free(element);
    const new = try parse_stream_operation(allocator, object.get("new"));
    errdefer free_stream_operation(allocator, new);
    const cancel_read = try parse_stream_operation(allocator, object.get("cancel_read"));
    errdefer free_stream_operation(allocator, cancel_read);
    const cancel_write = try parse_stream_operation(allocator, object.get("cancel_write"));
    errdefer free_stream_operation(allocator, cancel_write);
    const drop_readable = try parse_stream_operation(allocator, object.get("drop_readable"));
    errdefer free_stream_operation(allocator, drop_readable);
    const drop_writable = try parse_stream_operation(allocator, object.get("drop_writable"));
    errdefer free_stream_operation(allocator, drop_writable);
    const read = try parse_stream_operation(allocator, object.get("read"));
    errdefer free_stream_operation(allocator, read);
    const write = try parse_stream_operation(allocator, object.get("write"));
    errdefer free_stream_operation(allocator, write);
    return .{
        .element = element,
        .new = new,
        .cancel_read = cancel_read,
        .cancel_write = cancel_write,
        .drop_readable = drop_readable,
        .drop_writable = drop_writable,
        .read = read,
        .write = write,
    };
}

fn parse_stream_operation(allocator: std.mem.Allocator, value: ?std.json.Value) !StreamOperation {
    const object = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const import_name = try duplicate_required(allocator, object.get("import_name"));
    errdefer allocator.free(import_name);
    if (import_name.len == 0) return error.InvalidP3AsyncManifest;
    const core_params = try duplicate_params(allocator, array_value(object.get("core_params")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, core_params);
    const core_results = try duplicate_params(allocator, array_value(object.get("core_results")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, core_results);
    return .{ .import_name = import_name, .core_params = core_params, .core_results = core_results };
}

fn parse_variant_stream_canonical(allocator: std.mem.Allocator, value: ?std.json.Value) !VariantStreamCanonical {
    const object = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const element = try duplicate_required(allocator, object.get("element"));
    errdefer allocator.free(element);
    const read = try parse_stream_operation(allocator, object.get("read"));
    errdefer free_stream_operation(allocator, read);
    const drop_readable = try parse_stream_operation(allocator, object.get("drop_readable"));
    errdefer free_stream_operation(allocator, drop_readable);
    return .{ .element = element, .read = read, .drop_readable = drop_readable };
}

fn parse_variant_future_canonical(allocator: std.mem.Allocator, value: ?std.json.Value) !VariantFutureCanonical {
    const object = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const read = try parse_stream_operation(allocator, object.get("read"));
    errdefer free_stream_operation(allocator, read);
    const drop_readable = try parse_stream_operation(allocator, object.get("drop_readable"));
    errdefer free_stream_operation(allocator, drop_readable);
    return .{ .read = read, .drop_readable = drop_readable };
}

fn parse_variant_event_layout(allocator: std.mem.Allocator, value: std.json.Value) !VariantEventLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const raw_tag_offset = unsigned_value(object.get("tag_offset")) orelse return error.InvalidP3AsyncManifest;
    const raw_payload_offset = unsigned_value(object.get("payload_offset")) orelse return error.InvalidP3AsyncManifest;
    const raw_byte_size = unsigned_value(object.get("byte_size")) orelse return error.InvalidP3AsyncManifest;
    const raw_alignment = unsigned_value(object.get("alignment")) orelse return error.InvalidP3AsyncManifest;
    if (raw_tag_offset > std.math.maxInt(u32) or raw_payload_offset > std.math.maxInt(u32) or
        raw_byte_size > std.math.maxInt(u32) or raw_alignment > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;

    const values = array_value(object.get("variants")) orelse return error.InvalidP3AsyncManifest;
    if (values.items.len == 0) return error.InvalidP3AsyncManifest;
    var variants = try std.ArrayList(VariantEventBranch).initCapacity(allocator, values.items.len);
    errdefer {
        for (variants.items) |variant| free_variant_event_branch(allocator, variant);
        variants.deinit(allocator);
    }
    for (values.items) |value_item| {
        const branch = object_value(value_item) orelse return error.InvalidP3AsyncManifest;
        const name = try duplicate_required(allocator, branch.get("name"));
        errdefer allocator.free(name);
        const raw_tag = unsigned_value(branch.get("tag")) orelse return error.InvalidP3AsyncManifest;
        if (raw_tag > std.math.maxInt(u32) or name.len == 0) return error.InvalidP3AsyncManifest;
        const payload_value = branch.get("payload") orelse return error.InvalidP3AsyncManifest;
        const payload = switch (payload_value) {
            .null => null,
            .string => |text| try allocator.dupe(u8, text),
            else => return error.InvalidP3AsyncManifest,
        };
        errdefer if (payload) |payload_text| allocator.free(payload_text);
        for (variants.items) |previous| {
            if (previous.tag == @as(u32, @intCast(raw_tag)) or std.mem.eql(u8, previous.name, name)) {
                return error.InvalidP3AsyncManifest;
            }
        }
        try variants.append(allocator, .{
            .name = name,
            .tag = @intCast(raw_tag),
            .payload = payload,
        });
        errdefer _ = variants.pop();
    }
    return .{
        .tag_offset = @intCast(raw_tag_offset),
        .payload_offset = @intCast(raw_payload_offset),
        .byte_size = @intCast(raw_byte_size),
        .alignment = @intCast(raw_alignment),
        .variants = try variants.toOwnedSlice(allocator),
    };
}

fn valid_stream_writer_descriptor(descriptor: Descriptor, stream: StreamCanonical) bool {
    if (descriptor.params.len != 1 or descriptor.resource != null) return false;
    if (!std.mem.eql(u8, descriptor.params[0], "stream<u8>") or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        !std.mem.eql(u8, stream.element, "u8")) return false;
    if (!std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" })) return false;
    return valid_stream_operation(stream.new, &.{}, &.{"i64"}) and
        valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) and
        valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) and
        valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) and
        valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) and
        valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) and
        valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"});
}

fn valid_http_resource_result_descriptor(descriptor: Descriptor) bool {
    if (descriptor.params.len != 1 or descriptor.resource == null or
        !std.mem.eql(u8, descriptor.params[0], "HttpRequest") or
        !std.mem.eql(u8, descriptor.resource.?, "request") or
        !std.mem.eql(u8, descriptor.result, "Result<HttpResponse,HttpError>") or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !http_completion_shape(descriptor.canonical.completion_params) or
        descriptor.canonical.result_payload != null) return false;
    return std.mem.eql(u8, descriptor.wit.interface, "client") and
        std.mem.eql(u8, descriptor.wit.operation, "send") and
        std.mem.eql(u8, descriptor.wit.parameter, "request");
}

fn valid_http_request_constructor_descriptor(descriptor: Descriptor) bool {
    const input = descriptor.canonical.future_input orelse return false;
    const output = descriptor.canonical.future orelse return false;
    return std.mem.eql(u8, descriptor.locator, "wasi:http/types@0.3.0-rc-2025-09-16") and
        std.mem.eql(u8, descriptor.member, "request.new") and
        std.mem.eql(u8, descriptor.effect, "http-request-constructor") and
        descriptor.params.len == 0 and
        descriptor.resource == null and
        std.mem.eql(u8, descriptor.result, "tuple<request,future<result<_,error-code>>>") and
        std.mem.eql(u8, descriptor.canonical.completion, "none") and
        equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i32", "i32", "i32", "i32", "i32" }) and
        descriptor.canonical.core_results.len == 0 and
        valid_stream_operation(input.new orelse return false, &.{}, &.{"i64"}) and
        valid_stream_operation(input.write orelse return false, &.{ "i32", "i32" }, &.{"i32"}) and
        valid_stream_operation(input.drop_readable, &.{"i32"}, &.{}) and
        valid_stream_operation(input.drop_writable orelse return false, &.{"i32"}, &.{}) and
        input.read == null and
        valid_stream_operation(output.drop_readable, &.{"i32"}, &.{}) and
        output.new == null and
        output.write == null and
        output.read == null;
}

fn http_completion_shape(values: []const []const u8) bool {
    const expected = [_][]const u8{ "i32", "i32", "i32", "i64", "i32", "i32", "i32", "i32" };
    return equal_core_types(values, &expected);
}

fn valid_stream_reader_descriptor(descriptor: Descriptor) ?StreamReaderShape {
    const stream = descriptor.canonical.stream orelse return null;
    const future = descriptor.canonical.future orelse return null;
    if (descriptor.params.len != 0 or descriptor.resource != null or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<u8>,future<result<_,error-code>>>") or
        !std.mem.eql(u8, stream.element, "u8") or
        !all_i32(descriptor.canonical.core_params, 1) or
        descriptor.canonical.core_results.len != 0 or descriptor.canonical.completion_params.len != 0)
    {
        return null;
    }
    if (!valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{})) return null;
    return .{
        .element = stream.element,
        .read = stream.read,
        .drop_readable = stream.drop_readable,
        .future_drop_readable = future.drop_readable,
    };
}

fn valid_filesystem_byte_stream_reader_descriptor(descriptor: Descriptor) ?FilesystemByteStreamReaderShape {
    const stream = descriptor.canonical.stream orelse return null;
    const future = descriptor.canonical.future orelse return null;
    const future_new = future.new orelse return null;
    const future_cancel_read = future.cancel_read orelse return null;
    const future_cancel_write = future.cancel_write orelse return null;
    const future_drop_writable = future.drop_writable orelse return null;
    const future_read = future.read orelse return null;
    const future_write = future.write orelse return null;

    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.read-via-stream") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, p3_filesystem_wit_manifest.directory_types_sha256) or
        descriptor.params.len != 2 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "u64") or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<u8>,future<result<_,error-code>>>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        descriptor.canonical.completion_params.len != 0 or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i64", "i32" }) or
        descriptor.canonical.core_results.len != 0 or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[method]descriptor.read-via-stream") or
        !std.mem.eql(u8, stream.element, "u8")) return null;

    if (!valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_new, &.{}, &.{"i64"}) or
        !valid_stream_operation(future_cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_read, &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_write, &.{ "i32", "i32" }, &.{"i32"})) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0][method]descriptor.read-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0][method]descriptor.read-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0][method]descriptor.read-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0][method]descriptor.read-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0][method]descriptor.read-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0][method]descriptor.read-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0][method]descriptor.read-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(future_new, "[future-new-1][method]descriptor.read-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(future_cancel_read, "[future-cancel-read-1][method]descriptor.read-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(future_cancel_write, "[future-cancel-write-1][method]descriptor.read-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(future.drop_readable, "[future-drop-readable-1][method]descriptor.read-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(future_drop_writable, "[future-drop-writable-1][method]descriptor.read-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(future_read, "[async-lower][future-read-1][method]descriptor.read-via-stream", &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(future_write, "[async-lower][future-write-1][method]descriptor.read-via-stream", &.{ "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .future = future,
    };
}

fn valid_filesystem_byte_stream_writer_descriptor(descriptor: Descriptor) ?FilesystemByteStreamWriterShape {
    const stream = descriptor.canonical.stream orelse return null;

    if (!std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.member, "descriptor.write-via-stream") or
        !std.mem.eql(u8, descriptor.effect, "filesystem-byte-stream-writer") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, p3_filesystem_wit_manifest.directory_types_sha256) or
        descriptor.params.len != 3 or
        !std.mem.eql(u8, descriptor.params[0], "descriptor") or
        !std.mem.eql(u8, descriptor.params[1], "stream<u8>") or
        !std.mem.eql(u8, descriptor.params[2], "filesize") or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i64", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "wasi:filesystem/types@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower][method]descriptor.write-via-stream") or
        !std.mem.eql(u8, descriptor.wit.package, "wasi:filesystem@0.3.0-rc-2025-09-16") or
        !std.mem.eql(u8, descriptor.wit.interface, "types") or
        !std.mem.eql(u8, descriptor.wit.operation, "descriptor.write-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "imports") or
        descriptor.wit.parameter.len != 0 or
        !std.mem.eql(u8, stream.element, "u8")) return null;

    if (!valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0][method]descriptor.write-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0][method]descriptor.write-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0][method]descriptor.write-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0][method]descriptor.write-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0][method]descriptor.write-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0][method]descriptor.write-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0][method]descriptor.write-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .receiver = descriptor.params[0],
        .offset = descriptor.params[2],
        .source_result = descriptor.result,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .resource_drop_import = "[resource-drop]descriptor",
    };
}

fn valid_record_stream_reader_descriptor(descriptor: Descriptor) ?RecordStreamReaderShape {
    const stream = descriptor.canonical.stream orelse return null;
    const future = descriptor.canonical.future orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const future_new = future.new orelse return null;
    const future_cancel_read = future.cancel_read orelse return null;
    const future_cancel_write = future.cancel_write orelse return null;
    const future_drop_writable = future.drop_writable orelse return null;
    const future_read = future.read orelse return null;
    const future_write = future.write orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-stream-reader") or
        descriptor.resource != null or
        !valid_record_stream_result(descriptor.result, stream.element) or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        descriptor.canonical.completion_params.len != 0 or
        !valid_record_stream_layout(record_layout, stream.element)) return null;

    const filesystem_descriptor =
        std.mem.eql(u8, descriptor.locator, "wasi:filesystem/types@0.3.0-rc-2025-09-16") and
        std.mem.eql(u8, descriptor.member, "descriptor.read-directory");
    if (filesystem_descriptor) {
        if (descriptor.wit_sha256 == null or
            !std.mem.eql(u8, descriptor.wit_sha256.?, p3_filesystem_wit_manifest.directory_types_sha256) or
            descriptor.params.len != 1 or
            !std.mem.eql(u8, descriptor.params[0], "descriptor") or
            !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
            !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
            !std.mem.eql(u8, stream.element, "directory-entry") or
            !valid_pinned_directory_entry_layout(record_layout)) return null;
    } else if (descriptor.params.len != 0 or
        !equal_core_types(descriptor.canonical.core_params, &.{"i32"}) or
        descriptor.canonical.core_results.len != 0)
    {
        return null;
    }

    if (!valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_new, &.{}, &.{"i64"}) or
        !valid_stream_operation(future_cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_read, &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_write, &.{ "i32", "i32" }, &.{"i32"})) return null;

    if (filesystem_descriptor and
        (!valid_named_stream_operation(stream.new, "[stream-new-0][method]descriptor.read-directory", &.{}, &.{"i64"}) or
            !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0][method]descriptor.read-directory", &.{"i32"}, &.{"i32"}) or
            !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0][method]descriptor.read-directory", &.{"i32"}, &.{"i32"}) or
            !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0][method]descriptor.read-directory", &.{"i32"}, &.{}) or
            !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0][method]descriptor.read-directory", &.{"i32"}, &.{}) or
            !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0][method]descriptor.read-directory", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
            !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0][method]descriptor.read-directory", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
            !valid_named_stream_operation(future_new, "[future-new-1][method]descriptor.read-directory", &.{}, &.{"i64"}) or
            !valid_named_stream_operation(future_cancel_read, "[future-cancel-read-1][method]descriptor.read-directory", &.{"i32"}, &.{"i32"}) or
            !valid_named_stream_operation(future_cancel_write, "[future-cancel-write-1][method]descriptor.read-directory", &.{"i32"}, &.{"i32"}) or
            !valid_named_stream_operation(future.drop_readable, "[future-drop-readable-1][method]descriptor.read-directory", &.{"i32"}, &.{}) or
            !valid_named_stream_operation(future_drop_writable, "[future-drop-writable-1][method]descriptor.read-directory", &.{"i32"}, &.{}) or
            !valid_named_stream_operation(future_read, "[async-lower][future-read-1][method]descriptor.read-directory", &.{ "i32", "i32" }, &.{"i32"}) or
            !valid_named_stream_operation(future_write, "[async-lower][future-write-1][method]descriptor.read-directory", &.{ "i32", "i32" }, &.{"i32"}))) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .future_index = 1,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .future = future,
        .record_layout = record_layout,
    };
}

fn valid_record_resource_list_stream_reader_descriptor(descriptor: Descriptor) ?RecordResourceListStreamShape {
    const stream = descriptor.canonical.stream orelse return null;
    const future = descriptor.canonical.future orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const list_layout = descriptor.canonical.list_resource_layout orelse return null;
    const future_new = future.new orelse return null;
    const future_cancel_read = future.cancel_read orelse return null;
    const future_cancel_write = future.cancel_write orelse return null;
    const future_drop_writable = future.drop_writable orelse return null;
    const future_read = future.read orelse return null;
    const future_write = future.write orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-reader") or
        !std.mem.eql(u8, descriptor.locator, "do:record-resource-list-stream-probe@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "read-via-stream") or
        descriptor.resource != null or
        descriptor.params.len != 0 or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<list<resource-entry>>,future<result<_,error-code>>>") or
        !std.mem.eql(u8, descriptor.wit.package, "do:record-resource-list-stream-probe@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "source") or
        !std.mem.eql(u8, descriptor.wit.operation, "read-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "record-resource-list-stream-probe") or
        descriptor.wit.parameter.len != 0 or
        !equal_core_types(descriptor.canonical.core_params, &.{"i32"}) or
        descriptor.canonical.core_results.len != 0 or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        descriptor.canonical.completion_params.len != 0 or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:record-resource-list-stream-probe/source@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "read-via-stream") or
        !valid_list_resource_layout(list_layout) or
        !valid_single_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "list<resource-entry>")) return null;

    if (!valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.write, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_new, &.{}, &.{"i64"}) or
        !valid_stream_operation(future_cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_read, &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_write, &.{ "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = record_layout.name,
        .stream_index = 0,
        .future_index = 1,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .future = future,
        .record_layout = record_layout,
        .list_layout = list_layout,
    };
}

fn valid_owned_record_stream_producer_descriptor(descriptor: Descriptor) ?OwnedRecordStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<resource-entry>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "6c1406962ee4c4e3eec5b3b4a866acfd1d8eb6ee159ce5b4077df113063d1ace") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_single_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "resource-entry") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .producer = producer,
    };
}

fn valid_mixed_owned_record_stream_producer_descriptor(descriptor: Descriptor) ?MixedOwnedRecordStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-mixed-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-mixed-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<mixed-entry>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "5fe1c2ed6a0c348bf6f0e96596afc419bbbd379345421f02fa36f05aa472d9ed") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-mixed-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-mixed-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-mixed-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_mixed_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "mixed-entry") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-mixed-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .producer = producer,
    };
}

fn valid_owned_record_pair_stream_producer_descriptor(descriptor: Descriptor) ?OwnedRecordPairStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-pair-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-pair-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<resource-pair>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "89345a5213936735d7f065cd54ed42b83d159b80305a1a900ae00df2e811704d") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-pair-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-pair-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-pair-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_pair_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "resource-pair") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-pair-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .producer = producer,
    };
}

fn valid_owned_record_triple_stream_producer_descriptor(descriptor: Descriptor) ?OwnedRecordTripleStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-triple-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or !std.mem.eql(u8, descriptor.params[0], "stream<resource-triple>") or
        descriptor.resource != null or !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or !std.mem.eql(u8, descriptor.wit_sha256.?, "73fd57dc8f34f13023b48f2b82e439b212eab52192886f0d07a37d86e63658b1") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-triple-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-triple-producer") or !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-triple-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or descriptor.canonical.result_area_payload != null or descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or descriptor.canonical.list_resource_layout != null or descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or descriptor.canonical.future_input != null or descriptor.canonical.future != null or
        descriptor.canonical.parameterized_owned_record_pair_producer != null or
        descriptor.canonical.variant_stream != null or descriptor.canonical.variant_future != null or descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or !valid_triple_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "resource-triple") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-triple-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or !std.mem.eql(u8, producer.terminal, "task-return") or producer.runtime_count_param != null or
        producer.runtime_max != null or producer.runtime_mode_param == null or !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or producer.batch_lengths != null) return null;
    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;
    return .{ .element = stream.element, .stream_index = 0, .method = .{ .import_name = descriptor.canonical.async_import_name, .core_params = descriptor.canonical.core_params, .core_results = descriptor.canonical.core_results }, .stream = stream, .record_layout = record_layout, .producer = producer };
}

fn valid_owned_record_nested_stream_producer_descriptor(descriptor: Descriptor) ?OwnedRecordNestedStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;
    if (!std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-nested-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.effect, "record-resource-nested-stream-producer") or
        descriptor.params.len != 1 or !std.mem.eql(u8, descriptor.params[0], "stream<outer>") or
        descriptor.resource != null or !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or !std.mem.eql(u8, descriptor.wit_sha256.?, "9662440709b01044544d4c4350f3e6f783a8f06aaa5c884a96a1e43a935a7543") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-nested-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-nested-producer") or !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-nested-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or descriptor.canonical.parameterized_owned_record_pair_producer != null or
        descriptor.canonical.variant_stream != null or descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or descriptor.canonical.ticket_drop_import != null or
        !valid_owned_nested_ticket_record_layout(record_layout) or !std.mem.eql(u8, stream.element, "outer") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-nested-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or producer.runtime_max != null or producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or producer.batch_count != null or producer.batch_lengths != null) return null;
    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;
    return .{ .element = stream.element, .stream_index = 0, .method = .{ .import_name = descriptor.canonical.async_import_name, .core_params = descriptor.canonical.core_params, .core_results = descriptor.canonical.core_results }, .stream = stream, .record_layout = record_layout, .producer = producer };
}

fn valid_parameterized_owned_record_pair_stream_producer_descriptor(descriptor: Descriptor) ?ParameterizedOwnedRecordPairStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.parameterized_owned_record_pair_producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-pair-parameterized-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-pair-parameterized-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<resource-pair>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "e7abd3cf7b7543325865a0b4be4b32ae50a2470ac5083169250719f89b7ce53a") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-pair-parameterized-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-pair-parameterized-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-pair-parameterized-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_pair_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "resource-pair") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-pair-parameterized-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        !std.mem.eql(u8, producer.runtime_mode_param, "u32") or
        !std.mem.eql(u8, producer.left_seed_param, "u32") or
        !std.mem.eql(u8, producer.right_seed_param, "u32") or
        !equal_core_types(producer.producer_core_params, &.{ "i32", "i32", "i32" }) or
        !equal_core_types(producer.producer_core_results, &.{"i32"})) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .producer = producer,
    };
}

fn valid_record_resource_list_stream_producer_descriptor(descriptor: Descriptor) ?RecordResourceListStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const list_layout = descriptor.canonical.list_resource_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-c-min-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<list<resource-entry>>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8decd27aeca4a1f1863544860caec230a1fc50259336a893de79413c6f9ec3f7") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-c-min-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "c-min-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-c-min-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.future != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        !valid_list_resource_layout(list_layout) or
        !valid_single_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "list<resource-entry>") or
        !valid_producer_canonical(producer) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket")) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = record_layout.name,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .list_layout = list_layout,
        .producer = producer,
    };
}

fn valid_record_resource_list_owned_record_stream_producer_descriptor(descriptor: Descriptor) ?ListOwnedRecordStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const record_list_layout = descriptor.canonical.record_list_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-owned-record-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<list-entry>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "8feb303ff5150142314a3b8b0aab59c4ca1b177b3f2981eaaa68bed38470ea88") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.parameterized_owned_record_pair_producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_list_owned_record_layout(record_layout) or
        !valid_record_list_layout(record_list_layout) or
        !std.mem.eql(u8, stream.element, "list-entry") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-list-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-entry") or
        !equal_core_types(producer.source_core_params, &.{ "i32", "i32" }) or
        !equal_core_types(producer.source_core_results, &.{}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .record_list_layout = record_list_layout,
        .producer = producer,
    };
}

pub fn recursive_producer_variant_wit(locator: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant@0.1.0"))
        return @embedFile("recursive_producer_variant.wit");
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0"))
        return @embedFile("recursive_producer_variant_list.wit");
    return null;
}

fn matches_fixed_recursive_variant_source_type(
    locator: []const u8,
    source_type: *const wit_abi_types.AbiType,
) bool {
    if (source_type.kind() != .variant) return false;
    const case_count = source_type.variant_case_count() orelse return false;

    const ticket = fixed_recursive_variant_case(source_type, 0, "ticket", 0) orelse return false;
    const ticket_type = ticket.payload orelse return false;
    if (ticket_type.kind() != .resource or ticket_type.resource_mode() != .own or
        !std.mem.eql(u8, ticket_type.resource_name() orelse return false, "ticket")) return false;

    const idle = fixed_recursive_variant_case(source_type, 1, "idle", 1) orelse return false;
    if (idle.payload != null) return false;

    if (std.mem.eql(u8, locator, "do:recursive-producer-variant@0.1.0")) {
        if (case_count != 3) return false;
        const value = fixed_recursive_variant_case(source_type, 2, "value", 2) orelse return false;
        const value_type = value.payload orelse return false;
        return value_type.scalar_kind() == .u32;
    }
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0")) {
        if (case_count != 4) return false;
        const values = fixed_recursive_variant_case(source_type, 2, "values", 2) orelse return false;
        const list_type = values.payload orelse return false;
        const element_type = list_type.list_element() orelse return false;
        if (list_type.kind() != .list or element_type.scalar_kind() != .u32) return false;

        const value = fixed_recursive_variant_case(source_type, 3, "value", 3) orelse return false;
        const value_type = value.payload orelse return false;
        return value_type.scalar_kind() == .u32;
    }
    return false;
}

fn fixed_recursive_variant_case(
    source_type: *const wit_abi_types.AbiType,
    index: usize,
    name: []const u8,
    tag: u32,
) ?wit_abi_types.VariantCaseRef {
    const case = source_type.variant_case_at(index) orelse return null;
    if (case.tag != tag or !std.mem.eql(u8, case.name, name)) return null;
    return case;
}

pub fn fixed_recursive_producer_variant_layout_matches(locator: []const u8, measured: marshal_types.MeasuredNode) bool {
    const facts = switch (measured.layout) {
        .variant => |value| value,
        else => return false,
    };
    if (std.mem.eql(u8, locator, "do:recursive-producer-variant-list@0.1.0")) {
        return facts.tag_offset == 0 and facts.payload_offset == 4 and
            facts.byte_size == 12 and facts.alignment == 4 and
            matches_fixed_recursive_variant_list_layout(measured, facts);
    }
    return facts.tag_offset == 0 and facts.payload_offset == 4 and
        facts.byte_size == 8 and facts.alignment == 4;
}

fn matches_fixed_recursive_variant_list_layout(
    measured: marshal_types.MeasuredNode,
    variant: wit_abi_layout.VariantMeasurement,
) bool {
    if (measured.slot_indirect != null or variant.indirect != null or
        measured.children.len != 3 or variant.cases.len != 4) return false;

    const ExpectedCase = struct {
        name: []const u8,
        tag: u32,
        payload: ?wit_abi_layout.PayloadMeasurement,
    };
    const expected_cases = [_]ExpectedCase{
        .{ .name = "ticket", .tag = 0, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
        .{ .name = "idle", .tag = 1, .payload = null },
        .{ .name = "values", .tag = 2, .payload = .{ .offset = 4, .byte_size = 8, .alignment = 4, .core_type = .i32 } },
        .{ .name = "value", .tag = 3, .payload = .{ .offset = 4, .byte_size = 4, .alignment = 4, .core_type = .i32 } },
    };
    for (variant.cases, expected_cases) |actual, expected| {
        if (!std.mem.eql(u8, actual.name, expected.name) or
            actual.tag != expected.tag or
            actual.payload_required != (expected.payload != null) or
            !std.meta.eql(actual.payload, expected.payload)) return false;
    }

    if (!matches_fixed_recursive_variant_scalar_node(measured.children[0]) or
        !matches_fixed_recursive_variant_scalar_node(measured.children[2])) return false;

    const list_node = measured.children[1];
    if (list_node.slot_indirect != null or list_node.children.len != 1) return false;
    const list = switch (list_node.layout) {
        .list => |facts| facts,
        else => return false,
    };
    if (list.pointer_offset != 0 or list.length_offset != 4 or
        list.element_byte_size != 4 or list.element_stride != 4 or list.element_alignment != 4 or
        list.ticket_offset != 0 or list.capacity != 3 or
        !std.mem.eql(u32, list.accepted_lengths, &.{ 0, 1, 3 }) or
        list.allocation != .cabi_realloc or list.free != .cabi_realloc) return false;

    return matches_fixed_recursive_variant_scalar_node(list_node.children[0]);
}

fn matches_fixed_recursive_variant_scalar_node(measured: marshal_types.MeasuredNode) bool {
    if (measured.slot_indirect != null or measured.children.len != 0) return false;
    const scalar = switch (measured.layout) {
        .scalar => |facts| facts,
        else => return false,
    };
    return scalar.offset == 0 and scalar.byte_size == 4 and
        scalar.alignment == 4 and scalar.core_type == .i32;
}

fn valid_recursive_record_stream_producer_descriptor(descriptor: Descriptor) ?RecursiveRecordStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const producer = descriptor.canonical.producer orelse return null;
    const payload = descriptor.canonical.recursive_payload orelse return null;
    if (descriptor.params.len != 1 or
        !std.mem.startsWith(u8, descriptor.params[0], "stream<") or
        !std.mem.endsWith(u8, descriptor.params[0], ">") or
        !std.mem.eql(u8, descriptor.params[0][7 .. descriptor.params[0].len - 1], stream.element) or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or descriptor.wit_sha256.?.len != 64 or
        !std.mem.eql(u8, descriptor.wit.package, descriptor.locator) or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, descriptor.member) or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or producer.runtime_max != null or
        !std.mem.eql(u8, producer.runtime_mode_param orelse return null, "u32") or
        producer.batch_count != null or producer.batch_lengths != null) return null;
    if (recursive_producer_variant_wit(descriptor.locator)) |wit_source| {
        var digest: [std.crypto.hash.sha2.Sha256.digest_length]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(wit_source, &digest, .{});
        const actual = std.fmt.bytesToHex(digest, .lower);
        if (!std.mem.eql(u8, &actual, descriptor.wit_sha256.?) or
            !matches_fixed_recursive_variant_source_type(descriptor.locator, &payload.source_type) or
            !fixed_recursive_producer_variant_layout_matches(descriptor.locator, payload.measured)) return null;
    }
    for (descriptor.wit_sha256.?) |digit| {
        if (!std.ascii.isHex(digit)) return null;
    }

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .producer = producer,
    };
}

fn valid_two_list_owned_record_stream_producer_descriptor(descriptor: Descriptor) ?TwoListOwnedRecordStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-two-list-owned-record-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-owned-record-two-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<two-list-entry>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "14ba67e070346a127e75c7dfd73c71d6082ad7d9385c7d803834319dabc6404a") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-owned-record-two-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "owned-record-two-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-owned-record-two-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.result_area_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.record_list_layout != null or
        descriptor.canonical.scalar_list_layout != null or
        descriptor.canonical.scalar_list_producer != null or
        descriptor.canonical.parameterized_owned_record_pair_producer != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future != null or
        descriptor.canonical.variant_stream != null or
        descriptor.canonical.variant_future != null or
        descriptor.canonical.event_layout != null or
        descriptor.canonical.ticket_drop_import != null or
        !valid_two_list_owned_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "two-list-entry") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-owned-record-two-list-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count != null or
        producer.batch_lengths != null) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .producer = producer,
    };
}

fn valid_scalar_list_stream_producer_descriptor(descriptor: Descriptor) ?ScalarListStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const list_layout = descriptor.canonical.scalar_list_layout orelse return null;
    const producer = descriptor.canonical.scalar_list_producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "scalar-list-stream-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-scalar-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<list<u32>>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "a24e467b1746f94432bb495c13fc0ce718a3833dc0ce7659228cfb6eaf69ff9f") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-scalar-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "scalar-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-scalar-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.record_layout != null or
        descriptor.canonical.list_resource_layout != null or
        descriptor.canonical.producer != null or
        descriptor.canonical.future != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.error_variants.len != 0 or
        !valid_scalar_list_layout(list_layout) or
        !std.mem.eql(u8, stream.element, "list<u32>") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.runtime_count_param, "u32") or
        producer.runtime_max != 3 or
        !std.mem.eql(u32, producer.control_modes, &.{ 10, 11, 12, 13, 14 }) or
        !std.mem.eql(u8, producer.terminal, "task-return")) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .list_layout = list_layout,
        .producer = producer,
    };
}

fn valid_record_resource_list_stream_dynamic_producer_descriptor(descriptor: Descriptor) ?RecordResourceListStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const list_layout = descriptor.canonical.list_resource_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-dynamic-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-c-min-dynamic-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<list<resource-entry>>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "95f6d2d616e80248a8710e10199fa3674aa80b76247f25c2e71d3d87ea4afe76") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-c-min-dynamic-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "dynamic-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-c-min-dynamic-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.future != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        !valid_list_resource_layout(list_layout) or
        !valid_single_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "list<resource-entry>") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-c-min-dynamic-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "result-area") or
        producer.runtime_count_param == null or
        !std.mem.eql(u8, producer.runtime_count_param.?, "u32") or
        producer.runtime_max == null or
        producer.runtime_max.? != 3) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = record_layout.name,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .list_layout = list_layout,
        .producer = producer,
    };
}

fn valid_record_resource_list_stream_batched_producer_descriptor(descriptor: Descriptor) ?RecordResourceListStreamProducerShape {
    const stream = descriptor.canonical.stream orelse return null;
    const record_layout = descriptor.canonical.record_layout orelse return null;
    const list_layout = descriptor.canonical.list_resource_layout orelse return null;
    const producer = descriptor.canonical.producer orelse return null;
    const batch_lengths = producer.batch_lengths orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "record-resource-list-stream-batched-producer") or
        !std.mem.eql(u8, descriptor.locator, "do:g6-2-batched-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "consume-via-stream") or
        descriptor.params.len != 1 or
        !std.mem.eql(u8, descriptor.params[0], "stream<list<resource-entry>>") or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "Result<nil,error-code>") or
        descriptor.wit_sha256 == null or
        !std.mem.eql(u8, descriptor.wit_sha256.?, "a0717b2ac8525c4b1f684a4222f66939312a19c959c66b0ace5ebca16f45299f") or
        !std.mem.eql(u8, descriptor.wit.package, "do:g6-2-batched-list-producer@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "sink") or
        !std.mem.eql(u8, descriptor.wit.operation, "consume-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "batched-list-producer") or
        !std.mem.eql(u8, descriptor.wit.parameter, "data") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32" }) or
        !equal_core_types(descriptor.canonical.core_results, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{ "i32", "i32" }) or
        !std.mem.eql(u8, descriptor.canonical.completion, "task-return") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:g6-2-batched-list-producer/sink@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "[async-lower]consume-via-stream") or
        descriptor.canonical.future != null or
        descriptor.canonical.future_input != null or
        descriptor.canonical.result_payload != null or
        descriptor.canonical.future_owned != null or
        descriptor.canonical.error_variants.len != 0 or
        !valid_list_resource_layout_with_max(list_layout, 2) or
        !valid_single_ticket_record_layout(record_layout) or
        !std.mem.eql(u8, stream.element, "list<resource-entry>") or
        !std.mem.eql(u8, producer.source_module, "do:g6-2-batched-list-producer/source@0.1.0") or
        !std.mem.eql(u8, producer.source_import_name, "make-ticket") or
        !equal_core_types(producer.source_core_params, &.{"i32"}) or
        !equal_core_types(producer.source_core_results, &.{"i32"}) or
        !std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") or
        producer.stream_capacity != 1 or
        !std.mem.eql(u8, producer.terminal, "task-return") or
        producer.runtime_count_param != null or
        producer.runtime_max != null or
        producer.runtime_mode_param == null or
        !std.mem.eql(u8, producer.runtime_mode_param.?, "u32") or
        producer.batch_count == null or
        producer.batch_count.? != 2 or
        batch_lengths.len != 2 or
        batch_lengths[0] != 2 or
        batch_lengths[1] != 1 or
        list_layout.max_items != 2) return null;

    if (!valid_named_stream_operation(stream.new, "[stream-new-0]consume-via-stream", &.{}, &.{"i64"}) or
        !valid_named_stream_operation(stream.cancel_read, "[stream-cancel-read-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.cancel_write, "[stream-cancel-write-0]consume-via-stream", &.{"i32"}, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.drop_writable, "[stream-drop-writable-0]consume-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.write, "[async-lower][stream-write-0]consume-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"})) return null;

    return .{
        .element = record_layout.name,
        .stream_index = 0,
        .method = .{
            .import_name = descriptor.canonical.async_import_name,
            .core_params = descriptor.canonical.core_params,
            .core_results = descriptor.canonical.core_results,
        },
        .stream = stream,
        .record_layout = record_layout,
        .list_layout = list_layout,
        .producer = producer,
    };
}

fn valid_producer_canonical(producer: ProducerCanonical) bool {
    return std.mem.eql(u8, producer.source_module, "do:g6-2-c-min-producer/source@0.1.0") and
        std.mem.eql(u8, producer.source_import_name, "make-ticket") and
        equal_core_types(producer.source_core_params, &.{"i32"}) and
        equal_core_types(producer.source_core_results, &.{"i32"}) and
        std.mem.eql(u8, producer.resource_drop_import, "[resource-drop]ticket") and
        producer.stream_capacity == 1 and
        std.mem.eql(u8, producer.terminal, "result-area");
}

fn valid_variant_resource_stream_reader_descriptor(descriptor: Descriptor) ?VariantResourceStreamShape {
    const stream = descriptor.canonical.variant_stream orelse return null;
    const future = descriptor.canonical.variant_future orelse return null;
    const event = descriptor.canonical.event_layout orelse return null;
    const ticket_drop_import = descriptor.canonical.ticket_drop_import orelse return null;

    if (!std.mem.eql(u8, descriptor.effect, "variant-resource-stream-reader") or
        !std.mem.eql(u8, descriptor.locator, "do:variant-resource-stream-canonical@0.1.0") or
        !std.mem.eql(u8, descriptor.member, "read-via-stream") or
        descriptor.params.len != 0 or
        descriptor.resource != null or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<event>,future<result<_,error-code>>>") or
        !std.mem.eql(u8, descriptor.wit.package, "do:variant-resource-stream-canonical@0.1.0") or
        !std.mem.eql(u8, descriptor.wit.interface, "source") or
        !std.mem.eql(u8, descriptor.wit.operation, "read-via-stream") or
        !std.mem.eql(u8, descriptor.wit.world, "variant-resource-stream-canonical") or
        descriptor.wit.parameter.len != 0 or
        !equal_core_types(descriptor.canonical.core_params, &.{"i32"}) or
        !equal_core_types(descriptor.canonical.core_results, &.{}) or
        !equal_core_types(descriptor.canonical.completion_params, &.{}) or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        !std.mem.eql(u8, descriptor.canonical.async_import_module, "do:variant-resource-stream-canonical/source@0.1.0") or
        !std.mem.eql(u8, descriptor.canonical.async_import_name, "read-via-stream") or
        !std.mem.eql(u8, stream.element, "event") or
        !valid_named_stream_operation(stream.read, "[async-lower][stream-read-0]read-via-stream", &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(stream.drop_readable, "[stream-drop-readable-0]read-via-stream", &.{"i32"}, &.{}) or
        !valid_named_stream_operation(future.read, "[async-lower][future-read-1]read-via-stream", &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_named_stream_operation(future.drop_readable, "[future-drop-readable-1]read-via-stream", &.{"i32"}, &.{}) or
        !std.mem.eql(u8, ticket_drop_import, "[resource-drop]ticket") or
        !valid_variant_event_layout(event)) return null;

    return .{
        .element = stream.element,
        .stream_index = 0,
        .future_index = 1,
        .stream_read = stream.read,
        .stream_drop_readable = stream.drop_readable,
        .future_read = future.read,
        .future_drop_readable = future.drop_readable,
        .ticket_drop_import = ticket_drop_import,
        .event = event,
    };
}

fn valid_variant_event_layout(layout: VariantEventLayout) bool {
    if (layout.tag_offset != 0 or layout.payload_offset != 4 or layout.byte_size != 8 or layout.alignment != 4 or
        layout.variants.len != 3) return false;

    const expected = [_]struct { name: []const u8, tag: u32, payload: ?[]const u8 }{
        .{ .name = "ticket", .tag = 0, .payload = "own<ticket>" },
        .{ .name = "idle", .tag = 1, .payload = null },
        .{ .name = "failed", .tag = 2, .payload = "error-code" },
    };
    for (expected, 0..) |want, index| {
        const actual = layout.variants[index];
        if (!std.mem.eql(u8, actual.name, want.name) or actual.tag != want.tag) return false;
        if (want.payload) |payload| {
            if (actual.payload == null or !std.mem.eql(u8, actual.payload.?, payload)) return false;
        } else if (actual.payload != null) return false;
    }
    for (layout.variants, 0..) |actual, index| {
        for (layout.variants[index + 1 ..]) |other| {
            if (actual.tag == other.tag or std.mem.eql(u8, actual.name, other.name)) return false;
        }
    }
    return true;
}

fn valid_list_resource_layout(layout: ListResourceLayout) bool {
    return valid_list_resource_layout_with_max(layout, 3);
}

fn valid_scalar_list_layout(layout: ScalarListLayout) bool {
    return layout.result_pointer_offset == 64 and
        layout.result_length_offset == 68 and
        layout.element_stride == 4 and
        layout.max_items == 3;
}

fn valid_list_resource_layout_with_max(layout: ListResourceLayout, max_items: u32) bool {
    return layout.result_pointer_offset == 64 and
        layout.result_length_offset == 68 and
        layout.element_stride == 4 and
        layout.ticket_offset == 0 and
        layout.max_items == max_items;
}

fn valid_record_list_layout(layout: RecordListLayout) bool {
    return layout.pointer_offset == 0 and
        layout.length_offset == 4 and
        layout.element_stride == 4 and
        layout.max_items == 3;
}

fn valid_list_owned_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "list-entry") or
        layout.byte_size != 12 or
        layout.alignment != 4 or
        layout.fields.len != 2 or
        layout.source_fields.len != 2 or
        !record_field_matches(layout.fields[0], "values", "i32", 0) or
        !record_field_matches(layout.fields[1], "ticket", "i32", 8)) return false;

    const values = layout.source_fields[0];
    const ticket = layout.source_fields[1];
    return std.mem.eql(u8, values.name, "values") and
        std.mem.eql(u8, values.source_type, "list<u32>") and
        values.storage.len == 1 and
        std.mem.eql(u8, values.storage[0], "values") and
        values.ownership == .none and
        values.resource == null and
        values.drop_import == null and
        values.nested_path == null and
        std.mem.eql(u8, ticket.name, "ticket") and
        std.mem.eql(u8, ticket.source_type, "ticket") and
        ticket.storage.len == 1 and
        std.mem.eql(u8, ticket.storage[0], "ticket") and
        ticket.ownership == .own and
        ticket.resource != null and
        std.mem.eql(u8, ticket.resource.?, "ticket") and
        ticket.drop_import != null and
        std.mem.eql(u8, ticket.drop_import.?, "[resource-drop]ticket") and
        ticket.nested_path == null;
}

fn valid_two_list_owned_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "two-list-entry") or
        layout.byte_size != 20 or
        layout.alignment != 4 or
        layout.fields.len != 3 or
        layout.source_fields.len != 3 or
        !record_field_matches(layout.fields[0], "first", "i32", 0) or
        !record_field_matches(layout.fields[1], "second", "i32", 8) or
        !record_field_matches(layout.fields[2], "ticket", "i32", 16)) return false;

    const first = layout.source_fields[0];
    const second = layout.source_fields[1];
    const ticket = layout.source_fields[2];
    return valid_two_list_source_field(first, "first") and
        valid_two_list_source_field(second, "second") and
        valid_owned_ticket_source_field(ticket, "ticket");
}

fn valid_two_list_source_field(field: RecordSourceField, name: []const u8) bool {
    return std.mem.eql(u8, field.name, name) and
        std.mem.eql(u8, field.source_type, "list<u32>") and
        field.storage.len == 1 and
        std.mem.eql(u8, field.storage[0], name) and
        field.ownership == .none and
        field.resource == null and
        field.drop_import == null and
        field.nested_path == null;
}

fn record_field_matches(field: RecordField, name: []const u8, core_type: []const u8, offset: u32) bool {
    return std.mem.eql(u8, field.name, name) and
        std.mem.eql(u8, field.core_type, core_type) and
        field.offset == offset;
}

fn valid_single_ticket_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "resource-entry") or
        layout.byte_size != 4 or
        layout.fields.len != 1 or
        layout.source_fields.len != 1) return false;
    const field = layout.fields[0];
    const source = layout.source_fields[0];
    return std.mem.eql(u8, field.name, "ticket") and
        std.mem.eql(u8, field.core_type, "i32") and
        field.offset == 0 and
        std.mem.eql(u8, source.name, "ticket") and
        std.mem.eql(u8, source.source_type, "ticket") and
        source.storage.len == 1 and
        std.mem.eql(u8, source.storage[0], "ticket") and
        source.ownership == .own and
        source.resource != null and
        std.mem.eql(u8, source.resource.?, "ticket") and
        source.drop_import != null and
        std.mem.eql(u8, source.drop_import.?, "[resource-drop]ticket") and
        source.nested_path == null;
}

fn valid_mixed_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "mixed-entry") or
        layout.byte_size != 8 or
        layout.alignment != 4 or
        layout.fields.len != 2 or
        layout.source_fields.len != 2) return false;

    const code = layout.fields[0];
    const ticket = layout.fields[1];
    const code_source = layout.source_fields[0];
    const ticket_source = layout.source_fields[1];
    return std.mem.eql(u8, code.name, "code") and
        std.mem.eql(u8, code.core_type, "i32") and
        code.offset == 0 and
        std.mem.eql(u8, ticket.name, "ticket") and
        std.mem.eql(u8, ticket.core_type, "i32") and
        ticket.offset == 4 and
        std.mem.eql(u8, code_source.name, "code") and
        std.mem.eql(u8, code_source.source_type, "u32") and
        code_source.storage.len == 1 and
        std.mem.eql(u8, code_source.storage[0], "code") and
        code_source.ownership == .none and
        code_source.resource == null and
        code_source.drop_import == null and
        code_source.nested_path == null and
        valid_owned_ticket_source_field(ticket_source, "ticket");
}

fn valid_pair_ticket_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "resource-pair") or
        layout.byte_size != 8 or
        layout.fields.len != 2 or
        layout.source_fields.len != 2) return false;

    const left = layout.fields[0];
    const right = layout.fields[1];
    const left_source = layout.source_fields[0];
    const right_source = layout.source_fields[1];
    return std.mem.eql(u8, left.name, "left") and
        std.mem.eql(u8, left.core_type, "i32") and
        left.offset == 0 and
        std.mem.eql(u8, right.name, "right") and
        std.mem.eql(u8, right.core_type, "i32") and
        right.offset == 4 and
        valid_owned_ticket_source_field(left_source, "left") and
        valid_owned_ticket_source_field(right_source, "right");
}

fn valid_triple_ticket_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "resource-triple") or layout.byte_size != 12 or layout.fields.len != 3 or layout.source_fields.len != 3) return false;
    const names = [_][]const u8{ "left", "middle", "right" };
    for (names, 0..) |name, index| {
        const field = layout.fields[index];
        if (!std.mem.eql(u8, field.name, name) or !std.mem.eql(u8, field.core_type, "i32") or field.offset != index * 4 or
            !valid_owned_ticket_source_field(layout.source_fields[index], name)) return false;
    }
    return true;
}

fn valid_owned_nested_ticket_record_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "outer") or layout.byte_size != 4 or
        layout.fields.len != 1 or layout.source_fields.len != 1) return false;
    const field = layout.fields[0];
    const outer = layout.source_fields[0];
    if (!std.mem.eql(u8, field.name, "ticket") or !std.mem.eql(u8, field.core_type, "i32") or field.offset != 0 or
        !std.mem.eql(u8, outer.name, "inner") or !std.mem.eql(u8, outer.source_type, "inner") or
        outer.storage.len != 0 or outer.ownership != .none or outer.resource != null or outer.drop_import != null or
        outer.nested_path == null) return false;
    const path = outer.nested_path.?;
    if (path.segments.len != 0) return false;
    const leaf = path.leaf;
    return std.mem.eql(u8, leaf.name, "ticket") and
        std.mem.eql(u8, leaf.source_type, "ticket") and
        std.mem.eql(u8, leaf.storage_name, "ticket") and
        std.mem.eql(u8, leaf.resource, "ticket") and
        std.mem.eql(u8, leaf.drop_import, "[resource-drop]ticket");
}

fn valid_owned_ticket_source_field(field: RecordSourceField, name: []const u8) bool {
    return std.mem.eql(u8, field.name, name) and
        std.mem.eql(u8, field.source_type, "ticket") and
        field.storage.len == 1 and
        std.mem.eql(u8, field.storage[0], name) and
        field.ownership == .own and
        field.resource != null and
        std.mem.eql(u8, field.resource.?, "ticket") and
        field.drop_import != null and
        std.mem.eql(u8, field.drop_import.?, "[resource-drop]ticket") and
        field.nested_path == null;
}

fn valid_record_stream_result(result: []const u8, element: []const u8) bool {
    const prefix = "tuple<stream<";
    const suffix = ">,future<result<_,error-code>>>";
    if (!std.mem.startsWith(u8, result, prefix) or !std.mem.endsWith(u8, result, suffix)) return false;
    const element_end = result.len - suffix.len;
    return element_end > prefix.len and std.mem.eql(u8, result[prefix.len..element_end], element);
}

fn valid_record_stream_layout(layout: RecordLayout, element: []const u8) bool {
    if (layout.fields.len == 0 or layout.source_fields.len == 0 or !std.mem.eql(u8, layout.name, element)) return false;
    var nested_count: usize = 0;
    for (layout.source_fields) |field| {
        if (field.nested_path != null) nested_count += 1;
    }
    if (nested_count != 0 and nested_count != layout.source_fields.len) return false;
    for (layout.source_fields) |field| {
        if (field.nested_path) |nested_path| {
            if (field.ownership != .none or field.resource != null or field.drop_import != null or field.storage.len != 0 or
                !valid_nested_resource_path(layout, nested_path)) return false;
            continue;
        }
        if (field.ownership == .none) {
            if (field.resource != null or field.drop_import != null) return false;
            continue;
        }
        if (field.ownership != .own or field.resource == null or field.drop_import == null) return false;
        if (field.storage.len != 1 or !std.mem.eql(u8, field.source_type, field.resource.?)) return false;
        if (!record_drop_import_matches(field.drop_import.?, field.resource.?)) return false;
        const storage = field.storage[0];
        const core = for (layout.fields) |layout_field| {
            if (std.mem.eql(u8, layout_field.name, storage)) break layout_field;
        } else return false;
        if (!std.mem.eql(u8, core.core_type, "i32") or core.offset % 4 != 0) return false;
    }
    return true;
}

fn valid_nested_resource_path(layout: RecordLayout, path: RecordNestedOwnedPath) bool {
    for (path.segments) |segment| {
        if (segment.name.len == 0 or segment.source_type.len == 0) return false;
    }
    const leaf = path.leaf;
    if (leaf.name.len == 0 or leaf.resource.len == 0 or leaf.drop_import.len == 0 or
        !std.mem.eql(u8, leaf.source_type, leaf.resource) or
        !record_drop_import_matches(leaf.drop_import, leaf.resource)) return false;
    const storage = layout.field_offset(leaf.storage_name) orelse return false;
    const core_type = for (layout.fields) |layout_field| {
        if (std.mem.eql(u8, layout_field.name, leaf.storage_name)) break layout_field.core_type;
    } else return false;
    return std.mem.eql(u8, core_type, "i32") and storage % 4 == 0;
}

fn valid_pinned_directory_entry_layout(layout: RecordLayout) bool {
    if (!std.mem.eql(u8, layout.name, "directory-entry") or
        layout.byte_size != 12 or
        layout.fields.len != 3 or
        layout.source_fields.len != 2) return false;
    const expected = [_]struct { name: []const u8, core_type: []const u8, offset: u32 }{
        .{ .name = "type", .core_type = "i32", .offset = 0 },
        .{ .name = "name-ptr", .core_type = "i32", .offset = 4 },
        .{ .name = "name-len", .core_type = "i32", .offset = 8 },
    };
    for (expected, 0..) |field, index| {
        const actual = layout.fields[index];
        if (!std.mem.eql(u8, actual.name, field.name) or
            !std.mem.eql(u8, actual.core_type, field.core_type) or
            actual.offset != field.offset) return false;
    }
    const source_type = layout.source_fields[0];
    const source_name = layout.source_fields[1];
    return std.mem.eql(u8, source_type.name, "type") and
        std.mem.eql(u8, source_type.source_type, "descriptor-type") and
        source_type.storage.len == 1 and
        std.mem.eql(u8, source_type.storage[0], "type") and
        std.mem.eql(u8, source_name.name, "name") and
        std.mem.eql(u8, source_name.source_type, "string") and
        source_name.storage.len == 2 and
        std.mem.eql(u8, source_name.storage[0], "name-ptr") and
        std.mem.eql(u8, source_name.storage[1], "name-len");
}

fn valid_http_stream_reader_descriptor(descriptor: Descriptor) ?HttpStreamReaderShape {
    const stream = descriptor.canonical.stream orelse return null;
    const future_input = descriptor.canonical.future_input orelse return null;
    const future = descriptor.canonical.future orelse return null;
    const future_new = future_input.new orelse return null;
    const future_input_write = future_input.write orelse return null;
    const future_input_cancel_read = future_input.cancel_read orelse return null;
    const future_input_cancel_write = future_input.cancel_write orelse return null;
    const future_input_drop_writable = future_input.drop_writable orelse return null;
    const future_cancel_read = future.cancel_read orelse return null;
    const future_cancel_write = future.cancel_write orelse return null;
    const future_drop_writable = future.drop_writable orelse return null;
    const future_read = future.read orelse return null;
    if (future.new != null) return null;
    if (descriptor.params.len != 1 or descriptor.resource == null or
        !std.mem.eql(u8, descriptor.params[0], "HttpResponse") or
        !std.mem.eql(u8, descriptor.resource.?, "response") or
        !std.mem.eql(u8, descriptor.result, "tuple<stream<u8>,future<result<option<trailers>,error-code>>>") or
        !std.mem.eql(u8, descriptor.canonical.completion, "result-area") or
        !equal_core_types(descriptor.canonical.core_params, &.{ "i32", "i32", "i32" }) or
        descriptor.canonical.core_results.len != 0 or descriptor.canonical.completion_params.len != 0 or
        !std.mem.eql(u8, stream.element, "u8")) return null;
    if (!valid_stream_operation(future_new, &.{}, &.{"i64"}) or
        !valid_stream_operation(future_input_write, &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_input_cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_input_cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_input.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_input_drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future_cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(future_read, &.{ "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(future_drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.new, &.{}, &.{"i64"}) or
        !valid_stream_operation(stream.cancel_read, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.cancel_write, &.{"i32"}, &.{"i32"}) or
        !valid_stream_operation(stream.drop_writable, &.{"i32"}, &.{}) or
        !valid_stream_operation(stream.read, &.{ "i32", "i32", "i32" }, &.{"i32"}) or
        !valid_stream_operation(stream.drop_readable, &.{"i32"}, &.{}) or
        !valid_stream_operation(future.drop_readable, &.{"i32"}, &.{})) return null;
    return .{
        .source_param = descriptor.params[0],
        .resource = descriptor.resource.?,
        .element = stream.element,
        .future_new = future_new,
        .future_write = future_input_write,
        .future_read = future_read,
        .read = stream.read,
        .drop_readable = stream.drop_readable,
        .future_drop_readable = future.drop_readable,
        .future_drop_writable = future_input_drop_writable,
    };
}

fn valid_stream_operation(operation: StreamOperation, params: []const []const u8, results: []const []const u8) bool {
    return operation.import_name.len != 0 and
        equal_core_types(operation.core_params, params) and
        equal_core_types(operation.core_results, results);
}

fn valid_named_stream_operation(
    operation: StreamOperation,
    import_name: []const u8,
    params: []const []const u8,
    results: []const []const u8,
) bool {
    return std.mem.eql(u8, operation.import_name, import_name) and
        valid_stream_operation(operation, params, results);
}

fn equal_core_types(actual: []const []const u8, expected: []const []const u8) bool {
    if (actual.len != expected.len) return false;
    for (actual, 0..) |value, index| {
        if (!std.mem.eql(u8, value, expected[index])) return false;
    }
    return true;
}

fn parse_result_payload(allocator: std.mem.Allocator, value: ?std.json.Value) !ResultPayload {
    const object = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const tag = try duplicate_required(allocator, object.get("tag"));
    errdefer allocator.free(tag);
    const ok = try duplicate_params(allocator, array_value(object.get("ok")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, ok);
    const err = try duplicate_params(allocator, array_value(object.get("err")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, err);
    if ((!std.mem.eql(u8, tag, "i32") and !std.mem.eql(u8, tag, "u8")) or
        !valid_scalar_arm(ok) or !valid_scalar_arm(err)) return error.InvalidP3AsyncManifest;
    return .{ .tag = tag, .ok = ok, .err = err };
}

fn parse_result_area_payload(allocator: std.mem.Allocator, value: ?std.json.Value) !ResultAreaPayload {
    const object = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const tag = try duplicate_required(allocator, object.get("tag"));
    errdefer allocator.free(tag);
    const ok = try duplicate_params(allocator, array_value(object.get("ok")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, ok);
    const err = try duplicate_params(allocator, array_value(object.get("err")) orelse return error.InvalidP3AsyncManifest);
    errdefer free_string_list(allocator, err);
    if (!is_result_area_scalar(tag) or !valid_result_area_arm(ok) or !valid_result_area_arm(err)) return error.InvalidP3AsyncManifest;
    return .{ .tag = tag, .ok = ok, .err = err };
}

fn parse_resource_result_layout(allocator: std.mem.Allocator, value: std.json.Value) !ResourceResultLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    if (!object_has_only_fields(object, &.{
        "result_tag_offset",
        "result_payload_offset",
        "result_byte_size",
        "result_alignment",
        "list_pointer_offset",
        "list_length_offset",
        "list_ticket_offset",
        "list_element_byte_size",
        "list_element_alignment",
        "list_element_stride",
        "list_capacity",
        "accepted_lengths",
        "list_allocation",
        "list_free",
        "error_resource",
        "error_drop_import",
    })) return error.InvalidP3AsyncManifest;

    const accepted_lengths = try duplicate_u32_list(
        allocator,
        array_value(object.get("accepted_lengths")) orelse return error.InvalidP3AsyncManifest,
    );
    errdefer allocator.free(accepted_lengths);
    if (accepted_lengths.len == 0) return error.InvalidP3AsyncManifest;

    const error_resource = try duplicate_required(allocator, object.get("error_resource"));
    errdefer allocator.free(error_resource);
    const error_drop_import = try duplicate_required(allocator, object.get("error_drop_import"));
    errdefer allocator.free(error_drop_import);

    return .{
        .result_tag_offset = try required_u32_value(object.get("result_tag_offset")),
        .result_payload_offset = try required_u32_value(object.get("result_payload_offset")),
        .result_byte_size = try required_u32_value(object.get("result_byte_size")),
        .result_alignment = try required_u32_value(object.get("result_alignment")),
        .list_pointer_offset = try required_u32_value(object.get("list_pointer_offset")),
        .list_length_offset = try required_u32_value(object.get("list_length_offset")),
        .list_ticket_offset = try required_u32_value(object.get("list_ticket_offset")),
        .list_element_byte_size = try required_u32_value(object.get("list_element_byte_size")),
        .list_element_alignment = try required_u32_value(object.get("list_element_alignment")),
        .list_element_stride = try required_u32_value(object.get("list_element_stride")),
        .list_capacity = try required_u32_value(object.get("list_capacity")),
        .accepted_lengths = accepted_lengths,
        .list_allocation = try parse_allocation_action(object.get("list_allocation")),
        .list_free = try parse_free_action(object.get("list_free")),
        .error_resource = error_resource,
        .error_drop_import = error_drop_import,
    };
}

fn parse_allocation_action(value: ?std.json.Value) !wit_abi_layout.AllocationAction {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    return std.meta.stringToEnum(wit_abi_layout.AllocationAction, text) orelse error.InvalidP3AsyncManifest;
}

fn parse_free_action(value: ?std.json.Value) !wit_abi_layout.FreeAction {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    return std.meta.stringToEnum(wit_abi_layout.FreeAction, text) orelse error.InvalidP3AsyncManifest;
}

fn required_u32_value(value: ?std.json.Value) !u32 {
    const number = unsigned_value(value) orelse return error.InvalidP3AsyncManifest;
    if (number > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
    return @intCast(number);
}

fn parse_error_variants(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    completion: []const u8,
    completion_params: []const []const u8,
) ![]const ErrorVariantPayload {
    if (!std.mem.eql(u8, completion, "task-return") or completion_params.len < 3 or
        !std.mem.eql(u8, completion_params[0], "i32") or
        !std.mem.eql(u8, completion_params[1], "i32")) return error.InvalidP3AsyncManifest;
    const values = array_value(value) orelse return error.InvalidP3AsyncManifest;
    if (values.items.len == 0) return error.InvalidP3AsyncManifest;

    var variants = try std.ArrayList(ErrorVariantPayload).initCapacity(allocator, values.items.len);
    errdefer {
        for (variants.items) |variant| free_error_variant(allocator, variant);
        variants.deinit(allocator);
    }

    var max_flat_words: usize = 0;
    for (values.items) |variant_value| {
        const object = object_value(variant_value) orelse return error.InvalidP3AsyncManifest;
        const variant = try duplicate_required(allocator, object.get("variant"));
        errdefer allocator.free(variant);
        const raw_discriminant = unsigned_value(object.get("discriminant")) orelse return error.InvalidP3AsyncManifest;
        const raw_byte_size = unsigned_value(object.get("byte_size")) orelse return error.InvalidP3AsyncManifest;
        if (variant.len == 0 or raw_discriminant > std.math.maxInt(u32) or
            raw_byte_size == 0 or raw_byte_size > std.math.maxInt(u32) or raw_byte_size % 4 != 0) return error.InvalidP3AsyncManifest;
        const discriminant: u32 = @intCast(raw_discriminant);
        const byte_size: u32 = @intCast(raw_byte_size);
        for (variants.items) |previous| {
            if (std.mem.eql(u8, previous.variant, variant) or previous.discriminant == discriminant) return error.InvalidP3AsyncManifest;
        }

        const field_values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
        if (field_values.items.len == 0) return error.InvalidP3AsyncManifest;
        var fields = std.ArrayList(ErrorVariantField).empty;
        errdefer {
            for (fields.items) |field| free_error_variant_field(allocator, field);
            fields.deinit(allocator);
        }
        var flat_words: usize = 0;
        for (field_values.items) |field_value| {
            const field_object = object_value(field_value) orelse return error.InvalidP3AsyncManifest;
            const name = try duplicate_required(allocator, field_object.get("name"));
            errdefer allocator.free(name);
            const kind = try parse_error_variant_field_kind(field_object.get("kind"));
            const core_words = try duplicate_params(allocator, array_value(field_object.get("core_words")) orelse return error.InvalidP3AsyncManifest);
            errdefer free_string_list(allocator, core_words);
            const raw_offset = unsigned_value(field_object.get("offset")) orelse return error.InvalidP3AsyncManifest;
            if (name.len == 0 or raw_offset > std.math.maxInt(u32) or raw_offset % 4 != 0 or
                !error_variant_core_words_match(kind, core_words)) return error.InvalidP3AsyncManifest;
            const offset: u32 = @intCast(raw_offset);
            const field_size = error_variant_field_byte_size(kind);
            const field_end = @as(u64, offset) + field_size;
            if (field_end > byte_size) return error.InvalidP3AsyncManifest;
            for (fields.items) |previous| {
                const previous_end = @as(u64, previous.offset) + error_variant_field_byte_size(previous.kind);
                if (std.mem.eql(u8, previous.name, name) or
                    (@as(u64, offset) < previous_end and @as(u64, previous.offset) < field_end)) return error.InvalidP3AsyncManifest;
            }
            flat_words += core_words.len;
            try fields.append(allocator, .{ .name = name, .kind = kind, .core_words = core_words, .offset = offset });
            errdefer _ = fields.pop();
        }
        if (flat_words > max_flat_words) max_flat_words = flat_words;
        try variants.append(allocator, .{
            .variant = variant,
            .discriminant = discriminant,
            .byte_size = byte_size,
            .fields = try fields.toOwnedSlice(allocator),
        });
        errdefer _ = variants.pop();
    }

    const payload_words = completion_params.len - 2;
    if (max_flat_words != payload_words and max_flat_words + 1 != payload_words) return error.InvalidP3AsyncManifest;
    for (completion_params[2 .. completion_params.len - 1]) |word| {
        if (!std.mem.eql(u8, word, "i32") and !std.mem.eql(u8, word, "i64")) return error.InvalidP3AsyncManifest;
    }
    if (!std.mem.eql(u8, completion_params[completion_params.len - 1], "i32")) return error.InvalidP3AsyncManifest;
    return try variants.toOwnedSlice(allocator);
}

fn parse_error_variant_field_kind(value: ?std.json.Value) !ErrorVariantFieldKind {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, text, "optional_string")) return .optional_string;
    if (std.mem.eql(u8, text, "optional_u8")) return .optional_u8;
    if (std.mem.eql(u8, text, "optional_u16")) return .optional_u16;
    if (std.mem.eql(u8, text, "optional_u32")) return .optional_u32;
    if (std.mem.eql(u8, text, "optional_u64")) return .optional_u64;
    if (std.mem.eql(u8, text, "field_size_payload")) return .field_size_payload;
    if (std.mem.eql(u8, text, "optional_field_size_payload")) return .optional_field_size_payload;
    return error.InvalidP3AsyncManifest;
}

fn error_variant_core_words_match(kind: ErrorVariantFieldKind, words: []const []const u8) bool {
    return switch (kind) {
        .optional_string => equal_core_types(words, &.{ "i32", "i64", "i32" }),
        .optional_u8, .optional_u16, .optional_u32 => equal_core_types(words, &.{ "i32", "i32" }) or equal_core_types(words, &.{ "i32", "i64" }),
        .optional_u64 => equal_core_types(words, &.{ "i32", "i64" }),
        .field_size_payload => equal_core_types(words, &.{ "i32", "i64", "i32", "i32", "i32" }),
        .optional_field_size_payload => equal_core_types(words, &.{ "i32", "i64", "i32", "i32", "i32", "i32" }),
    };
}

fn error_variant_field_byte_size(kind: ErrorVariantFieldKind) u64 {
    return switch (kind) {
        .optional_string => 12,
        .optional_u8, .optional_u16 => 4,
        .optional_u32 => 8,
        .optional_u64 => 16,
        .field_size_payload => 20,
        .optional_field_size_payload => 24,
    };
}

fn parse_record_layout(allocator: std.mem.Allocator, value: std.json.Value) !RecordLayout {
    const object = object_value(value) orelse return error.InvalidP3AsyncManifest;
    const name = try duplicate_required(allocator, object.get("name"));
    errdefer allocator.free(name);
    if (name.len == 0) return error.InvalidP3AsyncManifest;
    const raw_byte_size = unsigned_value(object.get("byte_size")) orelse return error.InvalidP3AsyncManifest;
    if (raw_byte_size == 0 or raw_byte_size > std.math.maxInt(u32) or raw_byte_size % 4 != 0) return error.InvalidP3AsyncManifest;
    const byte_size: u32 = @intCast(raw_byte_size);
    const alignment: u32 = if (object.get("alignment")) |raw_alignment| blk: {
        const alignment_value = unsigned_value(raw_alignment) orelse return error.InvalidP3AsyncManifest;
        if (alignment_value == 0 or alignment_value > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        break :blk @intCast(alignment_value);
    } else 4;
    const values = array_value(object.get("fields")) orelse return error.InvalidP3AsyncManifest;
    if (values.items.len == 0) return error.InvalidP3AsyncManifest;

    var fields = try std.ArrayList(RecordField).initCapacity(allocator, values.items.len);
    errdefer {
        for (fields.items) |field| {
            allocator.free(field.name);
            allocator.free(field.core_type);
        }
        fields.deinit(allocator);
    }

    for (values.items) |field_value| {
        const field_object = object_value(field_value) orelse return error.InvalidP3AsyncManifest;
        const field_name = try duplicate_required(allocator, field_object.get("name"));
        errdefer allocator.free(field_name);
        const core_type = try duplicate_required(allocator, field_object.get("core_type"));
        errdefer allocator.free(core_type);
        const raw_offset = unsigned_value(field_object.get("offset")) orelse return error.InvalidP3AsyncManifest;
        if (field_name.len == 0 or !is_core_scalar(core_type) or raw_offset > std.math.maxInt(u32) or raw_offset % 4 != 0) {
            return error.InvalidP3AsyncManifest;
        }
        const offset: u32 = @intCast(raw_offset);
        const offset_end = @as(u64, offset) + 4;
        if (offset_end > byte_size) return error.InvalidP3AsyncManifest;
        for (fields.items) |previous| {
            const previous_end = @as(u64, previous.offset) + 4;
            if (std.mem.eql(u8, previous.name, field_name) or
                (@as(u64, offset) < previous_end and @as(u64, previous.offset) < offset_end)) return error.InvalidP3AsyncManifest;
        }
        try fields.append(allocator, .{ .name = field_name, .core_type = core_type, .offset = offset });
        errdefer _ = fields.pop();
    }

    const source_values = array_value(object.get("source_fields")) orelse return error.InvalidP3AsyncManifest;
    if (source_values.items.len == 0) return error.InvalidP3AsyncManifest;
    var source_fields = try std.ArrayList(RecordSourceField).initCapacity(allocator, source_values.items.len);
    errdefer {
        for (source_fields.items) |field| {
            allocator.free(field.name);
            allocator.free(field.source_type);
            free_string_list(allocator, field.storage);
            if (field.resource) |resource| allocator.free(resource);
            if (field.drop_import) |drop_import| allocator.free(drop_import);
            if (field.nested_path) |path| free_nested_owned_path(allocator, path);
        }
        source_fields.deinit(allocator);
    }

    for (source_values.items) |source_value| {
        const source_object = object_value(source_value) orelse return error.InvalidP3AsyncManifest;
        const source_name = try duplicate_required(allocator, source_object.get("name"));
        errdefer allocator.free(source_name);
        const source_type = try duplicate_required(allocator, source_object.get("source_type"));
        errdefer allocator.free(source_type);
        const storage = try duplicate_params(allocator, array_value(source_object.get("storage")) orelse return error.InvalidP3AsyncManifest);
        errdefer free_string_list(allocator, storage);
        const ownership = try parse_record_ownership(source_object.get("ownership"));
        const resource = try duplicate_optional_text(allocator, source_object.get("resource"));
        errdefer if (resource) |resource_value| allocator.free(resource_value);
        const drop_import = try duplicate_optional_text(allocator, source_object.get("drop_import"));
        errdefer if (drop_import) |drop_value| allocator.free(drop_value);
        const nested_path = if (source_object.get("nested_fields")) |nested_value|
            try parse_nested_owned_path(allocator, nested_value, fields.items)
        else
            null;
        errdefer if (nested_path) |path| free_nested_owned_path(allocator, path);
        const is_nested = nested_path != null;
        const is_resource = ownership != .none or resource != null or drop_import != null;
        if (source_name.len == 0 or
            (is_nested and (is_resource or storage.len != 0)) or
            (is_resource and (ownership != .own or resource == null or drop_import == null or storage.len != 1 or
                !std.mem.eql(u8, source_type, resource.?) or !record_drop_import_matches(drop_import.?, resource.?))) or
            (!is_nested and !is_resource and (!is_record_source_type(source_type) or
                ((std.mem.eql(u8, source_type, "string") and storage.len != 2) or
                    (!std.mem.eql(u8, source_type, "string") and storage.len != 1))))) return error.InvalidP3AsyncManifest;
        for (source_fields.items) |previous| {
            if (std.mem.eql(u8, previous.name, source_name)) return error.InvalidP3AsyncManifest;
        }
        for (storage) |storage_name| {
            const storage_field = for (fields.items) |field| {
                if (std.mem.eql(u8, field.name, storage_name)) break field;
            } else return error.InvalidP3AsyncManifest;
            if (is_resource and !std.mem.eql(u8, storage_field.core_type, "i32")) return error.InvalidP3AsyncManifest;
            for (source_fields.items) |previous| {
                if (source_field_uses_storage(previous, storage_name)) return error.InvalidP3AsyncManifest;
            }
        }
        if (nested_path) |path| {
            const leaf_storage = path.leaf.storage_name;
            for (source_fields.items) |previous| {
                if (source_field_uses_storage(previous, leaf_storage)) return error.InvalidP3AsyncManifest;
            }
        }
        try source_fields.append(allocator, .{
            .name = source_name,
            .source_type = source_type,
            .storage = storage,
            .ownership = ownership,
            .resource = resource,
            .drop_import = drop_import,
            .nested_path = nested_path,
        });
        errdefer _ = source_fields.pop();
    }

    var nested_count: usize = 0;
    for (source_fields.items) |field| {
        if (field.nested_path != null) nested_count += 1;
    }
    if (nested_count != 0 and nested_count != source_fields.items.len) return error.InvalidP3AsyncManifest;

    return .{
        .name = name,
        .byte_size = byte_size,
        .alignment = alignment,
        .fields = try fields.toOwnedSlice(allocator),
        .source_fields = try source_fields.toOwnedSlice(allocator),
    };
}

fn parse_wit(allocator: std.mem.Allocator, value: ?std.json.Value) !Wit {
    const wit = object_value(value orelse return error.InvalidP3AsyncManifest) orelse return error.InvalidP3AsyncManifest;
    const package = try duplicate_required(allocator, wit.get("package"));
    errdefer allocator.free(package);
    const interface = try duplicate_required(allocator, wit.get("interface"));
    errdefer allocator.free(interface);
    const operation = try duplicate_required(allocator, wit.get("operation"));
    errdefer allocator.free(operation);
    const world = try duplicate_required(allocator, wit.get("world"));
    errdefer allocator.free(world);
    const parameter = try duplicate_required(allocator, wit.get("parameter"));
    errdefer allocator.free(parameter);
    if (package.len == 0 or interface.len == 0 or operation.len == 0 or world.len == 0) return error.InvalidP3AsyncManifest;
    return .{
        .package = package,
        .interface = interface,
        .operation = operation,
        .world = world,
        .parameter = parameter,
    };
}

fn duplicate_params(allocator: std.mem.Allocator, values: std.json.Array) ![]const []const u8 {
    var params = try std.ArrayList([]const u8).initCapacity(allocator, values.items.len);
    errdefer {
        for (params.items) |param| allocator.free(param);
        params.deinit(allocator);
    }
    for (values.items) |value| {
        const param = string_value(value) orelse return error.InvalidP3AsyncManifest;
        try params.append(allocator, try allocator.dupe(u8, param));
    }
    return params.toOwnedSlice(allocator);
}

fn duplicate_u32_list(allocator: std.mem.Allocator, values: std.json.Array) ![]const u32 {
    const result = try allocator.alloc(u32, values.items.len);
    errdefer allocator.free(result);
    for (values.items, 0..) |value, index| {
        const number = unsigned_value(value) orelse return error.InvalidP3AsyncManifest;
        if (number > std.math.maxInt(u32)) return error.InvalidP3AsyncManifest;
        result[index] = @intCast(number);
    }
    return result;
}

fn duplicate_required(allocator: std.mem.Allocator, value: ?std.json.Value) ![]const u8 {
    const text = string_value(value) orelse return error.InvalidP3AsyncManifest;
    return allocator.dupe(u8, text);
}

fn duplicate_optional_sha256(allocator: std.mem.Allocator, value: ?std.json.Value) !?[]const u8 {
    const raw = value orelse return null;
    const hash = string_value(raw) orelse return error.InvalidP3AsyncManifest;
    if (hash.len != 64) return error.InvalidP3AsyncManifest;
    for (hash) |ch| {
        if (!std.ascii.isHex(ch)) return error.InvalidP3AsyncManifest;
    }
    const owned: []const u8 = try allocator.dupe(u8, hash);
    return owned;
}

fn free_descriptors(allocator: std.mem.Allocator, descriptors: []Descriptor) void {
    for (descriptors) |descriptor| free_descriptor(allocator, descriptor);
    allocator.free(descriptors);
}

fn free_descriptor(allocator: std.mem.Allocator, descriptor: Descriptor) void {
    allocator.free(descriptor.locator);
    allocator.free(descriptor.member);
    allocator.free(descriptor.effect);
    for (descriptor.params) |param| allocator.free(param);
    allocator.free(descriptor.params);
    allocator.free(descriptor.result);
    if (descriptor.resource) |resource| allocator.free(resource);
    if (descriptor.wit_sha256) |hash| allocator.free(hash);
    free_canonical(allocator, descriptor.canonical);
    free_wit(allocator, descriptor.wit);
}

fn free_wit(allocator: std.mem.Allocator, wit: Wit) void {
    allocator.free(wit.package);
    allocator.free(wit.interface);
    allocator.free(wit.operation);
    allocator.free(wit.world);
    allocator.free(wit.parameter);
}

fn free_canonical(allocator: std.mem.Allocator, canonical: Canonical) void {
    free_string_list(allocator, canonical.core_params);
    free_string_list(allocator, canonical.core_results);
    free_string_list(allocator, canonical.completion_params);
    allocator.free(canonical.completion);
    if (canonical.result_payload) |payload| free_result_payload(allocator, payload);
    if (canonical.result_area_payload) |payload| free_result_area_payload(allocator, payload);
    if (canonical.resource_result_layout) |layout| free_resource_result_layout(allocator, layout);
    if (canonical.future_owned) |owned| free_future_owned_canonical(allocator, owned);
    free_error_variants(allocator, canonical.error_variants);
    if (canonical.record_layout) |layout| free_record_layout(allocator, layout);
    if (canonical.recursive_producer_measurement) |measurement| free_recursive_producer_measurement(allocator, measurement);
    if (canonical.recursive_payload) |payload| free_recursive_payload(allocator, payload);
    if (canonical.output_construction) |output| free_producer_output_node(allocator, output);
    if (canonical.producer) |producer| free_producer_canonical(allocator, producer);
    free_producer_entry_params(allocator, canonical.producer_entry_params);
    canonical.producer_cancellation.deinit(allocator);
    if (canonical.producer_markers.len != 0) free_string_list(allocator, canonical.producer_markers);
    if (canonical.parameterized_owned_record_pair_producer) |producer| free_parameterized_owned_record_pair_producer_canonical(allocator, producer);
    if (canonical.scalar_list_producer) |producer| free_scalar_list_producer_canonical(allocator, producer);
    allocator.free(canonical.async_import_module);
    allocator.free(canonical.async_import_name);
    if (canonical.stream) |stream| free_stream_canonical(allocator, stream);
    if (canonical.future_input) |future| free_future_canonical(allocator, future);
    if (canonical.future) |future| free_future_canonical(allocator, future);
    if (canonical.variant_stream) |stream| free_variant_stream_canonical(allocator, stream);
    if (canonical.variant_future) |future| free_variant_future_canonical(allocator, future);
    if (canonical.event_layout) |layout| free_variant_event_layout(allocator, layout);
    if (canonical.ticket_drop_import) |import_name| allocator.free(import_name);
}

fn free_producer_output_node(allocator: std.mem.Allocator, node: ProducerOutputNode) void {
    switch (node) {
        .source_call => |arguments| {
            allocator.free(arguments.result_type);
            for (arguments.arguments) |argument| free_producer_output_scalar(allocator, argument);
            allocator.free(arguments.arguments);
        },
        .scalar => |expression| free_producer_output_scalar(allocator, expression),
        .record => |fields| free_producer_output_fields_prefix(allocator, fields, fields.len),
        .tuple => |elements| free_producer_output_nodes_prefix(allocator, elements, elements.len),
        .stream_sequence => |sequence| free_producer_output_nodes_prefix(allocator, sequence.writes, sequence.writes.len),
        .variant => |variant| {
            allocator.free(variant.case_name);
            if (variant.payload) |payload| free_producer_output_node_ptr(allocator, payload);
        },
        .list => |list| {
            free_producer_output_length(allocator, list.length);
            free_producer_output_node_ptr(allocator, list.element);
        },
    }
}

fn free_producer_output_node_ptr(allocator: std.mem.Allocator, node: *const ProducerOutputNode) void {
    free_producer_output_node(allocator, node.*);
    allocator.destroy(@constCast(node));
}

fn free_producer_output_fields_prefix(
    allocator: std.mem.Allocator,
    fields: []const ProducerOutputField,
    initialized: usize,
) void {
    for (fields[0..initialized]) |field| {
        allocator.free(field.name);
        free_producer_output_node_ptr(allocator, field.value);
    }
    allocator.free(fields);
}

fn free_producer_output_nodes_prefix(
    allocator: std.mem.Allocator,
    nodes: []const *const ProducerOutputNode,
    initialized: usize,
) void {
    for (nodes[0..initialized]) |node| free_producer_output_node_ptr(allocator, node);
    allocator.free(nodes);
}

fn free_producer_output_scalar(allocator: std.mem.Allocator, expression: ProducerOutputScalar) void {
    switch (expression) {
        .literal => |literal| allocator.free(literal.core_type),
        .parameter => |name| allocator.free(name),
        .index => {},
        .add => |operation| {
            free_producer_output_scalar_ptr(allocator, operation.left);
            free_producer_output_scalar_ptr(allocator, operation.right);
        },
        .multiply => |operation| {
            free_producer_output_scalar_ptr(allocator, operation.left);
            free_producer_output_scalar_ptr(allocator, operation.right);
        },
        .conditional => |conditional| {
            allocator.free(conditional.parameter);
            free_producer_output_scalar_ptr(allocator, conditional.when_true);
            free_producer_output_scalar_ptr(allocator, conditional.when_false);
        },
    }
}

fn free_producer_output_scalar_ptr(allocator: std.mem.Allocator, expression: *const ProducerOutputScalar) void {
    free_producer_output_scalar(allocator, expression.*);
    allocator.destroy(@constCast(expression));
}

fn free_producer_output_length(allocator: std.mem.Allocator, length: ProducerOutputLength) void {
    switch (length) {
        .fixed, .batch_length => {},
        .parameter => |name| allocator.free(name),
        .expression => |expression| free_producer_output_scalar(allocator, expression),
    }
}

fn free_recursive_producer_measurement(allocator: std.mem.Allocator, measurement: RecursiveProducerMeasurement) void {
    allocator.free(measurement.map.accepted_lengths);
    allocator.free(measurement.tuple.fields);
    allocator.free(measurement.list.accepted_lengths);
}

fn free_recursive_payload(allocator: std.mem.Allocator, payload: RecursivePayloadCanonical) void {
    var source_type = payload.source_type;
    source_type.deinit();
    free_recursive_payload_node(allocator, payload.measured);
    for (payload.resource_actions) |action| {
        for (action.path) |segment| allocator.free(segment);
        allocator.free(action.path);
        allocator.free(action.resource);
        allocator.free(action.drop_import);
    }
    allocator.free(payload.resource_actions);
}

fn free_recursive_payload_node(allocator: std.mem.Allocator, node: marshal_types.MeasuredNode) void {
    for (node.children) |child| free_recursive_payload_node(allocator, child);
    if (node.children.len != 0) allocator.free(node.children);
    free_recursive_payload_layout(allocator, node.layout);
    free_recursive_indirect(allocator, node.slot_indirect);
}

fn free_recursive_payload_layout(allocator: std.mem.Allocator, layout: marshal_types.MeasuredLayout) void {
    switch (layout) {
        .scalar, .text => {},
        .list => |measurement| {
            allocator.free(measurement.accepted_lengths);
        },
        .byte_list => |measurement| {
            allocator.free(measurement.accepted_lengths);
        },
        .map => |measurement| {
            allocator.free(measurement.accepted_lengths);
            free_recursive_indirect(allocator, measurement.key.indirect);
            free_recursive_indirect(allocator, measurement.value.indirect);
        },
        .record => |measurement| {
            for (measurement.fields) |field| {
                allocator.free(field.name);
                free_recursive_indirect(allocator, field.indirect);
            }
            if (measurement.fields.len != 0) allocator.free(measurement.fields);
            free_recursive_indirect(allocator, measurement.indirect);
        },
        .tuple => |measurement| {
            for (measurement.fields) |field| free_recursive_indirect(allocator, field.indirect);
            if (measurement.fields.len != 0) allocator.free(measurement.fields);
            free_recursive_indirect(allocator, measurement.indirect);
        },
        .variant => |measurement| {
            for (measurement.cases) |case| allocator.free(case.name);
            if (measurement.cases.len != 0) allocator.free(measurement.cases);
            free_recursive_indirect(allocator, measurement.indirect);
        },
    }
}

fn free_recursive_indirect(allocator: std.mem.Allocator, indirect: ?wit_abi_layout.IndirectMeasurement) void {
    if (indirect) |measurement| allocator.free(measurement.core_words);
}

fn free_future_owned_canonical(allocator: std.mem.Allocator, owned: FutureOwnedCanonical) void {
    allocator.free(owned.resource);
    allocator.free(owned.drop_import);
}

fn free_producer_canonical(allocator: std.mem.Allocator, producer: ProducerCanonical) void {
    allocator.free(producer.source_module);
    allocator.free(producer.source_import_name);
    free_string_list(allocator, producer.source_core_params);
    free_string_list(allocator, producer.source_core_results);
    allocator.free(producer.resource_drop_import);
    allocator.free(producer.terminal);
    if (producer.runtime_count_param) |value| allocator.free(value);
    if (producer.runtime_mode_param) |value| allocator.free(value);
    free_producer_mode_admission(allocator, producer.mode_admission);
    if (producer.mode_error_codes.len != 0) allocator.free(producer.mode_error_codes);
    if (producer.batch_lengths) |values| allocator.free(values);
}

fn free_producer_entry_params(allocator: std.mem.Allocator, params: []const ProducerEntryParam) void {
    for (params) |param| {
        allocator.free(param.name);
        allocator.free(param.core_type);
    }
    allocator.free(params);
}

fn free_parameterized_owned_record_pair_producer_canonical(
    allocator: std.mem.Allocator,
    producer: ParameterizedOwnedRecordPairProducerCanonical,
) void {
    allocator.free(producer.source_module);
    allocator.free(producer.source_import_name);
    free_string_list(allocator, producer.source_core_params);
    free_string_list(allocator, producer.source_core_results);
    allocator.free(producer.resource_drop_import);
    allocator.free(producer.terminal);
    allocator.free(producer.runtime_mode_param);
    free_producer_mode_admission(allocator, producer.mode_admission);
    allocator.free(producer.left_seed_param);
    allocator.free(producer.right_seed_param);
    free_string_list(allocator, producer.producer_core_params);
    free_string_list(allocator, producer.producer_core_results);
}

fn free_scalar_list_producer_canonical(allocator: std.mem.Allocator, producer: ScalarListProducerCanonical) void {
    allocator.free(producer.runtime_count_param);
    if (producer.control_modes.len != 0) allocator.free(producer.control_modes);
    allocator.free(producer.terminal);
}

fn free_future_canonical(allocator: std.mem.Allocator, future: FutureCanonical) void {
    if (future.new) |operation| free_stream_operation(allocator, operation);
    if (future.write) |operation| free_stream_operation(allocator, operation);
    if (future.read) |operation| free_stream_operation(allocator, operation);
    if (future.cancel_read) |operation| free_stream_operation(allocator, operation);
    if (future.cancel_write) |operation| free_stream_operation(allocator, operation);
    free_stream_operation(allocator, future.drop_readable);
    if (future.drop_writable) |operation| free_stream_operation(allocator, operation);
}

fn free_stream_canonical(allocator: std.mem.Allocator, stream: StreamCanonical) void {
    allocator.free(stream.element);
    free_stream_operation(allocator, stream.new);
    free_stream_operation(allocator, stream.cancel_read);
    free_stream_operation(allocator, stream.cancel_write);
    free_stream_operation(allocator, stream.drop_readable);
    free_stream_operation(allocator, stream.drop_writable);
    free_stream_operation(allocator, stream.read);
    free_stream_operation(allocator, stream.write);
}

fn free_stream_operation(allocator: std.mem.Allocator, operation: StreamOperation) void {
    allocator.free(operation.import_name);
    free_string_list(allocator, operation.core_params);
    free_string_list(allocator, operation.core_results);
}

fn free_variant_stream_canonical(allocator: std.mem.Allocator, stream: VariantStreamCanonical) void {
    allocator.free(stream.element);
    free_stream_operation(allocator, stream.read);
    free_stream_operation(allocator, stream.drop_readable);
}

fn free_variant_future_canonical(allocator: std.mem.Allocator, future: VariantFutureCanonical) void {
    free_stream_operation(allocator, future.read);
    free_stream_operation(allocator, future.drop_readable);
}

fn free_variant_event_layout(allocator: std.mem.Allocator, layout: VariantEventLayout) void {
    for (layout.variants) |variant| free_variant_event_branch(allocator, variant);
    allocator.free(layout.variants);
}

fn free_variant_event_branch(allocator: std.mem.Allocator, branch: VariantEventBranch) void {
    allocator.free(branch.name);
    if (branch.payload) |payload| allocator.free(payload);
}

fn free_result_payload(allocator: std.mem.Allocator, payload: ResultPayload) void {
    allocator.free(payload.tag);
    free_string_list(allocator, payload.ok);
    free_string_list(allocator, payload.err);
}

fn free_result_area_payload(allocator: std.mem.Allocator, payload: ResultAreaPayload) void {
    allocator.free(payload.tag);
    free_string_list(allocator, payload.ok);
    free_string_list(allocator, payload.err);
}

fn free_resource_result_layout(allocator: std.mem.Allocator, layout: ResourceResultLayout) void {
    allocator.free(layout.accepted_lengths);
    allocator.free(layout.error_resource);
    allocator.free(layout.error_drop_import);
}

fn free_error_variants(allocator: std.mem.Allocator, variants: []const ErrorVariantPayload) void {
    for (variants) |variant| free_error_variant(allocator, variant);
    if (variants.len != 0) allocator.free(variants);
}

fn free_error_variant(allocator: std.mem.Allocator, variant: ErrorVariantPayload) void {
    allocator.free(variant.variant);
    for (variant.fields) |field| free_error_variant_field(allocator, field);
    if (variant.fields.len != 0) allocator.free(variant.fields);
}

fn free_error_variant_field(allocator: std.mem.Allocator, field: ErrorVariantField) void {
    allocator.free(field.name);
    free_string_list(allocator, field.core_words);
}

fn free_nested_owned_path(allocator: std.mem.Allocator, path: RecordNestedOwnedPath) void {
    for (path.segments) |segment| {
        allocator.free(segment.name);
        allocator.free(segment.source_type);
    }
    if (path.segments.len != 0) allocator.free(path.segments);
    allocator.free(path.leaf.name);
    allocator.free(path.leaf.source_type);
    allocator.free(path.leaf.storage_name);
    allocator.free(path.leaf.resource);
    allocator.free(path.leaf.drop_import);
}

fn free_record_layout(allocator: std.mem.Allocator, layout: RecordLayout) void {
    allocator.free(layout.name);
    for (layout.fields) |field| {
        allocator.free(field.name);
        allocator.free(field.core_type);
    }
    allocator.free(layout.fields);
    for (layout.source_fields) |field| {
        allocator.free(field.name);
        allocator.free(field.source_type);
        free_string_list(allocator, field.storage);
        if (field.resource) |resource| allocator.free(resource);
        if (field.drop_import) |drop_import| allocator.free(drop_import);
        if (field.nested_path) |path| free_nested_owned_path(allocator, path);
    }
    allocator.free(layout.source_fields);
}

fn parse_nested_owned_path(
    allocator: std.mem.Allocator,
    value: std.json.Value,
    layout_fields: []const RecordField,
) !RecordNestedOwnedPath {
    var segments = std.ArrayList(RecordNestedPathSegment).empty;
    errdefer {
        for (segments.items) |segment| {
            allocator.free(segment.name);
            allocator.free(segment.source_type);
        }
        segments.deinit(allocator);
    }

    var current = value;
    while (true) {
        const children = array_value(current) orelse return error.InvalidP3AsyncManifest;
        if (children.items.len != 1) return error.InvalidP3AsyncManifest;
        const child = object_value(children.items[0]) orelse return error.InvalidP3AsyncManifest;
        const name = try duplicate_required(allocator, child.get("name"));
        errdefer allocator.free(name);
        const source_type = try duplicate_required(allocator, child.get("source_type"));
        errdefer allocator.free(source_type);
        const storage = try duplicate_params(allocator, array_value(child.get("storage")) orelse return error.InvalidP3AsyncManifest);
        errdefer free_string_list(allocator, storage);
        const ownership = try parse_record_ownership(child.get("ownership"));
        const resource = try duplicate_optional_text(allocator, child.get("resource"));
        errdefer if (resource) |item| allocator.free(item);
        const drop_import = try duplicate_optional_text(allocator, child.get("drop_import"));
        errdefer if (drop_import) |item| allocator.free(item);

        if (child.get("nested_fields")) |nested_value| {
            const nested_children = array_value(nested_value) orelse return error.InvalidP3AsyncManifest;
            if (name.len == 0 or source_type.len == 0 or nested_children.items.len != 1 or ownership != .none or resource != null or drop_import != null or storage.len != 0) {
                return error.InvalidP3AsyncManifest;
            }
            try segments.append(allocator, .{ .name = name, .source_type = source_type });
            free_string_list(allocator, storage);
            current = nested_value;
            continue;
        }

        if (name.len == 0 or ownership != .own or resource == null or drop_import == null or storage.len != 1 or
            !std.mem.eql(u8, source_type, resource.?) or !record_drop_import_matches(drop_import.?, resource.?))
        {
            return error.InvalidP3AsyncManifest;
        }
        const storage_field = for (layout_fields) |field| {
            if (std.mem.eql(u8, field.name, storage[0])) break field;
        } else return error.InvalidP3AsyncManifest;
        if (!std.mem.eql(u8, storage_field.core_type, "i32") or storage_field.offset % 4 != 0) {
            return error.InvalidP3AsyncManifest;
        }

        const storage_name = try allocator.dupe(u8, storage[0]);
        errdefer allocator.free(storage_name);
        const owned_segments = try segments.toOwnedSlice(allocator);
        free_string_list(allocator, storage);
        const leaf = RecordNestedOwnedLeaf{
            .name = name,
            .source_type = source_type,
            .storage_name = storage_name,
            .resource = resource.?,
            .drop_import = drop_import.?,
        };
        return .{ .segments = owned_segments, .leaf = leaf };
    }
}

fn source_field_uses_storage(field: RecordSourceField, storage_name: []const u8) bool {
    for (field.storage) |storage| {
        if (std.mem.eql(u8, storage, storage_name)) return true;
    }
    if (field.nested_path) |path| return std.mem.eql(u8, path.leaf.storage_name, storage_name);
    return false;
}

fn free_string_list(allocator: std.mem.Allocator, items: []const []const u8) void {
    for (items) |item| allocator.free(item);
    allocator.free(items);
}

fn is_core_scalar(value: []const u8) bool {
    return std.mem.eql(u8, value, "i32") or
        std.mem.eql(u8, value, "i64") or
        std.mem.eql(u8, value, "f32") or
        std.mem.eql(u8, value, "f64");
}

fn is_record_source_type(value: []const u8) bool {
    return std.mem.eql(u8, value, "string") or
        std.mem.eql(u8, value, "list<u32>") or
        std.mem.eql(u8, value, "details") or
        std.mem.eql(u8, value, "descriptor-type") or
        std.mem.eql(u8, value, "bool") or
        std.mem.eql(u8, value, "u8") or
        std.mem.eql(u8, value, "u16") or
        std.mem.eql(u8, value, "u32") or
        std.mem.eql(u8, value, "u64") or
        std.mem.eql(u8, value, "i8") or
        std.mem.eql(u8, value, "i16") or
        std.mem.eql(u8, value, "i32") or
        std.mem.eql(u8, value, "i64") or
        std.mem.eql(u8, value, "f32") or
        std.mem.eql(u8, value, "f64");
}

fn parse_record_ownership(value: ?std.json.Value) !RecordOwnership {
    const actual = value orelse return .none;
    const text = string_value(actual) orelse return error.InvalidP3AsyncManifest;
    if (std.mem.eql(u8, text, "none")) return .none;
    if (std.mem.eql(u8, text, "own")) return .own;
    if (std.mem.eql(u8, text, "borrow")) return .borrow;
    return error.InvalidP3AsyncManifest;
}

fn duplicate_optional_text(allocator: std.mem.Allocator, value: ?std.json.Value) !?[]const u8 {
    const actual = value orelse return null;
    const text = string_value(actual) orelse return error.InvalidP3AsyncManifest;
    return try allocator.dupe(u8, text);
}

fn record_drop_import_matches(drop_import: []const u8, resource: []const u8) bool {
    const prefix = "[resource-drop]";
    return drop_import.len == prefix.len + resource.len and
        std.mem.startsWith(u8, drop_import, prefix) and
        std.mem.eql(u8, drop_import[prefix.len..], resource);
}

fn is_result_type(value: []const u8) bool {
    return std.mem.startsWith(u8, value, "Result<") and std.mem.endsWith(u8, value, ">");
}

fn is_scalar_result_type(value: []const u8) bool {
    return scalar_result_source_types(value) != null;
}

pub fn scalar_result_source_types(value: []const u8) ?ScalarResultSource {
    if (!is_result_type(value)) return null;
    const inner = value["Result<".len .. value.len - 1];
    const comma = std.mem.indexOfScalar(u8, inner, ',') orelse return null;
    if (std.mem.indexOfScalar(u8, inner[comma + 1 ..], ',') != null) return null;
    const ok = trim_ascii(inner[0..comma]);
    const err = trim_ascii(inner[comma + 1 ..]);
    if (!is_source_scalar_or_nil(ok) or !is_source_scalar_or_nil(err)) return null;
    return .{ .ok = ok, .err = err };
}

fn is_source_scalar_or_nil(value: []const u8) bool {
    return std.mem.eql(u8, value, "nil") or
        std.mem.eql(u8, value, "bool") or
        std.mem.eql(u8, value, "u8") or
        std.mem.eql(u8, value, "u16") or
        std.mem.eql(u8, value, "u32") or
        std.mem.eql(u8, value, "u64") or
        std.mem.eql(u8, value, "i8") or
        std.mem.eql(u8, value, "i16") or
        std.mem.eql(u8, value, "i32") or
        std.mem.eql(u8, value, "i64") or
        std.mem.eql(u8, value, "f32") or
        std.mem.eql(u8, value, "f64");
}

fn trim_ascii(value: []const u8) []const u8 {
    var start: usize = 0;
    var end = value.len;
    while (start < end and std.ascii.isWhitespace(value[start])) : (start += 1) {}
    while (end > start and std.ascii.isWhitespace(value[end - 1])) : (end -= 1) {}
    return value[start..end];
}

fn valid_scalar_arm(values: []const []const u8) bool {
    if (values.len > 1) return false;
    for (values) |value| {
        if (!is_core_scalar(value)) return false;
    }
    return true;
}

fn valid_result_area_arm(values: []const []const u8) bool {
    if (values.len > 1) return false;
    for (values) |value| {
        if (!is_result_area_scalar(value)) return false;
    }
    return true;
}

fn is_result_area_scalar(value: []const u8) bool {
    return is_core_scalar(value) or
        std.mem.eql(u8, value, "u8") or
        std.mem.eql(u8, value, "u16") or
        std.mem.eql(u8, value, "u32") or
        std.mem.eql(u8, value, "u64") or
        std.mem.eql(u8, value, "i8") or
        std.mem.eql(u8, value, "i16") or
        std.mem.eql(u8, value, "i32") or
        std.mem.eql(u8, value, "i64") or
        std.mem.eql(u8, value, "f32") or
        std.mem.eql(u8, value, "f64");
}

fn scalar_result_layout_matches(descriptor: Descriptor) bool {
    const source = scalar_result_source_types(descriptor.result) orelse return false;
    const payload = descriptor.canonical.result_payload orelse return false;
    if (descriptor.params.len != 1 or descriptor.resource != null or
        source_scalar_core_type(descriptor.params[0]) == null or
        descriptor.canonical.core_params.len != 2 or
        !std.mem.eql(u8, descriptor.canonical.core_params[0], source_scalar_core_type(descriptor.params[0]).?) or
        !std.mem.eql(u8, descriptor.canonical.core_params[1], "i32") or
        descriptor.canonical.core_results.len != 1 or
        !std.mem.eql(u8, descriptor.canonical.core_results[0], "i32") or
        !valid_scalar_arm(payload.ok) or
        !valid_scalar_arm(payload.err) or
        !result_arm_matches(source.ok, payload.ok) or
        !result_arm_matches(source.err, payload.err) or
        !scalar_result_completion_shape(descriptor)) return false;

    if (payload.ok.len == 1 and payload.err.len == 1 and
        !std.mem.eql(u8, payload.ok[0], payload.err[0])) return false;
    return true;
}

fn result_arm_matches(source: []const u8, canonical: []const []const u8) bool {
    const core = source_scalar_core_type(source) orelse return canonical.len == 0;
    return canonical.len == 1 and std.mem.eql(u8, canonical[0], core);
}

fn all_core_scalars(values: []const []const u8) bool {
    for (values) |value| {
        if (!is_core_scalar(value)) return false;
    }
    return true;
}

fn scalar_result_completion_shape(descriptor: Descriptor) bool {
    const payload = descriptor.canonical.result_payload orelse return false;
    if (payload.tag.len == 0 or !std.mem.eql(u8, payload.tag, "i32")) return false;
    const payload_words = if (payload.ok.len > payload.err.len) payload.ok.len else payload.err.len;
    if (descriptor.canonical.completion_params.len != 1 + payload_words or
        descriptor.canonical.completion_params.len == 0 or
        !std.mem.eql(u8, descriptor.canonical.completion_params[0], "i32")) return false;
    if (payload_words == 1) {
        const word = if (payload.ok.len == 1) payload.ok[0] else payload.err[0];
        return std.mem.eql(u8, descriptor.canonical.completion_params[1], word);
    }
    return true;
}

pub fn source_scalar_core_type(value: []const u8) ?[]const u8 {
    if (std.mem.eql(u8, value, "bool") or
        std.mem.eql(u8, value, "u8") or
        std.mem.eql(u8, value, "u16") or
        std.mem.eql(u8, value, "u32") or
        std.mem.eql(u8, value, "i8") or
        std.mem.eql(u8, value, "i16") or
        std.mem.eql(u8, value, "i32")) return "i32";
    if (std.mem.eql(u8, value, "u64") or std.mem.eql(u8, value, "i64")) return "i64";
    if (std.mem.eql(u8, value, "f32")) return "f32";
    if (std.mem.eql(u8, value, "f64")) return "f64";
    return null;
}

fn all_i32(values: []const []const u8, expected_len: usize) bool {
    if (values.len != expected_len) return false;
    for (values) |value| {
        if (!std.mem.eql(u8, value, "i32")) return false;
    }
    return true;
}

fn contains_descriptor(descriptors: []const Descriptor, locator: []const u8, member: []const u8) bool {
    for (descriptors) |descriptor| {
        if (std.mem.eql(u8, descriptor.locator, locator) and std.mem.eql(u8, descriptor.member, member)) return true;
    }
    return false;
}

fn object_value(value: std.json.Value) ?std.json.ObjectMap {
    return switch (value) {
        .object => |object| object,
        else => null,
    };
}

fn object_has_only_fields(object: std.json.ObjectMap, allowed: []const []const u8) bool {
    var iterator = object.iterator();
    while (iterator.next()) |entry| {
        var known = false;
        for (allowed) |name| {
            if (std.mem.eql(u8, entry.key_ptr.*, name)) {
                known = true;
                break;
            }
        }
        if (!known) return false;
    }
    return true;
}

fn array_value(value: ?std.json.Value) ?std.json.Array {
    const actual = value orelse return null;
    return switch (actual) {
        .array => |array| array,
        else => null,
    };
}

fn string_value(value: ?std.json.Value) ?[]const u8 {
    const actual = value orelse return null;
    return switch (actual) {
        .string => |text| text,
        else => null,
    };
}

fn unsigned_value(value: ?std.json.Value) ?u64 {
    const actual = value orelse return null;
    return switch (actual) {
        .integer => |number| if (number >= 0) @intCast(number) else null,
        else => null,
    };
}

fn parse_resource(value: ?std.json.Value) !?[]const u8 {
    const actual = value orelse return error.InvalidP3AsyncManifest;
    return switch (actual) {
        .null => null,
        .string => |text| text,
        else => error.InvalidP3AsyncManifest,
    };
}

test "registry resolves a pinned async descriptor" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;

    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:clocks@0.3.0", "monotonic-clock.wait-for").?;
    try std.testing.expectEqualStrings("i64", descriptor.canonical.core_params[0]);
    try std.testing.expectEqual(@as(usize, 0), descriptor.canonical.core_results.len);
    try std.testing.expectEqualStrings("task-return", descriptor.canonical.completion);
}

test "checked-in registry admits the private async host scalar argument descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:async-call-arg-probe/host@0.1.0", "work") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("async-host-scalar-argument", descriptor.effect);
    try std.testing.expectEqualStrings("u32", descriptor.params[0]);
    try std.testing.expectEqualStrings("nil", descriptor.result);
    try std.testing.expectEqualStrings("do:async-call-arg-probe@0.1.0", descriptor.wit.package);
    try std.testing.expectEqualStrings("probe", descriptor.wit.world);
    try std.testing.expectEqualStrings("host", descriptor.wit.interface);
    try std.testing.expectEqualStrings("work", descriptor.wit.operation);
    try std.testing.expectEqualStrings("value", descriptor.wit.parameter);
    try std.testing.expectEqualStrings("b9f5f8355e87231317ec05cccf692ee465c6f339bd509640aedc196e58f81e61", descriptor.wit_sha256.?);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[0]);
    try std.testing.expectEqualStrings("[async-lower]work", descriptor.canonical.async_import_name);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .async_host_scalar_argument => |shape| {
            try std.testing.expectEqualStrings("u32", shape.source_param);
            try std.testing.expectEqualStrings("i32", shape.core_param);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "private async host scalar argument descriptor rejects signature and hash drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:async-call-arg-probe/host@0.1.0", "work") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.result = "u32";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    var canonical = descriptor.canonical;
    canonical.completion = "task-cancel";
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the private async map u32 pair descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("demo:map-async-probe/api@0.1.0", "submit") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("async-map-u32-u32", descriptor.effect);
    try std.testing.expectEqualStrings("HashMap<u32, u32>", descriptor.params[0]);
    try std.testing.expectEqualStrings("u32", descriptor.result);
    try std.testing.expectEqualStrings("821f5a1d20b600284efca10ad78f16e64d3ca5f42df566d4f045ef5b5348d3a0", descriptor.wit_sha256.?);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .async_map_u32_u32 => |shape| {
            try std.testing.expectEqualStrings("HashMap<u32, u32>", shape.source_param);
            try std.testing.expectEqualStrings("u32", shape.source_result);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "private async map u32 pair descriptor rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("demo:map-async-probe/api@0.1.0", "submit") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.params = &.{"HashMap<u32, u64>"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.completion_params = &.{"i64"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry resolves wait-until with its explicit ABI names" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:clocks@0.3.0", "monotonic-clock.wait-until").?;
    try std.testing.expectEqualStrings("[async-lower]wait-until", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("wait-until", descriptor.wit.operation);
    try std.testing.expectEqualStrings("when", descriptor.wit.parameter);
}

test "registry resolves the private future-owned resource shape" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"do:future-owned-canonical/source@0.1.0","member":"read","effect":"future-owned-resource","params":[],"result":"Ticket","wit_sha256":"99e2f7d3b836a0bff011a32d5dd3a48c78805746e514ca65df5ad86e1bca1bd4","resource":null,"canonical":{"core_params":[],"core_results":[],"completion_params":[],"completion":"task-return","async_import_module":"do:future-owned-canonical/source@0.1.0","async_import_name":"[async-lower]read","future_owned":{"resource":"ticket","payload_offset":12,"resource_offset":16,"presence_offset":20,"drop_import":"[resource-drop]ticket"}},"wit":{"package":"do:future-owned-canonical@0.1.0","interface":"source","operation":"read","world":"future-owned-canonical","parameter":""}}
        \\]}
    ;

    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:future-owned-canonical/source@0.1.0", "read") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("future-owned-resource", descriptor.effect);
    try std.testing.expectEqualStrings("Ticket", descriptor.result);
    try std.testing.expectEqualStrings("99e2f7d3b836a0bff011a32d5dd3a48c78805746e514ca65df5ad86e1bca1bd4", descriptor.wit_sha256 orelse "");
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .future_owned_resource => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("ticket", shape.resource);
    try std.testing.expectEqual(@as(u32, 12), shape.payload_offset);
    try std.testing.expectEqual(@as(u32, 16), shape.resource_offset);
    try std.testing.expectEqual(@as(u32, 20), shape.presence_offset);
    try std.testing.expectEqualStrings("[resource-drop]ticket", shape.drop_import);

    var drifted = descriptor;
    var drifted_owned = descriptor.canonical.future_owned.?;
    drifted_owned.payload_offset = 16;
    var drifted_canonical = descriptor.canonical;
    drifted_canonical.future_owned = drifted_owned;
    drifted.canonical = drifted_canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "stale";
    try std.testing.expect(lowering_shape(wrong_hash) == null);
}

test "checked-in registry admits the private future-owned resource shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:future-owned-canonical/source@0.1.0", "read") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .future_owned_resource => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("ticket", shape.resource);
    try std.testing.expectEqual(@as(u32, 12), shape.payload_offset);
    try std.testing.expectEqual(@as(u32, 16), shape.resource_offset);
    try std.testing.expectEqual(@as(u32, 20), shape.presence_offset);
}

test "registry rejects an invalid task-return core parameter" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","completion_params":["v128"],"async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "registry rejects obsolete descriptor cancellation metadata" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"cancel":"not-supported","canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "producer cancellation metadata parses owned mode sets and result" {
    const valid_json = "{\"before_write_modes\":[3,5],\"after_write_modes\":[4,6]}";
    var valid = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, valid_json, .{});
    defer valid.deinit();
    const cancellation = try parse_producer_cancellation(std.testing.allocator, valid.value);
    defer cancellation.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(u32, &.{ 3, 5 }, cancellation.before_write_modes);
    try std.testing.expectEqualSlices(u32, &.{ 4, 6 }, cancellation.after_write_modes);
    try std.testing.expectEqual(@as(@TypeOf(cancellation.result), .pipe), cancellation.result);

    const ok_json = "{\"before_write_modes\":[13],\"result\":\"ok\"}";
    var ok = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, ok_json, .{});
    defer ok.deinit();
    const success_cancellation = try parse_producer_cancellation(std.testing.allocator, ok.value);
    defer success_cancellation.deinit(std.testing.allocator);
    try std.testing.expectEqual(@as(@TypeOf(success_cancellation.result), .ok), success_cancellation.result);

    const duplicate_json = "{\"before_write_modes\":[3,3]}";
    var duplicate = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, duplicate_json, .{});
    defer duplicate.deinit();
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_producer_cancellation(std.testing.allocator, duplicate.value),
    );
}

test "producer mode admission parses bounded and rejected values" {
    const rejected_json = "{\"kind\":\"reject_values\",\"values\":[255]}";
    var rejected_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, rejected_json, .{});
    defer rejected_value.deinit();
    const rejected = try parse_producer_mode_admission(std.testing.allocator, rejected_value.value);
    defer free_producer_mode_admission(std.testing.allocator, rejected);
    try std.testing.expect(rejected.? == .reject_values);
    try std.testing.expectEqualSlices(u32, &.{255}, rejected.?.reject_values);

    const bounded_json = "{\"kind\":\"max_value\",\"value\":7}";
    var bounded_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, bounded_json, .{});
    defer bounded_value.deinit();
    const bounded = try parse_producer_mode_admission(std.testing.allocator, bounded_value.value);
    defer free_producer_mode_admission(std.testing.allocator, bounded);
    try std.testing.expectEqual(@as(u32, 7), bounded.?.max_value);

    const duplicate_json = "{\"kind\":\"reject_values\",\"values\":[255,255]}";
    var duplicate_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, duplicate_json, .{});
    defer duplicate_value.deinit();
    try std.testing.expectError(error.InvalidP3AsyncManifest, parse_producer_mode_admission(std.testing.allocator, duplicate_value.value));
}

test "producer mode admission parses an explicit accepted-value set" {
    const accepted_json = "{\"kind\":\"allow_values\",\"values\":[0,1,3]}";
    var accepted_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, accepted_json, .{});
    defer accepted_value.deinit();
    const accepted = try parse_producer_mode_admission(std.testing.allocator, accepted_value.value);
    defer free_producer_mode_admission(std.testing.allocator, accepted);
    try std.testing.expect(accepted.? == .allow_values);
    try std.testing.expectEqualSlices(u32, &.{ 0, 1, 3 }, accepted.?.allow_values);

    const duplicate_json = "{\"kind\":\"allow_values\",\"values\":[0,1,1]}";
    var duplicate_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, duplicate_json, .{});
    defer duplicate_value.deinit();
    try std.testing.expectError(error.InvalidP3AsyncManifest, parse_producer_mode_admission(std.testing.allocator, duplicate_value.value));
}

test "producer mode error metadata preserves unique per-mode tags" {
    const valid_json = "[{\"mode\":2,\"error\":\"io\"}]";
    var valid_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, valid_json, .{});
    defer valid_value.deinit();
    const codes = try parse_producer_mode_error_codes(std.testing.allocator, valid_value.value);
    defer std.testing.allocator.free(codes);
    try std.testing.expectEqual(@as(usize, 1), codes.len);
    try std.testing.expectEqual(@as(u32, 2), codes[0].mode);
    try std.testing.expectEqual(ProducerErrorCode.io, codes[0].error_code);

    const duplicate_json = "[{\"mode\":2,\"error\":\"io\"},{\"mode\":2,\"error\":\"pipe\"}]";
    var duplicate_value = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, duplicate_json, .{});
    defer duplicate_value.deinit();
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_producer_mode_error_codes(std.testing.allocator, duplicate_value.value),
    );
}

test "registry rejects obsolete operation token metadata" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","operation_token":null,"async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "registry preserves explicit async Core import names" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;
    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:clocks@0.3.0", "monotonic-clock.wait-for").?;
    try std.testing.expectEqualStrings("wasi:clocks/monotonic-clock@0.3.0", descriptor.canonical.async_import_module);
    try std.testing.expectEqualStrings("[async-lower]wait-for", descriptor.canonical.async_import_name);
}

test "registry preserves explicit WIT component names" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"},"wit":{"package":"wasi:clocks@0.3.0","interface":"monotonic-clock","operation":"wait-for","world":"probe","parameter":"how-long"}}
        \\]}
    ;
    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:clocks@0.3.0", "monotonic-clock.wait-for").?;
    try std.testing.expectEqualStrings("wasi:clocks@0.3.0", descriptor.wit.package);
    try std.testing.expectEqualStrings("monotonic-clock", descriptor.wit.interface);
    try std.testing.expectEqualStrings("wait-for", descriptor.wit.operation);
    try std.testing.expectEqualStrings("probe", descriptor.wit.world);
    try std.testing.expectEqualStrings("how-long", descriptor.wit.parameter);
}

test "registry requires explicit WIT component names" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return","async_import_module":"wasi:clocks/monotonic-clock@0.3.0","async_import_name":"[async-lower]wait-for"}}
        \\]}
    ;
    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "registry rejects an unknown async effect" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"later","params":["u64"],"result":"nil","resource":null,"canonical":{"core_params":["i64"],"core_results":[],"completion":"task-return"}}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "registry requires the pinned canonical completion shape" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:clocks@0.3.0","member":"monotonic-clock.wait-for","effect":"async","params":["u64"],"result":"nil","resource":null}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "registry preserves a zero-parameter descriptor WIT hash" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:cli@0.3.0","member":"run.run","effect":"async","params":[],"result":"Result<nil, nil>","resource":null,"wit_sha256":"04b2de3bf344052c78080f3c5320442132b4e7c20b42633a92b8400b6d29ab0d","canonical":{"core_params":["i32"],"core_results":["i32"],"completion":"task-return","async_import_module":"wasi:cli/run@0.3.0","async_import_name":"[async-lower]run"},"wit":{"package":"wasi:cli@0.3.0","interface":"run","operation":"run","world":"probe","parameter":""}}
        \\]}
    ;
    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:cli@0.3.0", "run.run").?;
    try std.testing.expectEqualStrings("04b2de3bf344052c78080f3c5320442132b4e7c20b42633a92b8400b6d29ab0d", descriptor.wit_sha256.?);
    try std.testing.expectEqual(@as(usize, 0), descriptor.params.len);
    try std.testing.expectEqualStrings("", descriptor.wit.parameter);
}

test "pinned HTTP WIT retains its exact async resource boundary" {
    try p3_http_wit_manifest.validate();
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("p3_wit/wasi-http-0.3.0-rc-2025-09-16/worlds.wit"), "send: async func(") != null);
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("p3_wit/wasi-http-0.3.0-rc-2025-09-16/worlds.wit"), ") -> result<response, error-code>;") != null);
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("p3_wit/wasi-http-0.3.0-rc-2025-09-16/types.wit"), "consume-body: static func(this: response") != null);
}

test "checked-in registry pins HTTP client send async resource metadata" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("HttpRequest", descriptor.params[0]);
    try std.testing.expectEqualStrings("Result<HttpResponse,HttpError>", descriptor.result);
    try std.testing.expectEqualStrings("request", descriptor.resource.?);
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.core_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[1]);
    try std.testing.expectEqual(@as(usize, 1), descriptor.canonical.core_results.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_results[0]);
    try std.testing.expectEqual(@as(usize, 8), descriptor.canonical.completion_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[1]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[2]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.completion_params[3]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[4]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[5]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[6]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[7]);
    try std.testing.expectEqualStrings("wasi:http/client@0.3.0-rc-2025-09-16", descriptor.canonical.async_import_module);
    try std.testing.expectEqualStrings("[async-lower]send", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("wasi:http@0.3.0-rc-2025-09-16", descriptor.wit.package);
    try std.testing.expectEqualStrings("client", descriptor.wit.interface);
    try std.testing.expectEqualStrings("send", descriptor.wit.operation);
    try std.testing.expectEqualStrings("service", descriptor.wit.world);
    try std.testing.expectEqualStrings("request", descriptor.wit.parameter);
}

test "checked-in HTTP task-return preserves the pinned i64 payload word" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 8), descriptor.canonical.completion_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[1]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[2]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.completion_params[3]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[4]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[5]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[6]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[7]);
}

test "checked-in HTTP send exposes the proven payload variant metadata" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 15), descriptor.canonical.error_variants.len);
    try std.testing.expectEqualStrings("internal-error", descriptor.canonical.error_variants[0].variant);
    try std.testing.expectEqual(@as(u32, 38), descriptor.canonical.error_variants[0].discriminant);
    try std.testing.expectEqualStrings("DNS-error", descriptor.canonical.error_variants[1].variant);
    try std.testing.expectEqual(@as(u32, 1), descriptor.canonical.error_variants[1].discriminant);
    try std.testing.expectEqualStrings("TLS-alert-received", descriptor.canonical.error_variants[2].variant);
    try std.testing.expectEqual(@as(u32, 14), descriptor.canonical.error_variants[2].discriminant);
    try std.testing.expectEqualStrings("HTTP-response-content-coding", descriptor.canonical.error_variants[14].variant);
    try std.testing.expectEqual(@as(u32, 32), descriptor.canonical.error_variants[14].discriminant);
    for ([_][]const u8{
        "HTTP-request-trailer-size",
        "HTTP-response-header-size",
        "HTTP-response-trailer-size",
    }) |name| {
        const variant = for (descriptor.canonical.error_variants) |candidate| {
            if (std.mem.eql(u8, candidate.variant, name)) break candidate;
        } else return error.TestUnexpectedResult;
        try std.testing.expectEqual(ErrorVariantFieldKind.field_size_payload, variant.fields[0].kind);
    }
}

test "checked-in registry exposes the pinned HTTP response body stream ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:http/types@0.3.0-rc-2025-09-16", "response.consume-body") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("http-stream-reader", descriptor.effect);
    try std.testing.expectEqualStrings("HttpResponse", descriptor.params[0]);
    try std.testing.expectEqualStrings("response", descriptor.resource.?);
    try std.testing.expectEqualStrings("tuple<stream<u8>,future<result<option<trailers>,error-code>>>", descriptor.result);
    try std.testing.expectEqualStrings("result-area", descriptor.canonical.completion);
    try std.testing.expectEqualStrings("[static]response.consume-body", descriptor.canonical.async_import_name);
    try std.testing.expectEqual(@as(usize, 3), descriptor.canonical.core_params.len);
    try std.testing.expectEqual(@as(usize, 0), descriptor.canonical.completion_params.len);
    const stream = descriptor.canonical.stream orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("[stream-new-1]response.consume-body", stream.new.import_name);
    try std.testing.expectEqualStrings("[stream-drop-readable-1]response.consume-body", stream.drop_readable.import_name);
    try std.testing.expectEqualStrings("[async-lower][stream-read-1]response.consume-body", stream.read.import_name);
    const input_future = descriptor.canonical.future_input orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("[future-new-0]response.consume-body", input_future.new.?.import_name);
    try std.testing.expectEqualStrings("[future-write-0]response.consume-body", input_future.write.?.import_name);
    try std.testing.expectEqualStrings("[future-cancel-read-0]response.consume-body", input_future.cancel_read.?.import_name);
    try std.testing.expectEqualStrings("[future-cancel-write-0]response.consume-body", input_future.cancel_write.?.import_name);
    try std.testing.expectEqualStrings("[future-drop-readable-0]response.consume-body", input_future.drop_readable.import_name);
    try std.testing.expectEqualStrings("[future-drop-writable-0]response.consume-body", input_future.drop_writable.?.import_name);
    const future = descriptor.canonical.future orelse return error.TestUnexpectedResult;
    try std.testing.expect(future.new == null);
    try std.testing.expectEqualStrings("[future-cancel-read-2]response.consume-body", future.cancel_read.?.import_name);
    try std.testing.expectEqualStrings("[future-cancel-write-2]response.consume-body", future.cancel_write.?.import_name);
    try std.testing.expectEqualStrings("[future-drop-readable-2]response.consume-body", future.drop_readable.import_name);
    try std.testing.expectEqualStrings("[future-drop-writable-2]response.consume-body", future.drop_writable.?.import_name);
    try std.testing.expectEqualStrings("[async-lower][future-read-2]response.consume-body", future.read.?.import_name);
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .http_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("[future-new-0]response.consume-body", shape.future_new.import_name);
    try std.testing.expectEqualStrings("[future-write-0]response.consume-body", shape.future_write.import_name);
    try std.testing.expectEqualStrings("[async-lower][future-read-2]response.consume-body", shape.future_read.import_name);
}

test "checked-in registry exposes the pinned HTTP request constructor ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:http/types@0.3.0-rc-2025-09-16", "request.new") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("http-request-constructor", descriptor.effect);
    try std.testing.expectEqualStrings("tuple<request,future<result<_,error-code>>>", descriptor.result);
    try std.testing.expectEqualStrings("[static]request.new", descriptor.canonical.async_import_name);
    try std.testing.expectEqual(@as(usize, 7), descriptor.canonical.core_params.len);
    const input = descriptor.canonical.future_input orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("[future-new-1]request-new-payload", input.new.?.import_name);
    try std.testing.expectEqualStrings("[future-write-1]request-new-payload", input.write.?.import_name);
    try std.testing.expectEqualStrings("[future-drop-writable-1]request-new-payload", input.drop_writable.?.import_name);
    const output = descriptor.canonical.future orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("[future-drop-readable-2]request-new-payload", output.drop_readable.import_name);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .http_request_constructor => |shape| {
            try std.testing.expectEqualStrings("[future-new-1]request-new-payload", shape.trailers_future.new.?.import_name);
            try std.testing.expectEqualStrings("[future-drop-readable-2]request-new-payload", shape.transmission_future.drop_readable.import_name);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry exposes the pinned HTTP trailers future read ABI" {
    try std.testing.expect(std.mem.indexOf(u8, @embedFile("p3_async_registry.json"), "[async-lower][future-read-2]response.consume-body") != null);
}

test "checked-in registry exposes the pinned CLI source completion future read ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:cli/stdin@0.3.0-rc-2025-09-16", "read-via-stream") orelse return error.TestUnexpectedResult;
    const future = descriptor.canonical.future orelse return error.TestUnexpectedResult;
    const read = future.read orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("[async-lower][future-read-1]read-via-stream", read.import_name);
    try std.testing.expectEqual(@as(usize, 2), read.core_params.len);
    try std.testing.expectEqualStrings("i32", read.core_params[0]);
    try std.testing.expectEqualStrings("i32", read.core_params[1]);
    try std.testing.expectEqual(@as(usize, 1), read.core_results.len);
    try std.testing.expectEqualStrings("i32", read.core_results[0]);
}

test "read-directory metadata is observable without becoming a lowering shape" {
    const method = StreamOperation{
        .import_name = "[async-lower][method]descriptor.read-directory",
        .core_params = &.{ "i32", "i32" },
        .core_results = &.{"i32"},
    };
    const stream = StreamCanonical{
        .element = "directory-entry",
        .new = .{ .import_name = "[stream-new-0]descriptor.read-directory", .core_params = &.{}, .core_results = &.{"i64"} },
        .cancel_read = .{ .import_name = "[stream-cancel-read-0]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{"i32"} },
        .cancel_write = .{ .import_name = "[stream-cancel-write-0]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{"i32"} },
        .drop_readable = .{ .import_name = "[stream-drop-readable-0]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{} },
        .drop_writable = .{ .import_name = "[stream-drop-writable-0]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{} },
        .read = .{ .import_name = "[async-lower][stream-read-0]descriptor.read-directory", .core_params = &.{ "i32", "i32", "i32" }, .core_results = &.{"i32"} },
        .write = .{ .import_name = "[async-lower][stream-write-0]descriptor.read-directory", .core_params = &.{ "i32", "i32", "i32" }, .core_results = &.{"i32"} },
    };
    const future = FutureCanonical{
        .new = .{ .import_name = "[future-new-1]descriptor.read-directory", .core_params = &.{}, .core_results = &.{"i64"} },
        .cancel_read = .{ .import_name = "[future-cancel-read-1]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{"i32"} },
        .cancel_write = .{ .import_name = "[future-cancel-write-1]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{"i32"} },
        .drop_readable = .{ .import_name = "[future-drop-readable-1]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{} },
        .drop_writable = .{ .import_name = "[future-drop-writable-1]descriptor.read-directory", .core_params = &.{"i32"}, .core_results = &.{} },
        .read = .{ .import_name = "[async-lower][future-read-1]descriptor.read-directory", .core_params = &.{ "i32", "i32" }, .core_results = &.{"i32"} },
        .write = .{ .import_name = "[async-lower][future-write-1]descriptor.read-directory", .core_params = &.{ "i32", "i32" }, .core_results = &.{"i32"} },
    };
    const descriptor = Descriptor{
        .locator = "wasi:filesystem/types@0.3.0-rc-2025-09-16",
        .member = "descriptor.read-directory",
        .effect = "stream-reader",
        .params = &.{},
        .result = "tuple<stream<directory-entry>,future<result<_,error-code>>>",
        .resource = null,
        .wit_sha256 = null,
        .canonical = .{
            .core_params = method.core_params,
            .core_results = method.core_results,
            .completion_params = &.{},
            .completion = "result-area",
            .result_payload = null,
            .async_import_module = "wasi:filesystem/types@0.3.0-rc-2025-09-16",
            .async_import_name = method.import_name,
            .stream = stream,
            .future = future,
        },
        .wit = .{
            .package = "wasi:filesystem@0.3.0-rc-2025-09-16",
            .interface = "types",
            .operation = "descriptor.read-directory",
            .world = "imports",
            .parameter = "",
        },
    };

    try std.testing.expect(lowering_shape(descriptor) == null);
    const shape = switch (unsupported_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
    };
    try std.testing.expectEqualStrings("directory-entry", shape.element);
    try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
    try std.testing.expectEqual(@as(usize, 1), shape.future_index);
    try std.testing.expectEqualStrings("[async-lower][future-read-1]descriptor.read-directory", shape.future.read.?.import_name);
}

test "checked-in registry admits the pinned read-directory descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "wasi:filesystem/types@0.3.0-rc-2025-09-16",
        "descriptor.read-directory",
    ) orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings(p3_filesystem_wit_manifest.directory_types_sha256, descriptor.wit_sha256.?);
    try std.testing.expectEqualStrings("directory-entry", shape.element);
    try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
    try std.testing.expectEqual(@as(usize, 1), shape.future_index);
    try std.testing.expectEqualStrings(
        "[async-lower][future-read-1][method]descriptor.read-directory",
        shape.future.read.?.import_name,
    );
}

test "checked-in registry admits the bounded list-owned resource stream" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:record-resource-list-stream-probe@0.1.0",
        "read-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-list-stream-reader", descriptor.effect);
    try std.testing.expect(lowering_shape(descriptor) != null);
}

test "checked-in registry admits the list-owned-record producer shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-list-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-list-owned-record-stream-producer", descriptor.effect);
    try std.testing.expectEqualStrings("stream<list-entry>", descriptor.params[0]);
    try std.testing.expectEqualStrings(
        "8feb303ff5150142314a3b8b0aab59c4ca1b177b3f2981eaaa68bed38470ea88",
        descriptor.wit_sha256.?,
    );
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_list_owned_record_stream_producer => |shape| {
            try std.testing.expectEqualStrings("list-entry", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 12), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.alignment);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(u32, 0), shape.record_list_layout.pointer_offset);
            try std.testing.expectEqual(@as(u32, 4), shape.record_list_layout.length_offset);
            try std.testing.expectEqual(@as(u32, 4), shape.record_list_layout.element_stride);
            try std.testing.expectEqual(@as(u32, 3), shape.record_list_layout.max_items);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry admits the pinned recursive producer descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:recursive-producer@0.1.0", "consume-via-stream");
    try std.testing.expect(descriptor != null);
    try std.testing.expectEqualStrings("recursive-record-stream-producer", descriptor.?.effect);
    try std.testing.expect(lowering_shape(descriptor.?) != null);
}

test "recursive producer descriptor requires hash and measured layout" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const original = registry.find("do:recursive-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;

    var descriptor = original;
    descriptor.wit_sha256 = "invalid";
    try std.testing.expect(lowering_shape(descriptor) == null);

    descriptor = original;
    descriptor.canonical.recursive_payload = null;
    try std.testing.expect(lowering_shape(descriptor) == null);
}

test "list-owned-record producer descriptor rejects measured drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const original = registry.find(
        "do:g6-2-owned-record-list-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    var wrong_hash = original;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_package = original;
    wrong_package.wit.package = "do:other@0.1.0";
    try std.testing.expect(lowering_shape(wrong_package) == null);

    var wrong_world = original;
    wrong_world.wit.world = "other-world";
    try std.testing.expect(lowering_shape(wrong_world) == null);

    var wrong_element = original;
    wrong_element.canonical.stream.?.element = "list<resource-entry>";
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_byte_size = original;
    wrong_byte_size.canonical.record_layout.?.byte_size = 8;
    try std.testing.expect(lowering_shape(wrong_byte_size) == null);

    var wrong_ticket_offset = original;
    var wrong_fields: [2]RecordField = .{
        original.canonical.record_layout.?.fields[0],
        original.canonical.record_layout.?.fields[1],
    };
    wrong_fields[1].offset = 4;
    var wrong_ticket_layout = original.canonical.record_layout.?;
    wrong_ticket_layout.fields = &wrong_fields;
    wrong_ticket_offset.canonical.record_layout = wrong_ticket_layout;
    try std.testing.expect(lowering_shape(wrong_ticket_offset) == null);

    var wrong_list_offset = original;
    wrong_list_offset.canonical.record_list_layout.?.length_offset = 8;
    try std.testing.expect(lowering_shape(wrong_list_offset) == null);

    var wrong_list_stride = original;
    wrong_list_stride.canonical.record_list_layout.?.element_stride = 8;
    try std.testing.expect(lowering_shape(wrong_list_stride) == null);

    var wrong_list_capacity = original;
    wrong_list_capacity.canonical.record_list_layout.?.max_items = 4;
    try std.testing.expect(lowering_shape(wrong_list_capacity) == null);

    var source_fields: [2]RecordSourceField = .{
        original.canonical.record_layout.?.source_fields[0],
        original.canonical.record_layout.?.source_fields[1],
    };
    source_fields[1].ownership = .borrow;
    var borrowed_layout = original.canonical.record_layout.?;
    borrowed_layout.source_fields = &source_fields;
    var borrowed = original;
    borrowed.canonical.record_layout = borrowed_layout;
    try std.testing.expect(lowering_shape(borrowed) == null);

    var wrong_source = original;
    wrong_source.canonical.producer.?.source_module = "do:other/source@0.1.0";
    try std.testing.expect(lowering_shape(wrong_source) == null);

    var wrong_write = original.canonical.stream.?;
    wrong_write.write.import_name = "[wrong]stream-write";
    var wrong_stream_descriptor = original;
    wrong_stream_descriptor.canonical.stream = wrong_write;
    try std.testing.expect(lowering_shape(wrong_stream_descriptor) == null);

    var wrong_write_signature = original.canonical.stream.?;
    wrong_write_signature.write.core_params = &.{ "i32", "i32" };
    var wrong_signature_descriptor = original;
    wrong_signature_descriptor.canonical.stream = wrong_write_signature;
    try std.testing.expect(lowering_shape(wrong_signature_descriptor) == null);

    var extra_canonical = original;
    extra_canonical.canonical.list_resource_layout = .{
        .result_pointer_offset = 64,
        .result_length_offset = 68,
        .element_stride = 4,
        .ticket_offset = 0,
        .max_items = 3,
    };
    try std.testing.expect(lowering_shape(extra_canonical) == null);

    const old_descriptor = registry.find(
        "do:g6-2-c-min-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    switch (lowering_shape(old_descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_list_stream_producer => |shape| {
            try std.testing.expectEqualStrings("list<resource-entry>", shape.stream.element);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry admits the two-list owned-record producer shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-two-list-owned-record-stream-producer", descriptor.effect);
    try std.testing.expectEqualStrings("stream<two-list-entry>", descriptor.params[0]);
    try std.testing.expectEqualStrings(
        "14ba67e070346a127e75c7dfd73c71d6082ad7d9385c7d803834319dabc6404a",
        descriptor.wit_sha256.?,
    );
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_two_list_owned_record_stream_producer => |shape| {
            try std.testing.expectEqualStrings("two-list-entry", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 20), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.alignment);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(u32, 16), shape.record_layout.fields[2].offset);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "two-list owned-record producer descriptor rejects measured drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const original = registry.find(
        "do:g6-2-owned-record-two-list-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    var wrong_hash = original;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_element = original;
    wrong_element.canonical.stream.?.element = "list<two-list-entry>";
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_byte_size = original;
    wrong_byte_size.canonical.record_layout.?.byte_size = 16;
    try std.testing.expect(lowering_shape(wrong_byte_size) == null);

    var wrong_second_offset = original;
    var wrong_fields: [3]RecordField = .{
        original.canonical.record_layout.?.fields[0],
        original.canonical.record_layout.?.fields[1],
        original.canonical.record_layout.?.fields[2],
    };
    wrong_fields[1].offset = 4;
    var wrong_layout = original.canonical.record_layout.?;
    wrong_layout.fields = &wrong_fields;
    wrong_second_offset.canonical.record_layout = wrong_layout;
    try std.testing.expect(lowering_shape(wrong_second_offset) == null);

    var wrong_first_type = original;
    var wrong_first_sources: [3]RecordSourceField = .{
        original.canonical.record_layout.?.source_fields[0],
        original.canonical.record_layout.?.source_fields[1],
        original.canonical.record_layout.?.source_fields[2],
    };
    wrong_first_sources[0].source_type = "list<u8>";
    var wrong_first_layout = original.canonical.record_layout.?;
    wrong_first_layout.source_fields = &wrong_first_sources;
    wrong_first_type.canonical.record_layout = wrong_first_layout;
    try std.testing.expect(lowering_shape(wrong_first_type) == null);

    var borrowed_ticket = original;
    var borrowed_sources: [3]RecordSourceField = .{
        original.canonical.record_layout.?.source_fields[0],
        original.canonical.record_layout.?.source_fields[1],
        original.canonical.record_layout.?.source_fields[2],
    };
    borrowed_sources[2].ownership = .borrow;
    var borrowed_layout = original.canonical.record_layout.?;
    borrowed_layout.source_fields = &borrowed_sources;
    borrowed_ticket.canonical.record_layout = borrowed_layout;
    try std.testing.expect(lowering_shape(borrowed_ticket) == null);

    var wrong_source = original;
    wrong_source.canonical.producer.?.source_core_params = &.{"i64"};
    try std.testing.expect(lowering_shape(wrong_source) == null);

    var wrong_stream_operation = original;
    wrong_stream_operation.canonical.stream.?.write.import_name = "[wrong]stream-write";
    try std.testing.expect(lowering_shape(wrong_stream_operation) == null);

    var extra_record_list = original;
    extra_record_list.canonical.record_list_layout = .{
        .pointer_offset = 0,
        .length_offset = 4,
        .element_stride = 4,
        .max_items = 3,
    };
    try std.testing.expect(lowering_shape(extra_record_list) == null);

    const old_descriptor = registry.find(
        "do:g6-2-owned-record-list-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    switch (lowering_shape(old_descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_list_owned_record_stream_producer => |shape| {
            try std.testing.expectEqualStrings("list-entry", shape.element);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "C-min producer descriptor exposes the measured source and sink contract" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:g6-2-c-min-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-list-stream-producer", descriptor.effect);
    try std.testing.expectEqualStrings("stream<list<resource-entry>>", descriptor.params[0]);
    try std.testing.expectEqualStrings("Result<nil,error-code>", descriptor.result);
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("do:g6-2-c-min-producer/source@0.1.0", producer.source_module);
    try std.testing.expectEqualStrings("make-ticket", producer.source_import_name);
    try std.testing.expectEqualStrings("[resource-drop]ticket", producer.resource_drop_import);
    try std.testing.expectEqual(@as(u32, 1), producer.stream_capacity);
    try std.testing.expectEqualStrings("result-area", producer.terminal);
    try std.testing.expectEqualStrings(
        "8decd27aeca4a1f1863544860caec230a1fc50259336a893de79413c6f9ec3f7",
        descriptor.wit_sha256.?,
    );
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_list_stream_producer => |shape| {
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 64), shape.list_layout.result_pointer_offset);
            try std.testing.expectEqual(@as(u32, 68), shape.list_layout.result_length_offset);
            try std.testing.expectEqual(@as(u32, 4), shape.list_layout.element_stride);
            try std.testing.expectEqual(@as(u32, 0), shape.list_layout.ticket_offset);
            try std.testing.expectEqual(@as(u32, 3), shape.list_layout.max_items);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "C-min producer descriptor rejects hash, element, layout, ownership, locator, and queue drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const original = registry.find("do:g6-2-c-min-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;

    var wrong_hash = original;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_element = original;
    wrong_element.canonical.stream.?.element = "stream<resource-entry>";
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_layout = original;
    wrong_layout.canonical.list_resource_layout.?.result_pointer_offset = 60;
    try std.testing.expect(lowering_shape(wrong_layout) == null);

    var borrowed_field = original.canonical.record_layout.?.source_fields[0];
    borrowed_field.ownership = .borrow;
    var borrowed_layout = original.canonical.record_layout.?;
    borrowed_layout.source_fields = &.{borrowed_field};
    var borrowed = original;
    borrowed.canonical.record_layout = borrowed_layout;
    try std.testing.expect(lowering_shape(borrowed) == null);

    var unknown_locator = original;
    unknown_locator.locator = "do:unknown-producer@0.1.0";
    try std.testing.expect(lowering_shape(unknown_locator) == null);

    var extra_queue = original;
    extra_queue.canonical.producer.?.stream_capacity = 2;
    try std.testing.expect(lowering_shape(extra_queue) == null);
}

test "dynamic C-min producer descriptor admits only its bounded runtime shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const original = registry.find("do:g6-2-c-min-dynamic-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-list-stream-dynamic-producer", original.effect);
    try std.testing.expectEqualStrings("95f6d2d616e80248a8710e10199fa3674aa80b76247f25c2e71d3d87ea4afe76", original.wit_sha256.?);
    const producer = original.canonical.producer orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("u32", producer.runtime_count_param.?);
    try std.testing.expectEqual(@as(u32, 3), producer.runtime_max.?);
    switch (lowering_shape(original) orelse return error.TestUnexpectedResult) {
        .record_resource_list_stream_dynamic_producer => |shape| {
            try std.testing.expectEqual(@as(u32, 3), shape.list_layout.max_items);
            try std.testing.expectEqualStrings("dynamic-list-producer", original.wit.world);
        },
        else => return error.TestUnexpectedResult,
    }

    var wrong_hash = original;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_world = original;
    wrong_world.wit.world = "c-min-producer";
    try std.testing.expect(lowering_shape(wrong_world) == null);

    var wrong_capacity = original;
    wrong_capacity.canonical.list_resource_layout.?.max_items = 4;
    try std.testing.expect(lowering_shape(wrong_capacity) == null);

    var wrong_pointer = original;
    wrong_pointer.canonical.list_resource_layout.?.result_pointer_offset = 60;
    try std.testing.expect(lowering_shape(wrong_pointer) == null);

    var wrong_count_type = original;
    wrong_count_type.canonical.producer.?.runtime_count_param = "u64";
    try std.testing.expect(lowering_shape(wrong_count_type) == null);

    var missing_drop = original;
    missing_drop.canonical.producer.?.resource_drop_import = "";
    try std.testing.expect(lowering_shape(missing_drop) == null);

    var unbounded = original;
    unbounded.canonical.producer.?.runtime_max = null;
    try std.testing.expect(lowering_shape(unbounded) == null);
}

const scalar_list_producer_descriptor_json =
    \\{"schema":1,"wit_sha256":"abc","descriptors":[
    \\  {"locator":"do:g6-2-scalar-list-producer@0.1.0","member":"consume-via-stream","effect":"scalar-list-stream-producer","params":["stream<list<u32>>"],"result":"Result<nil,error-code>","resource":null,"wit_sha256":"a24e467b1746f94432bb495c13fc0ce718a3833dc0ce7659228cfb6eaf69ff9f","canonical":{"core_params":["i32","i32"],"core_results":["i32"],"completion_params":["i32","i32"],"completion":"task-return","async_import_module":"do:g6-2-scalar-list-producer/sink@0.1.0","async_import_name":"[async-lower]consume-via-stream","scalar_list_layout":{"result_pointer_offset":64,"result_length_offset":68,"element_stride":4,"max_items":3},"scalar_list_producer":{"stream_capacity":1,"runtime_count_param":"u32","runtime_max":3,"control_modes":[10,11,12,13,14],"terminal":"task-return"},"stream":{"element":"list<u32>","new":{"import_name":"[stream-new-0]consume-via-stream","core_params":[],"core_results":["i64"]},"cancel_read":{"import_name":"[stream-cancel-read-0]consume-via-stream","core_params":["i32"],"core_results":["i32"]},"cancel_write":{"import_name":"[stream-cancel-write-0]consume-via-stream","core_params":["i32"],"core_results":["i32"]},"drop_readable":{"import_name":"[stream-drop-readable-0]consume-via-stream","core_params":["i32"],"core_results":[]},"drop_writable":{"import_name":"[stream-drop-writable-0]consume-via-stream","core_params":["i32"],"core_results":[]},"read":{"import_name":"[async-lower][stream-read-0]consume-via-stream","core_params":["i32","i32","i32"],"core_results":["i32"]},"write":{"import_name":"[async-lower][stream-write-0]consume-via-stream","core_params":["i32","i32","i32"],"core_results":["i32"]}}},"wit":{"package":"do:g6-2-scalar-list-producer@0.1.0","interface":"sink","operation":"consume-via-stream","world":"scalar-list-producer","parameter":"data"}}
    \\]}
;

fn scalar_list_producer_registry() !Registry {
    return Registry.load(std.testing.allocator, scalar_list_producer_descriptor_json);
}

fn scalar_list_producer_drift_registry(needle: []const u8, replacement: []const u8) !Registry {
    const json = try std.mem.replaceOwned(u8, std.testing.allocator, scalar_list_producer_descriptor_json, needle, replacement);
    defer std.testing.allocator.free(json);
    return Registry.load(std.testing.allocator, json);
}

fn expect_scalar_list_producer_drift(needle: []const u8, replacement: []const u8) !void {
    var registry = try scalar_list_producer_drift_registry(needle, replacement);
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.descriptors[0];
    try std.testing.expect(lowering_shape(descriptor) == null);
}

test "scalar list producer descriptor is admitted only with measured layout" {
    var registry = try scalar_list_producer_registry();
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:g6-2-scalar-list-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("scalar-list-stream-producer", descriptor.effect);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .scalar_list_stream_producer => |shape| {
            try std.testing.expectEqualStrings("list<u32>", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 64), shape.list_layout.result_pointer_offset);
            try std.testing.expectEqual(@as(u32, 68), shape.list_layout.result_length_offset);
            try std.testing.expectEqual(@as(u32, 4), shape.list_layout.element_stride);
            try std.testing.expectEqual(@as(u32, 3), shape.list_layout.max_items);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
            try std.testing.expectEqualStrings("u32", shape.producer.runtime_count_param);
            try std.testing.expectEqual(@as(u32, 3), shape.producer.runtime_max);
            try std.testing.expectEqualSlices(u32, &.{ 10, 11, 12, 13, 14 }, shape.producer.control_modes);
            try std.testing.expectEqualStrings("task-return", shape.producer.terminal);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry admits the scalar list producer shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-scalar-list-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .scalar_list_stream_producer => |shape| {
            try std.testing.expectEqual(@as(u32, 3), shape.list_layout.max_items);
            try std.testing.expectEqualStrings("list<u32>", shape.element);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "scalar list producer descriptor rejects drift" {
    try expect_scalar_list_producer_drift(
        "\"wit_sha256\":\"a24e467b1746f94432bb495c13fc0ce718a3833dc0ce7659228cfb6eaf69ff9f\"",
        "\"wit_sha256\":\"0000000000000000000000000000000000000000000000000000000000000000\"",
    );
    try expect_scalar_list_producer_drift("\"package\":\"do:g6-2-scalar-list-producer@0.1.0\"", "\"package\":\"do:other@0.1.0\"");
    try expect_scalar_list_producer_drift("\"world\":\"scalar-list-producer\"", "\"world\":\"other\"");
    try expect_scalar_list_producer_drift("\"member\":\"consume-via-stream\"", "\"member\":\"other\"");
    try expect_scalar_list_producer_drift("\"element\":\"list<u32>\"", "\"element\":\"list<u64>\"");
    try expect_scalar_list_producer_drift("\"result_pointer_offset\":64", "\"result_pointer_offset\":60");
    try expect_scalar_list_producer_drift("\"result_length_offset\":68", "\"result_length_offset\":64");
    try expect_scalar_list_producer_drift("\"element_stride\":4", "\"element_stride\":8");
    try expect_scalar_list_producer_drift("\"max_items\":3", "\"max_items\":4");
    try expect_scalar_list_producer_drift("\"stream_capacity\":1", "\"stream_capacity\":2");
    try expect_scalar_list_producer_drift("\"scalar_list_producer\":{\"stream_capacity\":1,\"runtime_count_param\":\"u32\",\"runtime_max\":3,\"control_modes\":[10,11,12,13,14],\"terminal\":\"task-return\"}", "\"scalar_list_producer\":{\"stream_capacity\":1,\"runtime_count_param\":\"u32\",\"runtime_max\":3,\"control_modes\":[10,11,12,13,14],\"terminal\":\"result-area\"}");
    try expect_scalar_list_producer_drift("\"control_modes\":[10,11,12,13,14]", "\"control_modes\":[10,11,12,13,15]");
    try expect_scalar_list_producer_drift("\"runtime_count_param\":\"u32\"", "\"runtime_count_param\":\"u64\"");
    try expect_scalar_list_producer_drift("\"resource\":null", "\"resource\":\"ticket\"");
    try expect_scalar_list_producer_drift("\"scalar_list_layout\":{", "\"record_layout\":{\"name\":\"extra\",\"byte_size\":4,\"fields\":[{\"name\":\"x\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[{\"name\":\"x\",\"source_type\":\"u32\",\"storage\":[\"x\"],\"ownership\":\"none\"}]},\"scalar_list_layout\":{");
    try expect_scalar_list_producer_drift("\"scalar_list_layout\":{", "\"list_resource_layout\":{\"result_pointer_offset\":64,\"result_length_offset\":68,\"element_stride\":4,\"ticket_offset\":0,\"max_items\":3},\"scalar_list_layout\":{");
    try expect_scalar_list_producer_drift("\"stream\":{", "\"future\":{\"drop_readable\":{\"import_name\":\"extra\",\"core_params\":[],\"core_results\":[]}},\"stream\":{");
    try expect_scalar_list_producer_drift("\"stream\":{", "\"future_input\":{\"drop_readable\":{\"import_name\":\"extra\",\"core_params\":[],\"core_results\":[]}},\"stream\":{");
    try expect_scalar_list_producer_drift("\"stream\":{", "\"future_owned\":{\"resource\":\"ticket\",\"payload_offset\":0,\"resource_offset\":4,\"presence_offset\":8,\"drop_import\":\"[resource-drop]ticket\"},\"stream\":{");
    try expect_scalar_list_producer_drift("\"stream\":{", "\"result_payload\":{\"tag\":\"i32\",\"ok\":[],\"err\":[]},\"stream\":{");
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        scalar_list_producer_drift_registry("\"stream\":{", "\"error_variants\":[{}],\"stream\":{"),
    );
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        scalar_list_producer_drift_registry("\"max_items\":3}", "\"max_items\":3,\"ticket_offset\":0}"),
    );
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        scalar_list_producer_drift_registry("\"terminal\":\"task-return\"}", "\"terminal\":\"task-return\",\"source\":\"unexpected\"}"),
    );
}

test "record layout metadata exposes pinned directory-entry offsets" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "wasi:filesystem/types@0.3.0-rc-2025-09-16",
        "descriptor.read-directory",
    ) orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    const layout = shape.record_layout orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("directory-entry", layout.name);
    try std.testing.expectEqual(@as(?u32, 0), layout.field_offset("type"));
    try std.testing.expectEqual(@as(?u32, 4), layout.field_offset("name-ptr"));
    try std.testing.expectEqual(@as(?u32, 8), layout.field_offset("name-len"));
}

test "record stream lowering rejects a missing record layout" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor_index = for (registry.descriptors, 0..) |descriptor, index| {
        if (std.mem.eql(u8, descriptor.member, "descriptor.read-directory")) break index;
    } else return error.TestUnexpectedResult;
    if (registry.descriptors[descriptor_index].canonical.record_layout) |layout| {
        free_record_layout(std.testing.allocator, layout);
    }
    registry.descriptors[descriptor_index].canonical.record_layout = null;
    try std.testing.expect(lowering_shape(registry.descriptors[descriptor_index]) == null);
}

test "record layout parser rejects unsafe field metadata" {
    const invalid_layouts = [_][]const u8{
        "{\"name\":\"entry\",\"fields\":[{\"name\":\"a\",\"core_type\":\"i32\",\"offset\":2}]}",
        "{\"name\":\"entry\",\"fields\":[{\"name\":\"a\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"b\",\"core_type\":\"i32\",\"offset\":0}]}",
        "{\"name\":\"entry\",\"fields\":[{\"name\":\"a\",\"core_type\":\"text\",\"offset\":0}]}",
    };
    for (invalid_layouts) |json| {
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidP3AsyncManifest, parse_record_layout(std.testing.allocator, parsed.value));
    }
}

test "checked-in registry pins private async resource Result ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:resource-probe/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("HttpRequest", descriptor.params[0]);
    try std.testing.expectEqualStrings("Result<HttpResponse,HttpError>", descriptor.result);
    try std.testing.expectEqualStrings("request", descriptor.resource.?);
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.core_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[1]);
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.core_results.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_results[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_results[1]);
    try std.testing.expectEqualStrings("do:resource-probe/http@0.1.0", descriptor.canonical.async_import_module);
    try std.testing.expectEqualStrings("[async-lower]send", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("async-resource-probe", descriptor.wit.world);
}

test "checked-in registry pins the generic async runtime host descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:generic-async-runtime-probe/host@0.1.0", "work") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("async", descriptor.effect);
    try std.testing.expectEqual(@as(usize, 0), descriptor.params.len);
    try std.testing.expectEqualStrings("nil", descriptor.result);
    try std.testing.expect(descriptor.resource == null);
    try std.testing.expectEqualStrings("32d239e3d6e9323577422ee1e54287a27cb7607dd8843537af7d69975b1e9803", descriptor.wit_sha256.?);
    try std.testing.expectEqual(@as(usize, 0), descriptor.canonical.core_params.len);
    try std.testing.expectEqual(@as(usize, 0), descriptor.canonical.core_results.len);
    try std.testing.expectEqual(@as(usize, 0), descriptor.canonical.completion_params.len);
    try std.testing.expectEqualStrings("task-return", descriptor.canonical.completion);
    try std.testing.expectEqualStrings("do:generic-async-runtime-probe/host@0.1.0", descriptor.canonical.async_import_module);
    try std.testing.expectEqualStrings("[async-lower]work", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("do:generic-async-runtime-probe@0.1.0", descriptor.wit.package);
    try std.testing.expectEqualStrings("host", descriptor.wit.interface);
    try std.testing.expectEqualStrings("work", descriptor.wit.operation);
    try std.testing.expectEqualStrings("probe", descriptor.wit.world);
    try std.testing.expectEqualStrings("", descriptor.wit.parameter);
    try std.testing.expect(lowering_shape(descriptor) == null);
}

test "descriptor lowering shapes separate scalar unit, private Result, and HTTP" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const clocks = registry.find("wasi:clocks@0.3.0", "monotonic-clock.wait-for") orelse return error.TestUnexpectedResult;
    switch (lowering_shape(clocks) orelse return error.TestUnexpectedResult) {
        .scalar_unit => |shape| {
            try std.testing.expectEqualStrings("u64", shape.source_param);
            try std.testing.expectEqualStrings("i64", shape.core_param);
        },
        else => return error.TestUnexpectedResult,
    }

    const resource = registry.find("do:resource-probe/http@0.1.0", "send") orelse return error.TestUnexpectedResult;
    switch (lowering_shape(resource) orelse return error.TestUnexpectedResult) {
        .resource_result_2word => |shape| {
            try std.testing.expectEqualStrings("HttpRequest", shape.source_param);
            try std.testing.expectEqualStrings("request", shape.resource);
        },
        else => return error.TestUnexpectedResult,
    }

    const cli = registry.find("wasi:cli@0.3.0", "run.run") orelse return error.TestUnexpectedResult;
    switch (lowering_shape(cli) orelse return error.TestUnexpectedResult) {
        .unit_result_tag => {},
        else => return error.TestUnexpectedResult,
    }

    const http = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send") orelse return error.TestUnexpectedResult;
    switch (lowering_shape(http) orelse return error.TestUnexpectedResult) {
        .http_resource_result => |shape| {
            try std.testing.expectEqualStrings("HttpRequest", shape.source_param);
            try std.testing.expectEqualStrings("request", shape.request_resource);
            try std.testing.expectEqualStrings("response", shape.response_resource);
            try std.testing.expectEqual(@as(usize, 8), shape.completion_words);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry pins the private descriptor.stat ABI row" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "wasi:filesystem/types@0.3.0-rc-2025-09-16",
        "descriptor.stat",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("async", descriptor.effect);
    try std.testing.expectEqualStrings("descriptor", descriptor.params[0]);
    try std.testing.expectEqualStrings("Result<descriptor-stat,error-code>", descriptor.result);
    try std.testing.expectEqualStrings("8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f", descriptor.wit_sha256.?);
    try std.testing.expectEqualStrings("[async-lower][method]descriptor.stat", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("wasi:filesystem@0.3.0-rc-2025-09-16", descriptor.wit.package);
    try std.testing.expectEqualStrings("descriptor.stat", descriptor.wit.operation);
    try std.testing.expectEqual(@as(usize, 13), descriptor.canonical.completion_params.len);
    try std.testing.expect(lowering_shape(descriptor) != null);
}

test "HTTP descriptor exposes its canonical resource Result completion shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send") orelse return error.TestUnexpectedResult;
    const shape = lowering_shape(descriptor) orelse return error.TestUnexpectedResult;
    const http = switch (shape) {
        .http_resource_result => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("wasi:http/client@0.3.0-rc-2025-09-16", descriptor.canonical.async_import_module);
    try std.testing.expectEqualStrings("[async-lower]send", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[1]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_results[0]);
    try std.testing.expectEqualStrings("task-return", descriptor.canonical.completion);
    try std.testing.expectEqual(@as(usize, 8), http.completion_words);
}

test "checked-in registry exposes a scalar Result payload layout" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:result-probe@0.1.0", "run") orelse return error.TestUnexpectedResult;
    const shape = lowering_shape(descriptor) orelse return error.TestUnexpectedResult;
    switch (shape) {
        .scalar_result => |result| {
            try std.testing.expectEqualStrings("Result<i32,i32>", result.source_result);
            try std.testing.expectEqualStrings("i32", result.tag);
            try std.testing.expectEqual(@as(usize, 1), result.ok.len);
            try std.testing.expectEqualStrings("i32", result.ok[0]);
            try std.testing.expectEqual(@as(usize, 1), result.err.len);
            try std.testing.expectEqualStrings("i32", result.err[0]);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "descriptor-driven scalar Result layout maps u8 source values onto i32" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    var descriptor = registry.find("do:result-probe@0.1.0", "run") orelse return error.TestUnexpectedResult;
    descriptor.params = &.{"u8"};
    descriptor.result = "Result<u8,u8>";
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .scalar_result => |result| {
            try std.testing.expectEqualStrings("Result<u8,u8>", result.source_result);
            try std.testing.expectEqual(@as(usize, 1), result.ok.len);
            try std.testing.expectEqual(@as(usize, 1), result.err.len);
            try std.testing.expectEqualStrings("i32", result.ok[0]);
            try std.testing.expectEqualStrings("i32", result.err[0]);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "registry exposes the pinned stdout stream writer ABI" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:cli/stdout@0.3.0-rc-2025-09-16","member":"write-via-stream","effect":"stream-writer","params":["stream<u8>"],"result":"Result<nil,error-code>","resource":null,"canonical":{"core_params":["i32","i32"],"core_results":["i32"],"completion_params":["i32","i32"],"completion":"task-return","async_import_module":"wasi:cli/stdout@0.3.0-rc-2025-09-16","async_import_name":"[async-lower]write-via-stream","stream":{"element":"u8","new":{"import_name":"[stream-new-0]write-via-stream","core_params":[],"core_results":["i64"]},"cancel_read":{"import_name":"[stream-cancel-read-0]write-via-stream","core_params":["i32"],"core_results":["i32"]},"cancel_write":{"import_name":"[stream-cancel-write-0]write-via-stream","core_params":["i32"],"core_results":["i32"]},"drop_readable":{"import_name":"[stream-drop-readable-0]write-via-stream","core_params":["i32"],"core_results":[]},"drop_writable":{"import_name":"[stream-drop-writable-0]write-via-stream","core_params":["i32"],"core_results":[]},"read":{"import_name":"[async-lower][stream-read-0]write-via-stream","core_params":["i32","i32","i32"],"core_results":["i32"]},"write":{"import_name":"[async-lower][stream-write-0]write-via-stream","core_params":["i32","i32","i32"],"core_results":["i32"]}}},"wit":{"package":"wasi:cli@0.3.0-rc-2025-09-16","interface":"stdout","operation":"write-via-stream","world":"service","parameter":"data"}}
        \\]}
    ;
    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:cli/stdout@0.3.0-rc-2025-09-16", "write-via-stream") orelse return error.TestUnexpectedResult;
    const shape = lowering_shape(descriptor) orelse return error.TestUnexpectedResult;
    switch (shape) {
        .stream_writer => |writer| {
            try std.testing.expectEqualStrings("u8", writer.element);
            try std.testing.expectEqualStrings("[stream-new-0]write-via-stream", writer.new.import_name);
            try std.testing.expectEqualStrings("[async-lower][stream-write-0]write-via-stream", writer.write.import_name);
            try std.testing.expectEqual(@as(usize, 3), writer.write.core_params.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "checked-in registry exposes the pinned stdout stream writer descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("wasi:cli/stdout@0.3.0-rc-2025-09-16", "write-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.completion_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[1]);
    try std.testing.expect(lowering_shape(descriptor) != null);
}

test "scalar Result lowering rejects multiword and non-scalar source arms" {
    const multiword = Descriptor{
        .locator = "test:result@0.1.0",
        .member = "run",
        .effect = "async",
        .params = &.{"i32"},
        .result = "Result<i32,i32>",
        .resource = null,
        .wit_sha256 = null,
        .canonical = .{
            .core_params = &.{"i32"},
            .core_results = &.{"i32"},
            .completion_params = &.{ "i32", "i32", "i32", "i32" },
            .completion = "task-return",
            .result_payload = .{ .tag = "i32", .ok = &.{ "i32", "i32" }, .err = &.{"i32"} },
            .async_import_module = "test:result/run@0.1.0",
            .async_import_name = "[async-lower]run",
        },
        .wit = .{ .package = "test:result@0.1.0", .interface = "result", .operation = "run", .world = "probe", .parameter = "value" },
    };
    try std.testing.expect(lowering_shape(multiword) == null);

    var non_scalar = multiword;
    non_scalar.result = "Result<text,i32>";
    non_scalar.canonical.result_payload = .{ .tag = "i32", .ok = &.{"i32"}, .err = &.{"i32"} };
    non_scalar.canonical.completion_params = &.{ "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(non_scalar) == null);
}

test "scalar Result lowering rejects a source-to-core scalar mismatch" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    var descriptor = registry.find("do:result-probe@0.1.0", "run") orelse return error.TestUnexpectedResult;
    descriptor.params = &.{"u8"};
    descriptor.result = "Result<u8,u8>";
    descriptor.canonical.core_params = &.{ "i64", "i32" };
    try std.testing.expect(lowering_shape(descriptor) == null);
    try std.testing.expectEqualStrings("i32", source_scalar_core_type("u8").?);
    try std.testing.expectEqualStrings("i32", source_scalar_core_type("bool").?);
    try std.testing.expectEqualStrings("i64", source_scalar_core_type("u64").?);
}

test "generic record metadata parses scalar and text source fields" {
    const json =
        \\{"name":"probe-entry","byte_size":16,"fields":[
        \\  {"name":"id","core_type":"i32","offset":0},
        \\  {"name":"label-ptr","core_type":"i32","offset":4},
        \\  {"name":"label-len","core_type":"i32","offset":8}
        \\],"source_fields":[
        \\  {"name":"id","source_type":"u32","storage":["id"]},
        \\  {"name":"label","source_type":"string","storage":["label-ptr","label-len"]}
        \\]}
    ;
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
    defer parsed.deinit();
    const layout = try parse_record_layout(std.testing.allocator, parsed.value);
    defer free_record_layout(std.testing.allocator, layout);

    try std.testing.expectEqual(@as(u32, 16), layout.byte_size);
    try std.testing.expectEqual(@as(usize, 2), layout.source_fields.len);
    try std.testing.expectEqualStrings("u32", layout.source_fields[0].source_type);
    try std.testing.expectEqualStrings("id", layout.source_fields[0].storage[0]);
    try std.testing.expectEqualStrings("string", layout.source_fields[1].source_type);
    try std.testing.expectEqual(@as(usize, 2), layout.source_fields[1].storage.len);
    try std.testing.expectEqualStrings("label-ptr", layout.source_fields[1].storage[0]);
    try std.testing.expectEqualStrings("label-len", layout.source_fields[1].storage[1]);
}

test "generic record metadata rejects invalid source encodings" {
    const invalid_layouts = [_][]const u8{
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"ptr\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[{\"name\":\"label\",\"source_type\":\"string\",\"storage\":[\"ptr\"]}]}",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"id\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[{\"name\":\"value\",\"source_type\":\"u32\",\"storage\":[\"id\"]},{\"name\":\"value\",\"source_type\":\"u32\",\"storage\":[\"id\"]}]}",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"items\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[{\"name\":\"items\",\"source_type\":\"list<u8>\",\"storage\":[\"items\"]}]}",
    };
    for (invalid_layouts) |json| {
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidP3AsyncManifest, parse_record_layout(std.testing.allocator, parsed.value));
    }
}

test "generic record resource metadata parses an owned resource field" {
    const json = "{\"name\":\"resource-entry\",\"byte_size\":8,\"fields\":[{\"name\":\"id\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"id\",\"source_type\":\"u32\",\"storage\":[\"id\"]},{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]}";
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
    defer parsed.deinit();
    const layout = try parse_record_layout(std.testing.allocator, parsed.value);
    defer free_record_layout(std.testing.allocator, layout);

    try std.testing.expectEqual(@as(usize, 2), layout.source_fields.len);
    const ticket = layout.source_fields[1];
    try std.testing.expectEqual(RecordOwnership.own, ticket.ownership);
    try std.testing.expectEqualStrings("ticket", ticket.resource.?);
    try std.testing.expectEqualStrings("[resource-drop]ticket", ticket.drop_import.?);
}

test "generic record resource metadata parses multiple owned resource fields" {
    const json = "{\"name\":\"resource-entry\",\"byte_size\":12,\"fields\":[{\"name\":\"id\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"left\",\"core_type\":\"i32\",\"offset\":4},{\"name\":\"right\",\"core_type\":\"i32\",\"offset\":8}],\"source_fields\":[{\"name\":\"id\",\"source_type\":\"u32\",\"storage\":[\"id\"]},{\"name\":\"left\",\"source_type\":\"ticket\",\"storage\":[\"left\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"},{\"name\":\"right\",\"source_type\":\"ticket\",\"storage\":[\"right\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]}";
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
    defer parsed.deinit();
    const layout = try parse_record_layout(std.testing.allocator, parsed.value);
    defer free_record_layout(std.testing.allocator, layout);

    try std.testing.expectEqual(@as(usize, 3), layout.source_fields.len);
    try std.testing.expectEqual(RecordOwnership.own, layout.source_fields[1].ownership);
    try std.testing.expectEqual(RecordOwnership.own, layout.source_fields[2].ownership);
    try std.testing.expectEqualStrings("ticket", layout.source_fields[1].resource.?);
    try std.testing.expectEqualStrings("ticket", layout.source_fields[2].resource.?);
}

test "generic record resource metadata rejects unsafe ownership shapes" {
    const invalid_layouts = [_][]const u8{
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"borrow\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]} ",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\"}]} ",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i64\",\"offset\":4}],\"source_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]} ",
        "{\"name\":\"entry\",\"byte_size\":12,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]wrong\"}]} ",
    };
    for (invalid_layouts) |json| {
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidP3AsyncManifest, parse_record_layout(std.testing.allocator, parsed.value));
    }
}

fn expect_nested_owned_path(
    root: RecordSourceField,
    depth: usize,
    root_name: []const u8,
    root_type: []const u8,
    storage_name: []const u8,
) !void {
    try std.testing.expectEqualStrings(root_name, root.name);
    try std.testing.expectEqualStrings(root_type, root.source_type);
    try std.testing.expectEqual(@as(usize, 0), root.storage.len);
    try std.testing.expectEqual(RecordOwnership.none, root.ownership);
    try std.testing.expect(root.resource == null);
    try std.testing.expect(root.drop_import == null);
    const path = root.nested_path orelse return error.TestExpectedEqual;
    try std.testing.expectEqual(depth - 1, path.segments.len);
    for (path.segments, 0..) |segment, index| {
        const level = index + 1;
        const expected_name = try std.fmt.allocPrint(std.testing.allocator, "level-{d}", .{level});
        defer std.testing.allocator.free(expected_name);
        const expected_type = try std.fmt.allocPrint(std.testing.allocator, "level-{d}-entry", .{level});
        defer std.testing.allocator.free(expected_type);
        try std.testing.expectEqualStrings(expected_name, segment.name);
        try std.testing.expectEqualStrings(expected_type, segment.source_type);
    }
    try std.testing.expectEqualStrings("ticket", path.leaf.name);
    try std.testing.expectEqualStrings("ticket", path.leaf.source_type);
    try std.testing.expectEqualStrings(storage_name, path.leaf.storage_name);
    try std.testing.expectEqualStrings("ticket", path.leaf.resource);
    try std.testing.expectEqualStrings("[resource-drop]ticket", path.leaf.drop_import);
}

test "generic record resource metadata rejects unsafe nested ownership shapes" {
    const invalid_layouts = [_][]const u8{
        "{\"name\":\"entry\",\"byte_size\":4,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[{\"name\":\"inner\",\"source_type\":\"inner-entry\",\"storage\":[],\"nested_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"borrow\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]}]}",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"left\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"right\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"inner\",\"source_type\":\"inner-entry\",\"storage\":[],\"nested_fields\":[{\"name\":\"left\",\"source_type\":\"ticket\",\"storage\":[\"left\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"},{\"name\":\"right\",\"source_type\":\"ticket\",\"storage\":[\"right\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]}]}",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"id\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"inner\",\"source_type\":\"inner-entry\",\"storage\":[],\"nested_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]},{\"name\":\"id\",\"source_type\":\"u32\",\"storage\":[\"id\"]}]}",
        "{\"name\":\"entry\",\"byte_size\":8,\"fields\":[{\"name\":\"left-ticket\",\"core_type\":\"i32\",\"offset\":0},{\"name\":\"right-ticket\",\"core_type\":\"i32\",\"offset\":4}],\"source_fields\":[{\"name\":\"left\",\"source_type\":\"left-entry\",\"storage\":[],\"nested_fields\":[{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"left-ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}]},{\"name\":\"right\",\"source_type\":\"right-entry\",\"storage\":[],\"nested_fields\":[{\"name\":\"left\",\"source_type\":\"left-entry\",\"storage\":[],\"nested_fields\":[]}]}]}",
    };
    for (invalid_layouts) |json| {
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidP3AsyncManifest, parse_record_layout(std.testing.allocator, parsed.value));
    }
}

const NestedOwnedLayoutTestCase = enum {
    valid,
    missing_leaf,
    branching_node,
    extra_owned_leaf,
    borrowed_leaf,
    repeated_storage,
    invalid_leaf_metadata,
    invalid_segment_metadata,
};

fn nested_owned_record_layout_json(
    allocator: std.mem.Allocator,
    depth: usize,
    test_case: NestedOwnedLayoutTestCase,
) ![]u8 {
    if (depth == 0) return error.InvalidDepth;
    var json = std.ArrayList(u8).empty;
    errdefer json.deinit(allocator);

    try json.appendSlice(allocator, "{\"name\":\"resource-entry\",\"byte_size\":4,\"fields\":[{\"name\":\"ticket\",\"core_type\":\"i32\",\"offset\":0}],\"source_fields\":[");
    if (test_case == .repeated_storage) {
        try append_nested_owned_path_json(allocator, &json, "left", "left-entry", depth, .valid);
        try json.append(allocator, ',');
        try append_nested_owned_path_json(allocator, &json, "right", "right-entry", depth, .valid);
    } else {
        try append_nested_owned_path_json(allocator, &json, "inner", "inner-entry", depth, test_case);
    }
    try json.appendSlice(allocator, "]}");
    return json.toOwnedSlice(allocator);
}

fn append_nested_owned_path_json(
    allocator: std.mem.Allocator,
    json: *std.ArrayList(u8),
    root_name: []const u8,
    root_type: []const u8,
    depth: usize,
    test_case: NestedOwnedLayoutTestCase,
) !void {
    const root = try std.fmt.allocPrint(allocator, "{{\"name\":\"{s}\",\"source_type\":\"{s}\",\"storage\":[],\"nested_fields\":[", .{ root_name, root_type });
    defer allocator.free(root);
    try json.appendSlice(allocator, root);
    for (0..depth - 1) |index| {
        const name = try std.fmt.allocPrint(allocator, "level-{d}", .{index + 1});
        defer allocator.free(name);
        const source_type = if (test_case == .invalid_segment_metadata and index == 0)
            try allocator.dupe(u8, "")
        else
            try std.fmt.allocPrint(allocator, "level-{d}-entry", .{index + 1});
        defer allocator.free(source_type);
        const nested_field = if (test_case == .extra_owned_leaf and index == 0)
            try std.fmt.allocPrint(allocator, "{{\"name\":\"{s}\",\"source_type\":\"{s}\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"", .{ name, source_type })
        else
            try std.fmt.allocPrint(allocator, "{{\"name\":\"{s}\",\"source_type\":\"{s}\",\"storage\":[]", .{ name, source_type });
        defer allocator.free(nested_field);
        try json.appendSlice(allocator, nested_field);
        try json.appendSlice(allocator, ",\"nested_fields\":[");
    }
    if (test_case == .missing_leaf) {
        try json.appendSlice(allocator, "{\"name\":\"missing\",\"source_type\":\"missing-entry\",\"storage\":[],\"nested_fields\":[]}");
    } else {
        const ownership = if (test_case == .borrowed_leaf) "borrow" else "own";
        const drop_import = if (test_case == .invalid_leaf_metadata) "[resource-drop]other" else "[resource-drop]ticket";
        const leaf = try std.fmt.allocPrint(allocator, "{{\"name\":\"ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"{s}\",\"resource\":\"ticket\",\"drop_import\":\"{s}\"}}", .{ ownership, drop_import });
        defer allocator.free(leaf);
        try json.appendSlice(allocator, leaf);
        if (test_case == .branching_node) {
            try json.appendSlice(allocator, ",{\"name\":\"other-ticket\",\"source_type\":\"ticket\",\"storage\":[\"ticket\"],\"ownership\":\"own\",\"resource\":\"ticket\",\"drop_import\":\"[resource-drop]ticket\"}");
        }
    }
    for (0..depth - 1) |_| try json.appendSlice(allocator, "]}");
    try json.appendSlice(allocator, "]}");
}

test "generic record resource metadata parses single nested owned-resource paths" {
    const depths = [_]usize{ 1, 2, 3, 4, 5, 6, 7, 64, 1024 };
    for (depths) |depth| {
        const json = try nested_owned_record_layout_json(std.testing.allocator, depth, .valid);
        defer std.testing.allocator.free(json);
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        const layout = try parse_record_layout(std.testing.allocator, parsed.value);
        defer free_record_layout(std.testing.allocator, layout);

        try std.testing.expectEqualStrings("resource-entry", layout.name);
        try expect_nested_owned_path(layout.source_fields[0], depth, "inner", "inner-entry", "ticket");
    }
}

test "generic record resource metadata rejects malformed 1024-level nested owned paths" {
    const malformed_cases = [_]NestedOwnedLayoutTestCase{
        .missing_leaf,
        .branching_node,
        .extra_owned_leaf,
        .borrowed_leaf,
        .repeated_storage,
        .invalid_segment_metadata,
        .invalid_leaf_metadata,
    };
    for (malformed_cases) |test_case| {
        const json = try nested_owned_record_layout_json(std.testing.allocator, 1024, test_case);
        defer std.testing.allocator.free(json);
        var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, json, .{});
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidP3AsyncManifest, parse_record_layout(std.testing.allocator, parsed.value));
    }
}

fn parse_invalid_nested_layout_with_allocator(
    allocator: std.mem.Allocator,
    test_case: NestedOwnedLayoutTestCase,
) !void {
    const json = try nested_owned_record_layout_json(allocator, 64, test_case);
    defer allocator.free(json);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    const layout = parse_record_layout(allocator, parsed.value) catch |err| switch (err) {
        error.InvalidP3AsyncManifest => return,
        error.OutOfMemory => return error.OutOfMemory,
    };
    free_record_layout(allocator, layout);
    return error.ExpectedInvalidP3AsyncManifest;
}

test "generic record resource metadata cleans up malformed deep paths after allocation failures" {
    const malformed_cases = [_]NestedOwnedLayoutTestCase{
        .invalid_leaf_metadata,
        .invalid_segment_metadata,
        .repeated_storage,
    };
    for (malformed_cases) |test_case| {
        try std.testing.checkAllAllocationFailures(
            std.testing.allocator,
            parse_invalid_nested_layout_with_allocator,
            .{test_case},
        );
    }
}

test "checked-in registry admits a generic record stream probe" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:record-stream-probe@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("probe-entry", shape.element);
    try std.testing.expectEqualStrings("probe-entry", shape.record_layout.?.name);
    try std.testing.expectEqual(@as(?u32, 0), shape.record_layout.?.field_offset("id"));
    try std.testing.expectEqual(@as(?u32, 4), shape.record_layout.?.field_offset("label-ptr"));
}

test "checked-in registry admits the owned resource record stream probe" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:record-resource-stream-probe@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("resource-entry", shape.element);
    const ticket = shape.record_layout.?.source_fields[1];
    try std.testing.expectEqual(RecordOwnership.own, ticket.ownership);
    try std.testing.expectEqualStrings("ticket", ticket.resource.?);
    try std.testing.expectEqualStrings("[resource-drop]ticket", ticket.drop_import.?);
}

test "checked-in registry admits the multiple owned resource record stream probe" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:record-resource-stream-multi@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("resource-entry", shape.element);
    try std.testing.expectEqual(@as(usize, 3), shape.record_layout.?.source_fields.len);
    try std.testing.expectEqual(RecordOwnership.own, shape.record_layout.?.source_fields[1].ownership);
    try std.testing.expectEqual(RecordOwnership.own, shape.record_layout.?.source_fields[2].ownership);
    try std.testing.expectEqualStrings("ticket", shape.record_layout.?.source_fields[1].resource.?);
    try std.testing.expectEqualStrings("ticket", shape.record_layout.?.source_fields[2].resource.?);
}

test "checked-in registry preserves flat nested owned-resource paths" {
    const cases = [_]struct { descriptor: []const u8, depth: usize }{
        .{ .descriptor = "do:record-resource-stream-nested@0.1.0", .depth = 1 },
        .{ .descriptor = "do:record-resource-stream-nested-two-level@0.1.0", .depth = 2 },
        .{ .descriptor = "do:record-resource-stream-nested-three-level@0.1.0", .depth = 3 },
        .{ .descriptor = "do:record-resource-stream-nested-four-level@0.1.0", .depth = 4 },
        .{ .descriptor = "do:record-resource-stream-nested-five-level@0.1.0", .depth = 5 },
        .{ .descriptor = "do:record-resource-stream-nested-six-level@0.1.0", .depth = 6 },
        .{ .descriptor = "do:record-resource-stream-nested-deep@0.1.0", .depth = 64 },
    };
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    for (cases) |case| {
        const descriptor = registry.find(case.descriptor, "read-via-stream") orelse return error.TestUnexpectedResult;
        const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
            .record_stream_reader => |value| value,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqualStrings("resource-entry", shape.element);
        try std.testing.expectEqual(case.depth - 1, shape.record_layout.?.source_fields[0].nested_path.?.segments.len);
        try std.testing.expectEqualStrings("ticket", shape.record_layout.?.source_fields[0].nested_path.?.leaf.name);
        try std.testing.expectEqualStrings("ticket", shape.record_layout.?.source_fields[0].nested_path.?.leaf.resource);
        try std.testing.expectEqualStrings("ticket", shape.record_layout.?.source_fields[0].nested_path.?.leaf.storage_name);
        try std.testing.expectEqualStrings("[resource-drop]ticket", shape.record_layout.?.source_fields[0].nested_path.?.leaf.drop_import);
        if (case.depth == 64) {
            try std.testing.expectEqualStrings(
                "139cfbe923f2374408fa74d4f2fb2f192c3689245aef183406671b006871b390",
                descriptor.wit_sha256 orelse return error.TestExpectedEqual,
            );
        }
    }
}

test "checked-in registry admits multiple flat nested owned resource paths" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:record-resource-stream-multiple-nested@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("resource-entry", shape.element);
    try std.testing.expectEqual(@as(usize, 2), shape.record_layout.?.source_fields.len);
    const left = shape.record_layout.?.source_fields[0];
    const right = shape.record_layout.?.source_fields[1];
    try std.testing.expectEqualStrings("left-entry", left.source_type);
    try std.testing.expectEqualStrings("right-entry", right.source_type);
    try std.testing.expectEqual(@as(usize, 0), left.nested_path.?.segments.len);
    try std.testing.expectEqual(@as(usize, 0), right.nested_path.?.segments.len);
    try std.testing.expectEqualStrings("left-ticket", left.nested_path.?.leaf.storage_name);
    try std.testing.expectEqualStrings("right-ticket", right.nested_path.?.leaf.storage_name);
}

test "registry parses exact HTTP payload variant descriptors" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:http/client@0.3.0-rc-2025-09-16","member":"send","effect":"async","params":["HttpRequest"],"result":"Result<HttpResponse,HttpError>","resource":"request","canonical":{"core_params":["i32","i32"],"core_results":["i32"],"completion_params":["i32","i32","i32","i64","i32","i32","i32","i32"],"completion":"task-return","error_variants":[
        \\    {"variant":"internal-error","discriminant":38,"byte_size":32,"fields":[{"name":"payload","kind":"optional_string","core_words":["i32","i64","i32"],"offset":16}]},
        \\    {"variant":"DNS-error","discriminant":1,"byte_size":32,"fields":[{"name":"rcode","kind":"optional_string","core_words":["i32","i64","i32"],"offset":16},{"name":"info-code","kind":"optional_u16","core_words":["i32","i32"],"offset":28}]}
        \\  ],"async_import_module":"wasi:http/client@0.3.0-rc-2025-09-16","async_import_name":"[async-lower]send"},"wit":{"package":"wasi:http@0.3.0-rc-2025-09-16","interface":"client","operation":"send","world":"service","parameter":"request"}}
        \\]}
    ;

    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send").?;
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.error_variants.len);
    const internal = descriptor.canonical.error_variants[0];
    try std.testing.expectEqualStrings("internal-error", internal.variant);
    try std.testing.expectEqual(@as(u32, 38), internal.discriminant);
    try std.testing.expectEqual(@as(u32, 32), internal.byte_size);
    try std.testing.expectEqual(@as(usize, 1), internal.fields.len);
    try std.testing.expectEqual(ErrorVariantFieldKind.optional_string, internal.fields[0].kind);
    try std.testing.expectEqual(@as(u32, 16), internal.fields[0].offset);
    try std.testing.expectEqual(@as(usize, 3), internal.fields[0].core_words.len);

    const dns = descriptor.canonical.error_variants[1];
    try std.testing.expectEqualStrings("DNS-error", dns.variant);
    try std.testing.expectEqual(@as(u32, 1), dns.discriminant);
    try std.testing.expectEqual(@as(usize, 2), dns.fields.len);
    try std.testing.expectEqualStrings("rcode", dns.fields[0].name);
    try std.testing.expectEqualStrings("info-code", dns.fields[1].name);
    try std.testing.expectEqual(ErrorVariantFieldKind.optional_u16, dns.fields[1].kind);
    try std.testing.expectEqual(@as(u32, 28), dns.fields[1].offset);
}

test "registry parses the official HTTP scalar and record payload field kinds" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:http/client@0.3.0-rc-2025-09-16","member":"send","effect":"async","params":["HttpRequest"],"result":"Result<HttpResponse,HttpError>","resource":"request","canonical":{"core_params":["i32","i32"],"core_results":["i32"],"completion_params":["i32","i32","i32","i64","i32","i32","i32","i32"],"completion":"task-return","error_variants":[
        \\    {"variant":"HTTP-request-body-size","discriminant":17,"byte_size":32,"fields":[{"name":"size","kind":"optional_u64","core_words":["i32","i64"],"offset":16}]},
        \\    {"variant":"HTTP-request-header-section-size","discriminant":21,"byte_size":32,"fields":[{"name":"size","kind":"optional_u32","core_words":["i32","i32"],"offset":16}]},
        \\    {"variant":"TLS-alert-received","discriminant":14,"byte_size":32,"fields":[{"name":"alert-id","kind":"optional_u8","core_words":["i32","i32"],"offset":16},{"name":"alert-message","kind":"optional_string","core_words":["i32","i64","i32"],"offset":20}]}
        \\  ],"async_import_module":"wasi:http/client@0.3.0-rc-2025-09-16","async_import_name":"[async-lower]send"},"wit":{"package":"wasi:http@0.3.0-rc-2025-09-16","interface":"client","operation":"send","world":"service","parameter":"request"}}
        \\]}
    ;

    var registry = try Registry.load(std.testing.allocator, json);
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:http/client@0.3.0-rc-2025-09-16", "send").?;
    try std.testing.expectEqual(@as(usize, 3), descriptor.canonical.error_variants.len);
    try std.testing.expectEqual(ErrorVariantFieldKind.optional_u64, descriptor.canonical.error_variants[0].fields[0].kind);
    try std.testing.expectEqual(ErrorVariantFieldKind.optional_u32, descriptor.canonical.error_variants[1].fields[0].kind);
    try std.testing.expectEqual(ErrorVariantFieldKind.optional_u8, descriptor.canonical.error_variants[2].fields[0].kind);
}

test "registry rejects malformed HTTP payload variant layout" {
    const json =
        \\{"schema":1,"wit_sha256":"abc","descriptors":[
        \\  {"locator":"wasi:http/client@0.3.0-rc-2025-09-16","member":"send","effect":"async","params":["HttpRequest"],"result":"Result<HttpResponse,HttpError>","resource":"request","canonical":{"core_params":["i32","i32"],"core_results":["i32"],"completion_params":["i32","i32","i32","i64","i32","i32","i32","i32"],"completion":"task-return","error_variants":[{"variant":"internal-error","discriminant":38,"byte_size":32,"fields":[{"name":"payload","kind":"optional_string","core_words":["i32","i64","i32"],"offset":15}]}],"async_import_module":"wasi:http/client@0.3.0-rc-2025-09-16","async_import_name":"[async-lower]send"},"wit":{"package":"wasi:http@0.3.0-rc-2025-09-16","interface":"client","operation":"send","world":"service","parameter":"request"}}
        \\]}
    ;

    try std.testing.expectError(error.InvalidP3AsyncManifest, Registry.load(std.testing.allocator, json));
}

test "checked-in registry admits the measured variant resource stream descriptor" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .variant_resource_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("event", shape.element);
    try std.testing.expectEqual(@as(u32, 0), shape.event.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), shape.event.payload_offset);
    try std.testing.expectEqual(@as(u32, 8), shape.event.byte_size);
    try std.testing.expectEqual(@as(u32, 4), shape.event.alignment);
    try std.testing.expectEqual(@as(usize, 3), shape.event.variants.len);
    try std.testing.expectEqualStrings("ticket", shape.event.variants[0].name);
    try std.testing.expectEqual(@as(u32, 0), shape.event.variants[0].tag);
    try std.testing.expectEqualStrings("own<ticket>", shape.event.variants[0].payload.?);
    try std.testing.expectEqualStrings("idle", shape.event.variants[1].name);
    try std.testing.expectEqual(@as(u32, 1), shape.event.variants[1].tag);
    try std.testing.expect(shape.event.variants[1].payload == null);
    try std.testing.expectEqualStrings("failed", shape.event.variants[2].name);
    try std.testing.expectEqual(@as(u32, 2), shape.event.variants[2].tag);
    try std.testing.expectEqualStrings("error-code", shape.event.variants[2].payload.?);
    try std.testing.expectEqualStrings("[async-lower][stream-read-0]read-via-stream", shape.stream_read.import_name);
    try std.testing.expectEqualStrings("[stream-drop-readable-0]read-via-stream", shape.stream_drop_readable.import_name);
    try std.testing.expectEqualStrings("[async-lower][future-read-1]read-via-stream", shape.future_read.import_name);
    try std.testing.expectEqualStrings("[future-drop-readable-1]read-via-stream", shape.future_drop_readable.import_name);
    try std.testing.expectEqualStrings("[resource-drop]ticket", shape.ticket_drop_import);
}

test "checked-in registry admits the pinned filesystem descriptor get-type ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.get-type") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_get_type => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("Result<descriptor-type,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("i32", shape.tag);
    try std.testing.expectEqualStrings("i32", shape.ok[0]);
    try std.testing.expectEqualStrings("i32", shape.err[0]);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "checked-in registry admits the pinned filesystem descriptor read-via-stream ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.read-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_byte_stream_reader => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("[method]descriptor.read-via-stream", shape.method.import_name);
    try std.testing.expectEqual(@as(usize, 3), shape.method.core_params.len);
    try std.testing.expectEqualStrings("i32", shape.method.core_params[0]);
    try std.testing.expectEqualStrings("i64", shape.method.core_params[1]);
    try std.testing.expectEqualStrings("i32", shape.method.core_params[2]);
    try std.testing.expectEqualStrings("u8", shape.stream.element);
    try std.testing.expectEqualStrings("[async-lower][stream-read-0][method]descriptor.read-via-stream", shape.stream.read.import_name);
    try std.testing.expectEqualStrings("[stream-drop-readable-0][method]descriptor.read-via-stream", shape.stream.drop_readable.import_name);
    try std.testing.expectEqualStrings("[async-lower][future-read-1][method]descriptor.read-via-stream", shape.future.read.?.import_name);
    try std.testing.expectEqualStrings("[future-drop-readable-1][method]descriptor.read-via-stream", shape.future.drop_readable.import_name);
}

test "filesystem descriptor read-via-stream lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.read-via-stream") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{ "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.result = "tuple<stream<u16>,future<result<_,error-code>>>";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.read-via-stream";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor get-flags ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.get-flags") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_get_flags => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("Result<descriptor-flags,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("u8", shape.tag);
    try std.testing.expectEqualStrings("u8", shape.ok[0]);
    try std.testing.expectEqualStrings("u8", shape.err[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.result_payload.?.tag);
    try std.testing.expectEqualStrings("u8", descriptor.canonical.result_area_payload.?.tag);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor get-flags lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.get-flags") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    var area = descriptor.canonical.result_area_payload.?;
    area.ok = &.{"i32"};
    var canonical = descriptor.canonical;
    canonical.result_area_payload = area;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor sync ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.sync") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_sync => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("Result<nil,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("i32", shape.tag);
    try std.testing.expectEqual(@as(usize, 0), shape.ok.len);
    try std.testing.expectEqualStrings("i32", shape.err[0]);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor sync lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.sync") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.sync-drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    var payload = descriptor.canonical.result_payload.?;
    payload.ok = &.{"i32"};
    var canonical = descriptor.canonical;
    canonical.result_payload = payload;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor set-size ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.set-size") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_set_size => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("filesize", shape.size);
    try std.testing.expectEqualStrings("Result<nil,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("i32", shape.tag);
    try std.testing.expectEqual(@as(usize, 0), shape.ok.len);
    try std.testing.expectEqualStrings("i32", shape.err[0]);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "checked-in registry admits the pinned filesystem descriptor write-via-stream ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.write-via-stream") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_byte_stream_writer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("filesize", shape.offset);
    try std.testing.expectEqualStrings("Result<nil,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("u8", shape.stream.element);
    try std.testing.expectEqualStrings("[async-lower][method]descriptor.write-via-stream", shape.method.import_name);
    try std.testing.expectEqualStrings("[async-lower][stream-write-0][method]descriptor.write-via-stream", shape.stream.write.import_name);
    try std.testing.expectEqualStrings("[stream-drop-writable-0][method]descriptor.write-via-stream", shape.stream.drop_writable.import_name);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor write-via-stream lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.write-via-stream") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.member = "descriptor.read-via-stream";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.params = &.{ "descriptor", "filesize", "stream<u8>" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.params = &.{ "descriptor", "stream<u32>", "filesize" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.result = "Result<u32,error-code>";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.completion = "result-area";
    try std.testing.expect(lowering_shape(drifted) == null);

    var stream = descriptor.canonical.stream.?;
    stream.write.import_name = "[async-lower][stream-write-0]drifted";
    var canonical = descriptor.canonical;
    canonical.stream = stream;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "filesystem descriptor set-size lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.set-size") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{ "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.set-size-drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    var payload = descriptor.canonical.result_payload.?;
    payload.ok = &.{"i32"};
    var canonical = descriptor.canonical;
    canonical.result_payload = payload;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor advise ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.advise") orelse return error.TestUnexpectedResult;
    const lowering = lowering_shape(descriptor) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("filesystem_advise", @tagName(lowering));
    const shape = switch (lowering) {
        .filesystem_advise => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("async", descriptor.effect);
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("filesize", shape.offset);
    try std.testing.expectEqualStrings("filesize", shape.length);
    try std.testing.expectEqualStrings("advice", shape.advice);
    try std.testing.expectEqualStrings("Result<nil,error-code>", descriptor.result);
    try std.testing.expectEqualStrings("task-return", descriptor.canonical.completion);
    try std.testing.expectEqual(@as(usize, 5), descriptor.canonical.core_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[0]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.core_params[1]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.core_params[2]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[3]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_params[4]);
    try std.testing.expectEqual(@as(usize, 1), descriptor.canonical.core_results.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.core_results[0]);
    try std.testing.expectEqual(@as(usize, 2), descriptor.canonical.completion_params.len);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[0]);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[1]);
    const payload = descriptor.canonical.result_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("i32", payload.tag);
    try std.testing.expectEqual(@as(usize, 0), payload.ok.len);
    try std.testing.expectEqual(@as(usize, 1), payload.err.len);
    try std.testing.expectEqualStrings("i32", payload.err[0]);
    try std.testing.expectEqualStrings("i32", shape.tag);
    try std.testing.expectEqual(@as(usize, 0), shape.ok.len);
    try std.testing.expectEqual(@as(usize, 1), shape.err.len);
    try std.testing.expectEqualStrings("i32", shape.err[0]);
    try std.testing.expectEqualStrings("wasi:filesystem@0.3.0-rc-2025-09-16", descriptor.wit.package);
    try std.testing.expectEqualStrings("types", descriptor.wit.interface);
    try std.testing.expectEqualStrings("descriptor.advise", descriptor.wit.operation);
    try std.testing.expectEqualStrings("[async-lower][method]descriptor.advise", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor advise lowering rejects ABI and WIT drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.advise") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{ "i32", "i64", "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.core_results = &.{};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.completion_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.advise-drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit.package = "wasi:filesystem-drift@0.3.0-rc-2025-09-16";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit.interface = "drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit.operation = "descriptor.sync";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.locator = "wasi:filesystem/types@0.3.0";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.member = "descriptor.sync";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.effect = "sync";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.params = &.{ "descriptor", "filesize", "advice", "filesize" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.params = &.{ "descriptor", "u64", "filesize", "advice" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.resource = "descriptor";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.result = "Result<nil,filesystem-error>";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.completion = "callback";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_module = "wasi:filesystem/types@0.3.0";
    try std.testing.expect(lowering_shape(drifted) == null);

    var payload = descriptor.canonical.result_payload.?;
    payload.tag = "i64";
    var canonical = descriptor.canonical;
    canonical.result_payload = payload;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    payload = descriptor.canonical.result_payload.?;
    payload.err = &.{};
    canonical = descriptor.canonical;
    canonical.result_payload = payload;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit.world = "probe";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit.parameter = "descriptor";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor sync-data ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.sync-data") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_sync_data => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("Result<nil,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("i32", shape.tag);
    try std.testing.expectEqual(@as(usize, 0), shape.ok.len);
    try std.testing.expectEqualStrings("i32", shape.err[0]);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor sync-data lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.sync-data") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.sync-data-drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    var payload = descriptor.canonical.result_payload.?;
    payload.ok = &.{"i32"};
    var canonical = descriptor.canonical;
    canonical.result_payload = payload;
    drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor metadata-hash ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.metadata-hash") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_metadata_hash => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("Result<metadata-hash-value,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("metadata-hash-value", shape.record_layout.name);
    try std.testing.expectEqual(@as(u32, 16), shape.record_layout.byte_size);
    try std.testing.expectEqualStrings("lower", shape.record_layout.fields[0].name);
    try std.testing.expectEqualStrings("i64", shape.record_layout.fields[0].core_type);
    try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
    try std.testing.expectEqualStrings("upper", shape.record_layout.fields[1].name);
    try std.testing.expectEqualStrings("i64", shape.record_layout.fields[1].core_type);
    try std.testing.expectEqual(@as(u32, 8), shape.record_layout.fields[1].offset);
    try std.testing.expectEqualStrings("i32", descriptor.canonical.completion_params[0]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.completion_params[1]);
    try std.testing.expectEqualStrings("i64", descriptor.canonical.completion_params[2]);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
}

test "filesystem descriptor metadata-hash lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.metadata-hash") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    var canonical = descriptor.canonical;
    canonical.completion_params = &.{ "i32", "i32", "i64" };
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    canonical = descriptor.canonical;
    canonical.record_layout = null;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor metadata-hash-at ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.metadata-hash-at") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_metadata_hash_at => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("path-flags", shape.path_flags);
    try std.testing.expectEqualStrings("string", shape.path);
    try std.testing.expectEqualStrings("Result<metadata-hash-value,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("metadata-hash-value", shape.record_layout.name);
    try std.testing.expectEqual(@as(u32, 16), shape.record_layout.byte_size);
    try std.testing.expectEqualStrings("[async-lower][method]descriptor.metadata-hash-at", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
    try std.testing.expectEqual(@as(usize, 5), descriptor.canonical.core_params.len);
    try std.testing.expectEqual(@as(usize, 3), descriptor.canonical.completion_params.len);
}

test "filesystem descriptor metadata-hash-at lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.metadata-hash-at") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{ "i32", "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    var layout = descriptor.canonical.record_layout.?;
    var fields = [_]RecordField{ layout.fields[1], layout.fields[0] };
    layout.fields = &fields;
    var canonical = descriptor.canonical;
    canonical.record_layout = layout;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.metadata-hash-at-drift";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "checked-in registry admits the pinned filesystem descriptor stat-at ABI" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.stat-at") orelse return error.TestUnexpectedResult;
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .filesystem_stat_at => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("descriptor", shape.receiver);
    try std.testing.expectEqualStrings("path-flags", shape.path_flags);
    try std.testing.expectEqualStrings("string", shape.path);
    try std.testing.expectEqualStrings("Result<descriptor-stat,error-code>", shape.source_result);
    try std.testing.expectEqualStrings("descriptor-stat", shape.record_layout.name);
    try std.testing.expectEqual(@as(u32, 96), shape.record_layout.byte_size);
    try std.testing.expectEqualStrings("[async-lower][method]descriptor.stat-at", descriptor.canonical.async_import_name);
    try std.testing.expectEqualStrings("[resource-drop]descriptor", shape.resource_drop_import);
    try std.testing.expectEqual(@as(usize, 5), descriptor.canonical.core_params.len);
    try std.testing.expectEqual(@as(usize, 13), descriptor.canonical.completion_params.len);
}

test "filesystem descriptor stat-at lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.stat-at") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{ "i32", "i32", "i32", "i32" };
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    var canonical = descriptor.canonical;
    canonical.record_layout = null;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower][method]descriptor.stat-at-drift";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "filesystem descriptor get-type lowering rejects ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("wasi:filesystem/types@0.3.0-rc-2025-09-16", "descriptor.get-type") orelse return error.TestUnexpectedResult;

    var drifted = descriptor;
    drifted.canonical.core_params = &.{"i32"};
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.canonical.async_import_name = "[async-lower]descriptor.get-type-drift";
    try std.testing.expect(lowering_shape(drifted) == null);

    drifted = descriptor;
    drifted.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects a drifted event tag" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var event = descriptor.canonical.event_layout.?;
    var variants: [3]VariantEventBranch = .{ event.variants[0], event.variants[1], event.variants[2] };
    variants[0].tag = 7;
    event.variants = &variants;
    var canonical = descriptor.canonical;
    canonical.event_layout = event;
    var drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects a drifted payload offset" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var event = descriptor.canonical.event_layout.?;
    event.payload_offset = 8;
    var canonical = descriptor.canonical;
    canonical.event_layout = event;
    var drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects a missing event branch" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var event = descriptor.canonical.event_layout.?;
    var variants: [2]VariantEventBranch = .{ event.variants[0], event.variants[1] };
    event.variants = &variants;
    var canonical = descriptor.canonical;
    canonical.event_layout = event;
    var drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects duplicate event tags" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var event = descriptor.canonical.event_layout.?;
    var variants: [3]VariantEventBranch = .{ event.variants[0], event.variants[1], event.variants[2] };
    variants[1].tag = variants[0].tag;
    event.variants = &variants;
    var canonical = descriptor.canonical;
    canonical.event_layout = event;
    var drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects a drifted stream drop import" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var stream = descriptor.canonical.variant_stream.?;
    var drop_readable = stream.drop_readable;
    drop_readable.import_name = "[wrong]stream-drop";
    stream.drop_readable = drop_readable;
    var canonical = descriptor.canonical;
    canonical.variant_stream = stream;
    var drifted = descriptor;
    drifted.canonical = canonical;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "variant resource stream lowering rejects a drifted WIT result shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:variant-resource-stream-canonical@0.1.0", "read-via-stream") orelse return error.TestUnexpectedResult;
    var drifted = descriptor;
    drifted.result = "tuple<stream<u8>,future<result<_,error-code>>>";
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "batched list resource producer descriptor admits only its fixed two-batch shape" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-batched-list-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("record-resource-list-stream-batched-producer", descriptor.effect);
    const producer = descriptor.canonical.producer orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(@as(u32, 2), producer.batch_count.?);
    try std.testing.expectEqual(@as(usize, 2), producer.batch_lengths.?.len);
    try std.testing.expectEqual(@as(u32, 2), producer.batch_lengths.?[0]);
    try std.testing.expectEqual(@as(u32, 1), producer.batch_lengths.?[1]);
    try std.testing.expectEqualStrings("u32", producer.runtime_mode_param.?);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_list_stream_batched_producer => |shape| {
            try std.testing.expectEqual(@as(u32, 2), shape.list_layout.max_items);
            try std.testing.expectEqualStrings("batched-list-producer", descriptor.wit.world);
        },
        else => return error.TestUnexpectedResult,
    }

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_world = descriptor;
    wrong_world.wit.world = "dynamic-list-producer";
    try std.testing.expect(lowering_shape(wrong_world) == null);

    var wrong_count = descriptor;
    wrong_count.canonical.producer.?.batch_count = 3;
    try std.testing.expect(lowering_shape(wrong_count) == null);

    var wrong_lengths = descriptor;
    var lengths = [_]u32{ 1, 2 };
    wrong_lengths.canonical.producer.?.batch_lengths = &lengths;
    try std.testing.expect(lowering_shape(wrong_lengths) == null);

    var wrong_stride = descriptor;
    wrong_stride.canonical.list_resource_layout.?.element_stride = 8;
    try std.testing.expect(lowering_shape(wrong_stride) == null);

    var wrong_offset = descriptor;
    wrong_offset.canonical.list_resource_layout.?.ticket_offset = 4;
    try std.testing.expect(lowering_shape(wrong_offset) == null);

    var missing_drop = descriptor;
    missing_drop.canonical.producer.?.resource_drop_import = "";
    try std.testing.expect(lowering_shape(missing_drop) == null);

    var borrowed_field = descriptor.canonical.record_layout.?.source_fields[0];
    borrowed_field.ownership = .borrow;
    var borrowed_layout = descriptor.canonical.record_layout.?;
    borrowed_layout.source_fields = &.{borrowed_field};
    var borrowed = descriptor;
    borrowed.canonical.record_layout = borrowed_layout;
    try std.testing.expect(lowering_shape(borrowed) == null);

    var unknown_locator = descriptor;
    unknown_locator.locator = "do:unknown-batched-producer@0.1.0";
    try std.testing.expect(lowering_shape(unknown_locator) == null);

    var unbounded = descriptor;
    unbounded.canonical.producer.?.batch_lengths = null;
    try std.testing.expect(lowering_shape(unbounded) == null);

    var count_bearing = descriptor;
    count_bearing.canonical.producer.?.runtime_count_param = "u32";
    try std.testing.expect(lowering_shape(count_bearing) == null);

    var wrong_mode_type = descriptor;
    wrong_mode_type.canonical.producer.?.runtime_mode_param = "u64";
    try std.testing.expect(lowering_shape(wrong_mode_type) == null);
}

test "owned record producer descriptor is pinned before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(
        "6c1406962ee4c4e3eec5b3b4a866acfd1d8eb6ee159ce5b4077df113063d1ace",
        descriptor.wit_sha256.?,
    );
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .owned_record_stream_producer => |shape| {
            try std.testing.expectEqualStrings("resource-entry", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "mixed owned record producer descriptor is admitted before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-mixed-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_mixed_stream_producer => |shape| {
            try std.testing.expectEqualStrings("mixed-entry", shape.element);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.alignment);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(usize, 2), shape.record_layout.source_fields.len);
            try std.testing.expectEqual(RecordOwnership.none, shape.record_layout.source_fields[0].ownership);
            try std.testing.expectEqual(RecordOwnership.own, shape.record_layout.source_fields[1].ownership);
            try std.testing.expectEqualStrings("[resource-drop]ticket", shape.record_layout.source_fields[1].drop_import.?);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "owned record producer lowering rejects descriptor drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_element = descriptor;
    var params = [_][]const u8{"stream<list<resource-entry>>"};
    wrong_element.params = &params;
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_byte_size = descriptor;
    wrong_byte_size.canonical.record_layout.?.byte_size = 8;
    try std.testing.expect(lowering_shape(wrong_byte_size) == null);

    var borrowed_field = descriptor.canonical.record_layout.?.source_fields[0];
    borrowed_field.ownership = .borrow;
    var borrowed_layout = descriptor.canonical.record_layout.?;
    borrowed_layout.source_fields = &.{borrowed_field};
    var borrowed = descriptor;
    borrowed.canonical.record_layout = borrowed_layout;
    try std.testing.expect(lowering_shape(borrowed) == null);

    var wrong_import = descriptor;
    wrong_import.canonical.async_import_name = "[async-lower]consume-via-stream-drift";
    try std.testing.expect(lowering_shape(wrong_import) == null);

    var wrong_completion = descriptor;
    wrong_completion.canonical.completion = "result-area";
    try std.testing.expect(lowering_shape(wrong_completion) == null);

    const neighboring = registry.find(
        "do:g6-2-c-min-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expect(lowering_shape(neighboring) != null);
}

test "owned record pair producer descriptor is pinned before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-pair-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(
        "89345a5213936735d7f065cd54ed42b83d159b80305a1a900ae00df2e811704d",
        descriptor.wit_sha256.?,
    );
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_pair_stream_producer => |shape| {
            try std.testing.expectEqualStrings("resource-pair", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(usize, 2), shape.record_layout.fields.len);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parameterized owned record pair producer descriptor is pinned before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-pair-parameterized-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(
        "e7abd3cf7b7543325865a0b4be4b32ae50a2470ac5083169250719f89b7ce53a",
        descriptor.wit_sha256.?,
    );
    try std.testing.expectEqualStrings("record-resource-pair-parameterized-stream-producer", descriptor.effect);
    try std.testing.expectEqualStrings("stream<resource-pair>", descriptor.params[0]);
    try std.testing.expectEqualStrings("Result<nil,error-code>", descriptor.result);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_pair_parameterized_stream_producer => |shape| {
            try std.testing.expectEqualStrings("resource-pair", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(usize, 2), shape.record_layout.fields.len);
            try std.testing.expectEqual(@as(u32, 0), shape.record_layout.fields[0].offset);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
            try std.testing.expectEqualStrings("u32", shape.producer.runtime_mode_param);
            try std.testing.expectEqualStrings("u32", shape.producer.left_seed_param);
            try std.testing.expectEqualStrings("u32", shape.producer.right_seed_param);
            try std.testing.expectEqual(@as(usize, 3), shape.producer.producer_core_params.len);
            try std.testing.expectEqual(@as(usize, 1), shape.producer.producer_core_results.len);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "parameterized owned record pair producer lowering rejects descriptor and ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-pair-parameterized-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_world = descriptor;
    wrong_world.wit.world = "owned-record-pair-producer";
    try std.testing.expect(lowering_shape(wrong_world) == null);

    var wrong_element = descriptor;
    var params = [_][]const u8{"stream<resource-entry>"};
    wrong_element.params = &params;
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_layout = descriptor;
    var fields = [_]RecordField{
        wrong_layout.canonical.record_layout.?.fields[0],
        wrong_layout.canonical.record_layout.?.fields[1],
    };
    fields[1].offset = 8;
    var layout = wrong_layout.canonical.record_layout.?;
    layout.fields = &fields;
    wrong_layout.canonical.record_layout = layout;
    try std.testing.expect(lowering_shape(wrong_layout) == null);

    var wrong_seed_type = descriptor;
    wrong_seed_type.canonical.parameterized_owned_record_pair_producer.?.right_seed_param = "u64";
    try std.testing.expect(lowering_shape(wrong_seed_type) == null);

    var wrong_source_arity = descriptor;
    var producer_params = [_][]const u8{ "i32", "i32" };
    wrong_source_arity.canonical.parameterized_owned_record_pair_producer.?.producer_core_params = &producer_params;
    try std.testing.expect(lowering_shape(wrong_source_arity) == null);

    var wrong_stream_write = descriptor;
    wrong_stream_write.canonical.stream.?.write.import_name = "[async-lower][stream-write-0]drift";
    try std.testing.expect(lowering_shape(wrong_stream_write) == null);
}

test "owned record pair producer lowering rejects descriptor and ownership drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find(
        "do:g6-2-owned-record-pair-producer@0.1.0",
        "consume-via-stream",
    ) orelse return error.TestUnexpectedResult;

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);

    var wrong_element = descriptor;
    var params = [_][]const u8{"stream<resource-entry>"};
    wrong_element.params = &params;
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_offset = descriptor;
    var fields = [_]RecordField{
        wrong_offset.canonical.record_layout.?.fields[0],
        wrong_offset.canonical.record_layout.?.fields[1],
    };
    fields[1].offset = 8;
    var layout = wrong_offset.canonical.record_layout.?;
    layout.fields = &fields;
    wrong_offset.canonical.record_layout = layout;
    try std.testing.expect(lowering_shape(wrong_offset) == null);

    var borrowed = descriptor;
    var source_fields = [_]RecordSourceField{
        borrowed.canonical.record_layout.?.source_fields[0],
        borrowed.canonical.record_layout.?.source_fields[1],
    };
    source_fields[1].ownership = .borrow;
    layout = borrowed.canonical.record_layout.?;
    layout.source_fields = &source_fields;
    borrowed.canonical.record_layout = layout;
    try std.testing.expect(lowering_shape(borrowed) == null);

    var wrong_import = descriptor;
    wrong_import.canonical.stream.?.write.import_name = "[async-lower][stream-write-0]drift";
    try std.testing.expect(lowering_shape(wrong_import) == null);

    var wrong_locator = descriptor;
    wrong_locator.locator = "do:unregistered-pair-producer@0.1.0";
    try std.testing.expect(lowering_shape(wrong_locator) == null);
}

test "owned record triple producer descriptor is pinned before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-owned-record-triple-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("73fd57dc8f34f13023b48f2b82e439b212eab52192886f0d07a37d86e63658b1", descriptor.wit_sha256.?);
    switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .record_resource_triple_stream_producer => |shape| {
            try std.testing.expectEqualStrings("resource-triple", shape.element);
            try std.testing.expectEqual(@as(usize, 0), shape.stream_index);
            try std.testing.expectEqual(@as(u32, 12), shape.record_layout.byte_size);
            try std.testing.expectEqual(@as(usize, 3), shape.record_layout.fields.len);
            try std.testing.expectEqual(@as(u32, 4), shape.record_layout.fields[1].offset);
            try std.testing.expectEqual(@as(u32, 8), shape.record_layout.fields[2].offset);
            try std.testing.expectEqual(@as(u32, 1), shape.producer.stream_capacity);
        },
        else => return error.TestUnexpectedResult,
    }
}

test "owned record triple producer lowering rejects descriptor and ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-owned-record-triple-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);
    var wrong_package = descriptor;
    wrong_package.wit.package = "do:wrong@0.1.0";
    try std.testing.expect(lowering_shape(wrong_package) == null);
    var wrong_world = descriptor;
    wrong_world.wit.world = "wrong-world";
    try std.testing.expect(lowering_shape(wrong_world) == null);
    var wrong_element = descriptor;
    wrong_element.params = &.{"stream<resource-pair>"};
    try std.testing.expect(lowering_shape(wrong_element) == null);
    var wrong_size = descriptor;
    wrong_size.canonical.record_layout.?.byte_size = 16;
    try std.testing.expect(lowering_shape(wrong_size) == null);
    var wrong_middle = descriptor;
    var middle_fields = [_]RecordField{ wrong_middle.canonical.record_layout.?.fields[0], wrong_middle.canonical.record_layout.?.fields[1], wrong_middle.canonical.record_layout.?.fields[2] };
    middle_fields[1].offset = 8;
    var middle_layout = wrong_middle.canonical.record_layout.?;
    middle_layout.fields = &middle_fields;
    wrong_middle.canonical.record_layout = middle_layout;
    try std.testing.expect(lowering_shape(wrong_middle) == null);
    var wrong_right = descriptor;
    var right_fields = [_]RecordField{ right_layout_field(descriptor, 0), right_layout_field(descriptor, 1), right_layout_field(descriptor, 2) };
    right_fields[2].offset = 12;
    var right_layout = wrong_right.canonical.record_layout.?;
    right_layout.fields = &right_fields;
    wrong_right.canonical.record_layout = right_layout;
    try std.testing.expect(lowering_shape(wrong_right) == null);
    var wrong_count = descriptor;
    var two_fields = [_]RecordField{ descriptor.canonical.record_layout.?.fields[0], descriptor.canonical.record_layout.?.fields[1] };
    var two_layout = wrong_count.canonical.record_layout.?;
    two_layout.fields = &two_fields;
    wrong_count.canonical.record_layout = two_layout;
    try std.testing.expect(lowering_shape(wrong_count) == null);
    var wrong_ownership = descriptor;
    var source_fields = [_]RecordSourceField{ descriptor.canonical.record_layout.?.source_fields[0], descriptor.canonical.record_layout.?.source_fields[1], descriptor.canonical.record_layout.?.source_fields[2] };
    source_fields[1].ownership = .borrow;
    var source_layout = wrong_ownership.canonical.record_layout.?;
    source_layout.source_fields = &source_fields;
    wrong_ownership.canonical.record_layout = source_layout;
    try std.testing.expect(lowering_shape(wrong_ownership) == null);
    var wrong_source = descriptor;
    wrong_source.canonical.producer.?.source_module = "do:wrong/source@0.1.0";
    try std.testing.expect(lowering_shape(wrong_source) == null);
    var wrong_import = descriptor;
    wrong_import.canonical.stream.?.write.import_name = "[stream-write-drift]";
    try std.testing.expect(lowering_shape(wrong_import) == null);
    var wrong_signature = descriptor;
    wrong_signature.canonical.stream.?.write.core_results = &.{"i64"};
    try std.testing.expect(lowering_shape(wrong_signature) == null);
}

test "owned record triple producer rejects parameterized producer metadata" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-owned-record-triple-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    const parameterized = registry.find("do:g6-2-owned-record-pair-parameterized-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    var drifted = descriptor;
    drifted.canonical.parameterized_owned_record_pair_producer = parameterized.canonical.parameterized_owned_record_pair_producer;
    try std.testing.expect(lowering_shape(drifted) == null);
}

test "owned record nested producer descriptor is registered before lowering" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-owned-record-nested-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("9662440709b01044544d4c4350f3e6f783a8f06aaa5c884a96a1e43a935a7543", descriptor.wit_sha256.?);
}

test "owned record nested producer lowering rejects descriptor and nested ABI drift" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);
    const descriptor = registry.find("do:g6-2-owned-record-nested-producer@0.1.0", "consume-via-stream") orelse return error.TestUnexpectedResult;

    var wrong_hash = descriptor;
    wrong_hash.wit_sha256 = "0000000000000000000000000000000000000000000000000000000000000000";
    try std.testing.expect(lowering_shape(wrong_hash) == null);
    var wrong_package = descriptor;
    wrong_package.wit.package = "do:wrong@0.1.0";
    try std.testing.expect(lowering_shape(wrong_package) == null);
    var wrong_world = descriptor;
    wrong_world.wit.world = "wrong-world";
    try std.testing.expect(lowering_shape(wrong_world) == null);
    var wrong_element = descriptor;
    wrong_element.params = &.{"stream<resource-entry>"};
    try std.testing.expect(lowering_shape(wrong_element) == null);

    var wrong_field = descriptor;
    var field = descriptor.canonical.record_layout.?.fields[0];
    field.offset = 4;
    var fields = [_]RecordField{field};
    var field_layout = descriptor.canonical.record_layout.?;
    field_layout.fields = &fields;
    wrong_field.canonical.record_layout = field_layout;
    try std.testing.expect(lowering_shape(wrong_field) == null);

    var wrong_size = descriptor;
    var size_layout = descriptor.canonical.record_layout.?;
    size_layout.byte_size = 8;
    wrong_size.canonical.record_layout = size_layout;
    try std.testing.expect(lowering_shape(wrong_size) == null);

    var wrong_path = descriptor;
    var path_source = descriptor.canonical.record_layout.?.source_fields[0];
    path_source.name = "wrong";
    var path_sources = [_]RecordSourceField{path_source};
    var path_layout = descriptor.canonical.record_layout.?;
    path_layout.source_fields = &path_sources;
    wrong_path.canonical.record_layout = path_layout;
    try std.testing.expect(lowering_shape(wrong_path) == null);

    var wrong_leaf_name = descriptor;
    var leaf_name_source = descriptor.canonical.record_layout.?.source_fields[0];
    var leaf_name_path = leaf_name_source.nested_path.?;
    var leaf_name = leaf_name_path.leaf;
    leaf_name.name = "wrong";
    leaf_name_path.leaf = leaf_name;
    leaf_name_source.nested_path = leaf_name_path;
    var leaf_name_sources = [_]RecordSourceField{leaf_name_source};
    var leaf_name_layout = descriptor.canonical.record_layout.?;
    leaf_name_layout.source_fields = &leaf_name_sources;
    wrong_leaf_name.canonical.record_layout = leaf_name_layout;
    try std.testing.expect(lowering_shape(wrong_leaf_name) == null);

    var wrong_resource = descriptor;
    var resource_source = descriptor.canonical.record_layout.?.source_fields[0];
    var resource_path = resource_source.nested_path.?;
    var resource_leaf = resource_path.leaf;
    resource_leaf.resource = "other";
    resource_path.leaf = resource_leaf;
    resource_source.nested_path = resource_path;
    var resource_sources = [_]RecordSourceField{resource_source};
    var resource_layout = descriptor.canonical.record_layout.?;
    resource_layout.source_fields = &resource_sources;
    wrong_resource.canonical.record_layout = resource_layout;
    try std.testing.expect(lowering_shape(wrong_resource) == null);

    var wrong_source = descriptor;
    wrong_source.canonical.producer.?.source_module = "do:wrong/source@0.1.0";
    try std.testing.expect(lowering_shape(wrong_source) == null);
    var wrong_source_result = descriptor;
    wrong_source_result.canonical.producer.?.source_core_results = &.{"i64"};
    try std.testing.expect(lowering_shape(wrong_source_result) == null);
    var wrong_import = descriptor;
    wrong_import.canonical.stream.?.write.import_name = "[stream-write-drift]";
    try std.testing.expect(lowering_shape(wrong_import) == null);
    var wrong_signature = descriptor;
    wrong_signature.canonical.stream.?.write.core_results = &.{"i64"};
    try std.testing.expect(lowering_shape(wrong_signature) == null);

    var direct_leaf = descriptor;
    var direct_source = descriptor.canonical.record_layout.?.source_fields[0];
    direct_source.name = "ticket";
    direct_source.source_type = "ticket";
    const direct_storage = [_][]const u8{direct_source.nested_path.?.leaf.storage_name};
    direct_source.storage = &direct_storage;
    direct_source.nested_path = null;
    var direct_sources = [_]RecordSourceField{direct_source};
    var direct_layout = descriptor.canonical.record_layout.?;
    direct_layout.source_fields = &direct_sources;
    direct_leaf.canonical.record_layout = direct_layout;
    try std.testing.expect(lowering_shape(direct_leaf) == null);
}

fn right_layout_field(descriptor: Descriptor, index: usize) RecordField {
    return descriptor.canonical.record_layout.?.fields[index];
}

test "registry resolves the nested resource result with four canonical words" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:resource-probe-owned-error-nested/http@0.1.0", "send") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings("Result<ResponseEnvelope,HttpErrorResource>", descriptor.result);
    try std.testing.expectEqual(@as(usize, 4), descriptor.canonical.core_results.len);
    try std.testing.expectEqual(@as(usize, 4), descriptor.canonical.completion_params.len);
    try std.testing.expect(lowering_shape(descriptor) != null);
}

test "recursive producer metadata parses nested aggregate type and layout trees" {
    const canonical = try parse_recursive_payload_test_canonical(
        std.testing.allocator,
        recursive_payload_test_json,
    );
    defer free_canonical(std.testing.allocator, canonical);

    try expect_nested_recursive_payload(canonical);
}

test "recursive async resource metadata parses result variants and ownership paths" {
    const canonical = try parse_recursive_payload_test_canonical(
        std.testing.allocator,
        recursive_result_payload_test_json,
    );
    defer free_canonical(std.testing.allocator, canonical);

    const payload = canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.result, payload.source_type.kind());
    try std.testing.expect(payload.source_type.result_ok().?.kind() == .resource);
    try std.testing.expect(payload.source_type.result_err().?.kind() == .resource);
    const variant = switch (payload.measured.layout) {
        .variant => |measurement| measurement,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), variant.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), variant.payload_offset);
    try std.testing.expectEqual(@as(usize, 2), payload.resource_actions.len);
    try std.testing.expectEqualStrings("ok", payload.resource_actions[0].path[0]);
    try std.testing.expectEqualStrings("err", payload.resource_actions[1].path[0]);
}

test "toolchain recursive async metadata parses direct variant source types and active payload paths" {
    const canonical = try parse_recursive_payload_test_canonical(
        std.testing.allocator,
        recursive_variant_payload_test_json,
    );
    defer free_canonical(std.testing.allocator, canonical);

    const payload = canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.variant, payload.source_type.kind());
    try std.testing.expectEqual(@as(usize, 3), payload.source_type.variant_case_count().?);

    const ticket = payload.source_type.variant_case_at(0).?;
    try std.testing.expectEqualStrings("ticket", ticket.name);
    try std.testing.expectEqual(@as(u32, 0), ticket.tag);
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.resource, ticket.payload.?.kind());
    try std.testing.expectEqualStrings("ticket", ticket.payload.?.resource_name().?);
    try std.testing.expectEqual(wit_abi_types.ResourceMode.own, ticket.payload.?.resource_mode().?);

    const idle = payload.source_type.variant_case_at(1).?;
    try std.testing.expectEqualStrings("idle", idle.name);
    try std.testing.expectEqual(@as(u32, 1), idle.tag);
    try std.testing.expect(idle.payload == null);

    const value = payload.source_type.variant_case_at(2).?;
    try std.testing.expectEqualStrings("value", value.name);
    try std.testing.expectEqual(@as(u32, 2), value.tag);
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, value.payload.?.scalar_kind().?);

    const measured = switch (payload.measured.layout) {
        .variant => |facts| facts,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqual(@as(u32, 0), measured.tag_offset);
    try std.testing.expectEqual(@as(u32, 4), measured.payload_offset);
    try std.testing.expectEqual(@as(u32, 8), measured.byte_size);
    try std.testing.expectEqual(@as(u32, 4), measured.alignment);
    try std.testing.expectEqual(@as(usize, 2), payload.measured.children.len);
    try std.testing.expectEqual(@as(usize, 1), payload.resource_actions.len);
    try std.testing.expectEqualStrings("ticket", payload.resource_actions[0].path[0]);
}

test "checked-in recursive producer metadata retains its pinned measured tree" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:recursive-producer@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(
        "055f2a97788ddb59f12a4d6986748c2dc800aef054d200e02850f6f9e5d3c533",
        descriptor.wit_sha256 orelse return error.TestUnexpectedResult,
    );
    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try expect_nested_recursive_payload(descriptor.canonical);
    try std.testing.expectEqual(@as(usize, 1), payload.resource_actions.len);
}

test "toolchain checked-in recursive producer variant metadata pins its three active cases" {
    var registry = try Registry.load(std.testing.allocator, @embedFile("p3_async_registry.json"));
    defer registry.deinit(std.testing.allocator);

    const descriptor = registry.find("do:recursive-producer-variant@0.1.0", "consume-via-stream") orelse
        return error.TestUnexpectedResult;
    try std.testing.expectEqualStrings(
        "ad7a6a7430ab77f6c2a97a3ef5e635ae49b6278166fd586091c4f7ce2d485e64",
        descriptor.wit_sha256 orelse return error.TestUnexpectedResult,
    );
    const shape = switch (lowering_shape(descriptor) orelse return error.TestUnexpectedResult) {
        .recursive_record_stream_producer => |value| value,
        else => return error.TestUnexpectedResult,
    };
    try std.testing.expectEqualStrings("event", shape.element);
    try std.testing.expectEqualStrings("make-event", shape.producer.source_import_name);

    const payload = descriptor.canonical.recursive_payload orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.variant, payload.source_type.kind());
    const ticket = payload.source_type.variant_case_at(0).?;
    const idle = payload.source_type.variant_case_at(1).?;
    const value = payload.source_type.variant_case_at(2).?;
    try std.testing.expectEqual(@as(u32, 0), ticket.tag);
    try std.testing.expectEqual(@as(u32, 1), idle.tag);
    try std.testing.expectEqual(@as(u32, 2), value.tag);
    try std.testing.expectEqual(wit_abi_types.ResourceMode.own, ticket.payload.?.resource_mode().?);
    try std.testing.expect(idle.payload == null);
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, value.payload.?.scalar_kind().?);
    try std.testing.expectEqual(@as(usize, 1), payload.resource_actions.len);
    try std.testing.expectEqualStrings("ticket", payload.resource_actions[0].path[0]);
}

test "toolchain recursive variant metadata rejects borrowed resource ownership" {
    const borrowed = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        recursive_variant_payload_test_json,
        "\"mode\":\"own\"",
        "\"mode\":\"borrow\"",
    );
    defer std.testing.allocator.free(borrowed);
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(std.testing.allocator, borrowed),
    );
}

test "toolchain recursive variant metadata rejects measured case tag drift" {
    const drifted = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        recursive_variant_payload_test_json,
        "\"name\":\"value\",\"tag\":2,\"payload_required\":true",
        "\"name\":\"value\",\"tag\":3,\"payload_required\":true",
    );
    defer std.testing.allocator.free(drifted);
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(std.testing.allocator, drifted),
    );
}

test "recursive producer metadata rejects malformed child layout" {
    const allocator = std.testing.allocator;
    const out_of_bounds = try std.mem.replaceOwned(
        u8,
        allocator,
        recursive_payload_test_json,
        "\"offset\":4,\"byte_size\":12,\"alignment\":4",
        "\"offset\":4,\"byte_size\":64,\"alignment\":4",
    );
    defer allocator.free(out_of_bounds);
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(allocator, out_of_bounds),
    );
}

test "recursive producer metadata rejects a missing free action" {
    const allocator = std.testing.allocator;
    const missing_free = try std.mem.replaceOwned(
        u8,
        allocator,
        recursive_payload_test_json,
        "\"free\":\"cabi_realloc\"",
        "\"free\":\"none\"",
    );
    defer allocator.free(missing_free);
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(allocator, missing_free),
    );
}

test "recursive producer metadata admits finite trees deeper than sixty four nodes" {
    var source_type: []const u8 = try std.testing.allocator.dupe(
        u8,
        "{\"kind\":\"scalar\",\"scalar\":\"u32\"}",
    );
    defer std.testing.allocator.free(source_type);
    var measured: []const u8 = try std.testing.allocator.dupe(
        u8,
        "{\"kind\":\"scalar\",\"offset\":0,\"byte_size\":4,\"alignment\":4,\"core_type\":\"i32\"}",
    );
    defer std.testing.allocator.free(measured);

    for (0..65) |depth| {
        const next_type = try std.fmt.allocPrint(
            std.testing.allocator,
            "{{\"kind\":\"list\",\"element\":{s}}}",
            .{source_type},
        );
        std.testing.allocator.free(source_type);
        source_type = next_type;

        const element_size: u32 = if (depth == 0) 4 else 8;
        const next_measured = try std.fmt.allocPrint(
            std.testing.allocator,
            "{{\"kind\":\"list\",\"pointer_offset\":0,\"length_offset\":4,\"element_byte_size\":{d},\"element_stride\":{d},\"element_alignment\":4,\"ticket_offset\":0,\"capacity\":1,\"accepted_lengths\":[0,1],\"allocation\":\"cabi_realloc\",\"free\":\"cabi_realloc\",\"element\":{s}}}",
            .{ element_size, element_size, measured },
        );
        std.testing.allocator.free(measured);
        measured = next_measured;
    }

    const payload_json = try std.fmt.allocPrint(
        std.testing.allocator,
        "{{\"source_type\":{s},\"measured\":{s},\"resource_actions\":[]}}",
        .{ source_type, measured },
    );
    defer std.testing.allocator.free(payload_json);
    const canonical = try parse_recursive_payload_test_canonical(std.testing.allocator, payload_json);
    defer free_canonical(std.testing.allocator, canonical);

    const payload = canonical.recursive_payload orelse return error.TestUnexpectedResult;
    var source = &payload.source_type;
    var node = payload.measured;
    for (0..65) |_| {
        try std.testing.expect(source.kind() == .list);
        try std.testing.expect(node.layout == .list);
        source = source.list_element().?;
        node = node.children[0];
    }
    try std.testing.expect(source.kind() == .scalar);
    try std.testing.expect(node.layout == .scalar);
}

test "recursive producer metadata frees a partially parsed resource path" {
    const payload =
        \\{"source_type":{"kind":"scalar","scalar":"u32"},
        \\"measured":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"},
        \\"resource_actions":[{"path":["item","child"],"resource":"ticket","drop_import":"[resource-drop]ticket"},{"path":["item",7],"resource":"ticket","drop_import":"[resource-drop]ticket"}]}
    ;
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(std.testing.allocator, payload),
    );
}

test "recursive producer metadata frees a partially parsed resource action list" {
    const payload =
        \\{"source_type":{"kind":"scalar","scalar":"u32"},
        \\"measured":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"},
        \\"resource_actions":[{"path":["item"],"resource":"ticket","drop_import":"[resource-drop]ticket"},{"path":["item"],"drop_import":"[resource-drop]ticket"}]}
    ;
    try std.testing.expectError(
        error.InvalidP3AsyncManifest,
        parse_and_free_recursive_payload_test_canonical(std.testing.allocator, payload),
    );
}

fn parse_recursive_payload_test_canonical(
    allocator: std.mem.Allocator,
    payload_json: []const u8,
) !Canonical {
    const json = try std.fmt.allocPrint(
        allocator,
        "{{\"core_params\":[],\"core_results\":[],\"completion\":\"none\",\"async_import_module\":\"test\",\"async_import_name\":\"test\",\"recursive_payload\":{s}}}",
        .{payload_json},
    );
    defer allocator.free(json);
    var parsed = try std.json.parseFromSlice(std.json.Value, allocator, json, .{});
    defer parsed.deinit();
    return parse_canonical(allocator, parsed.value);
}

fn parse_and_free_recursive_payload_test_canonical(
    allocator: std.mem.Allocator,
    payload_json: []const u8,
) !void {
    const canonical = try parse_recursive_payload_test_canonical(allocator, payload_json);
    defer free_canonical(allocator, canonical);
}

fn expect_nested_recursive_payload(canonical: Canonical) !void {
    if (comptime @hasField(Canonical, "recursive_payload")) {
        const payload = canonical.recursive_payload orelse return error.TestUnexpectedResult;
        const source_type = &payload.source_type;
        try std.testing.expect(source_type.kind() == .record);

        const data = source_type.record_field_at(0) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings("data", data.name);
        try std.testing.expect(data.value.kind() == .record);
        const pairs = data.value.record_field_at(0) orelse return error.TestUnexpectedResult;
        try std.testing.expectEqualStrings("pairs", pairs.name);
        try std.testing.expect(pairs.value.kind() == .map);
        try std.testing.expect(pairs.value.map_value().?.kind() == .tuple);
        try std.testing.expect(pairs.value.map_value().?.tuple_element_at(1).?.kind() == .list);

        const root = payload.measured;
        const root_fields = switch (root.layout) {
            .record => |measurement| measurement.fields,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(@as(usize, 2), root_fields.len);
        try std.testing.expectEqual(@as(u32, 0), root_fields[0].offset);
        try std.testing.expectEqual(@as(u32, 8), root_fields[1].offset);

        const data_node = root.children[0];
        const data_fields = switch (data_node.layout) {
            .record => |measurement| measurement.fields,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(@as(u32, 0), data_fields[0].offset);
        const map_node = data_node.children[0];
        const map_measurement = switch (map_node.layout) {
            .map => |measurement| measurement,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(@as(u32, 16), map_measurement.element_stride);
        try std.testing.expectEqual(@as(u32, 4), map_measurement.value.offset);

        const tuple_node = map_node.children[1];
        const tuple_fields = switch (tuple_node.layout) {
            .tuple => |measurement| measurement.fields,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(@as(u32, 4), tuple_fields[1].offset);
        const list_node = tuple_node.children[1];
        const list_measurement = switch (list_node.layout) {
            .list => |measurement| measurement,
            else => return error.TestUnexpectedResult,
        };
        try std.testing.expectEqual(wit_abi_layout.AllocationAction.cabi_realloc, list_measurement.allocation);
        try std.testing.expectEqual(wit_abi_layout.FreeAction.cabi_realloc, list_measurement.free);

        try std.testing.expectEqual(@as(usize, 1), payload.resource_actions.len);
        try std.testing.expectEqual(@as(usize, 1), payload.resource_actions[0].path.len);
        try std.testing.expectEqualStrings("ticket", payload.resource_actions[0].path[0]);
        try std.testing.expectEqualStrings("ticket", payload.resource_actions[0].resource);
        try std.testing.expectEqualStrings("[resource-drop]ticket", payload.resource_actions[0].drop_import);
    } else {
        return error.RecursivePayloadUnavailable;
    }
}

const recursive_payload_test_json =
    \\{"source_type":{"kind":"record","fields":[
    \\{"name":"data","type":{"kind":"record","fields":[
    \\{"name":"pairs","type":{"kind":"map","key":{"kind":"scalar","scalar":"u32"},"value":{"kind":"tuple","elements":[
    \\{"kind":"scalar","scalar":"u32"},{"kind":"list","element":{"kind":"scalar","scalar":"u32"}}
    \\]}}}
    \\]}},
    \\{"name":"ticket","type":{"kind":"resource","name":"ticket","mode":"own"}}
    \\]},
    \\"measured":{"kind":"record","byte_size":12,"alignment":4,"fields":[
    \\{"name":"data","offset":0,"byte_size":8,"alignment":4,"node":{"kind":"record","byte_size":8,"alignment":4,"fields":[
    \\{"name":"pairs","offset":0,"byte_size":8,"alignment":4,"node":{"kind":"map","pointer_offset":0,"length_offset":4,"element_byte_size":16,"element_stride":16,"element_alignment":4,
    \\"key":{"offset":0,"byte_size":4,"alignment":4,"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}},
    \\"value":{"offset":4,"byte_size":12,"alignment":4,"node":{"kind":"tuple","byte_size":12,"alignment":4,"fields":[
    \\{"offset":0,"byte_size":4,"alignment":4,"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}},
    \\{"offset":4,"byte_size":8,"alignment":4,"node":{"kind":"list","pointer_offset":0,"length_offset":4,"element_byte_size":4,"element_stride":4,"element_alignment":4,"ticket_offset":0,"capacity":3,"accepted_lengths":[0,1,3],"allocation":"cabi_realloc","free":"cabi_realloc","element":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}}}
    \\]}}
    \\,"capacity":3,"accepted_lengths":[0,1,3],"allocation":"cabi_realloc","free":"cabi_realloc"}}
    \\]}},
    \\{"name":"ticket","offset":8,"byte_size":4,"alignment":4,"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}}
    \\]},
    \\"resource_actions":[{"path":["ticket"],"resource":"ticket","drop_import":"[resource-drop]ticket"}]}
;

const recursive_variant_payload_test_json =
    \\{"source_type":{"kind":"variant","cases":[
    \\{"name":"ticket","tag":0,"payload":{"kind":"resource","name":"ticket","mode":"own"}},
    \\{"name":"idle","tag":1,"payload":null},
    \\{"name":"value","tag":2,"payload":{"kind":"scalar","scalar":"u32"}}
    \\]},
    \\"measured":{"kind":"variant","tag_offset":0,"payload_offset":4,"byte_size":8,"alignment":4,"cases":[
    \\{"name":"ticket","tag":0,"payload_required":true,"payload":{"offset":4,"byte_size":4,"alignment":4,"core_type":"i32"},"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}},
    \\{"name":"idle","tag":1,"payload_required":false,"payload":null,"node":null},
    \\{"name":"value","tag":2,"payload_required":true,"payload":{"offset":4,"byte_size":4,"alignment":4,"core_type":"i32"},"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}}
    \\]},
    \\"resource_actions":[{"path":["ticket"],"resource":"ticket","drop_import":"[resource-drop]ticket"}]}
;

const recursive_result_payload_test_json =
    \\{"source_type":{"kind":"result","ok":{"kind":"resource","name":"response","mode":"own"},"err":{"kind":"resource","name":"error-resource","mode":"own"}},
    \\"measured":{"kind":"variant","tag_offset":0,"payload_offset":4,"byte_size":8,"alignment":4,"cases":[
    \\{"name":"ok","tag":0,"payload_required":true,"payload":{"offset":4,"byte_size":4,"alignment":4,"core_type":"i32"},"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}},
    \\{"name":"err","tag":1,"payload_required":true,"payload":{"offset":4,"byte_size":4,"alignment":4,"core_type":"i32"},"node":{"kind":"scalar","offset":0,"byte_size":4,"alignment":4,"core_type":"i32"}}
    \\]},
    \\"resource_actions":[{"path":["ok"],"resource":"response","drop_import":"[resource-drop]response"},{"path":["err"],"resource":"error-resource","drop_import":"[resource-drop]error-resource"}]}
;

test "recursive producer payload parser accepts option source types" {
    const type_json =
        \\{"kind":"option","value":{"kind":"scalar","scalar":"u32"}}
    ;
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, type_json, .{});
    defer parsed.deinit();

    var parsed_type = try parse_recursive_payload_type(std.testing.allocator, parsed.value, 0);
    defer parsed_type.deinit();

    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.option, parsed_type.kind());
    const option_value = parsed_type.option_value() orelse return error.TestUnexpectedResult;
    try std.testing.expectEqual(wit_abi_types.AbiTypeKind.scalar, option_value.kind());
    try std.testing.expectEqual(wit_abi_types.ScalarKind.u32, option_value.scalar_kind().?);
}
