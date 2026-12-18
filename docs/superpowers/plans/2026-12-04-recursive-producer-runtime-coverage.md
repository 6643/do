# Recursive Producer Runtime Coverage Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 为 scalar、tuple/list producer 描述符补 Wasmtime host 运行覆盖, 并验证嵌套 producer Component 的 allocator 失败清理。

**Architecture:** 扩展现有 Rust/Wasmtime typed runner 和集成脚本, 使用已注册的 `.do` 与 WIT fixture 构建各 Component。新增 test-only WAT rewriter 包装生成模块的 `cabi_realloc`, 在 source canonical lowering 完成后、producer payload validation 前触发第三次 fresh allocation并返回非 trapping OOB span, 再经现有 payload-span validator 进入 producer cleanup 路径。分配与释放顺序通过只读 test exports 暴露给 runner。

**Tech Stack:** Zig compiler, WIT, WebAssembly text, Python 3, Rust, Wasmtime 50, Bash。

**Spec:** `docs/superpowers/specs/2026-12-04-recursive-producer-runtime-coverage-design.md`

## Global Constraints

- 仅使用 registry 中已注册的 scalar 与 tuple/list WIT packages。
- producer source expression 保持为一个 registered source call, 并原样转发到 registered stream sink。
- allocator instrumentation 只作用于 test-generated WAT。
- 不改变 production WIT hashes、registry entries、producer source contract 或 production `cabi_realloc`。
- 保留现有 standalone Core Wasm partial-allocation test, 作为独立证据。
- 在当前 `/home/_/._/do` 的 `main` workspace 继续, 保留所有既有 modified 与 untracked 文件, 不执行 reset、clean、commit 或 push。

## Review Focus

- `u32` 零值必须作为一个实际 stream item 送达。Task 1 验证 scalar-zero 的值相等、单次 source 调用和单次 sink 调用。
- `u32` 高位值必须保持原样。Task 1 用 `u32::MAX` 验证 scalar-nonzero。
- 空 list 不能丢失 tuple 的另一字段。Task 1 验证非零 `u64` 和空 list 均原样送达。
- 非空 list 必须保留元素顺序与边界值。Task 1 验证 `(u64, [0, 7, u32::MAX])`。
- OOB allocation 必须在 source canonical lowering 后作为第三次 fresh request 发生, 且 producer payload validation 返回 `Err(InvalidMode)`。清理只释放前两个有效 span并按逆序进行。Task 2 检查返回错误、sink/resource 状态、实际 allocator counters 和 release order。

---

### Task 1: Scalar 与 tuple/list Wasmtime host 覆盖

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Use: `src/build/test/check/798_recursive_producer_scalar.do`
- Use: `src/build/test/check/799_recursive_producer_tuple_list.do`
- Use: `src/build/recursive_producer_scalar.wit`
- Use: `src/build/recursive_producer_tuple_list.wit`

**Interfaces:**

- Consumes: scalar source `make-value(seed: u32) -> u32` and sink `stream<u32>`. Tuple/list source is `make-values(seed: u32) -> tuple<u64, list<u32>>` with sink `stream<tuple<u64, list<u32>>>`.
- Produces: runner cases `scalar-zero`, `scalar-nonzero`, `tuple-list-empty`, and `tuple-list-nonempty`. Keep the existing `<component.wasm> <nested-case>` CLI behavior intact.

- [x] **Step 1: Extend the integration script with four typed host cases.** Build each existing fixture with `--p3-async-component`, compare generated WIT with its registered source file, parse the Core Wasm, embed using its exact world name, and validate the resulting Component. Run each case and assert one source call, one received item, one sink call, `Ok(())`, and an empty ResourceTable. Use scalar outputs `0` and `u32::MAX`; use tuple/list outputs `(0x0102_0304_0506_0708, [])` and `(0x0807_0605_0403_0201, [0, 7, u32::MAX])`.
- [x] **Step 2: Run the integration script to verify RED.** Run `./examples/p3-runtime/test_rust_recursive_producer.sh`. Expected: the existing 14 nested lifecycle cases pass, then the runner rejects the first new case as unknown.
- [x] **Step 3: Add typed Wasmtime source and sink handlers in `recursive_producer_abi.rs`.** Route the four new case names to the matching package-qualified imports. Read exactly one item from each stream and compare the complete scalar or tuple/list value before reporting `value-match=true`.
- [x] **Step 4: Run the integration script to verify GREEN.** Run `./examples/p3-runtime/test_rust_recursive_producer.sh`. Expected: all 14 nested cases and all 4 scalar/tuple-list cases pass, with each generated Component parsed and validated.

