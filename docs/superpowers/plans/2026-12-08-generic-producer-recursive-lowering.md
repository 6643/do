# G6.2 Generic Producer Recursive Lowering Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 将所有当前已准入的 ProducerContract routes 和 recursive producer 收敛到一条 source analysis、payload normalization、ownership derivation、validation、lifecycle IR 和 Component emission 路径。

**Architecture:** Registered descriptor facts 与 Do source plan 分别提供 capability 和调用输入. 一个 typed producer contract 连接 source/sink、producer input policy、measured payload 和 terminal cleanup. 同一递归 normalizer 对齐 AbiType、MeasuredNode 与 ValuePlan 并推导资源、variant guard、list allocation 和 cleanup facts. 统一 source analyzer 与 emitter 消费该 contract, 保留现有 descriptor admission 和 runtime evidence 作为 conformance matrix.

**Tech Stack:** Zig 0.17.1, WIT, pinned `wasm-tools` 1.263.0, Rust/Cargo 1.100.0, Wasmtime 50.0.0.

**Spec:** `docs/superpowers/specs/2026-12-08-generic-producer-recursive-lowering-design.md`

## Global Constraints

- 只准入具有完整 measured canonical facts 和明确 cleanup action 的输入, 其它形状在 WAT emission 前 fail closed.
- Borrowed resource admission 需要 pinned async Component ABI 与 lifecycle 证据后才能进入支持矩阵.
- 不纳入 public ownership syntax、任意 Do producer expression、general D2 filesystem/HTTP async 或未测量 WIT value forms.
- 缺少 measurement、source/measured path drift、未知 resource action、重复 ownership path、cleanup ledger mismatch、越界 span、invalid variant-tag mapping 和 unsupported producer input form 必须在 WAT emission 前返回 typed error.
- 保持当前已准入 route 的 WIT hash、canonical offsets/sizes/alignment、Core signature、错误层、已有 WAT markers、resource drop counts 和 ResourceTable 行为.
- Component lifecycle lowering 继续要求 complete-write transfer commit、pre-transfer reverse cleanup 和 terminal cleanup ordering.

## Review Focus

- Descriptor hash、source/sink identity 或 Core signature 漂移时, analyzer 必须在 WAT emission 前拒绝. Task 3 固定 source analyzer 的 identity/hash/signature drift tests.
- AbiType、MeasuredNode、ValuePlan 的 child count、name/tag mapping、offset、alignment、Core words 或 indirect facts 不一致时, normalizer 必须拒绝. Task 2 固定树对应关系与 malformed-measurement tests.
- Variant 中 payloadless case、非连续 tag、active-arm cleanup、inactive stale payload 和 invalid tag 必须遵守当前 measured tag mapping. Task 2 与 Task 4 固定 visitor 和 WAT assertions, Task 6 固定 Wasmtime cases.
- List/map allocation 的长度上限、算术溢出、物理越界、empty span 和 reverse release 必须保持可验证. Task 2 固定 normalizer tests, Task 4 固定 emitted WAT, Task 6 固定 runtime cases.
- Unknown/borrowed resource action、重复 resource path、variant guard drift、partial write 和 transfer 后 rollback 必须被拒绝或按 contract cleanup. Task 2 固定 contract tests, Task 6 固定 lifecycle 与 ResourceTable assertions.

---

### Task 1: Replace optional producer input fields with a typed policy

**Files:**

- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/codegen_component_producer_contract_test.zig`
- Modify: `src/build/codegen_component_producer_state_ir.zig`
- Modify: `src/build/codegen_component_producer_state_ir_test.zig`
- Modify: `src/build/codegen_component_producer_lifecycle_state_probe.zig`
- Modify: `src/build/codegen_component_producer_lifecycle_state_probe_test.zig`
- Modify: `src/build/codegen_component_producer_emitter.zig`
- Modify: `src/build/codegen_component_producer_emitter_test.zig`
- Modify: `src/build/codegen_component_owned_record_stream_producer.zig`

**Interfaces:**

- Produces `ProducerInputPolicy`, a tagged union with `none`, `runtime_count`, `runtime_mode`, `batch`, and `parameterized_pair` cases. The count case carries `parameter`, `maximum`, and optional `control_modes`, which map to the maximum list length while the original value remains available for cancellation control. The mode case carries `parameter`. The batch case carries `mode_parameter` and `lengths`. The parameterized-pair case carries `mode_parameter`, `left_seed_parameter`, `right_seed_parameter`, `producer_core_params`, and `producer_core_results`.
- Replaces the flat optional input fields on `ProducerContract` with `input: ProducerInputPolicy`. Source-call arguments parsed from Do remain in the source plan introduced in Task 3.
- `ProducerContract.input` is the only normalized owner of runtime count, mode, batch, and parameterized-pair facts. Registry-decoding compatibility fields remain behind the descriptor adapter until Task 3.

- [x] **Step 1: Add the failing test `producer contract normalizes typed input policy for every registered route`.** Extend `producer_contract_test.zig` to enumerate current ProducerContract descriptors and assert their normalized policy, including runtime count `u32` with maximum `3`, batch lengths `[2, 1]`, parameterized-pair seed names and Core signatures, and every mode/none policy currently present.

- [x] **Step 2: Run the focused policy test and confirm it fails on the old contract shape.**

Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'producer input policy'`

Expected: FAIL because `ProducerContract` does not yet expose the typed `input` policy.

- [x] **Step 3: Add `ProducerInputPolicy` and map descriptor input facts into it.** Update contract builders and `validate_contract` to construct and validate exactly one policy case. Update the lifecycle state probe, emitter, direct-route parity helper, and existing tests to read the tagged policy instead of optional fields.

- [x] **Step 4: Run contract and lifecycle-IR suites.**

Run: `zig test src/build/codegen_component_producer_contract_test.zig`

Run: `zig test src/build/codegen_component_producer_state_ir_test.zig`

Run: `zig test src/build/codegen_component_producer_lifecycle_state_probe_test.zig`

Expected: PASS with all registered descriptor input values unchanged and invalid batch/count combinations rejected.

- [ ] **Step 5: Include the typed producer input contract in the consolidated final commit after whole-plan review.**

```bash
git add src/build/codegen_component_producer_contract.zig src/build/codegen_component_producer_contract_test.zig src/build/codegen_component_producer_state_ir.zig src/build/codegen_component_producer_state_ir_test.zig src/build/codegen_component_producer_lifecycle_state_probe.zig src/build/codegen_component_producer_lifecycle_state_probe_test.zig src/build/codegen_component_producer_emitter.zig src/build/codegen_component_producer_emitter_test.zig src/build/codegen_component_owned_record_stream_producer.zig
git commit -m "refactor: type producer input policy"
```

### Task 2: Normalize payload and ownership from the recursive ABI tree

**Files:**

- Create: `src/build/codegen_component_producer_payload_plan.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Modify: `src/build/codegen_component_producer_contract_test.zig`
- Modify: `src/build/codegen_component_producer_payload_wat_test.zig`

**Interfaces:**

- Produces `producer_contract.PayloadPlan` with `source_type: *const AbiType`, `measured: MeasuredNode`, `value_plan: *const ValuePlan`, and derived `list_allocations`.
- Produces `NormalizedPayload { payload: PayloadPlan, ownership: OwnershipTransferPlan }`.
- Produces `normalize(allocator: std.mem.Allocator, input: Input) !NormalizedPayload` in `codegen_component_producer_payload_plan.zig`. `Input` contains the AbiType, MeasuredNode, ValuePlan, registered resource actions, and `allocation_limits: []const AllocationLimit`, where `AllocationLimit` is `{ path: []const []const u8, maximum: u32 }`.
- During migration, scalar/record/list legacy payload values remain descriptor-input adapters. The measured case stores the complete `PayloadPlan` directly and cannot represent a separate missing `measured_payload` state.

- [x] **Step 1: Add failing normalizer tests for recursive type/layout/path alignment.** Add `producer payload normalizer aligns ABI type, measured tree, and ValuePlan` and `producer payload normalizer derives active variant guards and list cleanup`. Cover scalar, tuple, record, option/result/variant, list/map, resource leaves, nested guards, list allocations, and reverse cleanup. Assert that payloadless variant cases produce no resource leaf and each repeated resource occurrence retains a distinct cleanup entry.

- [x] **Step 2: Add the failing test `producer payload normalizer rejects incomplete or mismatched facts`.** Cover descriptor identity drift, source/ValuePlan path mismatch, measured child/name/tag/offset/alignment/Core-word mismatch, unknown resource action, borrowed resource, duplicate ownership path, incomplete cleanup ledger, invalid list limit, and unsupported indirect facts.

- [x] **Step 3: Run the focused normalizer tests and confirm they fail before implementation.**

Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'producer payload normalizer'`

