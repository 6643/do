# Recursive Producer Variant Payload Design

Status: Implemented as a bounded private route
Date: 2026-12-05

## Intent

Extend the private recursive producer route with one measured variant payload. The producer calls one registered synchronous source function and forwards its returned value unchanged to an asynchronous stream sink. This advances async/resource lowering through explicit tag dispatch and active-case ownership cleanup.

The exact payload is `event = ticket(own<ticket>) | idle | value(u32)`. The source receives a `u32` mode and returns the event. The sink accepts `stream<event>` and reports the existing `producer-error` result. The source and sink names, WIT package, canonical signatures, WIT hash, and measured case layout are pinned by a new registry entry.

## Existing evidence

- The checked-in `variant-resource-stream-canonical` route exercises `ticket(own<ticket>)`, `idle`, and a one-word payload at tags `0`, `1`, and `2`. Its measured event layout is tag offset `0`, payload offset `4`, byte size `8`, and alignment `4`.
- `./examples/p3-runtime/test_do_variant_resource_stream_lowering.sh` passes the existing generated Component and canonical ABI checks.
- `./examples/p3-runtime/test_borrow_capability_matrix.sh` accepts owned stream records and rejects borrowed stream records and `future<borrow<T>>` at Component embedding. `./examples/p3-runtime/test_list_borrow_canonical_abi.sh` verifies the separate synchronous `list<borrow<ticket>>` case.
- The recursive producer manifest already parses measured variant layouts, and `ValuePlan` already builds variant case nodes. Its source-type parser does not yet accept a direct `variant` type. The recursive payload WAT visitor rejects `.variant`, and producer source type matching and ownership paths do not admit variants.

The producer-side WIT is measured independently during implementation. The route is admitted only if its canonical event layout matches the values pinned in this design.

## Approaches

1. Add the exact three-case event to the existing recursive producer route. Reuse its measured payload contract and stream lifecycle, add case-tag dispatch to the payload visitor, and verify ownership for the resource case. This is selected because the existing Component route provides a measured owned-resource variant baseline and the staged shape plan places variants before borrowed async payloads.
2. Generalize every nested variant, option, result, and aggregate combination at once. This expands the accepted shape set before the active-case cleanup contract has runtime evidence.
3. Admit an asynchronous borrowed-resource payload. The pinned Component toolchain rejects the current borrowed stream and borrowed future shapes during embedding, so those shapes do not provide an implementation candidate under the current ABI.

## Goals

- Add one hash-pinned private descriptor and Do fixture for the exact `event` shape.
- Validate the source result, stream element, tag order, payload offsets, resource path, and drop import before WAT emission.
- Match the Do union `Ticket | nil | u32` to the three WIT cases in order.
- Emit validation and cleanup that inspect only the active case. The `ticket` case owns one resource, `idle` has no payload, and `value` contains one `u32`.
- Treat an unknown tag as invalid during validation and avoid interpreting its payload as a resource during cleanup.
- Preserve exactly-once transfer and cleanup for the `ticket` case, including successful writes, sink failure, cancellation, early drop, and repeated calls.
- Keep `idle` and `value` paths resource-free and leave the `ResourceTable` empty after each completed call.
- Add negative fixtures for descriptor/hash drift, reordered cases, missing resource cleanup facts, borrowed resource drift, and non-source-call producer bodies.
- Validate the generated Core Wasm and Component and run the producer through Rust/Wasmtime.

## Non-goals

- Arbitrary variant declarations, nested variants, or variants containing lists, maps, text, or records.
- Option/result resource payloads, borrowed async payloads, arbitrary producer expressions, or public ownership syntax.
- Promotion of this private route to default compiler dispatch.
- Changes to the existing reader route or to Wasmtime behavior.

## Constraints

- Preserve the GC-first memory contract and the registered `cabi_realloc` allocator.
- Keep one registered synchronous source call and forward its result without transformation.
- Validate complete measurement and ownership facts before WAT generation.
- Visit only the active variant payload at runtime. Cleanup order remains reverse acquisition order and exactly once.
- Keep unsupported neighboring shapes fail-closed.

## Verification

- Focused analyzer and payload-WAT tests prove all three tags, active-case resource cleanup, unknown-tag rejection, and layout drift rejection.
- Compile fixtures prove exact admission and fail-closed behavior before a WAT artifact is emitted.
- The Do test script builds and validates the generated Core Wasm and Component against the pinned WIT.
- The Rust/Wasmtime gate covers `ticket`, `idle`, and `value`, plus ticket transfer, pre-transfer sink failure, cancellation, early drop, repeat, and ResourceTable cleanup.
- Run `./src/build/test/run_tests.sh`, scoped Zig/Rust formatting checks, shell syntax checks, and `git diff --check`.

## Implementation evidence

The focused Rust/Wasmtime gate passes 31 runner calls, including the 10 variant cases. The unknown-tag injection rewrites only the test-generated Core WAT after `$make-entry` returns. It produces `Err(InvalidMode)`, zero guest destructor calls, zero sink calls, a non-empty ResourceTable before Store destruction, and one host Rust `Drop` after Store destruction. The host canonical-lowering OOB probe and allocator-owned growth-failure rollback remain separate cases in the same gate. The full repository gate passes 14/14 build steps and 32 integration cases.
