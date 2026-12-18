# Recursive Producer `option<u32>` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to implement this plan task by task.

**Goal:** Admit one hash-pinned recursive producer whose synchronous source returns `option<u32>` and forwards it unchanged to a capacity-one stream.

**Architecture:** Extend recursive payload manifest decoding for `option`, bind one new descriptor to its exact WIT and measured layout, then add measured tag dispatch to the recursive producer payload emitter. Verify both cases and lifecycle behavior through the existing Rust/Wasmtime Component gate.

**Tech Stack:** Current repository toolchain mode, observed as Zig 0.17.1, `wasm-tools` 1.263.0, Wasmtime Rust crate 50.0.0, Rust 1.100.0, WIT, and Component tooling.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-option-u32-design.md`

## Global Constraints

- Admit only `do:recursive-producer-option-u32@0.1.0` with WIT SHA-256 `07df4ce4cc38e5f0e575336852df2e2d20095ff5278faf5a9fc4f1770918c883`.
- Keep `src/build/recursive_producer_option_u32.wit` and `examples/p3-runtime/wit/recursive-producer-option-u32.wit` byte-identical.
- The Do source and sink use the exact root type `u32 | nil`, mapped to WIT `option<u32>`.
- The source call occurs once per producer invocation, and its value reaches the sink unchanged.
- Pin the measured option layout to tag offset `0`, payload offset `4`, total size `8`, alignment `4`, `none` tag `0` without payload, and `some` tag `1` with a `u32` payload at offset `4`.
- Read only the one-byte canonical tag. Padding between the tag and payload offsets does not participate in variant matching.
- Use the measured source Core ABI. For its two canonical result words, use the existing source result-area call path with two `i32` parameters and no Core results.
- Keep this slice at the root `option<u32>` with zero resource leaves and zero dynamic payload allocations.
- Invalid runtime tags trap before the stream sink call. Inject the invalid tag only in test-generated Core WAT.
- Preserve existing descriptor and source-expression rejection behavior.

## Review Focus

- Source type order and nil mapping. Test `u32 | nil` admission and reject the reversed, incomplete, or unrelated union in Task 2.
- WIT case names, tags, payload presence, and offsets. Mutate each measured fact and require analyzer rejection in Task 2.
- Inactive `none` payload bytes. Test `Some(41)` followed by `None` in one Component instance and require the second value to remain `None` in Task 4.
- Invalid tag behavior. Inject tag `2` into test-only Core WAT and require a Wasmtime trap before any sink call in Task 4.
- Canonical tag width and padding. Require an unsigned byte load (`i32.load8_u`), set the adjacent padding byte to `0xff` in test-only Core WAT, and require `Some(41)`/`None` delivery to remain unchanged.
- Lifecycle cleanup with no resources or list spans. Exercise all ten existing lifecycle modes and assert an empty `ResourceTable` plus zero allocator requests and releases in Task 4.

## File Map

- `src/build/p3_async_manifest.zig` will parse an option source type from the recursive payload registry and test that parsing.
- `src/build/p3_async_registry.json` will register the exact package, recursive payload tree, stream ABI, and source ABI.
- `src/build/recursive_producer_option_u32.wit` and `examples/p3-runtime/wit/recursive-producer-option-u32.wit` will hold identical compiler and runtime WIT snapshots.
- `src/build/codegen_component_recursive_producer.zig` will register the WIT fixture, match `u32 | nil`, pin the descriptor measurement, and test admission and drift rejection.
- `src/build/test/check/801_recursive_producer_option_u32.do` will define the exact source and sink program used by compiler and runtime gates.
- `src/build/codegen_component_producer_payload_wat.zig` will validate the measured option tag and read only the active payload.
- `examples/p3-runtime/test_rust_recursive_producer.sh` will build, embed, validate, and run the new Component, including a test-only invalid-tag variant.
- `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs` will provide `Option<u32>` source and stream host implementations and lifecycle assertions.
- `docs/roadmap_status.md` will record the exact admitted descriptor, measured layout, toolchain evidence, and remaining boundaries.

---

### Task 1: Parse recursive option source types

**Files:**

- Modify: `src/build/p3_async_manifest.zig`

**Interfaces:**

- Consumes: Recursive payload JSON with `{"kind":"option","value":{"kind":"scalar","scalar":"u32"}}`.
- Produces: `parse_recursive_payload_type` returns a validated `wit_abi_types.AbiType` of kind `.option` with one `u32` child.

- [x] **Step 1: Add the failing parser test.** Add `test "recursive producer payload parser accepts option source types"` using `std.json.parseFromSlice` and the exact JSON above. Assert the parsed type is `.option` and its payload is `.scalar(.u32)`.

- [x] **Step 2: Run the focused test and verify it fails.**

Run: `zig test src/build/p3_async_manifest.zig --test-filter 'recursive producer payload parser accepts option source types'`

Expected: FAIL with `InvalidP3AsyncManifest` because `parse_recursive_payload_type` has no `option` case.

- [x] **Step 3: Add the option parser branch.** In `parse_recursive_payload_type`, accept only `kind` and `value`, recursively parse the value, and construct `wit_abi_types.AbiType.option`. Keep other unknown source kinds rejected.

- [x] **Step 4: Run the focused test and verify it passes.**

Run: `zig test src/build/p3_async_manifest.zig --test-filter 'recursive producer payload parser accepts option source types'`

Expected: PASS.

- [x] **Step 5: Commit the parser change.**

```bash
git add src/build/p3_async_manifest.zig
git commit -m "feat: parse recursive option payload types"
```

### Task 2: Register and admit the measured option producer

**Files:**

- Create: `src/build/recursive_producer_option_u32.wit`
- Create: `examples/p3-runtime/wit/recursive-producer-option-u32.wit`
- Create: `src/build/test/check/801_recursive_producer_option_u32.do`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: Task 1 option source-type parser.
- Produces: `analyze` admits only the registered option descriptor, source result `u32 | nil`, sink element `u32 | nil`, one source call, and zero resource leaves.

- [x] **Step 1: Add the failing descriptor and analyzer tests.** Create `801_recursive_producer_option_u32.do` and add a registry test for the pinned hash and measured tree. Add an analyzer test using the fixture that asserts the root kind, case names/tags, case payload presence, child scalar kind, canonical words `[i32, i32]`, empty resource/asset lists, and source call argument. Add rejection mutations for WIT hash, source union shape, case name/order/tag, payload presence/offset/size/alignment/core word, tag offset, total size, alignment, and direct or slot indirect layout.

- [x] **Step 2: Run the focused tests and verify they fail.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32'`

