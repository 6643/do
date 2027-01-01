# Recursive Producer Variant List Payload Design

Status: Approved for implementation after the user's `go on` confirmation on 2026-12-07
Date: 2026-12-07

## Intent

Add one measured list-valued case to the private recursive producer's existing owned-resource variant. The exact event is `ticket(own<ticket>) | idle | values(list<u32>) | value(u32)`. This exercises list allocation, payload-span validation, and cleanup when the list is the active variant case.

## Current evidence

- The current recursive producer variant is `ticket(own<ticket>) | idle | value(u32)`, measured at tag offset `0`, payload offset `4`, byte size `8`, and alignment `4`.
- The recursive producer admission pins that exact root layout. Its payload visitor also requires each active variant payload to have one canonical word. A `list<u32>` payload has the canonical words `[i32, i32]` and a memory slot of 8 bytes aligned to 4, so it requires a narrow measured extension.
- The pinned toolchain assembled and validated temporary WIT Components containing both `stream<event>` with a `values(list<u32>)` case and a two-owned-resource record case. This confirms WIT and Component type acceptance. It does not validate recursive producer code generation.
- The registry already contains a measured result payload with a nested list in `do:resource-probe-owned-error-nested`. Its list slot is 8 bytes with pointer and length offsets `0` and `4`, element stride `4`, and alignment `4`.
- The direct list-valued variant's expected root measurement is tag offset `0`, payload offset `4`, byte size `12`, and alignment `4`. The implementation must confirm these values through the pinned ABI measurement before admitting the descriptor.
- The pinned toolchain rejects borrowed stream and future payloads at Component embedding. The synchronous `list<borrow<ticket>>` probe is a separate accepted route.

## Approaches

1. Add one hash-pinned `recursive-producer-variant-list` descriptor with the exact event above. Extend the existing recursive payload visitor to accept a list case with the measured `[i32, i32]` canonical words. This is the selected default because it composes the existing active-case variant and list-span paths in one bounded route.
2. Add a variant case containing a record with two owned tickets. This prioritizes multi-resource ownership and reverse cleanup, while leaving list backing-span behavior outside the new shape.
3. Move directly to shared generic producer/resource lowering. This addresses a broader roadmap item and requires a separate migration boundary across existing producer routes.

The user confirmed approach 1 with `go on` on 2026-12-07. The Host OOB work remains within its previously approved test-only scope.

## Goals

- Add one descriptor at `do:recursive-producer-variant-list@0.1.0` and one matching Do fixture. Pin the WIT source hash, source and sink signatures, case names and tags, measured variant layout, list layout, allocation/free actions, and the owned ticket drop action.
- Preserve the case order `ticket`, `idle`, `values`, `value` with tags `0`, `1`, `2`, and `3`.
- Represent the Do source result as `Ticket | nil | list<u32> | u32` and forward the registered source result unchanged to `stream<event>`.
- Admit a list slot with pointer offset `0`, length offset `4`, element size and stride `4`, element alignment `4`, capacity `3`, accepted lengths `0`, `1`, and `3`, and `cabi_realloc` allocation/free actions.
- Validate only the active case. The `ticket` case uses the existing owned-resource drop action. The `values` case validates and releases its list backing span exactly once on guest-owned cleanup. The `idle` and `value` cases do not access list or resource payload storage.
- Reject WIT hash, case order, tag, root layout, list layout, ownership action, and source-body drift before WAT emission.
- Exercise empty and non-empty list values, over-capacity cleanup, pre-transfer sink failure, and repeated calls under the existing Rust/Wasmtime gate.
- Preserve the scalar, tuple/list, recursive-record, original variant, allocator-growth-failure, payload-span-validation, and Host OOB cases.

## Scope boundary

The admitted addition is one private descriptor with the exact event and list measurements above. The source remains one registered synchronous call forwarded to the existing stream sink. The existing public compiler dispatch and general producer/resource route are outside this descriptor's admission path.

The Host canonical-lowering OOB probe continues to report zero individual span releases at the trap snapshot, followed by Store-disposal cleanup. This design adds no Wasmtime or production allocator behavior.

## Implementation constraints

- Validate the measured variant root layout against the descriptor identity. Do not admit other 12-byte variants through a global size-only allowance.
- In a variant case, retain the one-word rule for scalar and resource payloads. Add the exact list payload rule for two `i32` words and the 8-byte, 4-aligned slot. Other multiword case types remain fail-closed.
- Visit and clean only the active case. Unknown tags must not be interpreted as list pointers or resource handles.
- Keep list backing ownership distinct from ticket ownership. List release and WIT resource destruction have separate runtime observations.
- Keep the descriptor's WIT hash synchronized with the checked-in WIT fixture and generated Component.

## Verification

- Recursive producer analyzer and payload-WAT unit tests cover exact admission, list branch generation, active-case cleanup, layout drift, and unsupported multiword payload rejection.
- The focused integration gate builds and validates the generated Core Wasm and Component. Rust/Wasmtime cases verify `ticket`, `idle`, `values` empty/non-empty, `value`, over-capacity rejection, sink failure, repeat calls, list release counts, and empty `ResourceTable` on completed paths.
- Run `./src/build/test/run_tests.sh`, `./examples/p3-runtime/test_rust_recursive_producer.sh`, scoped Zig/Rust formatting checks, shell syntax checks, and `git diff --check`.
