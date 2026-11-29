# Recursive Map Assets Through Measured Value Plans

## Goal

Support a map whose value contains another map through the existing recursive `ValuePlan` route. Keep the `list<record{...map...}>` regression as an end-to-end acceptance case, and do not add a parallel nested-map emitter specialized for list records.

## Architecture

`ValuePlan.linear_assets` and its measured child paths remain the source of asset identity, pair offsets, strides, allocation actions, and cleanup order. Lifting must discover nested map spans while traversing parent entries because each parent entry can hold a different pointer and length. The parent span is validated before child pointers are read; child spans are copied and freed within their parent-entry traversal; static parent spans use the existing guarded cleanup path. Operation planning describes the recursive traversal and reverse cleanup order.

The current first consumer is an indirect root record returned through a canonical result area. After that route passes, connect the preserved list-record regression to the same recursive asset traversal. Async/resource and arbitrary producer lowering remain outside this slice.

## Constraints

- Preserve all existing uncommitted work; do not use `git reset` or `git clean`.
- Use measured map child offsets, pair stride/alignment, and each asset's allocation/free actions.
- Parent spans must be range-checked before reading child pointers. Every valid nested child span must be copied and freed before leaving its parent entry.
- A failed nested span guard must reach the existing cleanup path for already accepted parent spans.
- Honor the configured realloc symbol for every allocation and free.
- Do not claim arbitrary nested aggregates are complete while other path and producer boundaries remain.

## Tasks

### Task 1: Operation-plan contract

- [x] Add a RED test for a root record with `map<u32, map<u32, u32>>` and assert measured traversal and cleanup order.
- [x] Make recursive asset paths traverse inline map/list children and plan lift visits parent assets before nested assets, while cleanup remains reverse.

### Task 2: Recursive root-record WAT lift

- [x] Add a RED test for lifting the nested map through the root-record result-area route.
- [x] Skip nested spans during fixed result-area slot preflight; discover them in the parent map loop.
- [x] Recursively construct map arrays/values using measured pair offsets, validate child spans, and free each child span within the parent traversal.
- [x] Emit recursive map GC types for the same measured path names.
- [x] Validate the generated module with `wasm-tools parse` and the focused Zig tests.

### Task 3: Connect the list-record acceptance case

- [x] Keep the preserved `list<record{entries: map<u32, map<u32, u32>>}>` case on the bounded list-record emitter with recursive `ValuePlan` asset validation; the generic root-list producer remains outside this slice.
- [x] Verify lower/lift copy and cleanup contracts, including multiple parent entries and zero-length nested maps.

### Task 4: Regression and status

- [x] Run `cd src && zig build test --summary all` and `./src/build/test/run_tests.sh`.
- [x] Record the next exact unsupported shape; status documentation remains unchanged because the supported implementation boundary did not change.
