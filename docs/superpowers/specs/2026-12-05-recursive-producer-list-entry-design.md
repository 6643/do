# Recursive Producer `ListEntry` Shape

Status: Approved for implementation on 2026-12-05

## Intent

Extend the descriptor-driven recursive producer route with one registered aggregate that combines a scalar list allocation and an owned resource field. The selected shape is `ListEntry { values: list<u32>, ticket: own<Ticket> }`, produced by one synchronous host source call and forwarded unchanged to a capacity-one stream sink.

## Evidence and Alternatives

The existing descriptor is `do:g6-2-owned-record-list-producer@0.1.0`, with WIT SHA-256 `8feb303ff5150142314a3b8b0aab59c4ca1b177b3f2981eaaa68bed38470ea88`. Its source is `make-entry(u32) -> ListEntry`, and its sink accepts `stream<list-entry>`. The Rust/Wasmtime gate covers ten modes: ready, pending, sink errors before and after transfer, cancellation and early drop before and after transfer, repeat, and invalid input. It asserts list-span release, exactly-once resource drops, and an empty ResourceTable.

`ResourcePair` is a viable later candidate, but its registered source returns one `Ticket` while the producer assembles two resource fields. That source contract does not fit the current one-call, unchanged-result forwarding rule. `stream<list<u32>>` is simpler, but has no owned-resource path to exercise.

## Selected Scope

- Add a separate hash-pinned recursive producer package at `do:recursive-producer-list-entry@0.1.0`, with source member `make-entry`, sink member `consume-via-stream`, and world `recursive-producer-list-entry`. Keep the existing `do:g6-2-owned-record-list-producer@0.1.0` descriptor and fixed-shape route intact. The existing `8feb...` WIT hash identifies the reference shape; the new package receives its own WIT hash when implemented.
- Derive the recursive type, measured list layout, source result plan, and single resource ownership path from the registered descriptor.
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

- Confirm the new descriptor's WIT hash and measured list offsets, stride, capacity, and ownership path before Component generation.
- Run analyzer tests for successful admission and rejection of hash/layout/ownership drift, borrowed ownership, and source/body mismatch.
- Parse and validate the generated Component.
- Run all ten existing lifecycle modes against the generic route, checking exactly-once resource drops, list release, and `table-empty=true`.
- Inject OOB on the first list allocation during source-result canonical lowering. Require zero source-return and sink calls, zero guest WIT destructor calls before Store disposal, a non-empty ResourceTable at the trap, and one host Rust `Drop` after Store disposal.
