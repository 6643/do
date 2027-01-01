# Recursive Producer Host OOB Store Disposal Cleanup Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to implement this plan task-by-task.

**Goal:** Verify host resource and test linear-memory disposal after Wasmtime rejects an OOB allocation during source-result canonical lowering.

**Architecture:** Extend the existing host-lowering failure case with a host `Ticket::Drop` counter and a metadata-only memory lifecycle snapshot. Read allocator trace and `ResourceTable` state before dropping the poisoned Store, then verify the host `Drop` and linear-memory tracking state afterward.

**Tech Stack:** Rust, Wasmtime 50, Bash, Zig test harness.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-host-oob-store-disposal-design.md`

## Global Constraints

- Preserve the third fresh `cabi_realloc` result as the OOB failure trigger.
- At the trap snapshot, preserve three allocator requests, zero span releases, zero source-return count, zero sink calls, zero guest resource destructor calls, and a non-empty `ResourceTable`.
- After Store disposal, observe one host Rust `Ticket::Drop`, zero guest WIT destructor calls, and an invalidated test-memory record.
- Read guest-memory trace bytes before Store disposal. After disposal, inspect host-side atomics and memory metadata only.
- Keep production allocator behavior, Wasmtime behavior, WIT hashes, compiler admission, and the payload-span-validation case unchanged.
- Commit and push the verified changes to the existing `codex/recursive-producer-allocation-rollback` branch, as previously authorized.

## Review Focus

- The host source result must trap before the guest source-return marker. Keep the existing marker and Wasmtime error assertions.
- Store disposal must run host Rust `Drop` once while the guest WIT resource destructor count remains zero.
- Memory growth may relocate the backing pointer. The post-disposal assertion must use the tracked memory record and must not read through an old pointer.
- The pre-disposal `ResourceTable` snapshot must remain non-empty even though the host object is dropped with the Store.

---

### Task 1: Add host OOB Store-disposal coverage

**Files:**
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**
- Consumes: the existing `host-lowering-failure` case, `Ticket::Drop`, and `TestLinearMemory::drop` tracking.
- Produces: host OOB output fields `host-rust-drops=1`, `guest-wit-destructor-after-store-drop=0`, and `linear-memory-dropped=true` after explicit Store disposal.

- [x] **Step 1: Add the missing post-disposal assertions.** Require `host-rust-drops=1`, `guest-wit-destructor-after-store-drop=0`, and `linear-memory-dropped=true` in the `host-lowering-failure` output.
- [x] **Step 2: Verify the assertions fail before implementation.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: non-zero exit at the new host-lowering assertions because the current runner does not emit post-disposal fields.

- [x] **Step 3: Add metadata-only memory lifecycle observation.** Add `TestMemoryLifecycle { pointer: usize, byte_size: usize, byte_capacity: usize }` and `TestMemoryCreator::read_memory_lifecycle(&self) -> Result<TestMemoryLifecycle>`. Require exactly one three-page record and expose metadata without dereferencing memory.
- [x] **Step 4: Observe host and memory cleanup after Store disposal.** Pass a test-only host drop counter to the `HostResultCanonicalLowering` source value. Preserve allocator trace and `ResourceTable` snapshots before disposal. Drop the Store, then require one host Rust `Drop`, a still-zero guest WIT destructor count, and zero pointer/size/capacity in the tracked record. Include these observations in mismatch diagnostics and the success line.
- [x] **Step 5: Verify the focused gate passes.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: exit 0 with 31 cases and the host OOB line reporting `allocator-releases=0`, `table-empty=false`, `host-rust-drops=1`, `guest-wit-destructor-after-store-drop=0`, and `linear-memory-dropped=true`.

### Task 2: Record results and run final gates

**Files:**
- Modify: `docs/superpowers/specs/2026-12-04-recursive-producer-host-lowering-failure-design.md`
- Modify: `docs/superpowers/specs/2026-12-05-recursive-producer-host-oob-store-disposal-design.md`
- Modify: `doc/roadmap_status.md`
- Test: `./src/build/test/run_tests.sh`

**Interfaces:**
- Consumes: the post-disposal results from Task 1.
- Produces: current evidence for the Wasmtime OOB trap snapshot and Store-disposal cleanup boundary.

- [x] **Step 1: Record the measured cleanup boundary.** Update both host-lowering design records and `doc/roadmap_status.md` with the host `Drop`, memory invalidation, and zero-span-release trap snapshot.
- [x] **Step 2: Run static checks.**

Run: `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`

Expected: exit 0.

Run: `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: exit 0.

Run: `git diff --check`

Expected: exit 0.

- [x] **Step 3: Run the full repository gate.**

Run: `./src/build/test/run_tests.sh`

Expected: exit 0 with all build steps and integration cases passing.

- [x] **Step 4: Review and publish.** Review the complete branch diff, commit the scoped files, and push the existing branch.

## Completion Contract

The focused recursive producer gate reports 31 passing cases. The `host-lowering-failure` case reports zero span releases and a non-empty `ResourceTable` at the trap snapshot, then reports one host Rust `Drop`, zero guest WIT destructor calls, and an invalidated linear-memory record after Store disposal. The full repository test harness and all listed static checks pass before the commit is pushed.
