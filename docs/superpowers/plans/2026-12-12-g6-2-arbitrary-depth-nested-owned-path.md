# G6.2 Arbitrary-Finite-Depth Nested Owned Path Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Remove the manifest's six-level ceiling for finite, single-chain nested record paths ending in one owned-resource leaf while keeping path processing stack-safe.

**Architecture:** Replace recursive `RecordSourceField.nested_fields` trees with `RecordNestedOwnedPath`, an ordered segment slice plus one explicit owned leaf. Migrate every consumer of `RecordNestedField` and every record-stream emitter traversal to iterative flat-path operations. Keep fixed producer route admission exact.

**Tech Stack:** Zig 0.17.1, Do fixtures, pinned WIT, `wasm-tools`, Rust/Wasmtime host gates.

**Spec:** `docs/superpowers/specs/2026-12-12-g6-2-arbitrary-depth-nested-owned-path-design.md`

## Global Constraints

- Support any finite depth that fits available memory, output-size limits, and the resolved Component tools. Do not introduce a replacement numeric depth ceiling.
- Count wrapper record nodes including the root source field and excluding the owned-resource leaf. At depth 64, the flat path contains 63 intermediate segments.
- Keep each admitted nested path linear, with exactly one owned-resource leaf. Preserve multiple independent top-level paths.
- Keep branched children, borrowed/list/variant resource fields, malformed offsets, unregistered descriptors, and invalid leaf metadata fail-closed.
- Preserve existing one-through-six-level WIT, Core ABI, marker order, cleanup behavior, and lifecycle outcomes.
- Avoid recursive descent and recursive teardown for parsed nested ownership paths.
- Preserve unrelated worktree changes, including `union.md` and `hook.md`.

## Review Focus

- Malformed deep JSON and allocator failure never recurse during metadata cleanup; Task 2 tests deep invalid input and allocation-failure injection.
- A path with 1024 wrapper records parses without an integer-depth counter; a 64-wrapper descriptor reaches WIT generation and the resolved Component tools in Task 3. Record the versions observed by `bin/do-toolchain probe`.
- The leaf's storage name, resource type, drop import, and exactly-once handle transfer remain associated with the same root path at every tested depth. Tasks 1-3 assert these facts.
- Two independent top-level nested paths retain their order, storage slots, WIT declarations, and existing generated cleanup-call order. Tasks 1-3 retain their current gates.
- The existing one-level nested producer remains exact-shape-only after the metadata representation changes. Task 1 tests fixed producer descriptor matchers.

---

### Task 1: Flatten record metadata and migrate every current consumer

**Files:**

- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/codegen_component_record_stream.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/codegen_component_producer_contract_test.zig`
- Modify: `src/build/codegen_component_producer_legacy_payload.zig`
- Modify: `src/build/codegen_component_owned_record_nested_stream_producer.zig`
- Modify: `src/build/codegen_component_owned_record_stream_producer.zig`
- Modify: `src/build/codegen_component_owned_record_pair_stream_producer.zig`
- Modify: `src/build/codegen_component_parameterized_owned_record_pair_stream_producer.zig`
- Modify: `src/build/codegen_component_owned_record_triple_stream_producer.zig`
- Modify: `src/build/codegen_component_mixed_owned_record_stream_producer.zig`
- Modify: `src/build/codegen_component_list_owned_record_stream_producer.zig`
- Modify: `src/build/codegen_component_two_list_owned_record_stream_producer.zig`

**Interfaces:**

- Define `RecordNestedPathSegment { name, source_type }`.
- Define `RecordNestedOwnedLeaf { name, source_type, storage_name, resource, drop_import }`.
- Define `RecordNestedOwnedPath { segments, leaf }`.
- Replace `RecordSourceField.nested_fields` with `nested_path: ?RecordNestedOwnedPath`.
- Direct source fields keep their current storage/ownership fields and use `nested_path = null`.

- [x] Add `generic record resource metadata parses a seventh nested owned-resource level`, calling `parse_record_layout` on a generated single-chain layout and expecting success.
- [x] Run `zig test src/build/p3_async_manifest.zig --test-filter 'parses a seventh nested owned-resource level'`. Expected: fail with the current `InvalidP3AsyncManifest` depth rejection.
- [x] In `p3_async_manifest.zig`, define `RecordNestedPathSegment`, `RecordNestedOwnedLeaf`, and `RecordNestedOwnedPath`, replace `RecordSourceField.nested_fields` with optional `nested_path`, migrate manifest tests to the flat model, and replace recursive parsing with a loop over the single-child JSON chain. Require intermediate nodes to have no ownership/resource/drop/storage metadata. Validate the terminal owned leaf's source type, single storage name, resource, and drop import.
- [x] Convert `valid_record_stream_layout`, nested-path validation, storage-reference/conflict checks, and record-layout/path cleanup in `p3_async_manifest.zig` to flat loops. Preserve leaf `i32` offset/alignment and resource/drop checks. Replace the old numeric seventh-level rejection test with malformed shape tests.
- [x] Run `zig test src/build/p3_async_manifest.zig`. Expected: depth 1/6/7 parser/layout tests pass, direct fields stay flat, malformed branch/borrow/storage/drop metadata remains rejected, and the old seventh-level numeric rejection is gone.
- [x] Convert all record-stream WIT, marker, size, decode, resource-import, and release operations in `codegen_component_record_stream.zig` to flat segment loops. Emit nested WIT records in reverse segment order.
- [x] Convert producer-contract path matching to iterative flat-path comparison. Update record-layout equality to compare every segment and every leaf field.
- [x] Update the fixed nested producer matcher and legacy payload adapter for the existing one-level nested producer. Require its existing exact flat path and reject deeper producer shapes before adapting to the legacy measured payload.
- [x] Update direct-field producer validators to require `nested_path == null` where they currently require `nested_fields.len == 0`.
- [x] Migrate every remaining P3 `RecordNestedField` consumer and test to the flat path representation. Preserve malformed branch/borrow/storage tests and multiple top-level path coverage. Leave `HostBoundaryField` and `MarshalNode.children` tree representations unchanged because they are separate models.
- [x] Run focused manifest, record-stream, producer-contract, nested producer, direct/pair/parameterized-pair/triple/mixed/list/two-list producer tests. Expected: all prior fixed routes and the new flat-path tests pass with unchanged contract facts.

### Task 2: Stress iterative parse, validation, and failure cleanup

**Files:**

- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/codegen_component_record_stream.zig`
- Tests: the focused modules from Task 1

