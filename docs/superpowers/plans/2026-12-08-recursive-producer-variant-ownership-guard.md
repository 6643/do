# Recursive Producer Variant Ownership Guard Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to execute this plan task-by-task. The user selected native execution earlier. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add internal variant ownership guards and a guarded measured-payload visitor, while admitting only the pinned root `option<own<ticket>>` recursive producer descriptor.

**Architecture:** `OwnershipLeaf` carries an ordered root-to-leaf guard chain. The recursive producer builds it from source types and `ValuePlan`, validates it against measured variant cases, and emits tag dispatch that touches only the active case. Legacy record lifecycle routes reject guarded leaves, while the producer lease continues to reserve one state slot per potential resource occurrence.

**Tech Stack:** Zig compiler and tests, Do source fixtures, WIT, pinned `wasm-tools` 1.263.0, Rust host runner with Wasmtime 50.0.0.

**Spec:** `docs/superpowers/specs/2026-12-08-recursive-producer-variant-ownership-guard-design.md`

## Global Constraints

- The only production descriptor added is `do:recursive-producer-option-resource@0.1.0`, world `recursive-producer-option-resource`, with WIT SHA-256 `ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b`.
- The source result is `option<own<ticket>>`, with source member `make-ticket`, sink member `consume-via-stream`, stream capacity `1`, and one resource action at path `['some']` using `[resource-drop]ticket`.
- The proposed root measurement is tag offset `0`, payload offset `4`, byte size `8`, alignment `4`, tags `none=0` and `some=1`, and a 4-byte `i32` resource handle at offset `4`. Root canonical words are `[i32, i32]` and the source Core signature is `(i32, i32) -> []`. Confirm these values before changing compiler production code.
- Do not add public ownership syntax, borrowed resources, arbitrary producer expressions, arbitrary variant descriptor admission, indirect variant layouts, or general async/resource lowering.
- Empty guard chains preserve existing non-variant ownership behavior. A guard does not allocate another ownership bit or producer lease slot.
- Pre-transfer cleanup drops resource leaves only under the active case. Post-transfer guest cleanup does not drop transferred resources. Unknown tags trap before payload access and sink write, with no attempt to guess a resource arm.
- The host invalid-tag case starts from `None`, then test-only WAT changes the root tag to `2`. It asserts no ticket creation or resource drops and an empty `ResourceTable`. It does not cover cleanup for a ticket-bearing payload whose tag was corrupted.
- Keep `option<u32>`, `option<string>`, `option<list<u32>>`, existing resource producer descriptors, and host canonical-lowering failure behavior unchanged.
- Use `wasm-tools` 1.263.0 and the Rust runner's locked Wasmtime 50.0.0 for the relevant ABI and runtime gates.

## Review Focus

- Payloadless variant cases before or between payload cases must retain source case indices while measured children use compact ordinals. Pin the mapping in contract and visitor tests.
- Mutually exclusive arms may reuse the same payload region and contain the same resource type. Pin legal overlap, one deduplicated drop import, and active-arm-only cleanup in payload WAT tests.
- Unknown tags and `None` values with invalid inactive handle bytes must not read or drop the inactive handle. Pin both cases in the fixed host gate.
- Indirect variant layouts and measured case/tag drift must fail closed before WAT emission. Pin these conditions in analyzer and visitor tests.
- Guarded contracts must remain valid in shared ownership validation but fail closed in record-only lifecycle routes. Pin route rejection and the unchanged single lease slot in lifecycle tests.

---

### Task 1: Confirm the canonical ABI before compiler production changes

**Files:**

