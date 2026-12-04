# Recursive Producer Host-result Allocation Rollback

Status - Implemented and verified

## Intent

When Wasmtime lowers a host source result into guest memory, nested lists can require several fresh `cabi_realloc` calls before guest code resumes. If a later allocation cannot grow memory, the recursive producer should release the allocations created for that source result before trapping.

The host-result call is inserted at the `@RECEIVE@` marker in `src/build/recursive_producer_template.wat:641`. Its allocator handles memory growth at `src/build/recursive_producer_template.wat:1149`. The existing OOB probe returns an invalid pointer and Wasmtime rejects it after `cabi_realloc` returns, as checked by Wasmtime 50 at `wasmtime-50.0.0/src/runtime/component/func/options.rs:201`.

## Goals

- Start an allocation transaction immediately before the registered source call and commit it after the call returns successfully.
- Mark fresh and reused allocator blocks created during host-result lowering as provisional.
- On allocator-detected memory growth failure, release every provisional block exactly once in reverse allocation order before trapping.
- Preserve existing free-list reuse and normal payload cleanup after a successful source call.
- Add a Component regression that forces the third host-result allocation to fail inside `cabi_realloc` and observes the rollback.
- Verify that the poisoned Store is discarded and its host-owned resource value runs Rust `Drop`. The guest WIT resource destructor remains uncalled for this trap boundary.
- Preserve the current malformed-OOB probe as separate evidence of Wasmtime's post-return validation behavior.

## Non-goals

- Roll back allocations after an arbitrary allocator returns a malformed OOB pointer and Wasmtime rejects it after the allocator returns.
- Reuse a Store after a Component trap.
- Change the source WIT ABI or Wasmtime dependency.
- Apply allocation transactions to unrelated Component routes.
- Change the existing payload-span-validation failure behavior.

## Approaches

1. Add a transaction boundary around the recursive producer source call. The recursive producer allocator records provisional blocks, commits them on success, and releases them in reverse order if its own memory growth fails. This is the selected approach because the allocator can still run cleanup before it traps, within the current compiler-owned route.
2. Dispose the poisoned Store after the error and rely on Store destruction to release linear memory and host Rust values. This handles whole-Store cleanup and does not provide per-span rollback before the trap.
3. Change Wasmtime canonical lowering or redesign the source ABI to roll back after a malformed realloc pointer is rejected. This crosses runtime or ABI boundaries and is broader than the selected change.

## Transaction Flow

```mermaid
flowchart TD
    A["Begin before host source call"] --> B["Wasmtime lowers result through cabi_realloc"]
    B --> C{"Allocator requests succeed?"}
    C -->|yes| D["Commit provisional blocks"]
    D --> E["Normal producer cleanup owns committed blocks"]
    C -->|no| F["Release provisional blocks in reverse order"]
    F --> G["Trap the Component call"]
    G --> H["Discard the poisoned Store"]
    H --> I["Drop host Rust resource values"]
```

The transaction record must include reused free-list blocks as well as newly appended blocks. Its bookkeeping must follow allocation order without allocating through the same `cabi_realloc` path. The rollback helper must clear transaction state before freeing blocks so recursive allocator calls cannot register rollback work as new provisional allocations.

If the allocator returns an OOB pointer, Wasmtime validates the returned span after the allocator call. The existing OOB probe continues to capture that boundary and expects zero allocator releases before the trap. The new regression exercises an allocator-owned memory growth failure, where rollback can run before the trap.

## Constraints

- The change is limited to the recursive producer template allocator and its registered synchronous source-result path.
- Successful source results retain the current payload ownership and exact-once cleanup behavior.
- After a trap, the Store is unusable for guest execution. The runner snapshots allocator diagnostics and ResourceTable state, then destroys the Store and verifies host-value cleanup.
- A ResourceTable value remains present at the trap boundary. Store destruction drops the host Rust value without invoking the guest WIT destructor.
- Test failure injection must make the third fresh allocation fail inside the allocator's memory growth path.

## Verification

- Keep all existing recursive producer cases passing, including scalar, tuple-list, payload validation failure, and malformed host-result OOB.
- Add a host-result allocation failure case that verifies three requests, two reverse-order releases (`0x21`), no source-return marker, no sink call, an uncalled guest WIT destructor, a non-empty ResourceTable at the trap, and one host Rust `Drop` after Store destruction.
- Run `./examples/p3-runtime/test_rust_recursive_producer.sh` and `./src/build/test/run_tests.sh`.
- Run Rust formatting checks for changed Rust files and `git diff --check`.

## Verification Results

- `./examples/p3-runtime/test_rust_recursive_producer.sh` passed with 21 cases. The allocator-owned failure made three realloc requests and released two provisional spans in LIFO order (`0x21`). The source-return marker remained zero, the sink was not called, the ResourceTable stayed populated at the trap, the guest WIT destructor count stayed zero, and Store destruction caused one host Rust `Drop`.
- The malformed-OOB probe continued to observe zero allocator releases before Wasmtime rejected the returned span.
- `./src/build/test/run_tests.sh` passed with 32 integration cases. Build Summary reported `14/14 steps succeeded`.
- `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, the Python AST parse check, and `git diff --check` all completed successfully.
