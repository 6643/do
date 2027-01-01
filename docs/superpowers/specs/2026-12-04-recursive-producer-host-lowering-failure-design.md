# Recursive Producer Host Lowering Failure Design

Status: Implemented. Wasmtime 50.0.0 does not release earlier spans after rejecting the OOB pointer.

## Intent

Measure whether a Component source-result canonical-lowering failure releases earlier valid allocations and owned resources before Wasmtime returns an error. This covers the failure point before the producer's payload validator receives control.

## Approaches

1. Add a test-only early OOB injection and read-only counters around the existing nested producer Component. This directly measures Wasmtime's rollback behavior while keeping the production allocator outside the test change.
2. Change production allocation or lowering to add transactional cleanup. This changes runtime behavior before the current rollback behavior is measured.
3. Keep only the existing note that Wasmtime rejects the OOB pointer. This leaves prior allocation and ResourceTable state unknown.

The user selected approach 1. It supplies the missing runtime evidence with the smallest implementation surface.

## Goals

- Return a non-trapping OOB span on the third fresh `cabi_realloc` request while Wasmtime lowers the host source result.
- Catch the resulting Wasmtime error and record whether earlier valid allocations are released, including their count and order.
- Observe source calls, resource creation and drops, sink calls, ResourceTable state, and a guest marker placed after the source call returns.
- Keep this probe separate from the existing payload-span-validation failure case.

## Scope

The changes cover test-generated WAT, the recursive producer Rust/Wasmtime runner, its integration script, the integration harness marker, this design record, and producer status records. The current `ready` source value has two map entries with nested lists, providing three fresh allocations during source-result lowering.

## Test design

The WAT rewriter injects the OOB pointer directly from the third fresh allocator request. It writes allocation, free, and source-return counters into a bounded trace area at the end of the test memory. A test-only host import records the source-return event after `make-entry` returns to guest code. Wasmtime 50 poisons the Store after the OOB trap, so the runner reads the memory trace and ResourceTable after catching the invocation error and before dropping the Store.

The test passes when Wasmtime reports the realloc return beyond the end of memory, the third pointer equals the end of the three-page memory plus four bytes, and the source-return marker and sink count are zero. The measured Wasmtime 50.0.0 trap snapshot has three allocation requests, zero span releases, zero guest WIT resource destructor calls, and a non-empty `ResourceTable`. After the runner drops the Store, the host `Ticket::Drop` count is one, the guest WIT destructor count remains zero, and the tracked test-memory pointer, byte size, and byte capacity are all zero. This records Store-scoped disposal separately from per-span rollback and confirms that Wasmtime performs no per-span release at this failure boundary.

## Verification

Run `./examples/p3-runtime/test_rust_recursive_producer.sh`, the Rust crate-wide `cargo fmt --check`, and `./src/build/test/run_tests.sh`.