Expected: FAIL because the shared recursive normalizer is not wired into the contract tests.

- [x] **Step 4: Implement `normalize` as one synchronized AbiType/MeasuredNode/ValuePlan traversal.** Derive ownership leaves, variant guard chains, list allocation entries, and cleanup ordering from the aligned tree and registered actions. Reject incomplete or contradictory facts before constructing a contract.

- [x] **Step 5: Replace the recursive producer's local ownership traversal with `normalize`.** Store the returned `PayloadPlan` and `OwnershipTransferPlan` in the recursive producer contract while preserving the analyzer arena as their owner.

- [x] **Step 6: Run normalizer, recursive producer, and payload WAT suites.**

Run: `zig test src/build/codegen_component_producer_contract_test.zig --test-filter 'producer payload normalizer'`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer ownership'`

Run: `zig test src/build/codegen_component_producer_payload_wat_test.zig`

Expected: PASS with resource paths and active variant guards matching the measured tree. All malformed facts fail closed.

- [ ] **Step 7: Include the recursive payload normalizer in the consolidated final commit after whole-plan review.**

```bash
git add src/build/codegen_component_producer_payload_plan.zig src/build/codegen_component_producer_contract.zig src/build/codegen_component_recursive_producer.zig src/build/codegen_component_producer_contract_test.zig src/build/codegen_component_producer_payload_wat_test.zig
git commit -m "feat: normalize producer payload recursively"
```

### Task 3: Add one descriptor-driven producer analyzer

**Files:**

- Create: `src/build/codegen_component_producer_plan.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_producer_expression.zig`
- Modify: `src/build/codegen_component_async_plan.zig`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Modify: `src/build/codegen_component_producer_contract_test.zig`

**Interfaces:**

- Produces `ProducerPlan` with an owned arena, descriptor identity/hash, normalized source and sink bindings, source invocation arguments, an ordered producer-entry parameter role map, the producer entry function, and `ProducerContract`. `ProducerPlan.deinit()` releases all owned descriptor normalization, AbiType, MeasuredNode, ValuePlan, and path storage.
- Produces `ProducerDescriptorView` with descriptor identity/hash, `SourceContract`, `SinkContract`, `ProducerInputPolicy`, the ordered producer-entry role map, terminal facts, and payload evidence. Recursive evidence carries AbiType, measured facts, and resource actions. Legacy evidence borrows current record/list facts for conversion at this boundary.
- The ordered producer-entry role map comes from `canonical.producer_entry_params`, with a semantic role, Do parameter name, and Core type for each position. The analyzer validates all three against the producer function signature.
- Produces `ProducerPlan.analyze(allocator: std.mem.Allocator, tokens: []const lexer.Token, registry: p3_async_manifest.Registry) !ProducerPlan` and `producer_contract.producer_contract_from_descriptor(allocator: std.mem.Allocator, descriptor: Descriptor) !ProducerContract`.
- Produces `producer_contract.producer_descriptor_view(allocator: std.mem.Allocator, descriptor: Descriptor) !ProducerDescriptorView`. `producer_contract_from_descriptor` consumes this view and no longer requires `LoweringShape`. It routes both recursive facts and legacy measured-layout adapters into the Task 2 normalizer.
- The source plan distinguishes one registered source invocation from source-less generated input. Its argument forms are `constant`, `producer parameter`, or a bounded generated index already represented by current descriptors. Local source/sink aliases resolve through descriptor locator/member/signature. Producer-entry parameters retain their semantic role order so equal Core types cannot hide a seed swap.

- [x] **Step 1: Add the failing test `generic producer analyzer admits every registered producer descriptor`.** Exercise the 12 current legacy ProducerContract routes and all 8 current recursive producer descriptors through `ProducerPlan.analyze`. Assert the descriptor hash, source/sink identity and Core signatures, producer input policy, source result type, ordered entry role map, and normalized ownership/payload plan. Include pair/triple source and sink local aliases with unchanged external identities.

