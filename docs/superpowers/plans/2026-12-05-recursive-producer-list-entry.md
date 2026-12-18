# Recursive Producer ListEntry Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Admit and verify `ListEntry { values: list<u32>, ticket: own<Ticket> }` through the descriptor-driven recursive producer route.

**Architecture:** Add a separate hash-pinned descriptor and matching Do/WIT fixtures, then reuse the existing recursive payload planner and WAT template. Run the existing ten-mode Wasmtime lifecycle matrix against the new package and add a first-allocation host canonical-lowering OOB probe.

**Tech Stack:** Zig, WIT, Do, Rust, Wasmtime 50, Python 3, Bash.

**Spec:** `docs/superpowers/specs/2026-12-05-recursive-producer-list-entry-design.md`

## Global Constraints

- Keep the new package separate from `do:g6-2-owned-record-list-producer@0.1.0` and preserve its fixed-shape route.
- Pin the generated WIT hash, record layout `12/4`, `values` pointer/length offsets `0/4`, `ticket` offset `8`, list stride `4`, capacity `3`, accepted lengths `0, 1, 2, 3`, and stream capacity `1`.
- Admit one registered synchronous source call forwarded unchanged to the registered sink.
- Require one owned `Ticket` cleanup action and one list backing-span release action.
- Keep borrowed payloads, arbitrary producer expressions, producer transforms, and general async/resource lowering unsupported.
- Preserve existing malformed-input, descriptor-drift, unsupported-expression, and host OOB behavior.
- Commit and push verified changes under the user's earlier authorization.

## Review Focus

- A WIT hash or measured record/list layout drift must fail before WAT emission. Pin hash, offsets, stride, and capacity in Task 1 tests.
- Missing or borrowed `Ticket` cleanup must fail admission. Pin ownership-action and borrowed-resource rejection in Task 1 tests.
- Empty, non-empty, repeated, and failed-transfer list values must release their backing spans exactly once. Exercise these cases through the ten-mode matrix in Task 2.
- Host canonical-lowering OOB must trap before the guest source-return and sink markers while leaving the source resource in the table. Pin this case in Task 3.
- Destroying the poisoned Store must drop the host Rust `Ticket` exactly once without running the guest WIT destructor. Pin the pre-disposal and post-disposal observations in Task 3.

---

### Task 1: Register and admit the exact measured shape

**Files:**

- Create: `src/build/recursive_producer_list_entry.wit`
- Create: `src/build/test/check/800_recursive_producer_list_entry.do`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Test: recursive producer analyzer tests in `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: the descriptor-driven recursive producer analyzer and the measured `list<u32>` plus owned-resource layout from the spec.
- Produces: a `RecursiveProducerPlan` for `make-entry(u32) -> ListEntry`, the `recursive-producer-list-entry` WIT fixture, and pinned descriptor facts.

- [x] Add the WIT and Do fixtures plus an analyzer test named `recursive producer admits the registered ListEntry shape`. Assert the source result is a two-field record with one list asset and one owned resource.
- [x] Run `zig test src/build/codegen_component_recursive_producer.zig --test-filter "recursive producer admits the registered ListEntry shape"` and confirm admission fails because the descriptor and shape fixture are not registered.
- [x] Add the descriptor using the generated WIT hash, record size/alignment `12/4`, field offsets `0/8`, list slot offsets `0/4`, stride `4`, capacity `3`, accepted lengths `0, 1, 2, 3`, stream capacity `1`, and the `Ticket` drop action. Add the WIT fixture to the recursive producer shape table.
- [x] Re-run the filtered analyzer test and confirm it passes with one list asset and one owned resource.
- [x] Add negative analyzer tests for WIT hash drift, record/list layout drift, missing or borrowed resource ownership, and source/body mismatch. Run the filtered analyzer tests and confirm each input returns `UnsupportedP3RecursiveProducer`.

### Task 2: Generate and exercise the ten lifecycle modes

**Files:**

- Create: `examples/p3-runtime/wit/recursive-producer-list-entry.wit`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/g6_2_list_owned_record_producer_abi.rs`
- Modify: `src/build/test/test_harness.zig`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**

