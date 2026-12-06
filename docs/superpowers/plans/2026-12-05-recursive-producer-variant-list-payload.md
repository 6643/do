# Recursive Producer Variant List Payload Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to implement this plan task-by-task. Steps use checkbox syntax for tracking.

**Goal:** Admit and verify one measured `values(list<u32>)` case in the private recursive producer's owned-resource variant.

**Architecture:** Add one hash-pinned WIT descriptor and matching Do fixture. Extend recursive producer admission for the exact four-case event and its measured 12-byte variant layout, then let the payload visitor traverse the list case's two canonical `i32` words. Exercise list ownership and active-case cleanup through the existing Rust/Wasmtime runner.

**Tech Stack:** Zig compiler, WIT, generated Core WAT, Rust, Wasmtime 50, Bash.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-variant-list-payload-design.md`

## Global Constraints

- Admit only `ticket(own<ticket>) | idle | values(list<u32>) | value(u32)` in that case order with tags `0`, `1`, `2`, and `3`.
- Pin the measured variant root at tag offset `0`, payload offset `4`, byte size `12`, and alignment `4` after confirming these facts through the pinned ABI measurement.
- Pin the `values` list slot at pointer offset `0`, length offset `4`, element size and stride `4`, element alignment `4`, capacity `3`, and accepted lengths `0`, `1`, and `3`.
- Keep the one-word payload rule for existing scalar and resource cases. Admit two canonical `i32` words only for the exact measured list case.
- Preserve one registered synchronous source call forwarded unchanged to the stream sink.
- Preserve the Host OOB, allocator growth-failure, payload-span-validation, scalar, tuple/list, recursive-record, and original variant cases.
- Commit and push verified changes to the existing `codex/recursive-producer-allocation-rollback` branch, as previously authorized.

## Review Focus

- The `values` case must read and validate only its measured pointer/length slot and release the list backing span exactly once on guest-owned cleanup.
- `ticket`, `idle`, and `value` cases must not read or release the list slot.
- An unknown tag must not interpret the payload as a list pointer or resource handle.
- Root layout, case order, list stride/capacity, and allocation/free drift must fail before WAT emission.
- Over-capacity values must fail before the sink call and release the source-owned list span.

---

### Task 1: Pin and admit the exact variant-list descriptor

**Files:**
- Create: `src/build/recursive_producer_variant_list.wit`
- Create: `src/build/test/check/801_recursive_producer_variant_list.do`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Modify: `src/build/p3_async_manifest.zig` only if the existing recursive measured-node parser cannot represent the exact list case

**Interfaces:**
- Consumes: the existing recursive producer `ValuePlan`, measured variant nodes, and ownership plan.
- Produces: the exact event type `Ticket | nil | list<u32> | u32`, the WIT fixture, and a descriptor with the measured list-case facts and ticket drop action.

- [x] Add the WIT fixture for `event { ticket(own<ticket>), idle, values(list<u32>), value(u32) }` with `make-event(mode)` and `stream<event>`.
- [x] Add the Do fixture and registry descriptor with the WIT SHA-256, source/sink signatures, tags, measured variant layout, list layout, accepted lengths, `cabi_realloc` allocation/free actions, and ticket drop action.
- [x] Add analyzer tests for exact admission, high-level variant type drift, case order, list layout drift, root layout drift, missing cleanup facts, and source-body drift.
- [x] Run the analyzer tests and confirm the exact fixture fails because the current variant-layout guard accepts only the 8-byte layout.
- [x] Extend descriptor-specific layout admission for the measured 12-byte variant and rerun the analyzer tests.

### Task 2: Generate active-case list validation and cleanup

**Files:**
- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_producer_payload_wat_test.zig`
- Test: recursive producer payload-WAT Zig unit tests

**Interfaces:**
- Consumes: Task 1's measured list case with canonical words `[i32, i32]`.
- Produces: variant dispatch that calls the list visitor only for tag `2` and preserves existing scalar/resource dispatch for tags `0`, `1`, and `3`.

- [x] Add a payload-WAT test for the exact measured variant/list tree. Assert tag dispatch, list pointer/length validation, list-span release, and ticket cleanup only in its active case.
- [x] Run the payload-WAT test and confirm it fails because `visit_variant` currently requires one canonical word per payload.
- [x] Implement the narrow two-word list-case rule. Keep unsupported multiword records, tuples, and other variant payloads rejected.
- [x] Add negative tests for a wrong list word count, list slot drift, and a multiword non-list case.
- [x] Run the payload-WAT unit tests and confirm all variant and list cases pass.

### Task 3: Verify component ownership and async lifecycle under Wasmtime

**Files:**
- Modify: `examples/p3-runtime/wit/recursive-producer-variant-list.wit`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**
- Consumes: Task 1's descriptor and Task 2's generated variant/list visitor.
- Produces: a generated Component plus runtime assertions for list transfer and cleanup.

- [x] Build the new fixture, compare generated WIT with the checked-in snapshot, parse Core WAT, assemble the Component, and validate it with the pinned toolchain.
- [x] Add typed `Values(Vec<u32>)` source/sink values and cases for empty and non-empty lists, tag `2`, plus the existing ticket, idle, and scalar branches.
- [x] Verify list over-capacity failure returns `Err(InvalidMode)`, does not call the sink, releases the list span, and leaves the `ResourceTable` empty.
- [x] Verify pre-transfer sink failure releases the list span once. Verify successful and repeated calls release each transferred list through the existing stream reader path.
- [x] Run the focused producer gate and the Rust formatting and shell syntax checks.

### Task 4: Record capability boundaries and verify the branch

**Files:**
- Modify: `doc/roadmap_status.md`
- Modify: `examples/p3-runtime/README.md`
- Modify: the recursive producer status and implementation plan records
- Test: `./src/build/test/run_tests.sh`

**Interfaces:**
- Consumes: verified ABI, compiler admission, Component validation, and Wasmtime lifecycle evidence.
- Produces: current documentation for the exact list-valued variant and its cleanup evidence.

- [x] Record the exact WIT hash, measured layout, capacity, and runtime cases. Keep generic producer/resource, borrowed async, and general async/resource status explicit.
- [x] Run `./src/build/test/run_tests.sh`, `./examples/p3-runtime/test_rust_recursive_producer.sh`, scoped Zig/Rust formatting checks, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, and `git diff --check`.
- [x] Review the full branch diff, fix the Important finding, and record the deferred Minor and lifecycle ruling.
- [x] Commit and push the verified changes to the existing feature branch.

## Completion Contract

The focused recursive producer gate covers the four variant tags plus empty/non-empty list values, over-capacity rejection, pre-transfer sink failure, and repeated calls. List backing spans release exactly once, supported terminal paths leave `table-empty=true`, unsupported neighboring shapes remain rejected, and the full repository gate passes before the branch is pushed.