- [x] **Step 2: Add the failing test `generic producer analyzer rejects descriptor, source, and cleanup drift`.** Cover wrong WIT hash, source/sink identity mismatch, Core signature drift, duplicate or missing host bindings, altered source result, repeated source call, arbitrary expression, borrowed source resource, malformed input policy, same-typed producer-entry role reordering, and unknown cleanup action. Assert rejection occurs before WAT emission.

- [x] **Step 3: Run the focused analyzer suite and confirm route-specific admission is still required.**

Run: `zig test src/build/codegen_component_producer_plan.zig --test-filter 'generic producer analyzer'`

Expected: FAIL because `ProducerPlan.analyze` does not yet accept the full registered producer matrix.

- [x] **Step 4: Implement descriptor projection and one source analyzer.** Parse the existing producer source forms from descriptor capability and `ProducerInputPolicy`. Resolve local import aliases by external identity and signature, then validate producer-entry parameters against the ordered role map. Do not add a per-payload matcher or accept arbitrary Do expressions. Keep non-producer async analyzers unchanged.

- [x] **Step 5: Route contract construction through the generic descriptor adapter.** Remove `producer_contract_from_shape` call sites from producer analysis. Keep legacy layout conversion only at the input boundary and use the same normalized payload/ownership validator for every accepted producer.

- [x] **Step 6: Run generic analyzer, contract, and recursive producer suites.**

Run: `zig test src/build/codegen_component_producer_plan.zig --test-filter 'generic producer analyzer'`

Run: `zig test src/build/codegen_component_producer_contract_test.zig`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer'`

Expected: PASS for every currently registered producer descriptor. Unsupported source forms still fail before WAT generation.

- [ ] **Step 7: Include the descriptor-driven producer analyzer in the consolidated final commit after whole-plan review.**

```bash
git add src/build/codegen_component_producer_plan.zig src/build/codegen_component_producer_contract.zig src/build/codegen_component_producer_expression.zig src/build/codegen_component_async_plan.zig src/build/codegen_component_recursive_producer.zig src/build/codegen_component_producer_contract_test.zig
git commit -m "feat: analyze registered producers generically"
```

### Task 4: Emit producer Components from one contract and lifecycle IR

**Files:**

- Create: `src/build/producer_stream_template.wat`
- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_producer_plan.zig`
- Modify: `src/build/codegen_component_producer_emitter.zig`
- Create: `src/build/codegen_component_producer_construction.zig`
- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_producer_facts.zig`
- Modify: `src/build/codegen_component_producer_state_ir.zig`
- Modify: `src/build/codegen_component_producer_emitter_test.zig`
- Modify: `src/build/codegen_component_producer_state_ir_test.zig`
- Modify: `src/build/codegen_component_producer_payload_wat_test.zig`

**Interfaces:**

- Produces `producer_facts.route_facts_from_contract(allocator: std.mem.Allocator, contract: ProducerContract) !RouteFrameFacts`. It derives canonical frame facts and payload bindings from the normalized contract and typed producer input policy.
- Produces `producer_emitter.emit_producer_wat(allocator, plan: *const ProducerPlan) ![]u8` and `producer_emitter.emit_producer_component_wit(allocator, plan: *const ProducerPlan) ![]u8`.
- The generic WAT entry calls `producer_payload_wat.emit` for payload validation/release and `producer_state_ir.build_frame_map` plus `build_lifecycle_ir` for ownership and terminal cleanup. Payload-kind recursion lives in the visitor. Producer control behavior comes from `ProducerInputPolicy`.
- Produces a typed `OutputConstruction` tree parsed from descriptor data and stored on `ProducerPlan`. Nodes cover source calls, producer parameters, typed literals, generated indices and checked integer expressions, record/tuple/variant children, and bounded lists. One recursive visitor validates the tree against the normalized ABI/measured/ValuePlan tree and emits its construction operations.

- [x] **Step 1: Add the failing test `generic producer emitter derives frame facts from normalized contract`.** Use one scalar, one list, one nested record, one variant-resource, and one dynamic-list contract. Assert their frame maps derive from contract facts, their output has one payload validation/release path, and their lifecycle IR records complete-write transfer plus reverse pre-transfer cleanup.

- [x] **Step 2: Add the failing test `generic producer emitter rejects malformed contract before WAT`.** Cover missing payload facts, invalid resource ownership paths, active-arm tag drift, list span overflow, and lifecycle frame overlap. Assert emission returns an error before a WAT string is returned.

