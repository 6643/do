# Recursive Producer Host OOB Store Disposal Cleanup Design

Status: Approved
Date: 2026-12-05

## Intent

Measure the cleanup that occurs when the runner discards the poisoned Store after Wasmtime rejects an OOB `cabi_realloc` result during host source-result canonical lowering.

The existing `host-lowering-failure` case records three allocation requests, zero allocator releases, no guest source-return marker, no sink call, zero guest resource destructor calls, and a non-empty `ResourceTable` at the trap boundary. This follow-up observes host-value and linear-memory disposal after that snapshot.

## Goals

- Keep the third fresh `cabi_realloc` result OOB and preserve the existing Wasmtime error assertion.
- Preserve the pre-disposal observations for allocator counters, source-return marker, sink calls, guest destructor calls, and `ResourceTable` state.
- After dropping the Store, assert that the host `Ticket` Rust `Drop` ran exactly once.
- After dropping the Store, assert that the guest WIT resource destructor count remains zero.
- After dropping the Store, assert that the test memory record has a zero pointer, zero byte size, and zero byte capacity.
- Report pre-disposal span releases separately from Store-disposal cleanup.

## Scope boundary

The test observes Store-scoped cleanup for this failure path. The trap snapshot continues to record zero individual allocator-span releases. The test memory record is inspected only after its `Drop` implementation invalidates the record, and the runner does not dereference memory after Store disposal.

Per-span rollback after Wasmtime rejects the returned pointer requires a separate runtime or ABI design decision. This design adds no production allocator or Wasmtime behavior.

## Approaches

1. Add test-only Store-disposal observations to the existing OOB case. Reuse the optional host `Drop` counter and `TestLinearMemory` tracking, then assert the recorded lifetime transition. This is the recommended scope because it measures cleanup at the failure boundary already selected for the probe.
2. Add per-span rollback after Wasmtime rejects the OOB pointer. Wasmtime traps before guest producer code resumes, so this approach requires a separate runtime or ABI change and a broader failure-ownership contract.
3. Keep the current trap snapshot only. This preserves current coverage and leaves Store-disposal cleanup unmeasured.

## Observation sequence

```mermaid
sequenceDiagram
    participant W as Wasmtime canonical lowering
    participant G as Guest producer
    participant R as Rust runner
    participant S as Store
    W->>G: cabi_realloc returns OOB pointer
    W-->>R: canonical lowering error
    Note over G: source-return marker remains zero
    R->>S: snapshot allocator trace and ResourceTable
    Note over S: Ticket remains in ResourceTable
    R->>S: drop Store
    S-->>R: drop Ticket and TestLinearMemory
    R->>R: verify host Drop count and invalidated memory record
```

The runner captures all guest-memory diagnostics and `ResourceTable` state before dropping the Store. After Store disposal it reads only host-side counters and the test memory creator's metadata. It confirms the guest WIT destructor count remains zero. A zeroed memory record is the observable signal that `TestLinearMemory::drop` ran and invalidated its tracking entry.

## Files and interfaces

- Extend `AllocatorFailureSurface::HostResultCanonicalLowering` to receive the optional host `Ticket` drop counter already used by the allocator-owned failure case.
- Add a metadata-only memory lifecycle snapshot to `TestMemoryCreator`. It must locate the same unique three-page memory record without reading through its pointer.
- Drop the Store after verifying the pre-disposal `ResourceTable` and allocator snapshot.
- Extend the integration script's host-lowering assertions to require one Rust `Drop` and an invalidated linear-memory record.
- Update the host-lowering design record and current producer status with the new measured boundary.

The WIT, WIT hash, generated Component, production allocator, compiler admission, and existing payload-span-validation case remain outside this change.

## Observed result

The current 31-case recursive producer Rust/Wasmtime gate passes with Wasmtime 50.0.0. At the host-lowering trap snapshot it records three allocator requests, zero span releases, zero source-return count, zero sink calls, zero guest WIT destructor calls, and a non-empty `ResourceTable`. After explicit Store disposal, the host Rust `Ticket::Drop` count is one, the guest WIT destructor count remains zero, and the tracked test-memory pointer, byte size, and byte capacity are zero. The gate reads guest-memory trace bytes and `ResourceTable` state before Store disposal, then reads only host counters and memory metadata afterward.

## Verification

- `bash examples/p3-runtime/test_rust_recursive_producer.sh`
- `./src/build/test/run_tests.sh`
- `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`
- `git diff --check`

The focused host-lowering output must retain `allocator-releases=0`, `source-return-count=0`, `sink-calls=0`, `resource-drops=0`, and `table-empty=false` at the trap snapshot, then report `host-rust-drops=1`, `guest-wit-destructor-after-store-drop=0`, and `linear-memory-dropped=true` after Store disposal.