- Consumes: Task 1's registered shape and generated Core WAT/WIT.
- Produces: a validated recursive Component and the existing ready, pending, sink-error, cancellation, early-drop, repeat, and invalid modes under the new package namespace.

- [x] Build the new Do fixture, compare generated WIT with the checked-in snapshot, assemble the Component, and validate it with the pinned toolchain.
- [x] Parameterize the existing ListEntry runner's package namespace while keeping its current fixed-shape invocation unchanged.
- [x] Run the ten lifecycle modes against the recursive Component. Assert the existing mode results, exact-once list/resource cleanup, and `table-empty=true` on terminal paths.
- [x] Run the focused recursive producer gate and confirm both the existing 21 cases and the new ten-mode matrix pass.

### Task 3: Verify host canonical-lowering OOB cleanup and Store disposal

**Files:**

- Modify: `examples/p3-runtime/inject_recursive_producer_test_allocator.py`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/g6_2_list_owned_record_producer_abi.rs`
- Test: `./examples/p3-runtime/test_rust_recursive_producer.sh`

**Interfaces:**

- Consumes: Task 2's recursive ListEntry Component and the existing test-only allocator trace.
- Produces: a first-fresh-allocation OOB case using a non-empty `values` list, with trap-time allocator/resource observations and post-Store host `Drop` observation.

- [x] Add a test-only boundary that returns `memory.size * 65536 + 4` on the first `cabi_realloc` request during host-result canonical lowering. Use a non-empty `values` list such as `[42]` so the result lowering must allocate the list span.
- [x] Add a typed runner case that records the trap, allocator requests/releases, source-return count, sink calls, ResourceTable state, and guest destructor count before dropping the Store, then checks the host `Ticket` drop count after Store destruction.
- [x] Run the focused gate and require one allocator request, zero releases, zero source-return and sink calls, zero guest WIT destructor calls, a non-empty ResourceTable at the trap, and one host Rust `Drop` after Store destruction.
- [x] Confirm the existing third-request malformed-OOB and allocator-owned rollback cases retain their current observations.

### Task 4: Record status and verify the full branch

**Files:**

- Modify: `docs/roadmap_status.md`
- Modify: `docs/superpowers/specs/2026-12-05-recursive-producer-list-entry-design.md`
- Modify: `docs/superpowers/plans/2026-12-05-recursive-producer-list-entry.md`
- Verify: focused recursive producer gate, full repository gate, Rust formatting, shell syntax, Python syntax, and `git diff --check`

**Interfaces:**

- Consumes: analyzer admission, generated Component validation, ten lifecycle cases, and the host OOB result.
- Produces: current roadmap evidence for the exact descriptor and verified cleanup boundary.

- [x] Record the new descriptor's WIT hash, measured layout, lifecycle cases, OOB result, and remaining generic/borrowed/async boundaries.
- [x] Run `./examples/p3-runtime/test_rust_recursive_producer.sh` and `./src/build/test/run_tests.sh`.
- [x] Run `rustfmt --edition 2024 --check examples/p3-runtime/rust-host-runner/src/bin/g6_2_list_owned_record_producer_abi.rs`, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, `python3 -c 'import ast, pathlib; ast.parse(pathlib.Path("examples/p3-runtime/inject_recursive_producer_test_allocator.py").read_text())'`, and `git diff --check`.
- [x] Review the complete diff, commit the verified work, and push it to `origin/main`.

## Completion Contract

The recursive producer analyzer admits only the pinned ListEntry descriptor and rejects hash, layout, ownership, borrowed-resource, and source/body drift. The generated Component validates and passes the ten lifecycle modes. The first-allocation host OOB case traps before guest source-return or sink execution, records no span release or guest WIT destructor at the trap, leaves the ResourceTable populated, and observes one host Rust `Drop` after Store destruction. The existing recursive producer cases and full repository gate pass before push.
