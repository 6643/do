# Generic Aggregate, Async, And Resource Lowering Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** Replace fixed-shape aggregate and async/resource lowering boundaries with one recursively measured value and cleanup plan.

**Architecture:** Extend the existing `AbiType`/`MeasuredNode` tree into a recursive value plan with path-based measured layout, canonical words, linear assets, and resource leaves. Synchronous marshal, async frame payloads, stream items, and producer terminal cleanup consume that plan instead of re-deriving shape facts.

**Tech Stack:** Zig compiler, WAT/Component Model, WIT resolver, Rust/Wasmtime host gates, existing Zig integration harness.

**Spec:** `docs/superpowers/specs/2026-11-25-generic-aggregate-async-resource-design.md`

## Global Constraints

- Measured facts are required before WAT emission.
- Canonical Component boundaries contain only scalar core words and linear-memory addresses.
- Resource drops remain explicit and exactly once; GC does not own resource cleanup.
- Unsupported or ambiguous shapes fail before WAT/Component assembly.
- Existing bounded descriptor routes and their output snapshots remain green.
- Every task adds a focused red/green test and ends with a verification command.

## Review Focus

- Nested offsets and padding must be accumulated exactly once, including a list or indirect child before a later scalar.
- Multiple linear allocations must free in reverse construction order on success and every failure path.
- A resource transferred to the host must not be dropped by guest cleanup; a partially built value must drop each remaining leaf once.
- Pending async state must retain all payload assets across polls and use the same terminal cleanup for cancel and early drop.
- A malformed or stale descriptor must fail before emitting WAT and must not leave an output artifact.

### Task 1: Introduce the recursive layout and asset plan

**Files:**

- Create: `src/build/codegen_component_value_plan.zig`
- Modify: `src/build/codegen_component_marshal_plan.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig`
- Test: `src/build/codegen_component_value_plan_test.zig`

- [ ] Add failing tests for nested `list<map<u32, tuple<u64, text>>>`, padded indirect records, multiple linear spans, resource leaves, and path-based offset accumulation.
- [ ] Run the focused test and confirm the missing plan/API failure.
- [ ] Implement `ValuePlan`, `LayoutPath`, `LinearAsset`, `ResourceLeaf`, and `CleanupLedger` construction from `AbiType` plus `MeasuredNode`.
- [ ] Make existing synchronous plans consume the new layout facts without changing current output.
- [ ] Run focused tests and the existing marshal unit suite.
- [ ] Commit `Add recursive measured value plan`.

### Task 2: Generalize synchronous aggregate lowering

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_route.zig`
- Test: `src/build/codegen_component_value_plan_test.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

- [ ] Add red tests for nested list/map/tuple/record/variant lower/lift, multiple list children, non-final indirect children, and arbitrary measured padding.
- [ ] Emit recursive Core GC types and canonical scalar signatures from the plan.
- [ ] Emit generic recursive copy-to-linear and copy-from-linear operations with checked multiplication, bounds guards, and reverse cleanup.
- [ ] Remove descriptor-specific aggregate branches after equivalent route tests pass.
- [ ] Add parser-backed Component host gates for lower and lift with Rust/Wasmtime observations.
- [ ] Commit `Generalize synchronous aggregate lowering`.

### Task 3: Generalize indirect ABI layouts

**Files:**

- Modify: `src/build/wit_abi_layout.zig`
- Modify: `src/build/codegen_component_descriptor_manifest.zig`
- Modify: `src/build/codegen_component_value_plan.zig`
- Test: `src/build/wit_abi_layout.zig`
- Test: `src/build/codegen_component_descriptor_manifest.zig`

- [ ] Add red tests for arbitrary field order, padding, wide alignment, nested indirect result areas, and multiple indirect children.
- [ ] Preserve measured offsets and result-area locations as path facts rather than inferring them from source order.
- [ ] Validate every span and allocation/free action before module assembly.
- [ ] Add drift and overflow negatives with no emitted WAT.
- [ ] Commit `Support measured indirect aggregate layouts`.

### Task 4: Connect Future payloads to the recursive plan

**Files:**

- Modify: `src/build/codegen_gc_async_frame.zig`
- Modify: `src/build/codegen_component_async_*.zig`
- Modify: `src/build/codegen_component_value_plan.zig`
- Test: `src/build/codegen_gc_async_frame.zig`
- Test: `examples/p3-runtime/rust-host-runner`

- [ ] Add red tests for `Future<list<tuple<...>>>`, `Future<Result<record, error>>`, and payloads with multiple linear assets.
- [ ] Store the recursive payload plan and cleanup ledger in the frame metadata.
- [ ] Implement ready, pending, error, cancel, and early-drop terminal transitions.
- [ ] Add generated and canonical Component host gates for each terminal mode.
- [ ] Commit `Route async payloads through recursive value plan`.

### Task 5: Connect Stream items and producer values

**Files:**

- Modify: `src/build/codegen_component_stream_writer.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Modify: `src/build/codegen_component_producer_state_ir.zig`
- Modify: `src/build/codegen_component_value_plan.zig`
- Test: `src/build/codegen_component_producer_contract_test.zig`
- Test: `src/build/codegen_component_producer_lifecycle_state_probe_test.zig`

- [ ] Add red tests for nested aggregate stream items, list/map payloads, multiple resource leaves, and repeated producer values.
- [ ] Allocate and publish each item through the recursive plan, with transfer committed only after the full value is valid.
- [ ] Use one terminal cleanup path for source error, sink error, cancellation, early drop, and repeat.
- [ ] Add Component and Rust/Wasmtime lifecycle gates with exact callback/poll/drop counters.
- [ ] Commit `Generalize stream producer payload cleanup`.

### Task 6: Complete resource payload and ownership transfer

**Files:**

- Modify: `src/build/codegen_component_resource_*.zig`
- Modify: `src/build/codegen_component_value_plan.zig`
- Modify: `src/build/codegen_component_producer_contract.zig`
- Test: `src/build/codegen_component_value_plan_test.zig`
- Test: `examples/p3-runtime/rust-host-runner`

- [ ] Add red tests for nested own/borrow resources, partial construction, transfer-before-error, transfer-after-error, and duplicate cleanup.
- [ ] Generate an ownership mask from resource leaf paths and commit transfer atomically after value construction.
- [ ] Reject borrowed resources in owned producer payloads and reject ambiguous aliases before WAT.
- [ ] Add ready/pending/error/cancel/early-drop/repeat/invalid Component gates and empty `ResourceTable` assertions.
- [ ] Commit `Complete recursive resource payload cleanup`.

### Task 7: Remove residual fixed-shape gates and update documentation

**Files:**

- Modify: `src/build/codegen_gc_wit_marshal.zig`
- Modify: `src/build/codegen_component_descriptor_manifest.zig`
- Modify: `src/build/test/check_gc_g5c_residual_gate.sh`
- Modify: `src/build/test/check_gc_default_build_gate.sh`
- Modify: `docs/start_here.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/host_abi_blockers.md`
- Modify: `CHANGELOG.md`

- [ ] Add a static route inventory test proving the generic path covers every admitted recursive shape.
- [ ] Remove obsolete descriptor-specific matcher branches only after parity tests pass.
- [ ] Update all current capability statements and negative fixtures.
- [ ] Run the complete verification matrix.
- [ ] Commit `Close generic aggregate async resource lowering` and push.