Expected: FAIL with `UnsupportedP3RecursiveProducer` because the descriptor is absent.

- [x] **Step 3: Add the pinned WIT and registry entry.** Write the WIT world from the design document. Require SHA-256 `07df4ce4cc38e5f0e575336852df2e2d20095ff5278faf5a9fc4f1770918c883` and byte-compare the two snapshots. Register source Core parameters `i32, i32` with no Core results, sink stream element `option<u32>`, stream capacity `1`, and the measured variant cases specified in Global Constraints. Set `resource_actions` to an empty array. After registration, rerun the analyzer test and confirm it reaches source matching and still fails until the option matcher is added.

- [x] **Step 4: Add the WIT fixture and recursive producer admission.** Add the WIT fixture to `wit_fixtures`, extend `TypeMatcher.match` for exact `u32 | nil`, and bind this package to the measured option tree. Preserve the existing multi-word result-area path for the source call.

- [x] **Step 5: Run the focused analyzer tests and verify they pass.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32'`

Expected: PASS for admission and every descriptor/type/layout drift rejection.

- [x] **Step 6: Commit the descriptor and analyzer changes.**

```bash
git add src/build/recursive_producer_option_u32.wit examples/p3-runtime/wit/recursive-producer-option-u32.wit src/build/test/check/801_recursive_producer_option_u32.do src/build/p3_async_registry.json src/build/codegen_component_recursive_producer.zig
git commit -m "feat: admit recursive option u32 producer"
```

### Task 3: Emit measured option tag dispatch

**Files:**

- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: Task 2 `ValuePlan` and measured option tree.
- Produces: `emit` generates an option validator that accepts only tags `0` and `1`, reads the `u32` payload only for tag `1`, and traps on any other tag.

- [x] **Step 1: Add the failing generated-WAT test.** Call `emit_component_wat_for_tokens` with the new fixture. Assert the generated source import uses two `i32` parameters with no Core results, reads the tag using an unsigned byte load, the `none` branch does not load offset `4`, the `some` branch loads the measured `u32` at offset `4`, and an invalid tag reaches `unreachable` before `$stream-write`.

- [x] **Step 2: Run the focused test and verify it fails.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32 WAT'`

Expected: FAIL with `UnsupportedPayloadLayout` at the variant node.

- [x] **Step 3: Add measured option handling to the payload builder.** In `Builder.visit`, accept `NodeKind.option` only when the measured two-case tree matches `none` tag `0` with no payload and `some` tag `1` with one `u32` child at offset `4`. Emit the tag guard before validating or forwarding the child. Keep `result` and general `variant` nodes on the existing fail-closed path. Extend child-slot resolution only for this option payload.

