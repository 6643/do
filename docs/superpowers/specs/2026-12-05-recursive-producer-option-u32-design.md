# Recursive Producer `option<u32>` Payload Design

Status: approved by user on 2026-12-05
Date: 2026-12-05

## Intent

Extend the descriptor-driven recursive producer with one measured synchronous
`option<u32>` payload. A registered source is called once, and its `none` or
`some(u32)` value is forwarded unchanged to a capacity-one stream sink. This
adds a bounded tag-and-payload case to the producer route.

## Current Evidence

- The recursive payload layout parser and validator already represent variant
  case measurements in `src/build/p3_async_manifest.zig:2507` and
  `src/build/p3_async_manifest.zig:2980`.
- The recursive payload source-type JSON parser at
  `src/build/p3_async_manifest.zig:2137` currently omits `option`, so the new
  registry descriptor also requires an option parser branch and regression
  coverage.
- The recursive value plan already builds option nodes in
  `src/build/codegen_component_value_plan.zig:504`.
- The recursive producer type matcher currently has no `option`, `result`, or
  `variant` case in `src/build/codegen_component_recursive_producer.zig:538`.
- The recursive producer payload WAT builder rejects variant nodes in
  `src/build/codegen_component_producer_payload_wat.zig:138`.
- Resource ownership paths currently accept record, tuple, list, and map steps
  in `src/build/codegen_component_recursive_producer.zig:181`. The selected
  payload contains no resource leaves.
- Synchronous option marshalling has a separate measured route recorded in
  `docs/roadmap_status.md:234`.
- Do source declarations already use `u32 | nil` in
  `src/build/test/compile_ok/827_component_variant_marshal.do:1`.

## Approaches

### A. Fixed `option<u32>` descriptor - selected

Add one descriptor whose source result and stream element are both
`option<u32>`. This covers a payloadless `none` arm and a scalar `some(u32)` arm
and exercises tag dispatch with no allocation or resource ownership state. The
user selected this approach.

### B. Fixed `result<u32, text>` descriptor

This would exercise two active payload arms and branch-local text allocation
cleanup. It adds allocator state and cleanup behavior to the first variant
slice.

### C. Fixed resource-bearing event variant

A shape such as `event { ticket(own<ticket>), idle, failed(error-code) }` would
exercise conditional resource transfer. Its ownership paths cross variant
cases and require additional conditional ownership accounting.

## Design

- Register a separate package named
  `do:recursive-producer-option-u32@0.1.0`, with world
  `recursive-producer-option-u32`, source member `make-value`, and sink member
  `consume-via-stream`.
- Define the world shape as:

  ```wit
  package do:recursive-producer-option-u32@0.1.0;

  interface types {
    enum error-code { io, pipe, invalid-mode }
  }

  interface source {
    make-value: func(seed: u32) -> option<u32>;
  }

  interface sink {
    use types.{error-code};
    consume-via-stream: async func(
      data: stream<option<u32>>
    ) -> result<_, error-code>;
  }

  world recursive-producer-option-u32 {
    use types.{error-code};
    import source;
    import sink;
    export produce: async func(mode: u32) -> result<_, error-code>;
  }
  ```

- Define the WIT source result as `option<u32>` and the sink stream element as
  `option<u32>`. The Do source and sink signatures use `u32 | nil`. The `u32`
  alternative maps to WIT `some`, and `nil` maps to WIT `none`.
- Pin the package WIT SHA-256 in the recursive producer registry. Keep the
  compiler WIT fixture and runtime WIT snapshot byte-identical.
- Bind admission to this package, member, WIT hash, source signature, sink
  signature, producer body, and measured `option<u32>` tree.
- Extend recursive producer type matching for the exact Do `u32 | nil` shape.
  The measured option tree supplies the case order, tags, payload presence,
  payload offset, total size, alignment, and canonical core words.
- Read the canonical discriminant as an unsigned byte. Padding between the tag
  at offset `0` and payload at offset `4` must not affect tag selection.
- Bind the source import's Core signature to the measured descriptor. For a
  multi-word result, use the recursive producer's existing result-area call
  path when the descriptor measurement selects it.
- Extend the producer payload WAT path to validate the measured tag before the
  stream write. The `none` arm writes its tag and performs no payload load. The
  `some` arm reads and writes only the measured `u32` payload. An invalid tag
  traps before the sink call.
- Source-result and stream-element ABI facts must be checked against the pinned
  WIT descriptor. The existing synchronous route's measurements are reference
  evidence only. The new route records its own Component validation and
  Wasmtime observations.
- The ownership transfer plan has zero resource leaves and zero parent masks.
  The generated route requests no payload allocation and emits no resource
  drop import.
- Preserve the recursive producer contract of one synchronous source call,
  unchanged result forwarding, and the existing terminal lifecycle ordering.

## Verification

- Add analyzer tests for admission of `u32 | nil` and rejection of descriptor
  identity, WIT hash, case, tag, payload-presence, scalar-kind, and measured
  layout drift.
- Add a positive compiler fixture and generated-WAT checks for both option
  arms. The `none` arm must not read the payload slot. The `some` arm must
  preserve the scalar value.
- Parse and validate the generated Component with the repository's pinned
  `wasm-tools` toolchain.
- Extend the recursive producer Rust/Wasmtime gate with source results `None`
  and `Some(41)`, and verify the sink receives the same option value. Exercise
  all ten existing lifecycle modes against the option descriptor: `ready`,
  `pending`, `sink-error-before`, `sink-error-after`, `cancel-before-transfer`,
  `cancel-after-transfer`, `early-drop-before-transfer`,
  `early-drop-after-transfer`, `repeat`, and `invalid`. Run a `Some(41)` result
  before `None` in the same instance to cover a reused result area. ResourceTable
  remains empty and allocator request/release counts remain zero.
- Exercise the invalid-tag guard with a test-only raw Core payload path and
  assert a trap before the sink call. If the existing harness cannot inject a
  raw tag without adding production behavior, the builder records the exact
  lower-level test seam in the implementation plan before coding.
- Verify padding is ignored by writing `0xff` to the byte after the tag in
  test-only valid Core WAT, then require `Some(41)` and `None` to reach the
  sink unchanged.
- Update `docs/roadmap_status.md` with the exact admitted descriptor, measured
  facts, tool versions, runtime cases, and remaining shape boundaries.

## Scope Boundary

The admitted type tree is the root `option<u32>` and its two WIT cases. The
descriptor matcher remains exact-hash-bound and validates each case and payload
fact before WAT emission. This slice is a synchronous single-source-call path
with zero resource leaves and zero dynamic payload allocations.

## Proposed Descriptor Name

`do:recursive-producer-option-u32@0.1.0` is a proposed package name for this
slice. Its exact WIT source and measured facts are established during the
implementation plan and pinned before route admission.
