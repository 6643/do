# Generic Aggregate, Async, And Resource Lowering

## Intent

Complete the remaining lowering boundary for recursive WIT values and make
the same value/layout description usable by synchronous calls, futures,
streams, and resource carrying producers. The implementation must preserve
the current GC-first source model: GC references stay inside Core wrappers,
linear memory is used at the canonical boundary, and external resources are
released by explicit terminal ownership paths.

## Goals

- Lower and lift every recursively representable WIT value built from scalar,
  text, list, map, tuple, record, option, result, variant, and resource nodes
  when the canonical ABI supplies a measurable layout.
- Support direct and indirect canonical layouts without hard-coded field counts,
  fixed offsets, or descriptor-specific emitter branches.
- Reuse the recursive value plan for async Future and Stream payloads.
- Track resource handles and linear allocations through one terminal cleanup
  plan covering ready, pending, error, cancellation, and early drop.
- Keep canonical Component imports and exports free of Wasm GC references.
- Reject malformed, unmeasured, ownership-ambiguous, or toolchain-invalid
  shapes before WAT or Component assembly.

## Non-goals

- No public `own<T>`, `borrow<T>`, or `ref<T>` syntax.
- No implicit closing of external resources by GC.
- No claim that a host provider rolls back an already issued external side
  effect on cancellation.
- No acceptance of layouts that the active `wasm-tools` toolchain cannot parse
  or validate.

## Approaches

1. Extend fixed descriptor emitters. This preserves short-term behavior but
   multiplies special cases and cannot provide arbitrary recursive layouts.
2. Delegate all lowering to an external bindgen/runtime. This loses control of
   the Do GC representation and resource cleanup authority.
3. Build one recursive measured plan and consume it from every boundary. This
   is the selected approach because it gives synchronous and async paths one
   source of layout and cleanup truth.

## Selected Design

`AbiType` is the source type tree. `MeasuredNode` is the only accepted layout
input. A new recursive layout plan records each node's source path, byte
offset, byte size, alignment, canonical words, indirect result-area facts,
linear allocation/free actions, GC storage shape, and resource leaves.

```mermaid
flowchart TD
    A[WIT/Do source type] --> B[AbiType tree]
    B --> C[MeasuredNode binding]
    C --> D[Recursive ValuePlan]
    D --> E[Sync lower/lift]
    D --> F[Future payload frame]
    D --> G[Stream item queue]
    D --> H[Resource transfer mask]
    E --> I[Canonical scalar words + linear memory]
    F --> J[ready/pending/error/cancel terminal]
    G --> J
    H --> J
```

Every operation owns an explicit cleanup ledger. A ledger entry has an asset
kind, allocation authority, ownership state, and release action. Transfer to
the host changes the state exactly once. Terminal cleanup walks entries in
reverse construction order and ignores already transferred entries. Pending
Future and Stream state retains the ledger across polls; cancellation and
early drop consume the same terminal path.

The implementation is staged. Each stage may admit only shapes covered by a
real Component validation and Rust/Wasmtime host gate; unsupported shapes
remain fail-closed until their stage is complete.

## Acceptance Contract

The four requested capabilities are complete only when:

1. recursive list/map/tuple lowering has positive and negative tests for every
   node combination, including nested aggregates;
2. indirect layouts are driven exclusively by measured offsets and sizes,
   including non-final fields, padding, wide scalar alignment, and multiple
   indirect children;
3. Future and Stream payloads use the recursive plan and pass ready, pending,
   error, cancel, and early-drop host gates;
4. resource payloads and producer values pass exactly-once transfer/drop tests
   for nested and repeated paths;
5. the generic route has no descriptor-specific shape matcher, and all old
   bounded routes retain their output and negative boundaries;
6. full Zig, integration, Component, and ReleaseSmall verification passes.
