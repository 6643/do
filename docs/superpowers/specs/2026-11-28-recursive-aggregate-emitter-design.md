# Recursive Aggregate Emitter Design

## Intent

Make synchronous canonical lower/lift support arbitrary finite nesting of
records, tuples, lists, and maps. The type tree and measured canonical layout
remain the single source of truth for offsets, strides, allocation actions,
and cleanup order.

The current list-record emitter contains bounded helpers for scalar values,
one nested list, and one nested map. This design replaces those shape-specific
limits with one recursive emitter so a shape such as
`list<record{entries: map<u32, map<u32, map<u32, u32>>>}>` is handled by the
same traversal as shallower shapes.

## Goals

- Traverse every finite `MarshalNode` tree whose nodes are scalar, record,
  tuple, list, or map.
- Use measured child offsets, element strides, pair layouts, and allocation
  and free actions at every level.
- Validate a parent span before reading child pointers or lengths.
- Copy valid child values while traversing the parent entry and free child
  temporary spans before freeing the parent span.
- Generate stable WAT type and local names from measured paths.
- Preserve the existing GC-first runtime route and configured realloc symbol.

## Non-goals

- Cyclic type graphs. `AbiType` is a finite tree, so recursive generation is
  compile-time recursion over a finite input.
- Async or resource payload lowering in this implementation slice.
- Runtime interpretation of type descriptors.
- Claiming generic producer lowering until producer expressions consume this
  same recursive emitter.

## Approaches

### Static recursive emitter

Generate WAT directly from each `MarshalNode`. Aggregate nodes recurse into
their children; list and map nodes create span locals, guarded loops, and
cleanup blocks. This keeps offsets and cleanup visible in generated code and
matches the existing measured layout architecture.

### Flattened asset loops

Generate one loop per `ValuePlan.linear_assets` entry and connect them through
path metadata. This works for fixed paths, but child pointers are stored in
runtime parent entries, so arbitrary nested values still require parent-aware
code and cleanup state. It duplicates the recursive structure in an indirect
form.

### Runtime type interpreter

Store a type descriptor and interpret it in WAT at runtime. This would reduce
code generation branches, but adds descriptor memory, indirect dispatch, and
runtime failure paths. It also weakens the measured-layout contract.

The static recursive emitter is selected because it preserves the existing
layout and cleanup guarantees with the least runtime machinery.

## Design

The emitter will expose one internal recursive operation for lower and one for
lift. Both receive the current node, its containing element base expression,
the static path, and the cleanup context. Scalar nodes load or store directly.
Record and tuple nodes add each measured child offset before recursing. List
and map nodes load their pointer and length from the containing value, perform
the span guard, allocate the corresponding GC arrays or structs, and recurse
for each element or map value.

The generated cleanup context tracks each accepted asset at the point where
its pointer and length become valid. Nested cleanup executes before the
enclosing asset cleanup. A failed child span branches to the existing cleanup
label, which releases already accepted assets in reverse order.

GC type generation uses the same path and node traversal as value emission.
No emitter-specific shape test may reject a deeper aggregate after the node
has passed measured layout validation.

## Acceptance

The existing two-level list-record map case remains a regression. Add a
three-level nested map case and mixed list/map/tuple cases. Assert generated
WAT contains parent and child guards, child loops, measured offsets, and
reverse cleanup. Parse and validate generated modules, then run the focused
Zig tests and repository regression harness.
