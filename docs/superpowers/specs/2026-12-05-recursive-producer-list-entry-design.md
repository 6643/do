# Recursive Producer `ListEntry` Shape

Status: Implemented and verified on 2026-12-05

## Intent

Extend the descriptor-driven recursive producer route with one registered aggregate that combines a scalar list allocation and an owned resource field. The selected shape is `ListEntry { values: list<u32>, ticket: own<Ticket> }`, produced by one synchronous host source call and forwarded unchanged to a capacity-one stream sink.

## Evidence and Alternatives

The existing descriptor is `do:g6-2-owned-record-list-producer@0.1.0`, with WIT SHA-256 `8feb303ff5150142314a3b8b0aab59c4ca1b177b3f2981eaaa68bed38470ea88`. Its source is `make-entry(u32) -> ListEntry`, and its sink accepts `stream<list-entry>`. The Rust/Wasmtime gate covers ten modes: ready, pending, sink errors before and after transfer, cancellation and early drop before and after transfer, repeat, and invalid input. It asserts list-span release, exactly-once resource drops, and an empty ResourceTable.

`ResourcePair` is a viable later candidate, but its registered source returns one `Ticket` while the producer assembles two resource fields. That source contract does not fit the current one-call, unchanged-result forwarding rule. `stream<list<u32>>` is simpler, but has no owned-resource path to exercise.

## Selected Scope

- Add a separate recursive producer package at `do:recursive-producer-list-entry@0.1.0`, with source member `make-entry`, sink member `consume-via-stream`, and world `recursive-producer-list-entry`. Keep the existing `do:g6-2-owned-record-list-producer@0.1.0` descriptor and fixed-shape route intact. The existing `8feb...` WIT hash identifies the reference shape. Pin the new package WIT SHA-256 to `aeb5ad95b570f8e46d40221d575282b7dc36f93832d086b12ad0326009dee2ba`, and keep its source and runtime WIT snapshots byte-identical.
- Derive the recursive type, measured list layout, source result plan, and single resource ownership path from the registered descriptor.
- Pin list capacity to `3` and measured accepted lengths to `0, 1, 2, 3`, covering every list length exercised by the ten-mode lifecycle matrix.
- Admit only one registered source call whose aggregate result flows unchanged to the registered sink.
- Reuse the ten-mode lifecycle matrix from `examples/p3-runtime/test_rust_g6_2_list_owned_record_producer.sh` against the recursively generated Component.
- Add a host-result canonical-lowering OOB case using a non-empty `values` list. Force the first fresh `cabi_realloc` result beyond the test memory, then assert the trap occurs before guest source-return and sink markers. Observe the non-empty ResourceTable at the trap and one host Rust `Drop` after Store destruction.
- Preserve existing malformed-input, descriptor-drift, and unsupported-expression rejection behavior.

## Non-goals

- General borrowed payload or borrowed-resource support.
- Arbitrary producer expressions, multiple source calls, or producer transformations.
- General async/resource lowering or changes to public ownership syntax.
- Replacing or broadening the existing fixed-shape list-owned-record route.

## Verification

- Source and runtime WIT snapshots have SHA-256 `aeb5ad95b570f8e46d40221d575282b7dc36f93832d086b12ad0326009dee2ba`. Analyzer coverage pins the 12-byte/alignment-4 record, field offsets `0/8`, list slot offsets `0/4`, stride `4`, capacity `3`, accepted lengths `0, 1, 2, 3`, stream capacity `1`, and the owned `ticket` drop action.
- `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer'` passes all 19 filtered analyzer and manifest tests, including hash drift, structurally valid record/list measurement drift, malformed layout, ownership, borrowed resource, and source/body rejection.
- The generated Component validates, and `./examples/p3-runtime/test_rust_recursive_producer.sh` passes 32 cases, including all ten ListEntry lifecycle modes.
- The first-allocation host canonical-lowering OOB case returns pointer `196612` from a three-page memory. It records one allocator request and zero releases, source-return count zero, zero sink calls, a populated ResourceTable, zero guest destructor calls, host Rust Drop count zero before Store disposal, and one after disposal.
- The existing third-request malformed-OOB case still records two valid earlier spans without release. The allocator-owned growth-failure case still releases both earlier spans in order `0x21`.
- `./src/build/test/run_tests.sh` passes 14/14 build steps, 48/48 tests, and 32 integration cases. Rust formatting, Zig formatting, shell syntax, Python AST parsing, and `git diff --check` pass.
