# Recursive Producer Host-result Store Disposal Probe

Status: Test-only follow-up to the approved host-result canonical-lowering probe

## Intent

The host-result canonical-lowering OOB case currently observes a trap while the source resource remains in the `ResourceTable`. It does not record whether destroying the poisoned Store drops the host-owned Rust value. Add that observation without changing the production allocator or Component.

## Selected Approach

Reuse the existing optional `Ticket` Rust `Drop` counter in the `host-lowering-failure` runner case. Keep the existing `ResourceTable` snapshot and guest WIT destructor count at the trap boundary, drop the Store, then require exactly one host Rust `Drop`.

This isolates three events: no guest WIT destructor runs before Store disposal, the resource remains in the table at the trap, and Store disposal drops the host value once.

## Constraints

- Change only the Rust/Wasmtime test runner, its integration script, and this test record.
- Keep production `cabi_realloc`, generated WAT, WIT hashes, registry entries, and producer source contract unchanged.
- Preserve the host-result OOB result of three requests, zero allocator releases, zero source-return markers, zero sink calls, zero guest WIT destructor calls, and a non-empty `ResourceTable` at the trap.
- Read the host `Drop` counter only after destroying the poisoned Store.

## Verification

- The focused recursive producer gate must report `host-drop-count=1` for `host-lowering-failure` and keep its existing allocator-owned failure case passing.
- Run `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, and `git diff --check`.