### Task 2: Component allocator failure and partial cleanup

**Files:**

- Create: `examples/p3-runtime/inject_recursive_producer_test_allocator.py`
- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`
- Modify: `src/build/test/test_harness.zig`

**Interfaces:**

- Consumes: the nested producer test Component and its existing `allocation-count`, `release-count`, and `frame-allocator-safe` exports.
- Produces: an `allocator-failure` runner case plus test-only exports `test-realloc-count`, `test-release-count`, and `test-release-order`. The release order packs freed allocation IDs in call order using base 16, so allocation IDs `2` then `1` produce `0x21`.

- [x] **Step 1: Add the failure-mode integration path first.** Have the script create a failure-only WIT with the three allocator counter exports, invoke the new WAT rewriter, validate the resulting Component, and run `allocator-failure` against it.
- [x] **Step 2: Run the integration script to verify RED.** Run `./examples/p3-runtime/test_rust_recursive_producer.sh`. Expected: the existing cases pass, then Python reports the missing `inject_recursive_producer_test_allocator.py`.
- [x] **Step 3: Implement the test-only WAT rewriter.** Require exactly one original `$cabi-realloc` definition/export. Rename it to an internal function and install a wrapper that counts only `old == 0 && size > 0` as fresh requests. Delegate normal requests to the original allocator. On the third fresh request, return a non-trapping out-of-bounds span. A test-only validation hook triggers this request after source canonical lowering and before producer payload validation. Record nonzero-pointer frees by matching the first two valid returned pointers, then delegate each free to the original allocator. Export the three counters and reject duplicate or missing WAT structure.
- [x] **Step 4: Run the integration script to verify the injected Component reaches the host runner.** Run `./examples/p3-runtime/test_rust_recursive_producer.sh`. Expected: all prior cases pass, the injected Component parses and validates, then the runner rejects `allocator-failure` as unknown.
- [x] **Step 5: Implement the typed `allocator-failure` diagnostic.** Invoke the test-only validation hook after source canonical lowering and before producer payload validation. Require the producer to return `Err(InvalidMode)`, then read the producer and injected allocator counters. Assert one source call, one resource creation and drop, zero sink calls, two producer allocations and releases, three fresh allocator requests, two releases in reverse order (`0x21`), and an empty ResourceTable.
- [x] **Step 6: Run the focused Component integration gate.** Run `./examples/p3-runtime/test_rust_recursive_producer.sh`. The injected Component parses and validates. The actual producer payload validator rejects the third OOB span, cleanup releases the two prior valid spans in reverse order, and all host/resource assertions pass.
- [x] **Step 7: Synchronize the repository integration harness.** Update its expected producer gate marker from 14 to 19 cases. `./src/build/test/run_tests.sh` exits 0 with all 14 build steps successful, including the recursive producer Wasmtime lifecycle gate.

## Final Verification

- Run `cargo fmt --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml -- --check`.
- Run `zig test src/build/codegen_component_recursive_producer.zig`.
- Run `zig test src/build/codegen_component_producer_payload_wat_test.zig`.
- Run `git diff --check`.
- Parse `examples/p3-runtime/inject_recursive_producer_test_allocator.py` with Python `ast.parse` and check its lines for trailing whitespace without writing bytecode files.
- Run `./src/build/test/run_tests.sh` and record its actual result. A green run requires Task 2 to prove cleanup in the approved post-source validation boundary.