- [x] **Step 3: Add failing `OutputConstruction` tests.** Cover source-call signature drift, ABI child-name/ordinal mismatch, missing variant payload construction, missing or excess list elements, invalid count source, generated-index overflow, and resource construction paths that do not match normalized ownership.

- [x] **Step 4: Run emitter and state-IR tests to confirm the new generic entry and construction visitor are absent.**

Run: `zig test src/build/codegen_component_producer_emitter_test.zig --test-filter 'generic producer emitter'`

Run: `zig test src/build/codegen_component_producer_state_ir_test.zig --test-filter 'generic producer frame'`

Expected: FAIL because no shared contract-only frame/emitter entry or recursive output-construction visitor exists.

- [x] **Step 5: Implement descriptor construction facts and validation.** Parse the bounded recursive nodes into `ProducerPlan`; validate them against source signature, `ProducerInputPolicy`, and the normalized payload tree before emission.

- [x] **Step 6: Implement contract-derived frame facts and the shared WAT/WIT entrypoints.** Reuse the existing payload visitor and lifecycle IR. The WAT builder consumes only `OutputConstruction`, typed input policy, registered imports, and lifecycle facts. Emit cleanup for every completed source result if a later construction operation fails.

- [x] **Step 7: Verify recursive fixtures generate parseable Core WAT and valid Components.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: all current recursive producer Components validate and their existing Wasmtime lifecycle assertions pass through the shared payload visitor.

- [x] **Step 8: Run shared emitter, payload visitor, and lifecycle suites.**

Run: `zig test src/build/codegen_component_producer_emitter_test.zig`

Run: `zig test src/build/codegen_component_producer_payload_wat_test.zig`

Run: `zig test src/build/codegen_component_producer_state_ir_test.zig`

Expected: PASS with stable marker values, cleanup stages, allocation rollback, and complete-write transfer semantics.

- [ ] **Step 9: Include the shared Component emitter in the consolidated final commit after whole-plan review.**

```bash
git add src/build/producer_stream_template.wat src/build/p3_async_manifest.zig src/build/p3_async_registry.json src/build/codegen_component_producer_plan.zig src/build/codegen_component_producer_construction.zig src/build/codegen_component_producer_emitter.zig src/build/codegen_component_producer_payload_wat.zig src/build/codegen_component_producer_facts.zig src/build/codegen_component_producer_state_ir.zig src/build/codegen_component_producer_emitter_test.zig src/build/codegen_component_producer_state_ir_test.zig src/build/codegen_component_producer_payload_wat_test.zig
git commit -m "feat: emit producer Components from shared contract"
```

### Task 5: Route normal Component generation through the generic producer path

**Files:**

- Modify: `src/build/codegen_component_async.zig`
- Modify: `src/build/codegen_component_async_shape_test.zig`
- Modify: `src/build/codegen_component_async_plan.zig`
- Modify: `src/build/codegen_component_producer_plan.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_producer_construction.zig`

**Interfaces:**

- Adds one `.producer_stream` target to the async Component dispatcher. It consumes `ProducerPlan.analyze` and calls `emit_producer_wat` plus `emit_producer_component_wit`.
- All 12 legacy ProducerContract routes and 8 recursive producer descriptors enter the same target. Other `LoweringShape` and non-producer async targets keep their current dispatch.
- Every admitted producer descriptor carries or is adapted at the manifest boundary to one validated `OutputConstruction` tree. Construction values and repeated source-call counts are explicit descriptor facts; the emitter does not infer them from resource paths or route identity.
- Route-specific modules may remain as test-only parity oracles while their assertions are moved to the shared conformance tests. They are no longer reachable from the production WAT/WIT dispatch.

- [x] **Step 1: Add `all registered producer shapes select generic producer target` and `non-producer stream-reader target stays on current path`.** Assert every current producer descriptor resolves to `.producer_stream`, and the stream-reader descriptor resolves to its current target.

- [x] **Step 2: Run the focused dispatch test and confirm producer descriptors still resolve to route-specific targets.**

Run: `zig test src/build/codegen_component_async_shape_test.zig --test-filter 'producer target'`

Expected: FAIL because `codegen_component_async.zig` currently maps producer routes to route-specific targets.

