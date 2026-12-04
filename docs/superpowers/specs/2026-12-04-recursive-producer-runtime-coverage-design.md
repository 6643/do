# Recursive Producer Runtime Coverage Design

Status: Approved by the user on 2026-12-04.

## Intent

Close the two runtime-evidence gaps recorded after Task 62. Run the registered
scalar and tuple/list producer descriptors under Wasmtime, and exercise an
allocator-failure path through the nested producer Component boundary.

## Goals

- Verify scalar source values reach the scalar stream sink unchanged, including
  zero and a nonzero value.
- Verify tuple/list source values reach the stream sink unchanged for both an
  empty list and a nonempty list.
- Build the failure-injection fixture from the existing nested producer WAT,
  return a non-trapping out-of-bounds span on the third fresh allocation after
  source canonical lowering, and run the resulting Component under Wasmtime.
- Require producer payload validation to return `Err(InvalidMode)` before the
  sink receives a payload. Verify that cleanup releases the two valid prior
  spans in reverse order and leaves the ResourceTable empty.
- Keep production WIT hashes, registry entries, and producer source contract
  unchanged. Apply allocator instrumentation only to test-generated WAT.

## Non-goals

- Add new producer descriptors, source expressions, ownership syntax, or public
  compiler behavior.
- Change the production `cabi_realloc` implementation.
- Expand the existing 14-case nested resource lifecycle matrix.

## Constraints

- Keep the admitted source expression to one registered source call forwarded
  unchanged to the registered stream sink.
- Use the exact scalar and tuple/list WIT packages already pinned in the
  registry.
- Preserve the current standalone Core Wasm partial-allocation test as separate
  evidence. The new Component test must execute the embedded Component through
  Wasmtime.
- Trigger the injected allocation only after the source result has completed
  Component canonical lowering and before producer payload validation. This
  lets the producer's existing span validator reject the OOB span and exercise
  its cleanup path.

## Approaches

1. Use one dynamic `Val`-based Wasmtime runner for every descriptor. This keeps
   the host code in one binary but adds runtime type dispatch and duplicate
   encoding of the WIT shapes.
2. Extend the existing recursive producer test script and add typed host
   implementations for scalar and tuple/list values. Reuse the repository's
   Wasmtime component setup and test-only WAT instrumentation. This keeps WIT
   types checked at compile time and fits the current fixture organization.
3. Add a separate runner and script for each descriptor and failure case. This
   isolates each case but repeats Component setup, WIT injection, and host
   execution code.

Chosen approach: option 2. Existing tests already use one host-runner package
and a single integration entrypoint for the nested descriptor. Typed callbacks
provide direct checks of the two additional WIT shapes without adding a dynamic
reflection layer.

## Test design

- Add scalar cases that return `0` and a nonzero `u32`, consume exactly one
  stream item, and assert equality with the source result.
- Add tuple/list cases that return an empty list and a nonempty list, consume
  exactly one stream item, and assert equality of both tuple fields and list
  contents.
- For Component failure injection, extend the test-only WAT transform to count
  fresh `cabi_realloc` requests (`old == 0`, `size > 0`) and return an
  out-of-bounds pointer on the third request. A test-only probe runs after
  source canonical lowering and passes that span to the producer's existing
  payload-span validator. Expose read-only test counters in the test Component
  WIT.
- Invoke the injected nested producer Component with the existing Wasmtime
  host. Require `Err(InvalidMode)`, zero sink calls, and an empty ResourceTable.
  Check that the two valid prior spans are released once in reverse order.
- Run the existing producer integration script, focused Rust builds, generated
  Core Wasm parse and Component validation, the focused Zig producer suite,
  formatting checks, and the repository integration gate.

## Implementation choices

- Add typed scalar and tuple/list host functions to the current test harness,
  with mode-specific expected values and counters.
- Extend `recursive_producer_abi.rs` with an allocation-failure mode that
  checks the producer validation error, sink, allocation trace, and
  ResourceTable state.
- Add a dedicated test-only WAT rewriter beside the producer test script. It
  returns an out-of-bounds pointer on the third fresh allocation, after source
  lowering and before producer payload validation, and rejects unexpected
  template structure before generating the test Component.
- Keep all allocator counters and exports out of production WIT and generated
  production artifacts.

## Boundary decision

Returning an out-of-bounds span directly from the host-side canonical allocator
traps in Wasmtime before guest producer code can clean up. The approved test
boundary invokes the injected allocator after source canonical lowering and
before producer payload validation, so the existing validator rejects the span
and the producer executes its normal cleanup path.

## Runtime observation

The original host-side injection was rejected by Wasmtime 50 during Component
canonical `realloc` bounds validation, before source lowering reached guest
producer code. After moving the test hook to the approved post-source boundary,
the producer returns `Err(InvalidMode)`, releases both valid spans in reverse
order (`release-order=0x21`), drops the created resource, skips the sink, and
leaves the ResourceTable empty. The integration gate reports 19 passing cases.
Production WIT and compiler behavior were not changed for this test.
