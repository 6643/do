# G6.2 Arbitrary-Finite-Depth Nested Owned Path Design

## Intent

Remove the compiler policy limit of six record-container levels for the existing
single-chain nested owned-resource record-stream shape. A descriptor may contain
any finite number of named record wrappers that end in one `own<T>` leaf,
subject to available memory, generated output size, and the limits of the pinned
Component toolchain.

The observed six-level rejection lives in the manifest parser. The practical
depth supported by the pinned WIT and Component tools remains to be measured.
The selected design represents the admitted chain as flat path segments and
traverses those segments iteratively.

## Goals

- Accept any finite single-child nested record path ending in exactly one owned
  resource leaf, without a compiler-defined nesting-depth ceiling.
- Keep parser, validation, storage-conflict checks, layout measurement, WIT
  declarations, Core decode, resource-drop imports, release generation, and
  error cleanup iterative in path depth.
- Preserve fail-closed validation for a nested node with multiple children,
  borrowed fields, lists, variants, and malformed resource/storage metadata.
- Preserve existing descriptors with multiple top-level nested paths, where
  each path independently ends in its registered owned-resource leaf.
- Preserve existing one-through-six-level WIT, Core ABI, resource-slot layout,
  output, and lifecycle behavior.
- Prove a deep descriptor through the configured Component tools and
  Rust/Wasmtime lifecycle runner, recording the versions resolved for the run.

## Non-goals

- Branched nested record paths, multiple owned leaves within one path, or
  arbitrary record graphs.
- Borrowed, list, or variant resource payloads.
- Public ownership syntax, general resource lowering, or changes to the
  descriptor registry's fail-closed admission model.
- A claim of mathematically infinite input. Parsing and code generation remain
  subject to process memory, time, output-size, and external-tool limits.

## Approaches

1. **Flatten the admitted nested chain into path segments.** Store the nested
   field segments in one flat sequence and make validation and emission walk it
   in order. Emit nested WIT record declarations in reverse path order so the
   current bottom-up declaration order remains stable. This matches the
   existing single-child invariant, removes recursive ownership-path teardown,
   and improves locality. It requires migrating internal readers of
   `nested_fields` and their tests.
2. **Keep the recursive tree and replace each recursive walk with an explicit
   traversal stack.** This retains the current metadata representation and is
   more extensible if branching becomes a future requirement. It requires
   separate stack-safe parsing, validation, WIT/decode/release emission, and
   error cleanup. A missed recursive path would retain a hidden stack-depth
   limit.

The selected approach is 1. The admitted shape is a linear path, so a flat path
is its direct representation. Raising the numeric ceiling would leave an
arbitrary limit and would not meet the requested behavior.

## Source and runtime contract

For each nested top-level record field, the path contains zero or more
intermediate named-record segments followed by one owned-resource leaf. The
root record's canonical layout continues to contain one `i32` resource handle
slot for this path. Core decode stores that handle once, and terminal cleanup
calls its registered resource drop once. Intermediate record depth adds WIT
type declarations and compile-time path data but does not add runtime resource
handles.

Depth counts wrapper record nodes, including the top-level source field and
excluding the owned-resource leaf. Thus depth 1 has zero intermediate path
segments, while depth 64 has 63 segments plus the root source field.

The flat representation keeps each root `RecordSourceField` as-is and replaces
its recursive child tree with an optional `RecordNestedOwnedPath`. That path
contains ordered `RecordNestedPathSegment { name, source_type }` values and a
separate `RecordNestedOwnedLeaf` carrying `name`, `source_type`, one
`storage_name`, `resource`, and `drop_import`. The root source field itself is
not repeated in the segments. Leaf ownership is `own` by construction after
successful validation. This matches the current one-child invariant while
keeping the leaf facts explicit.

All existing descriptor-specific signature, WIT hash, source-shape, storage
offset, and resource-drop checks remain in force. A deeper descriptor does not
make any unregistered payload shape lowerable by itself.

## Verification

- Generate manifest test inputs for depths 1, 6, 7, 64, and 1024. Confirm the
  parser accepts each valid single path and does not rely on an integer-sized
  recursion counter.
- Add deep malformed-path cases and confirm they fail with the existing
  manifest error while releasing all partially built metadata.
- Keep negative coverage for branching children, extra owned leaves, borrowed
  leaves, and invalid leaf storage/resource metadata.
- Keep the existing multiple-top-level-path descriptor and lifecycle gate
  green.
- Add one private deep record-stream descriptor and pinned WIT package. Use a
  depth of at least 64 for Core/WIT generation, Component parse/embed/validate,
  and the existing pending/ready/error Rust/Wasmtime lifecycle matrix.
- Verify each runtime case creates and drops the resource exactly once per
  delivered record, drops the stream and completion future once, and leaves an
  empty `ResourceTable`.
- Compare the existing one-through-six-level snapshots and lifecycle outputs
  before and after the representation change.
- Treat the deep integration fixture as a stress point, not a newly imposed
  maximum. Probe the pinned `wasm-tools` and Wasmtime versions for their
  practical limits and record any externally enforced failure boundary.