- [x] Extend generated manifest tests to depths 64 and 1024. Assert exact ordered segments and the terminal leaf storage/resource/drop data.
- [x] Add a 64-wrapper emitter test. Assert bottom-up WIT declaration order, one handle slot, one decode, one resource drop import, and one release.
- [x] Add malformed depth-1024 cases for a missing leaf, branching node, extra owned leaf, borrowed leaf, repeated storage, and invalid leaf metadata.
- [x] Run malformed depth-64 `parse_record_layout` inputs through `std.testing.checkAllAllocationFailures`; assert the expected manifest error or injected `OutOfMemory` and verify allocator cleanup. Keep the valid depth-1024 parser test separate from allocation-failure injection so each run stays bounded.
- [x] Run `zig test src/build/p3_async_manifest.zig` and focused record-stream tests. Confirm the compiler has no numeric depth check.

### Task 3: Add a 64-wrapper private descriptor and runtime lifecycle gate

**Files:**

- Modify: `src/build/p3_async_registry.json`
- Create: `examples/p3-runtime/record-resource-stream-nested-deep-probe-component.do`
- Create: `examples/p3-runtime/wit/record-resource-stream-nested-deep-probe.wit`
- Create: `examples/p3-runtime/test_do_record_resource_stream_nested_deep_probe_lowering.sh`
- Create: `examples/p3-runtime/test_rust_record_resource_stream_nested_deep_probe.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/record_resource_stream_probe.rs`
- Modify: `src/build/test/test_harness.zig`

- [x] Add an exact private record-stream descriptor with 64 wrapper records (63 intermediate segments after the root source field) and one final `own<ticket>` leaf. Pin the WIT hash and preserve the existing record-stream ABI.
- [x] Add a Do fixture whose named record chain matches the descriptor and whose producer host returns the existing entries `[111,222]`.
- [x] Add a compiler/Component gate that compares generated WIT to the new snapshot, parses Core, assembles and validates the Component, and asserts one handle slot and one drop import.
- [x] Register the deep compiler fixture in `test_harness.zig` and keep the multiple-top-level-path fixture registered.
- [x] Add a named deep route to the existing Rust host runner without changing current variants.
- [x] Cover pending, ready, and completion error. Assert entries `[111,222]`, two resource creates/drops, one stream drop, one future drop, and `table-empty=true`.
- [x] Run both deep gates. Record compiler acceptance separately from any practical limit reported by the pinned `wasm-tools` or Wasmtime versions.

### Task 4: Synchronize documentation and run complete verification

**Files:**

- Modify: `docs/async-design.md`
- Modify: `docs/design/2026-08-03-g6-2-general-resource-ownership.md`
- Modify: `examples/p3-runtime/README.md`
- Modify: `docs/host_abi_blockers.md`
- Modify: `docs/pending_blocked.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`

- [x] Replace current six-level compiler-ceiling statements with the measured finite-depth path behavior and tested external-tool boundary. Keep branch, borrowed/list/variant, and general resource shapes blocked.
- [x] Document the exact deep descriptor, Component gate, and runtime gate in the runtime README.
- [x] Run existing levels 1-6, the 64-level gate, multiple-top-level paths, and negative-admission gates.
- [x] Run `./src/build/test/run_tests.sh` and `cd src && zig build --prefix .. -Doptimize=ReleaseSmall`.
- [x] Run Zig formatting, relevant Rust formatting, changed shell `bash -n` checks, and `git diff --check`.
- [x] Search every `RecordNestedField`/`nested_fields` reference. Confirm no recursive processing or teardown remains for this P3 path. Leave unrelated host-boundary and subsystem-specific tree models unchanged.
- [x] Perform a fresh-context whole-branch review, fix Critical/Important findings with regression tests, and record deferred Minor findings.
- [x] Commit and push only this task's implementation, fixtures, and synchronized docs on the task branch.
