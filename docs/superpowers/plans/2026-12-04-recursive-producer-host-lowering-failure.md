# Recursive Producer Host Lowering Failure Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Verify cleanup state when Wasmtime rejects an OOB allocation during canonical lowering of a host source result.

**Architecture:** Extend the test-only WAT rewriter with an early failure boundary and bounded memory tracing, then add a typed diagnostic case to the recursive producer Wasmtime runner. The injected component returns OOB on the third fresh allocation during source-result lowering. WAT records allocation, free, and source-return events in test memory. A host trace import records the source-return event after the producer resumes in guest code.

**Tech Stack:** Python 3, Rust, Wasmtime 50, WAT, Bash, Zig test harness.

**Spec:** `docs/superpowers/specs/2026-12-04-recursive-producer-host-lowering-failure-design.md`

**Status records:** `docs/roadmap_status.md` and `docs/superpowers/plans/2026-12-03-recursive-wasi-lowering-completion.md`

## Global Constraints

- Change only test-generated WAT, the Rust host runner, its integration script, the integration harness marker, this spec and plan, and producer status records that the new evidence makes stale.
- Keep production `cabi_realloc`, WIT hashes, registry entries, and producer source contract unchanged.
- Keep the existing post-source payload-span-validation failure case as an independent test boundary.
- Use the `ready` source result with two map entries and two nested lists, which produces three fresh allocations during source-result lowering.
- Require the host-lowering error before the source-return event and zero sink calls. Record allocator release and ResourceTable state after the trap.
- Wasmtime 50.0.0 currently reports three allocation requests, zero releases, zero resource drops, and a non-empty ResourceTable for this boundary.

## Review Focus

- The injected third allocation must occur inside source-result canonical lowering. The post-source-return marker must remain zero.
- The runner must inspect the bounded memory trace and ResourceTable state after catching the Wasmtime error. Wasmtime 50 poisons the Store after this trap, so guest diagnostic exports are unavailable afterward.
- The gate must preserve the measured Wasmtime 50.0.0 result and show all counters on mismatch. The current task remains test-only.

---

### Task 1: Probe host-result canonical-lowering cleanup

**Files:**

- Modify: `examples/p3-runtime/inject_recursive_producer_test_allocator.py`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Modify: `src/build/test/test_harness.zig`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`
- Verify: `./src/build/test/run_tests.sh`

**Interfaces:**

- Consumes: the nested producer fixture, `Case::Ready`, and the existing test-only allocator counters.
- Produces: a `host-lowering-failure` runner case, a test-only host trace import called after `make-entry` returns to guest code, and a bounded memory trace for allocator events.

- [x] Add the integration-script path for a separate host-lowering failure Component. Invoke a new rewriter boundary option, run `host-lowering-failure`, and assert the emitted error, counters, release order, resource state, and zero post-source/sink markers.
- [x] Run `./examples/p3-runtime/test_rust_recursive_producer.sh` and confirm it fails because the rewriter does not yet accept the new boundary option.
- [x] Add the rewriter boundary option. In host-lowering mode, return OOB on the third fresh request without inserting the payload-validation probe. Add a test-only host trace import and call it for source-return events. Allocator events are written to the bounded memory trace because Wasmtime rejects host callbacks from canonical realloc.
- [x] Run the integration script and confirm the generated Component validates and reaches the runner.
- [x] Add the typed runner case. Register the trace import, catch the Wasmtime invocation error, then read the memory trace, resource counters, and ResourceTable state. Assert the observed Wasmtime 50.0.0 boundary.
- [x] Run the integration script and verify the host-lowering failure case along with the existing 19 scenarios.
- [x] Update the integration harness marker to 20 cases, then run `./src/build/test/run_tests.sh`, crate-wide `cargo fmt --check`, and `git diff --check`.

## Completion Contract

The focused Component gate reports 20 cases. The new case proves that the OOB return happens before guest producer code resumes and records the observed zero-release and retained-resource state. The full integration gate exits 0 with all build steps and integration cases passing.
