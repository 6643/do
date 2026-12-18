# Recursive Producer `option<text>` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Admit one hash-pinned recursive producer whose source returns `option<string>` and forwards the option to a capacity-one stream while validating and releasing the active text span.

**Architecture:** Extend the descriptor-driven route with a fixed `option<text>` descriptor. Reuse the existing text value-plan asset and span emitter, and make the measured option visitor dispatch the active `some` child for validation and cleanup. Extend the Rust/Wasmtime gate with text values and test-only malformed tag/span cases.

**Tech Stack:** Zig compiler, WIT, wasm-tools 1.263.0, Rust 1.100.0, Wasmtime Rust crate 50.0.0.

**Spec:** `docs/superpowers/specs/2026-12-06-recursive-producer-option-text-design.md`

## Global Constraints

- Admit only `do:recursive-producer-option-text@0.1.0` with WIT SHA-256 `82e41074741efde86f1ac9b185e53e5ecd0c5a1729921efa34ca6f1a0faac728`.
- Keep compiler and runtime WIT snapshots byte-identical.
- The Do source and sink use exact root type `text | nil`, mapped to WIT `option<string>`.
- Pin root layout tag offset `0`, payload offset `4`, byte size `12`, alignment `4`.
- Pin the some payload as text at offset `4`, pointer offset `0`, length offset `4`, byte size `8`, alignment `4`, allocation and free `cabi_realloc`.
- Root canonical words are `[i32, i32, i32]`. Source Core ABI is two `i32` parameters and no Core results.
- Resource actions and resource leaves are empty. Dynamic text allocation is released exactly once.
- Invalid tags and malformed spans are injected only in test-generated Core WAT.

## Review Focus

- Root `text | nil` order and mapping. Reject reversed or unrelated unions before WAT.
- Tag and payload measurements. Mutate root size, tag/payload offsets, case order/tags, payload facts, text pointer/length offsets, and allocation/free actions and require rejection.
- `none` with stale bytes in the text payload slot. A test-generated Component writes an out-of-bounds pointer and nonzero length under tag `0`. It must reach the sink as `None` without a trap or text release.
- Empty text. It must pass through as `Some("")` with zero-byte span handling and no invalid pointer trap.
- Malformed physical text span. A test-generated span beyond memory must fail before the sink. Cleanup clears the invalid slot and skips `cabi_realloc`, so assert one allocation and zero releases for this failing invocation. The allocation remains in guest linear memory until instance teardown.

---

### Task 1: Register and admit the measured option text descriptor

**Files:**

- Create: `src/build/recursive_producer_option_text.wit`
- Create: `examples/p3-runtime/wit/recursive-producer-option-text.wit`
- Create: `src/build/test/check/802_recursive_producer_option_text.do`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes the existing recursive payload parser and text value-plan builder.
- Produces admission for the exact descriptor, source shape, stream shape, measured variant/text tree, and zero resource actions.

- [x] Step 1: Add the two WIT snapshots, Do fixture, registry entry, and these tests in `codegen_component_recursive_producer.zig`: `recursive producer option-text registry pins its WIT and measured layout`, `recursive producer option-text analysis admits only the measured source shape`, and `recursive producer option-text rejects WIT, source and measurement drift`. Assert the pinned hash, source and stream names, root `option<text>`, root canonical words `[i32,i32,i32]`, one text asset, zero resource leaves/actions, root variant facts, child text offsets/layout, and `cabi_realloc` allocation/free. Drift cases cover root type order, WIT hash, source ABI, root size/tag/payload offsets, case order/tags/payload facts, text pointer/length offsets, and allocation/free actions.
- [x] Step 2: Run `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-text'`. Expect the analysis test to fail with `UnsupportedP3RecursiveProducer` because the descriptor has no option-text admission.
- [x] Step 3: Add the pinned descriptor fixture and exact `option<text>` matcher. Preserve source expression rejection and require the one text asset to use `cabi_realloc` for allocation and free.
- [x] Step 4: Rerun the same focused Zig command. Expect all registry, acceptance, and drift rejection tests to pass.
- [x] Step 5: Commit `feat: admit recursive option text producer`.

