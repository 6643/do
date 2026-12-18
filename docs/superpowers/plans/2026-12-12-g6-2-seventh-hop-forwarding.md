# G6.2 Seventh-Hop Static Forwarding Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Admit exactly one additional static helper forwarding edge in the existing parameterized `StreamWriter<u8>` producer route.

**Architecture:** Keep the existing descriptor, source and sink bindings, producer arguments, and lowering path. Raise the analyzer bound from six to seven and prove the boundary with generated Component and host lifecycle tests.

**Tech Stack:** Zig compiler/analyzer, Do fixtures, WIT snapshots, wasm-tools, Rust/Wasmtime host runner.

**Spec:** `docs/superpowers/specs/2026-12-12-g6-2-seventh-hop-forwarding-design.md`

## Global Constraints

- Admit statically resolved forwarding calls only when `StreamWriter<u8>`, `count`, `value`, and the result type are preserved.
- Preserve the pinned `do:stream-probe@0.1.0` WIT, Core imports, producer behavior, and lifecycle outcomes.
- Reject an eighth forwarding hop, unknown calls, changed signatures, reordered or transformed parameters, and unsupported control flow before WAT emission.
- Do not add descriptors, public ownership syntax, arbitrary producer support, or general async/resource lowering.

## Review Focus

- Seven forwarding calls are counted consistently from the producer root to the existing terminal helper; the positive fixture proves this.
- The eight-hop source is rejected before WAT emission; the negative boundary gate proves this.
- Every helper preserves writer/count/value order and the result type; analyzer checks continue to reject drift.
- Generated WIT remains byte-identical to the existing pinned snapshot; compiler and Component gates compare it.
- Host output and cleanup remain stable for pending, ready, sink error, and cancel-after-transfer; the existing Rust/Wasmtime runner checks this.

---

### Task 1: Extend the bounded forwarding admission to seven hops

**Files:**

- Modify: `src/build/codegen_component_async_plan.zig`
- Create: `examples/p3-runtime/stream-probe-guest-producer-parameterized-seven-hop.do`
- Create: `examples/p3-runtime/stream-probe-guest-producer-eighth-forwarding.do`
- Modify: `examples/p3-runtime/test_do_g6_general_boundary_rejection.sh`
- Create: `examples/p3-runtime/test_do_stream_writer_guest_producer_parameterized_seven_hop.sh`
- Create: `examples/p3-runtime/test_rust_stream_writer_guest_producer_parameterized_seven_hop.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/stream_probe_guest_producer_dynamic.rs`
- Modify: `src/build/test/test_harness.zig`
- Modify: `examples/p3-runtime/README.md`
- Modify: `docs/master_plan.md`
- Modify: `docs/pending_blocked.md`
- Modify: `docs/roadmap_status.md`

**Interfaces:**

- Consumes: `StreamWriterPlan.analyze(tokens, registry)` and the existing `stream-probe` descriptor.
- Produces: `max_parameterized_forwarding_hops = 7`; a seventh-hop fixture accepted by the existing target; an eighth-hop fixture rejected before WAT; a `parameterized-seven-hop` host-runner shape using the existing dynamic stream-probe runner.

- [x] **Step 1: Add failing analyzer tests.** Add `StreamWriterPlan accepts a seventh parameterized producer forwarding hop` using the seven-hop fixture and change the existing seventh-hop rejection case to `StreamWriterPlan rejects an eighth parameterized producer forwarding hop` using the eight-hop fixture.

- [x] **Step 2: Verify RED.** Run `zig test src/build/codegen_component_async_plan.zig --test-filter 'seventh parameterized producer forwarding hop'` and confirm the new positive case is rejected at the current six-hop bound.

- [x] **Step 3: Raise the analyzer bound.** Change only `max_parameterized_forwarding_hops` from 6 to 7 in `src/build/codegen_component_async_plan.zig`.

- [x] **Step 4: Verify analyzer GREEN and the upper negative.** Run the focused filter and verify seven hops pass while eight hops fail with the existing unsupported-component diagnostic.

- [x] **Step 5: Add the compiler and Component gate.** Build the seven-hop fixture with `--p3-async-component`, compare generated WIT to `stream-probe-guest-producer-parameterized-six-hop.wit`, verify helper functions remain unexported, parse Core, assemble and validate the Component.

- [x] **Step 6: Add the host lifecycle gate.** Add `ParameterizedSevenHop` to the existing dynamic Rust runner and exercise pending, ready, error, and cancel-after-transfer with the same count/value assertions as the six-hop case.

- [x] **Step 7: Register the fixture and retain negative admission.** Add the seven-hop compiler case to `test_harness.zig`, update `test_do_g6_general_boundary_rejection.sh` to reject the eight-hop fixture, and document that seven is the accepted bounded maximum.

- [x] **Step 8: Run verification.** Run `zig test src/build/codegen_component_async_plan.zig`, both new seven-hop gates, `./examples/p3-runtime/test_do_g6_general_boundary_rejection.sh`, `./src/build/test/run_tests.sh`, `cd src && zig build --prefix .. -Doptimize=ReleaseSmall`, Zig and Rust formatting, shell syntax checks for changed gates, and `git diff --check`.

- [x] **Step 9: Commit and push.** Stage only the implementation, fixtures, runner gates, and synchronized docs, then commit the verified change and push `g6-2-seventh-hop-forwarding`.
