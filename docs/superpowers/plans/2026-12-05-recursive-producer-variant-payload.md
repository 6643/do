# Recursive Producer Variant Payload Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` to implement this plan task-by-task.

**Goal:** Admit and verify one measured `Ticket | nil | u32` payload in the private recursive producer route, including active-case resource cleanup.

**Architecture:** Add one hash-pinned `recursive-producer-variant` descriptor and matching Do/WIT fixtures. Extend recursive producer type and ownership matching for the exact three-case variant, then make the payload WAT visitor validate and clean only the active case. Exercise the generated Component with the existing recursive producer Rust/Wasmtime gate.

**Tech Stack:** Zig compiler, WIT, generated Core WAT, Rust, Wasmtime 50, Bash integration tests.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-variant-payload-design.md`

## Global Constraints

- Admit only `ticket(own<ticket>) | idle | value(u32)` with measured tags `0`, `1`, and `2`, tag offset `0`, payload offset `4`, byte size `8`, and alignment `4`.
- Preserve one registered synchronous `make-event(mode)` source call forwarded unchanged to `consume-via-stream`.
- Validate the WIT hash, source result, stream element, case order, payload layout, owned resource path, and `[resource-drop]ticket` fact before WAT emission.
- Validate and clean only the active case. Reject an unknown tag without interpreting its payload as a resource.
- Keep borrowed resources, nested variants, aggregates, arbitrary producer expressions, and default compiler dispatch fail-closed.
- Keep the existing scalar, tuple/list, recursive-record, allocator rollback, and Host OOB tests passing.
- Commit and push verified changes to the existing `codex/recursive-producer-allocation-rollback` branch, as previously authorized.

## Files and Responsibilities

- `src/build/p3_async_registry.json` pins the variant descriptor and measured canonical facts.
- `src/build/p3_async_manifest.zig` parses and validates the direct variant source type and its measured case nodes.
- `src/build/recursive_producer_variant.wit` supplies the hash-checked source WIT embedded by the compiler.
- `examples/p3-runtime/wit/recursive-producer-variant.wit` is the integration snapshot compared with compiler output.
- `src/build/test/check/800_recursive_producer_variant.do` is the exact admitted producer source fixture used by analyzer and runtime tests.
- `src/build/codegen_component_recursive_producer.zig` matches the source union, validates descriptor identity, and maps the resource action path.
- `src/build/codegen_component_producer_payload_wat.zig` emits tag validation and active-case payload cleanup.
- `src/build/codegen_component_producer_payload_wat_test.zig` verifies the variant visitor's emitted dispatch and cleanup structure.
- `examples/p3-runtime/test_rust_recursive_producer.sh` builds and validates the new Component and drives the runtime matrix.
- `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs` supplies typed event source/sink imports and checks resource lifecycle.
- `docs/roadmap_status.md`, `doc/master_plan.md`, and `examples/p3-runtime/README.md` record the bounded capability and evidence.

---

### Task 1: Pin and admit the exact variant source shape

**Tests:** recursive producer analyzer and manifest unit tests, plus the focused producer gate.

- [x] Add the WIT snapshot and Do fixture for `event = ticket(own<ticket>) | idle | value(u32)`, where `make-event` accepts `u32` and the producer forwards the result to `stream<event>`.
- [x] Add a registry descriptor with the measured case order and offsets, source canonical signature, stream contract, owned resource path `ticket`, and `[resource-drop]ticket` action.
- [x] Add a manifest test for the exact direct variant source type and a positive analyzer test for the registered producer fixture.
- [x] Run the manifest test before implementation and confirm it fails because `parse_recursive_payload_type` rejects `kind: variant`.
- [x] Add variant source-type parsing and validate it against the measured case order, tags, payload layouts, and resource metadata. Re-run the positive analyzer test and confirm it now fails because `TypeMatcher` rejects the source union.
- [x] Add negative analyzer tests for reordered source cases, borrowed resource metadata, missing resource action, WIT hash drift, and a producer body that does not call the registered source.
- [x] Add the WIT fixture to the compiler's hash-checked fixture table and extend `TypeMatcher` to match variant payloads in order, requiring `nil` for a payload-free case.
- [x] Extend ownership-path matching to resolve variant payload paths by case name and reject non-owned resources or incomplete drop facts.
- [x] Run `./src/build/test/run_tests.sh` and `./examples/p3-runtime/test_rust_recursive_producer.sh`.

**Expected:** the exact fixture analyzes successfully and emits the pinned WIT. The negative cases fail before WAT emission, and existing producer descriptors remain admitted.

### Task 2: Generate active-case variant validation and cleanup

**Tests:** focused `codegen_component_producer_payload_wat_test.zig` coverage and generated Core WAT validation.

- [x] Add a variant payload-WAT test that expects tag comparisons for `0`, `1`, and `2`, resource handling only in the `ticket` branch, scalar handling only in the `value` branch, and a payload-free `idle` branch.
- [x] Add a test that the default tag path returns invalid during validation and does not invoke the resource drop import during cleanup.
- [x] Run the tests first and confirm they fail because the visitor currently returns `UnsupportedPayloadLayout` for `.variant`.
- [x] Implement measured variant slot validation and active-case traversal, preserving the existing reverse-order cleanup behavior and payload cleanup operations.
- [x] Run `./src/build/test/run_tests.sh`, then compile and validate the generated variant Component with the pinned toolchain.

**Expected:** all three known tags validate through their own payload shape. Unknown tags fail validation and never reinterpret the payload word as a ticket handle.

### Task 3: Verify Component ownership and async lifecycle under Wasmtime

**Tests:** `./examples/p3-runtime/test_rust_recursive_producer.sh`.

- [x] Extend the script to build the variant fixture, compare generated WIT with the checked-in snapshot, parse Core WAT, embed the Component, and validate it.
- [x] Extend the Rust runner with typed `Event` source and stream sink values for ticket, idle, and `u32` cases.
- [x] Verify ticket transfer drops exactly once, pre-transfer sink failure drops the ticket, cancellation and early drop release the active ticket, and repeat calls leave the `ResourceTable` empty.
- [x] Add a test-only unknown-tag injection after source-result lowering. Verify the producer rejects it and cleanup does not call the ticket destructor. Drop the Store and verify host Rust disposal of any still-tracked ticket.
- [x] Keep existing 21 recursive producer cases, scalar and tuple/list host cases, allocator rollback assertions, and Host OOB Store-disposal assertions in the focused gate.
- [x] Run the focused producer gate and the Rust formatting and shell syntax checks.

**Expected:** all valid branches deliver the original tag and payload. The ticket branch has exactly-once cleanup across success and failure paths. `idle` and `value` create no resource-table entries. The unknown tag is rejected without a guest resource drop.

### Task 4: Record capability boundaries and verify the full branch

**Tests:** full repository test harness and final diff review.

- [x] Update the recursive producer status, roadmap, and runtime README to describe the exact measured variant capability and its lifecycle evidence.
- [x] Mark the completed Host OOB Store-disposal plan steps and preserve its measured trap/disposal boundary.
- [x] Run `./src/build/test/run_tests.sh`, `./examples/p3-runtime/test_rust_recursive_producer.sh`, `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, and `git diff --check`.
- [x] Review the complete branch diff, commit the scoped changes, and push the existing feature branch.

**Expected:** the full compiler and integration gate passes. The branch records only the selected variant shape plus the already-authorized Host OOB cleanup work.

## Review Focus

- Every variant validation and cleanup operation must inspect only the active case.
- An unknown tag must never send an arbitrary payload word to `[resource-drop]ticket`.
- The `ticket` handle must be transferred exactly once on successful writes and dropped exactly once on pre-transfer failure, cancellation, and early drop.
- `idle` and `value` must not create or drop ticket resources.
- Descriptor hash, tag order, offsets, resource mode, and cleanup action drift must fail closed before WAT emission.
- Existing scalar, tuple/list, recursive record, allocator rollback, and Host OOB lifecycle behavior must remain covered.
