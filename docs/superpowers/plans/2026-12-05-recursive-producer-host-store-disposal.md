# Recursive Producer Host-result Store Disposal Probe Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Verify that dropping a poisoned Store after host-result canonical-lowering failure drops the host-owned Rust resource exactly once.

**Architecture:** Reuse the optional `Ticket` `Drop` probe in the existing typed failure runner. Assert the probe after Store destruction while preserving the trap-time `ResourceTable` and guest WIT destructor observations.

**Tech Stack:** Rust, Wasmtime 50, Bash.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-host-store-disposal-design.md`

## Global Constraints

- Change only the Rust/Wasmtime test runner, its integration script, and this test record.
- Keep production `cabi_realloc`, generated WAT, WIT hashes, registry entries, and producer source contract unchanged.
- Preserve the host-result OOB result of three requests, zero allocator releases, zero source-return markers, zero sink calls, zero guest WIT destructor calls, and a non-empty `ResourceTable` at the trap.
- Read the host `Drop` counter only after destroying the poisoned Store.

## Review Focus

- The ResourceTable state and guest WIT destructor count must be captured before Store destruction.
- The host Rust `Drop` counter must be checked after Store destruction and must equal one.
- The payload-span-validation and allocator-owned memory-growth failure surfaces must retain their existing resource and cleanup observations.

---

### Task 1: Observe host resource disposal after Store destruction

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**

- Consumes: `AllocatorFailureSurface::HostResultCanonicalLowering`, `Ticket::host_drop_probe`, and the existing post-trap Store destruction path.
- Produces: a `host-lowering-failure` assertion requiring `table-empty=false host-drop-count=1` after the Store is destroyed.

- [x] Add a shell assertion that the host-lowering failure output contains `table-empty=false host-drop-count=1`.
- [x] Run the focused gate and confirm it fails because the host-lowering case does not yet attach a `Ticket` drop probe.
- [x] Attach the existing `Arc<AtomicUsize>` probe to both host-result failure surfaces and require one host Rust drop after Store destruction.
- [x] Run the focused gate and confirm both host-result failure cases pass, with the canonical-lowering case retaining zero allocator releases and the ResourceTable populated at the trap.
- [x] Run Rust formatting, shell syntax, and diff checks.

## Completion Contract

The focused Component gate passes all 21 cases. The canonical-lowering OOB runner reports `resource-drops=0`, `table-empty=false`, and `host-drop-count=1`. The allocator-owned memory-growth failure retains its existing `release-order=0x21` and `host-drop-count=1` observations.
