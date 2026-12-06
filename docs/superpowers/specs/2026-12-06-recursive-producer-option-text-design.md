# Recursive Producer `option<text>` Payload Design

Status: approved for implementation by continued user instruction on 2026-12-06.
Date: 2026-12-06

## Intent

Extend the descriptor-driven recursive producer with one fixed synchronous
`option<text>` payload. A registered source is called once and returns either
`none` or `some(text)`. The producer forwards that value unchanged to a
capacity-one stream sink. The active text arm exercises a guest linear-memory
span that must validate, transfer, and release exactly once.

## Current evidence

The recursive producer already admits root `option<u32>`. Its variant visitor
validates the discriminant before the sink call, and its text node path already
handles pointer/length spans with `cabi_realloc` cleanup. The missing behavior
is binding an active option text child to the variant visitor and its cleanup
ledger.

## Approaches

### A. Fixed `option<text>` descriptor, selected

Add one hash-pinned descriptor with an exact root `text | nil` source and sink
shape. Keep the variant emitter closed over the measured two-case tree, then
delegate the `some` payload to the existing text span visitor. This tests active
payload cleanup while retaining the current descriptor boundary.

### B. General variant payload emitter

Generalize variant emission to arbitrary scalar, text, list, record, result, and
resource payloads in one change. This would combine several ownership and ABI
contracts and make a single runtime result hard to attribute.

### C. Borrowed resource option

Add `option<borrow<Ticket>>` and model borrow lifetime through the resource
table. This would establish a separate ownership contract before the text span
path has evidence for active variant payload cleanup.

Approach A is selected because it exercises the next unverified payload
lifecycle with the smallest exact ABI surface.

## Contract

- Admit only `do:recursive-producer-option-text@0.1.0` with its pinned WIT
  SHA-256 and byte-identical compiler/runtime WIT snapshots.
- The Do source and sink use the exact root type `text | nil`, mapped to WIT
  `option<string>`. The `text` alternative maps to `some`, and `nil`
  maps to `none`.
- The source member is `make-value(seed: u32) -> option<string>`. The sink
  member accepts `stream<option<string>>`.
- The source is called once per producer invocation. The returned option reaches
  the sink unchanged.
- Pin the measured root layout to tag offset `0`, payload offset `4`, total
  size `12`, alignment `4`. The `none` case has tag `0` and no payload.
  The `some` case has tag `1` and a payload at offset `4` with byte size
  `8`, alignment `4`, and canonical `i32` pointer/length words.
- Pin the measured `some` child text layout to pointer offset `0`, length
  offset `4`, byte size `8`, alignment `4`, `cabi_realloc` allocation,
  and `cabi_realloc` free.
- Pin the root canonical words to `[i32, i32, i32]`. Use the existing source
  result-area call path with two `i32` parameters and no Core results.
- Keep the root at `option<text>` with zero resource leaves and one possible
  dynamic text span. The `none` arm must not inspect or free the inactive text
  slot.
- Read the canonical discriminant with an unsigned byte load. Invalid tags trap
  before the stream sink call.
- Valid text spans must validate before reading bytes, obey the measured length
  bound, and free once after transfer or cleanup. A physically invalid span
  fails validation before the sink. Cleanup clears its pointer/length slot and
  skips `cabi_realloc`, because the malformed extent cannot safely identify the
  allocation. The guest allocation remains in linear memory until the
  component instance is discarded.
- Inject malformed tags and out-of-bounds spans only in test-generated Core WAT.
  Production code keeps the fixed descriptor and fail-closed checks.

## Runtime coverage

The Rust/Wasmtime gate will cover the existing ten lifecycle modes for this
descriptor. It will also run a same-Store sequence containing `Some("hello")`,
`Some("")`, and `None` to verify inactive bytes do not become stale payloads.
The sink must observe the exact ordered options. Each successful or failed case
will assert source and sink call counts, stream/future lifecycle counts,
allocation/release counts, and an empty `ResourceTable`.

A separate test-generated Core WAT case returns `None`, then writes an
out-of-bounds pointer and nonzero length under the tag-0 inactive payload slot.
It must complete without a trap, deliver `[None]` to the sink, and report zero
text allocations and releases.

A malformed-tag Component must trap in the payload visitor before the sink. A
malformed out-of-bounds text-span Component must fail validation before the
sink. Its test producer records one allocation and zero releases, matching the
fail-closed cleanup rule for a physically invalid span. The test harness will
preserve the existing option<u32> cases.

## Scope boundary

This slice does not admit nested variants, `option<list<...>>`,
`option<resource>`, borrowed payloads, arbitrary producer expressions, or
general async lowering. Those require separate descriptors and designs.