- Create: `src/build/recursive_producer_option_resource.wit`
- Create: `examples/p3-runtime/wit/recursive-producer-option-resource.wit`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`

**Interfaces:**

- Produces: two byte-identical WIT snapshots, `async fn run_option_resource_abi_probe(component_path: &Path) -> Result<()>`, and measured facts for the root variant, flattened Core words, source signature, and resource-drop import.
- Uses the WIT declaration and proposed values in the approved design. This task must not edit compiler production code or register the descriptor.

- [ ] **Step 1: Add the approved WIT snapshots.** Copy the design's package, `types`, `source`, `sink`, and world declarations exactly. Keep the compiler and runtime snapshots byte-identical.

- [ ] **Step 2: Add a temporary Core Component probe and a Wasmtime 50.0.0 host case.** The probe must call the source import for both `None` and `Some(ticket)`, expose the canonical result tag and payload handle to the test, and release the `Some` resource exactly once. Keep the probe independent of the compiler descriptor and recursive producer emitter.

- [ ] **Step 3: Run the pinned Component tools and host probe.** Generate the probe with `bin/do-toolchain` using `parse-core`, `embed-component`, `new-component`, `validate-component`, and `component-wit`. Build the existing Rust binary with `cargo build --quiet --locked --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml --bin recursive_producer_abi`, then run its new ABI-probe case.

  Expected: WIT SHA-256 is `ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b`; `None` has tag `0`; `Some` has tag `1`; root tag and payload offsets are `0` and `4`; root size and alignment are `8` and `4`; the resource handle uses `i32`; canonical words are `[i32, i32]`; source Core parameters are two `i32` values with no Core result; resource drop resolves to `[resource-drop]ticket`; `ResourceTable` is empty after each probe case.

- [ ] **Step 4: Stop on any ABI mismatch.** If the pinned tool output or Wasmtime probe differs from the expected facts, update the design and registry proposal and return for approval before continuing.

- [ ] **Step 5: Commit the WIT snapshots and ABI evidence harness.**

  Commit: `test: probe recursive option-resource ABI`

### Task 2: Register and analyze the fixed option-resource descriptor

**Files:**

- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Create: `src/build/test/check/804_recursive_producer_option_resource.do`
- Test: `src/build/codegen_component_recursive_producer.zig`
- Test: compiler and runtime WIT snapshots from Task 1

**Interfaces:**

- Consumes: Task 1's confirmed ABI and WIT SHA-256.
- Produces: exact descriptor admission for `make_ticket(mode) -> Ticket | nil` and `StreamWriter<Ticket | nil>`, with no variant admission beyond the fixed descriptor.

- [x] **Step 1: Add failing registry and analyzer tests.** Add tests named `recursive producer option-resource registry pins its WIT and measured layout`, `recursive producer option-resource analysis admits only the measured source shape`, and `recursive producer option-resource rejects WIT, source and measurement drift`.

  Assert the descriptor locator, world, source and sink names, WIT hash, source Core signature, root variant facts, `some` resource payload, resource action path, drop import, and stream capacity. Drift cases must reject hash, source signature, case name/order/tag, payload offset/size, ownership path, resource action, and extra source or sink bindings.

- [x] **Step 2: Run the focused tests and confirm they fail because the descriptor and matcher are absent.**

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-resource'`

  Expected: the new tests fail at missing registry fixture or exact matcher admission.

- [x] **Step 3: Add the registry descriptor and source fixture.** Register one resource action for `ticket` at `['some']` with drop import `[resource-drop]ticket`. Add the exact WIT fixture to `wit_fixtures`, add the new locator, and implement `option_resource_measurement_matches` using only Task 1's confirmed facts.

- [x] **Step 4: Re-run the focused analyzer suite.**

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-resource'`

  Expected: the fixed descriptor is admitted and every shape or registry drift case is rejected.

- [x] **Step 5: Commit the descriptor admission tests and registry entry.**

  Commit: `test: add recursive option-resource descriptor`

### Task 3: Add variant guards to the ownership contract

**Files:**

- Modify: `src/build/codegen_component_producer_contract.zig`
- Test: `src/build/codegen_component_producer_contract_test.zig`
- Test: `src/build/sema_stream_lease.zig`

**Interfaces:**

- Produces: `VariantOwnershipGuard { variant_path, case_name, tag }` and `OwnershipLeaf.variant_guards`, defaulting to an empty slice.
- Contract validation consumes source `AbiType` and `ValuePlan` paths. Measured case checks consume the original `MeasuredNode` in Task 4. Existing ownership leaves with empty guard chains retain current behavior.

- [x] **Step 1: Add failing contract and lease tests.** Cover a root option guard, result `ok` and `err` guards, a nested root-to-leaf chain, and multiple named variant cases. Add rejection cases for missing, extra, wrong-name, wrong-tag, duplicate, and out-of-order guards, plus a case that has no payload path to the resource. Add `variant guarded producer lease` and assert a guarded resource leaf still allocates one state slot.

- [x] **Step 2: Run the focused contract suite and confirm the new cases fail before guard validation exists.**

  Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'variant ownership guard'`

  Expected: the new positive contract cases fail because `OwnershipLeaf` has no guard field, while the existing contract suite remains unchanged.

- [x] **Step 3: Add the guard type and field, then validate the chain against source types.** Require root-to-leaf order, exact variant-node paths, a payload-bearing case, exact case name and tag from the source `AbiType`, and a resource leaf reachable through each guarded case. Use `InvalidOwnershipPath` for source guard mismatches. Task 4 validates measured case facts against the original `MeasuredNode`.

- [x] **Step 4: Run contract tests and the producer lease test.**

  Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'variant ownership guard'`

  Run: `zig test src/build/sema_stream_lease.zig --test-filter 'variant guarded producer lease'`

  Expected: guard validation passes for valid chains, rejects every malformed chain, and a guarded resource leaf still allocates exactly one producer lease state.