- [x] **Step 3: Replace producer-specific production analysis, WAT dispatch, and WIT dispatch with the generic target.** Keep legacy descriptor decoding only at the input boundary, ensure each accepted route has explicit validated `OutputConstruction`, and preserve existing diagnostic mapping to `UnsupportedP3AsyncComponent`.

- [x] **Step 4: Run the async-shape suite and full compiler fixture harness.**

Run: `zig test src/build/codegen_component_async_shape_test.zig`

Run: `./src/build/test/run_tests.sh`

Expected: every existing compile-ok producer fixture takes the generic producer target. Compile-error fixtures keep their expected diagnostic layer and no WAT output.

- [x] **Step 5: Remove only obsolete production route-emitter calls.** Keep old route modules and fixtures only where existing tests use them as compatibility oracles. Verify the production import graph reaches the shared analyzer and emitter for every producer target.

- [ ] **Step 6: Include generic producer dispatch integration in the consolidated final commit after whole-plan review.**

```bash
git add src/build/codegen_component_async.zig src/build/codegen_component_async_shape_test.zig src/build/codegen_component_async_plan.zig src/build/codegen_component_producer_plan.zig src/build/codegen_component_producer_contract.zig
git commit -m "refactor: route Components through generic producer lowering"
```

### Task 6: Complete the producer conformance matrix and record evidence

**Files:**