---

### Task 2: Emit option tag dispatch into the active text visitor

**Files:**

- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes the Task 1 value plan and measured tree.
- Produces WAT that checks a byte tag, calls the text child for tag `1`, skips the child for tag `0`, and invokes the child cleanup path for transfer and drop.

- [x] Step 1: Add `recursive producer option-text WAT validates only the active text payload before writing`. Assert the byte tag load, tag-1 dispatch to the child text visitor at `base + 4`, child span validation and `cabi_realloc` cleanup, no child access in tag-0, and invalid-tag `unreachable` before `$stream-write`. Run `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-text WAT'`. Expect failure because the payload emitter only admits option-u32 layout.
- [x] Step 2: Extend the exact option matcher to accept the measured text payload and pass the active child list into `emit_option`. Emit child validation for `op=0` and child cleanup for `op=1/2` only after a tag-1 check. Keep tag-0 free of child access.
- [x] Step 3: Run both `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-text WAT'` and `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32 WAT'`. Both must pass.
- [x] Step 4: Commit `feat: lower recursive option text payloads`.

---

### Task 3: Add the option-text Component runtime gate

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`

**Interfaces:**

- Consumes generated option-text Core WAT and WIT.
- Produces Wasmtime coverage for none, empty text, nonempty text, stale-slot reuse, ten lifecycle modes, invalid tag, and malformed span cleanup.

- [x] Step 1: Add the option-text artifact build and a failing Rust runner route. Add `Option<String>` source/sink wiring and make the ready case call the producer three times in one Store, expecting `[Some("hello"), Some(""), None]` and reuse of the source result frame. Keep the existing option-u32 route unchanged.
- [x] Step 2: Run the runtime gate and observe the missing option-text route or generated WAT rejection.
- [x] Step 3: Add lifecycle assertions for source/sink counts, stream/future counts, text allocation/release counts, and empty `ResourceTable`. Cover `ready`, `pending`, `sink-error-before`, `sink-error-after`, `cancel-before-transfer`, `cancel-after-transfer`, `early-drop-before-transfer`, `early-drop-after-transfer`, `repeat`, and `invalid`. The ready sequence covers nonempty text, empty text, and none in that order.
- [x] Step 4: Derive invalid-tag, malformed-span, and `none`-with-stale-span Core WAT variants from the generated option-text artifact. Require the invalid tag to trap before the sink. For the malformed physical span, require validation failure before the sink, `allocations=1`, `releases=0`, and an empty `ResourceTable`; the invalid allocation stays in guest memory until instance teardown because cleanup skips `cabi_realloc` for an untrusted extent. For tag `0` with an out-of-bounds pointer and nonzero length in the inactive slot, require successful delivery of `[None]` with `allocations=0` and `releases=0`.
- [x] Step 5: Run the full Rust/Wasmtime gate and record its case count.
- [x] Step 6: Commit `test: cover recursive option text lifecycle`.

---

### Task 4: Record evidence and run repository verification

**Files:**

- Modify: `docs/roadmap_status.md`
- Verify all files from Tasks 1-3.

- [x] Step 1: Add the option-text descriptor, layout, cleanup evidence, tool versions, runtime cases, and remaining scope boundaries to the roadmap.
- [x] Step 2: Run `zig fmt --check` on changed Zig files, `cargo fmt --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml -- --check`, `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`, WIT snapshot `cmp` and SHA-256 checks, the existing Python AST validation, and `git diff --check`.
- [x] Step 3: Run `zig build --prefix .. -Doptimize=ReleaseSmall`.
- [x] Step 4: Run `./src/build/test/run_tests.sh` and the focused Rust/Wasmtime gate.
- [x] Step 5: Review the complete diff, commit the roadmap, design, plan, and verification evidence, integrate the reviewed branch into `main`, and push all authorized commits to `origin/main`.

## Completion Contract

The descriptor is admitted only when every measured and type drift test passes. The generated WAT validates the active text span and performs cleanup through the existing child visitor. The runtime gate proves none, empty, nonempty, errors, cancellation, early drop, repeat, invalid tag and malformed span behavior. Full repository verification is green and the final commits are pushed.