- [x] **Step 5: Commit the shared ownership contract change.**

  Commit: `feat: add variant ownership guards`

### Task 4: Derive guards from source paths and measured variants

**Files:**

- Modify: `src/build/codegen_component_recursive_producer.zig`
- Modify: `src/build/codegen_component_recursive_producer_wat.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`
- Test: `src/build/codegen_component_recursive_producer_wat.zig`

**Interfaces:**

- Consumes: Task 3's `OwnershipLeaf.variant_guards` contract.
- Produces: `build_ownership` paths and guards derived from each `ValuePlan.ResourceLeaf`; measured ownership lookup maps source case indices to compact measured child ordinals.

- [x] **Step 1: Add failing ownership and measured-child mapping tests.** Name the root test `recursive producer option-resource ownership guard maps source and measured paths`. Assert `path == ['some']`, one guard with empty `variant_path`, case name `some`, tag `1`, resource `ticket`, handle offset `4`, drop import `[resource-drop]ticket`, and bit `0`. Add source `result` and named-variant guard tests in `codegen_component_recursive_producer.zig`. Add a synthetic measured variant in `codegen_component_recursive_producer_wat.zig` with payloadless cases before and between payload cases, then assert source case indices map to compact child ordinals.

- [x] **Step 2: Run the focused ownership test and confirm it fails because `build_ownership` stops at the option node.**

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'option-resource ownership'`

- [x] **Step 3: Extend `build_ownership` to walk option, result, and named variant cases.** Convert each source case index in the resource path into its source case name, append a guard at the current variant path, and retain the existing record, tuple, list, and map path rules.

- [x] **Step 4: Extend measured ownership lookup.** At each variant node, match the guard's source case name and tag to `VariantMeasurement.cases[index]`, then map payload-bearing source cases to the compact `MeasuredNode.children` ordinal. Validate the measured guard path and resource handle offset before returning a leaf.

- [x] **Step 5: Run focused builder and measured-lookup tests.**

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-resource'`

  Expected: root option guard facts match the descriptor. Synthetic payloadless cases before and between payload cases map to the correct measured child without shifting source tags.

- [x] **Step 6: Commit source and measured ownership traversal.**

  Commit: `feat: derive recursive variant ownership`

### Task 5: Emit active-case payload cleanup and reject unsupported legacy use

**Files:**

- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_recursive_producer_wat.zig`
- Test: `src/build/codegen_component_producer_payload_wat_test.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: Task 4's source paths, guard chains, and measured case mapping.
- Produces: a measured variant visitor with explicit tag dispatch and active-case-only recursion. Resource import aliases are deduplicated by resource name and drop import while each leaf retains its own path and bit.

- [x] **Step 1: Add failing WAT tests.** Cover the fixed root option, a nested variant, a multi-case variant with payloadless cases, two mutually exclusive `own<ticket>` arms sharing a payload offset, and an arm containing no cleanup action. Pin tag-load width selection at maximum tags `0xff`, `0x100`, and `0x10000`.

  Assert only active cases are visited; `op=2` drops and clears the active resource once; `op=1` does not drop transferred resources; invalid tags trap before sink write; inactive handles are not loaded; the drop import is emitted once per resource/drop pair; variant payload overlap is accepted; record-field overlap is still rejected.

- [x] **Step 2: Run payload WAT tests and confirm the current option-only emitter rejects general measured variants.**

  Run: `zig test src/build/codegen_component_producer_payload_wat_test.zig --test-filter 'variant'`

- [x] **Step 3: Add case metadata and tag dispatch to the payload visitor.** Preserve source case index independently from compact child ordinal, use measured case tag and payload facts, add `variant_tag_load_instruction(max_tag: u32) []const u8` with `0xff`, `0x100`, and `0x10000` selecting `i32.load8_u`, `i32.load16_u`, and `i32.load`, visit only the selected payload, and emit `unreachable` for unknown tags before the stream write path.

- [x] **Step 4: Deduplicate resource-drop imports without merging resource occurrences.** Reuse one WAT import alias for each identical `(resource, drop_import)` pair while preserving every `ValuePlan.ResourceLeaf` path and ownership bit.

- [x] **Step 5: Add fail-closed checks for indirect variant layouts and malformed measured case metadata.** Reject indirect root or payload nodes before emitting WAT. Keep mutually exclusive variant payload overlap legal and retain record overlap validation.

