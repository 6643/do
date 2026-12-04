# Recursive Producer Host-result Allocation Rollback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Roll back provisional list allocations in reverse order when the recursive producer allocator cannot grow memory while Wasmtime lowers a synchronous host source result.

**Architecture:** Bracket the registered source call in `recursive_producer_template.wat` with allocation transaction begin and commit operations. The allocator marks fresh and reused blocks as provisional, keeps a LIFO link through block metadata, and releases those blocks before trapping on memory growth failure. A test-only rewriter forces the third result allocation through that allocator failure path.

**Tech Stack:** Zig, WAT, Python 3, Rust, Wasmtime 50, Bash.

**Spec:** `docs/superpowers/specs/2026-12-04-recursive-producer-allocation-rollback-design.md`

## Global Constraints

- Limit allocator transactions to the recursive producer's registered synchronous source-result call.
- Keep successful result ownership and existing exact-once payload cleanup behavior.
- Release every provisional allocation exactly once in reverse order before an allocator-owned memory growth trap.
- Preserve the existing malformed-OOB test because Wasmtime validates that returned pointer after `cabi_realloc` returns.
- Observe ResourceTable state before dropping the poisoned Store, then verify the host Rust value drops when the Store is destroyed.
- Preserve WIT hashes, registry entries, and source-call admission.
- Commit and push the verified changes under the user's earlier authorization.

## Review Focus

- Successful source-result lowering must commit allocations before producer cleanup takes ownership. The existing ready, scalar, and tuple-list cases exercise this path.
- A reused free-list block and a newly appended block must both enter the provisional chain. The new failure fixture seeds one reusable block before source-result lowering.
- The third allocation must fail inside `cabi_realloc` through a fixed memory maximum. The test must observe rollback order `0x21` and a trap before the source-return marker.
- The existing malformed-OOB case must continue to report zero allocator releases before Wasmtime rejects the returned span.
- The trap must leave the ResourceTable populated and the guest WIT destructor count at zero. Store destruction must drop the host Rust value exactly once.

---

### Task 1: Add the host-result allocator-failure regression

**Files:**
- Modify: `examples/p3-runtime/inject_recursive_producer_test_allocator.py`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `src/build/test/test_harness.zig`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**
- Consumes: the `ready` source result, the existing bounded allocator memory trace, and `TestMemoryCreator` with a three-page maximum.
- Produces: a `host-result-allocation-failure` boundary and runner case that force the third allocation to fail inside the allocator, then assert two reverse-order releases and host-value destruction.

- [x] Add a test-only rewriter boundary that fixes the test memory at three pages, seeds one free block through `$cabi-realloc-original`, and makes the third fresh request exceed the memory maximum.
- [x] Add an optional `Arc<AtomicUsize>` host-drop probe to `Ticket`. Populate it for the allocator-failure runner only and increment it from `Drop`.
- [x] Add an `AllocatorFailureSurface::HostResultAllocationFailure` runner case. Snapshot allocation counters and ResourceTable state after the trap, drop the Store, then assert the host-drop counter is one and the guest WIT destructor counter is zero.
- [x] Add shell assertions for three requests, release order `0x21`, source-return count zero, sink calls zero, non-empty ResourceTable at the trap, and one host Rust drop after Store destruction. Update the compiler harness marker to expect 21 cases.
- [x] Run `./examples/p3-runtime/test_rust_recursive_producer.sh` and confirm the new case fails because the current allocator reports zero rollback releases.

### Task 2: Implement source-result allocation transactions

**Files:**
- Modify: `src/build/recursive_producer_template.wat`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**
- Consumes: the test-only `host-result-allocation-failure` case from Task 1.
- Produces: `$host-result-allocation-begin`, `$host-result-allocation-commit`, and `$host-result-allocation-rollback` behavior in the recursive producer template.

- [x] Add transaction-active and transaction-top globals. Extend each allocator block with a previous-block link and use state `2` for provisional allocations.
- [x] Start the transaction immediately before `@RECEIVE@` in `make-record` and commit it immediately after the source call returns.
- [x] Mark both reused and newly appended blocks provisional while a transaction is active. On commit, change them to normal live blocks and clear their transaction links.
- [x] On the allocator's `memory.grow` failure branch, clear transaction-active state and release provisional blocks through `$cabi-realloc` in LIFO order before executing `unreachable`.
- [x] Run `./examples/p3-runtime/test_rust_recursive_producer.sh` and verify the new failure case reports two releases in order `0x21`, while all existing cases retain their expected output.

### Task 3: Update evidence, run full gates, and publish

**Files:**
- Modify: `doc/roadmap_status.md`
- Modify: `docs/superpowers/specs/2026-12-04-recursive-producer-allocation-rollback-design.md`
- Modify: `docs/superpowers/plans/2026-12-04-recursive-producer-allocation-rollback.md`
- Verify: `./src/build/test/run_tests.sh`
- Verify: `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Verify: `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`
- Verify: `python3 -c 'import ast, pathlib; ast.parse(pathlib.Path("examples/p3-runtime/inject_recursive_producer_test_allocator.py").read_text())'`
- Verify: `git diff --check`

**Interfaces:**
- Consumes: the passing focused gate and rollback behavior from Task 2.
- Produces: an updated current producer status record, passing repository verification, and a pushed commit.

- [x] Update the current 2026-12-04 producer record with the in-allocator rollback result and preserve the separate Wasmtime OOB observation.
- [x] Mark this design and plan complete with the exact focused and full-gate results.
- [x] Run the Rust formatter, shell syntax check, Python syntax check, `git diff --check`, and the full repository test harness.
- [x] Review the complete diff and confirm only scoped files changed.
- [x] Commit the verified work.
- [x] Push the commit to the configured remote.

Task 3 verification results: the focused recursive producer gate passed all 21 cases, including allocator-owned failure rollback in order `0x21` and the separate malformed-OOB case with zero allocator releases. The full repository harness passed 32 integration cases and reported Build Summary `14/14 steps succeeded`. Rust formatting, shell syntax, Python AST parsing, and `git diff --check` passed. Whole-branch review of `c0fbfb0..dd7e38c` found no Critical, Important, or Minor issues. Commit `dd7e38c` was pushed to `origin/codex/recursive-producer-allocation-rollback`.

## Completion Contract

The focused recursive producer gate reports 21 cases. The new allocator-owned failure reports three requests, two reverse-order releases, no source-return marker, no sink call, a populated ResourceTable at the trap, zero guest WIT destructor calls, and one host Rust drop after Store destruction. The malformed-OOB probe continues to report zero allocator releases before Wasmtime's post-return validation error. The full repository gate passes before commit and push.