- Modify: `src/build/codegen_component_producer_contract_test.zig`
- Modify: `src/build/codegen_component_producer_payload_wat_test.zig`
- Modify: `src/build/codegen_component_producer_emitter_test.zig`
- Modify: `src/build/codegen_component_producer_construction.zig`
- Modify: `src/build/codegen_component_producer_plan.zig`
- Modify: `src/build/codegen_component_producer_state_ir_test.zig`
- Modify: `src/build/codegen_component_async_shape_test.zig`
- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/p3_async_registry.json`
- Modify: `examples/p3-runtime/test_g6_2_general_producer_contract.sh`
- Create: `examples/p3-runtime/check_g6_2_producer_wat_markers.py`
- Modify: `examples/p3-runtime/test_g6_2_owned_record_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_owned_record_pair_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_owned_record_pair_parameterized_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_owned_record_triple_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_owned_record_nested_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_mixed_owned_record_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_list_owned_record_producer_equivalence.sh`
- Modify: `examples/p3-runtime/test_g6_2_two_list_owned_record_producer_equivalence.sh`
- Verify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `docs/master_plan.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/superpowers/specs/2026-12-08-generic-producer-recursive-lowering-design.md`

**Interfaces:**

- Produces one registry-driven conformance table covering every accepted producer descriptor. It includes the 12 current legacy ProducerContract routes and all 8 recursive producer descriptors.
- The matrix checks each descriptor's `OutputConstruction` tree against its source signature and normalized payload, including scalar values, call cardinality, list lengths, variant tags, and construction-failure cleanup.
- The existing general producer contract gate covers all legacy routes. Add the currently separate mixed-record, list-owned-record, and two-list routes to the gate. The recursive producer Wasmtime gate covers scalar, tuple/list, list-entry, option, and variant-resource cases.
- The matrix checks ABI identity/layout, source/sink signatures, every existing producer WAT marker, typed input policy, ownership/drop counts, terminal lifecycle paths, and empty ResourceTable state. Canonical and generated Components keep their current WIT hash, validation, and Wasmtime lifecycle comparison.

- [x] **Step 1: Add the failing test `generic producer conformance matrix covers every registered producer descriptor`.** The assertion fails if a producer descriptor is accepted by the registry but omitted from the table.

- [x] **Step 2: Extend the general producer runtime gate to all 12 legacy routes.** Add mixed-record, list-owned-record, and two-list equivalence gates. Use `test_g6_2_owned_record_nested_producer_equivalence.sh` for the nested route. Keep the existing list-resource, dynamic-list, batched-list, and scalar-list Wasmtime gates. Update the summary to report the matrix entries that actually ran.

- [x] **Step 3: Replace exact WAT text comparisons with shared marker-subset checks.** Implement `check_g6_2_producer_wat_markers.py` so every `;; [producer-*]` marker and value in the canonical oracle must appear with the same multiplicity in generated WAT. Update the eight listed equivalence scripts to call this helper. Continue validating both Components and comparing their full host lifecycle output for every existing mode.

- [x] **Step 4: Run focused conformance, negative-admission, and recursive runtime gates.**

Run: `zig test src/build/codegen_component_producer_contract_test.zig`

Run: `./examples/p3-runtime/test_g6_2_general_producer_contract_negative.sh`

Run: `./examples/p3-runtime/test_g6_2_general_producer_contract.sh`

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: every accepted descriptor reaches the generic production path, all canonical WAT markers appear in generated WAT, all malformed-source diagnostics remain pre-WAT, and canonical/generated host lifecycle observations agree with the recorded ResourceTable state.

- [x] **Step 5: Record only observed route and runtime evidence.** Update `docs/master_plan.md` and `docs/roadmap_status.md` with the unified architecture, verified descriptor count, focused gates, runtime results, pinned tool versions, and remaining borrowed/general-async boundaries. Update the design status from approved to implemented only after the complete gate passes.

- [x] **Step 6: Run formatting, ReleaseSmall, and complete repository verification.**

Run: `zig fmt --check src/build/codegen_component_producer_contract.zig src/build/codegen_component_producer_payload_plan.zig src/build/codegen_component_producer_plan.zig src/build/codegen_component_producer_emitter.zig src/build/codegen_component_producer_payload_wat.zig src/build/codegen_component_producer_facts.zig src/build/codegen_component_producer_state_ir.zig src/build/codegen_component_async.zig`

Run: `cargo fmt --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml -- --check`

Run: `for script in examples/p3-runtime/test_g6_2_general_producer_contract.sh examples/p3-runtime/test_g6_2_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_pair_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_pair_parameterized_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_triple_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_nested_producer_equivalence.sh examples/p3-runtime/test_g6_2_mixed_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_list_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_two_list_owned_record_producer_equivalence.sh examples/p3-runtime/test_rust_recursive_producer.sh; do bash -n "$script" || exit 1; done`

Run: `python3 -c 'import ast, sys; ast.parse(open(sys.argv[1]).read())' examples/p3-runtime/check_g6_2_producer_wat_markers.py`

Run: `cd src && zig build --prefix .. -Doptimize=ReleaseSmall`

Run: `./src/build/test/run_tests.sh`

Run: `git diff --check`

Expected: all formatting, ReleaseSmall, compiler/runtime gates, and repository tests pass. No descriptor hash, canonical ABI fact, error layer, or unsupported-boundary behavior changes.

- [ ] **Step 7: Review and commit the complete conformance evidence.**

```bash
git add src/build/codegen_component_producer_contract_test.zig src/build/codegen_component_producer_payload_wat_test.zig src/build/codegen_component_producer_emitter_test.zig src/build/codegen_component_producer_state_ir_test.zig src/build/codegen_component_async_shape_test.zig examples/p3-runtime/test_g6_2_general_producer_contract.sh examples/p3-runtime/check_g6_2_producer_wat_markers.py examples/p3-runtime/test_g6_2_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_pair_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_pair_parameterized_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_triple_producer_equivalence.sh examples/p3-runtime/test_g6_2_owned_record_nested_producer_equivalence.sh examples/p3-runtime/test_g6_2_mixed_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_list_owned_record_producer_equivalence.sh examples/p3-runtime/test_g6_2_two_list_owned_record_producer_equivalence.sh docs/master_plan.md docs/roadmap_status.md docs/superpowers/specs/2026-12-08-generic-producer-recursive-lowering-design.md docs/superpowers/plans/2026-12-08-generic-producer-recursive-lowering.md
git commit -m "test: verify generic producer conformance matrix"
```

## Completion Contract

Every currently accepted ProducerContract producer and recursive producer descriptor is analyzed and lowered through the generic production path. ProducerContract has one typed input policy and one normalized measured payload representation. Ownership leaves, variant guards, list allocations, transfer commit, and pre-transfer reverse cleanup derive from the same aligned recursive tree. Local aliases preserve descriptor identity, while reordered producer-entry roles, borrowed resources, mismatched or incomplete measurements, and unknown cleanup actions fail before WAT emission. The unified Component WAT/WIT path passes the registered ABI, negative admission, Wasmtime lifecycle, ReleaseSmall, and full repository gates. Evidence in status documents contains only results observed during execution.