- [x] **Step 6: Run new and existing payload WAT suites.**

  Run: `zig test src/build/codegen_component_producer_payload_wat_test.zig --test-filter 'variant'`

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-'`

  Expected: variant tests pass and existing option-u32, option-text, and option-list WAT tests retain their tag and cleanup assertions.

- [ ] **Step 7: Commit the variant visitor and WAT tests.**

  Commit: `feat: lower recursive variant payloads`

### Task 6: Fail closed in record-only lifecycle routes

**Files:**

- Modify: `src/build/codegen_component_owned_record_stream_producer.zig`
- Modify: `src/build/codegen_component_producer_state_ir.zig`
- Modify: `src/build/codegen_component_producer_lifecycle_state_probe.zig`
- Test: `src/build/codegen_component_producer_state_ir_test.zig`
- Test: `src/build/codegen_component_producer_lifecycle_state_probe_test.zig`
- Test: `src/build/codegen_component_producer_emitter_test.zig`

**Interfaces:**

- Consumes: guarded leaves accepted by the shared contract.
- Produces: explicit rejection from legacy record-only lifecycle map, state IR, probe, and emitter paths that do not dispatch by variant tag.

- [x] **Step 1: Add failing legacy-route tests with a guarded measured option-resource contract.** Assert shared contract validation accepts the guard, while `build_lifecycle_ir`, lifecycle-state model derivation, and the record-only producer emitter reject it before constructing lifecycle assets or WAT.

- [x] **Step 2: Run the focused lifecycle tests and confirm the current routes ignore guard conditions.**

  Run: `zig test src/build/codegen_component_producer_state_ir_test.zig --test-filter 'variant ownership guard'`

  Run: `zig test src/build/codegen_component_producer_lifecycle_state_probe_test.zig --test-filter 'variant ownership guard'`

  Run: `zig test src/build/codegen_component_producer_emitter_test.zig --test-filter 'variant ownership guard'`

- [x] **Step 3: Reject non-empty guard chains at each legacy boundary.** Preserve the existing error mapping, with `build_lifecycle_ir` returning `InvalidAsset`, lifecycle-state model derivation returning `InvalidContract`, and the producer emitter returning `InvalidLifecycle`. Keep the direct owned-record payload comparator exhaustive and return `false` for `.measured`, so the legacy route cannot admit the recursive payload. Do not reject guarded leaves in `ProducerLeaseEnv`, which continues to track each potential resource occurrence with one state slot.

- [x] **Step 4: Re-run focused lifecycle tests and existing record producer tests.** Start the record binding drift test from a valid source-field storage path before mutating its binding fact.

  Expected: guarded leaves fail closed in the three legacy routes. Existing record, list, and scalar producer lifecycle cases pass without changed output.

- [ ] **Step 5: Commit legacy-boundary guards and tests.**

  Commit: `fix: reject variant guards in legacy producer routes`

### Task 7: Add the option-resource Wasmtime lifecycle gate

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Modify: `src/build/test/test_harness.zig`
- Test: compiler and runtime WIT snapshots from Task 1

**Interfaces:**

- Consumes: the exact descriptor, generated Component WAT, and Task 1 ABI evidence.
- Produces: `OptionResourceCase`, `install_option_resource_source(linker: &mut Linker<State>, stats: Arc<Mutex<Stats>>, case: OptionResourceCase) -> wasmtime::Result<()>`, `install_option_resource_sink(linker: &mut Linker<State>, stats: Arc<Mutex<Stats>>, case: OptionResourceCase, host_gate_receivers: HostGateReceivers) -> wasmtime::Result<()>`, `run_option_resource(component_path: &Path, case: OptionResourceCase) -> Result<()>`, malformed-tag and stale-`None` Components, and a `cases=82` recursive-producer harness assertion.

- [x] **Step 1: Add the generated Component artifact path and Rust case skeleton.** Compile the `804_recursive_producer_option_resource.do` fixture, compare compiler/runtime WIT snapshots, assemble and validate the Component with the pinned toolchain, and add dispatch for the new runner cases.

- [x] **Step 2: Add ten lifecycle-mode tests using the existing mode semantics.** Use `Ready`, `Pending`, `SinkErrorBefore`, `SinkErrorAfter`, `CancelBeforeTransfer`, `CancelAfterTransfer`, `EarlyDropBeforeTransfer`, `EarlyDropAfterTransfer`, `Repeat`, and `Invalid`. The ready case returns `[Some(ticket), None]` and verifies both values. Assert source/sink counts, guest and host resource drop counts, result, and empty `ResourceTable`.