- [x] **Step 4: Run the focused generated-WAT test and verify it passes.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32 WAT'`

Expected: PASS, with invalid-tag guard preceding the stream write.

- [x] **Step 5: Commit the emitter change.**

```bash
git add src/build/codegen_component_producer_payload_wat.zig src/build/codegen_component_recursive_producer.zig
git commit -m "feat: lower recursive option u32 payloads"
```

### Task 4: Verify Component lifecycle and invalid tags

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`

**Interfaces:**

- Consumes: Task 3 generated Core WAT and the pinned option WIT package.
- Produces: A Wasmtime gate for `None`, `Some(41)`, stale-payload reuse, invalid tags, and all ten lifecycle modes.

- [x] **Step 1: Add the failing shell gate.** Add the option descriptor artifact paths, build and validate its Component from `801_recursive_producer_option_u32.do`, compare generated WIT with both byte-identical snapshots, and invoke the runner with `option-ready`. Leave the runner without option routing so this test reaches a clear missing-case failure.

- [x] **Step 2: Run the focused runtime gate and verify it fails.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: FAIL because the runner has no option descriptor cases yet.

- [x] **Step 3: Add Option<u32> host support and cover both active values.** Add the source returning `Some(41)` or `None` and a `StreamReader<Option<u32>>` sink. Assert the source and sink counts, terminal result, empty `ResourceTable`, and zero allocation/release counts. Run `Some(41)` and then `None` in the same instantiated Component and Store, and assert the sink receives `[Some(41), None]` in order.

- [x] **Step 4: Exercise the ten lifecycle modes.** Cover `ready`, `pending`, `sink-error-before`, `sink-error-after`, `cancel-before-transfer`, `cancel-after-transfer`, `early-drop-before-transfer`, `early-drop-after-transfer`, `repeat`, and `invalid`. Match the existing recursive producer gate's result, polling, cancellation, stream-drop, and source/sink call expectations, with option payloads and zero payload allocation/resource cleanup counts.

- [x] **Step 5: Add a test-only malformed-tag Component.** Derive a test WAT copy from generated Core WAT and replace the unique source-call sequence with a version that stores tag `2` at the measured tag offset after the source returns. Build and validate a separate Component. Assert the runner observes a Wasmtime trap, source calls equal `1`, sink calls equal `0`, and `ResourceTable` remains empty. Keep the mutation in the test script only.

- [x] **Step 6: Run the focused runtime gate and verify it passes.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: PASS for the existing recursive producer cases and the new option lifecycle and invalid-tag cases.

- [x] **Step 7: Commit the runtime gate.**

```bash
git add examples/p3-runtime/test_rust_recursive_producer.sh examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs
git commit -m "test: cover recursive option producer lifecycle"
```

### Task 5: Record support boundary and run repository verification

**Files:**

- Modify: `docs/roadmap_status.md`
- Verify: all files from Tasks 1-4

**Interfaces:**

- Consumes: Passing analyzer, generated-WAT, Component validation, and Rust/Wasmtime evidence from prior tasks.
- Produces: A roadmap entry naming only the hash-pinned root `option<u32>` producer and its measured lifecycle evidence.

- [x] **Step 1: Add the roadmap entry.** Record the descriptor hash, measured layout, source result-area signature, both option values, ten lifecycle modes, invalid-tag trap, zero allocation/resource counts, and active tool versions. Keep borrowed option payloads, nested or general variants, text/list/resource-bearing option payloads, general async, and arbitrary producer expressions pending. Preserve the status of existing recursive producer descriptors.

- [x] **Step 2: Run formatting and syntax checks.**

Run: `zig fmt --check src/build/p3_async_manifest.zig src/build/codegen_component_recursive_producer.zig src/build/codegen_component_producer_payload_wat.zig`

Run: `cargo fmt --check --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml`

Run: `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: all commands exit successfully.

- [x] **Step 3: Run the focused and full verification gates.**

Run: `zig test src/build/p3_async_manifest.zig --test-filter 'recursive producer payload parser'`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer'`

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Run: `./src/build/test/run_tests.sh`

Run: `git diff --check`

Expected: every command succeeds, the new descriptor WIT snapshots have identical bytes and the recorded SHA-256, and the full test summary is captured in `docs/roadmap_status.md`.

- [x] **Step 4: Commit the roadmap and verification record.**

```bash
git add docs/roadmap_status.md
git commit -m "docs: record recursive option producer coverage"
```