- [x] **Step 3: Add ownership assertions for active resource cases.** Before transfer, failure drops the active `Some(ticket)` once through the guest resource-drop import. After complete write, the sink owns and drops the ticket once. `None` creates and drops no ticket.

- [x] **Step 4: Add test-only malformed cases.** Inject tag `2` only after a source `None` result and require a Wasmtime `unreachable` trap, zero sink calls, zero ticket creation/drop, and an empty `ResourceTable`. For `None` stale-slot coverage, write an invalid nonzero handle at payload offset `4`, require the sink to receive `None`, and require zero resource drops and an empty table.

- [x] **Step 5: Run the focused Rust/Wasmtime gate.**

  Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

  Expected: the ten lifecycle modes and two malformed cases pass under Wasmtime 50.0.0. The output reports 12 added cases and `cases=82`. Existing option, list-entry, allocator, and host-lowering cases retain their current results.

- [x] **Step 6: Update the integration harness's exact case-count assertion and commit the host gate.**

  Commit: `test: cover recursive option-resource lifecycle`

### Task 8: Update the shared ownership model and run full verification

**Files:**

- Modify: `docs/superpowers/specs/2026-11-21-g6-2-generic-producer-resource-design.md`
- Verify: all files changed by Tasks 1-7

**Interfaces:**

- Consumes: verified ABI, compiler admission, active-case WAT, lifecycle, and compatibility evidence.
- Produces: a concise shared-model note for variant guards and a complete verification record attached to the implementation commits.

- [x] **Step 1: Update the shared ownership section.** Record that an ownership leaf may carry an ordered variant guard chain naming variant path, case, and tag. State that guards condition leaf presence without adding ownership bits, that active-case cleanup is required, and that production admission remains descriptor-specific. Preserve the historical phases and no-public-syntax constraint.

- [x] **Step 2: Verify formatting, WIT identity, and patch hygiene.**

  Run: `zig fmt --check src/build/codegen_component_producer_contract.zig src/build/codegen_component_producer_contract_test.zig src/build/codegen_component_recursive_producer.zig src/build/codegen_component_recursive_producer_wat.zig src/build/codegen_component_producer_payload_wat.zig src/build/codegen_component_producer_payload_wat_test.zig src/build/codegen_component_producer_state_ir.zig src/build/codegen_component_producer_state_ir_test.zig src/build/codegen_component_producer_lifecycle_state_probe.zig src/build/codegen_component_producer_lifecycle_state_probe_test.zig src/build/codegen_component_producer_emitter_test.zig src/build/sema_stream_lease.zig`

  Run: `cargo fmt --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml --bin recursive_producer_abi -- --check`

  Run: `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`

  Run: `cmp src/build/recursive_producer_option_resource.wit examples/p3-runtime/wit/recursive-producer-option-resource.wit`

  Run: `sha256sum src/build/recursive_producer_option_resource.wit`

  Run: `git diff --check`

  Expected: format and shell checks pass, snapshots match, and the hash is `ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b`.

- [x] **Step 3: Run ReleaseSmall, focused Zig suites, the Wasmtime gate, and the complete repository harness.**

  Run: `cd src && zig build --prefix .. -Doptimize=ReleaseSmall`

  Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'variant ownership guard'`

  Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-resource'`

  Run: `zig test src/build/codegen_component_producer_payload_wat_test.zig --test-filter 'variant'`

  Run: `zig test src/build/codegen_component_producer_state_ir_test.zig --test-filter 'variant ownership guard'`

  Run: `zig test src/build/codegen_component_producer_lifecycle_state_probe_test.zig --test-filter 'variant ownership guard'`

  Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

  Run: `./src/build/test/run_tests.sh`

  Expected: every focused suite passes, the Rust gate reports `cases=82`, and the repository harness exits successfully with all integration cases and build steps passing.

- [x] **Step 4: Review the complete diff against the design.** Confirm there is one admitted resource descriptor, all non-variant routes retain empty guards, all invalid-tag assertions use a resource-free `None` result, and no host canonical-lowering failure behavior changed.

- [x] **Step 5: Commit the shared model update and push the verified commits under the existing commit-and-push authorization.**

  Commit: `docs: record recursive variant ownership guards`

  Push: `git push origin main`

## Completion Contract

Completion requires the pinned ABI probe to match the approved layout; exact descriptor drift to fail closed; guard chains to validate against source and measured case facts; WAT to visit and clean only the active arm; legacy routes to reject unsupported guards; the Wasmtime gate to verify `Some`, `None`, all ten lifecycle modes, invalid tag, stale inactive handle, exact resource-drop counts, and empty `ResourceTable`; and all formatting, ReleaseSmall, focused, runtime, and repository-wide checks to pass.
