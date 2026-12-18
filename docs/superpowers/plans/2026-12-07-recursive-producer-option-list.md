# Recursive Producer `option<list<u32>>` Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 新增一个 hash-pinned recursive producer descriptor. Source 返回 `option<list<u32>>`, producer 原样转发到 capacity-one stream sink, 并验证和释放 active list span.

**Architecture:** 在 exact-descriptor admission 中增加 measured option/list tree. 复用 `some` 分支已有的 list span visitor, 保持 inactive `none` 路径, 并用 Wasmtime 覆盖 list cleanup 与终态生命周期.

**Tech Stack:** Zig 0.17.1, WIT, wasm-tools 1.263.0, Rust 1.100.0, Cargo 1.100.0, Wasmtime Rust crate 50.0.0.

**Spec:** `docs/superpowers/specs/2026-12-07-recursive-producer-option-list-design.md`

## Global Constraints

- 只准入 `do:recursive-producer-option-list@0.1.0`, WIT SHA-256 固定为 `657c9f5866047abd3bec77ff60237064c3b97877d6f157a7a16cede9fa7cea1a`.
- Compiler 与 runtime WIT snapshots 必须字节一致.
- Do source 精确为 `[u32] | nil`, WIT source result 为 `option<list<u32>>`, sink item 也为 `option<list<u32>>`.
- Root canonical words 预期为 `[i32, i32, i32]`, source Core params 预期为 `[i32, i32]`, source Core results 预期为空, stream capacity 固定为 `1`.
- ABI facts 在 recursive manifest layout validator 与 pinned Component/Wasmtime gate 都确认前只作为预期值. 若任一验证得出不同结果, 暂停并更新设计后再接受 measurement. 预期 root tag/payload offset 为 `0/4`, size/alignment 为 `12/4`. 预期 list pointer/length offset 为 `0/4`, stride/alignment 为 `4/4`, capacity 为 `3`, accepted lengths 为 `[0, 1, 2, 3]`.
- List span allocation 与 free 都使用 `cabi_realloc`. Resource actions 和 resource leaves 均为空.
- 每个 producer invocation 只允许一次 registered source call, 并将其 option 返回值原样转发.
- Source-expression admission 和 variant 支持保持在本 descriptor 边界内. 不准入任意 variant、其它 list element type、borrowed/resource payload 或通用 producer expression.
- Invalid tag、inactive-slot 和 physical-span 情况只在 test-generated Core WAT 中注入.

## Review Focus

- `none` 的 inactive pointer 越界且 length 非零时必须跳过 child visitor, 并由 sink 收到 `None`. 在 test-generated Core WAT lifecycle case 中固定此行为.
- `some([])` 不得读取 element 或调用 `cabi_realloc`. 在同一 Store 的 ready sequence 和 allocation counters 中固定此行为.
- Length `4` 的 backing span 若物理有效, 必须在 sink 前因 registered capacity 被拒绝, 并释放 source-owned span 一次. 在 over-capacity Wasmtime case 中固定此行为.
- Active span 若物理越界, 必须在 sink 前失败并在 cleanup 中跳过 `cabi_realloc`. 在 malformed-span Component case 中固定此行为.
- Invalid tag 必须在 sink 前 trap. WIT、source signature、case order 和 measured child-layout drift 必须在 WAT emission 前拒绝. 在 analyzer 与 emitter tests 中固定此行为.

---

### Task 1: 注册并准入 measured option-list descriptor

**Files:**

- Create: `src/build/recursive_producer_option_list.wit`
- Create: `examples/p3-runtime/wit/recursive-producer-option-list.wit`
- Create: `src/build/test/check/803_recursive_producer_option_list.do`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: 现有 recursive payload parser、measured-tree builder、`ValuePlan` 和 hash-pinned option/list descriptor patterns.
- Produces: `make-values(seed: u32) -> option<list<u32>>` registry admission, sink `consume-via-stream`, 以及无 resource 的精确 payload contract.

- [x] **Step 1: 添加 WIT snapshots、Do fixture、registry measurement 和 analyzer tests.** 新增测试 `recursive producer option-list registry pins its WIT and measured layout`, `recursive producer option-list analysis admits only the measured source shape`, `recursive producer option-list rejects WIT, source and measurement drift`. 断言 package/world/member 名称、WIT hash、source/sink types、source Core params/results、stream capacity、root canonical words、variant cases、list offsets/stride/capacity/accepted lengths、`cabi_realloc` actions 和空 resource actions. Drift tests 覆盖 WIT hash、source type/order、source call count、variant tag/payload facts、list pointer/length offsets、stride/alignment、capacity 和 accepted lengths.

- [x] **Step 2: 在 analyzer admission 前验证 proposed measurement.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list registry pins'`

Expected: Recursive manifest layout validator 接受与 option/list source type 结构一致的 proposed measurement, 测试固定预期 root 与 child values. 这不代表 runtime offsets 已确认. 若 validator 拒绝, 先调查并修订设计值. Task 3 的 pinned Component/Wasmtime gate 独立验证 runtime ABI.

- [x] **Step 3: 运行 focused analyzer suite 并确认 RED.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list'`

Expected: Registry measurement assertions 通过, analyzer 因尚无 exact option-list matcher 返回 `UnsupportedP3RecursiveProducer`.

- [x] **Step 4: 实现 exact descriptor admission.** 在 `codegen_component_recursive_producer.zig` 添加精确 option-list matcher. 要求 measured root option、list child、`u32` element、capacity `3`、accepted lengths `[0, 1, 2, 3]`、`cabi_realloc` allocation/free 和空 resource actions.

- [x] **Step 5: 重跑 focused analyzer suite 并确认 drift 仍被拒绝.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list'`

Expected: Registry、admission 和 drift-rejection tests 全部通过.

- [x] **Step 6: 提交 descriptor 与 analyzer tests.**

Commit: `test: add recursive option-list descriptor`

### Task 2: Emit active option-list validation 和 cleanup

**Files:**

- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_recursive_producer.zig`
- Test: `src/build/codegen_component_recursive_producer.zig`

**Interfaces:**

- Consumes: Task 1 的 `ValuePlan`, measured option/list tree 和 registered descriptor facts.
- Produces: 检查 variant tag 的 payload WAT. 仅在 `some` 访问 list child, 并复用 measured list-span validation 与 cleanup.

- [x] **Step 1: 添加失败测试 `recursive producer option-list WAT validates only the active list payload`.** 断言使用 unsigned-byte tag load, tag `1` 在 root payload offset `4` dispatch 到 list child, measured capacity 与 physical-span guards 在 element read 前执行, cleanup 使用 `cabi_realloc`, tag `0` 不访问 list slot, invalid-tag `unreachable` 位于 `$stream-write` 前.

- [x] **Step 2: 运行 focused WAT test 并确认当前 variant allowlist 拒绝 list child.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list WAT'`

Expected: 新测试因 payload emitter 目前只接受 option-u32 与 option-text layout 而以 `UnsupportedPayloadLayout` 失败.

- [x] **Step 3: 添加 exact option-list measurement matcher, 并将 active child 交给现有 list visitor.** 要求使用 Task 1 固定的 measured root/list/element facts. Tag `0` 路径不读 pointer、length 或 element, 不调用 allocator. 其它 variant payload 仍拒绝.

- [x] **Step 4: 运行 option-list 与现有 option WAT tests.**

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list WAT'`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-text WAT'`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-u32 WAT'`

Expected: 三个 suite 全部通过, 保持各自既有的 tag、child-span、cleanup 和 fail-closed assertions.

- [x] **Step 5: 提交 option-list payload emitter 和 focused tests.**

Commit: `feat: lower recursive option-list payload`

### Task 3: 增加 option-list Component runtime gate

**Files:**

- Modify: `examples/p3-runtime/test_rust_recursive_producer.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/recursive_producer_abi.rs`

**Interfaces:**

- Consumes: 生成的 option-list Component 和其精确 WIT world.
- Produces: `OptionListCase`, `install_option_list_source(linker: &mut Linker<State>, stats: Arc<Mutex<Stats>>, case: OptionListCase) -> wasmtime::Result<()>`, `install_option_list_sink(linker: &mut Linker<State>, stats: Arc<Mutex<Stats>>, case: OptionListCase, host_gate_receivers: HostGateReceivers) -> wasmtime::Result<()>`, 以及 `run_option_list(component_path: &Path, case: OptionListCase) -> Result<()>`. Host source/sink 使用 `Option<Vec<u32>>`, 并报告 allocation/release counts、lifecycle counters 和 `ResourceTable` state.

- [x] **Step 1: 添加 option-list artifact generation 和 Rust host case skeleton.** 构建 fixture `803_recursive_producer_option_list.do`, 比较 compiler/runtime WIT snapshots, 验证生成的 Core Wasm 与 Component artifacts, 并在现有 option-text route 旁添加 `OptionListCase`, `install_option_list_source`, `install_option_list_sink` 和 `run_option_list`.

- [x] **Step 2: 为同一 Store 的 ready sequence 添加失败断言.** Source 依次返回 `Some([])`, `Some([10])`, `Some([10, 20, 30])`, `None`. 断言 sink 收到相同顺序和值, source calls 与 producer invocations 相等, `allocations=2`, `releases=2`, `ResourceTable` 为空.

- [x] **Step 3: 运行 focused recursive producer gate 并确认新 host route RED.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: 新 option-list invocation 前的既有 descriptor cases 通过, 随后新 case 在缺少或未完成的 route assertion 处失败.

- [x] **Step 4: 完成 ready、pending、sink-error-before/after、cancel-before/after-transfer、early-drop-before/after-transfer、repeat 和 invalid lifecycle assertions.** 每种模式都检查 source/sink counts、stream/future terminal counts、allocations/releases、返回结果和空 `ResourceTable`.

- [x] **Step 5: 添加并运行 test-generated invalid-tag、active out-of-bounds、over-capacity 和 inactive-none-stale-span Components.** Invalid tag 在 sink 前 trap, source call 一次, sink call 零次且 `ResourceTable` 为空. Physical OOB 在 sink 前返回 registered invalid-mode error, `allocations=1`, `releases=0`, `ResourceTable` 为空. Length `4` 且 backing span 物理有效时在 sink 前失败, `allocations=1`, `releases=1`, `ResourceTable` 为空. Tag `0` 且 inactive slot 为 OOB pointer 时 sink 收到 `[None]`, 无 trap, `allocations=0`, `releases=0`, `ResourceTable` 为空.

- [x] **Step 6: 运行完整 focused Wasmtime gate 并提交 host lifecycle coverage.**

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Expected: 所有既有 producer descriptors 以及 option-list lifecycle 和 malformed-payload cases 通过.

Commit: `test: cover recursive option-list lifecycle`

### Task 4: 记录证据并验证完整改动

**Files:**

- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Verify: Tasks 1-3 的文件和两份 WIT snapshots

**Interfaces:**

- Consumes: 已验证的 descriptor, emitted WAT 和 Wasmtime evidence.
- Produces: 精确记录 verified behavior、fail-closed boundaries、tool versions 和仍待选择的下一个 shape.

- [x] **Step 1: 只记录已观测的 ABI measurement 和 lifecycle results.** 在 `docs/roadmap_status.md` 记录 WIT hash、measured layout、source/sink shape、list capacity、cleanup behavior、runtime cases 和实测 tool versions. 更新 `docs/start_here.md`, 标记该 bounded descriptor 已完成, 并保留继续扩展前先选择 exact shape 的要求.

- [x] **Step 2: 运行 focused formatting 与 snapshot checks.**

Run: `zig fmt --check src/build/codegen_component_recursive_producer.zig src/build/codegen_component_producer_payload_wat.zig`

Run: `cargo fmt --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml -- --check`

Run: `bash -n examples/p3-runtime/test_rust_recursive_producer.sh`

Run: `cmp src/build/recursive_producer_option_list.wit examples/p3-runtime/wit/recursive-producer-option-list.wit`

Run: `sha256sum src/build/recursive_producer_option_list.wit`

Expected: Formatting 与 shell checks 通过, snapshots 一致, hash 为 `657c9f5866047abd3bec77ff60237064c3b97877d6f157a7a16cede9fa7cea1a`.

- [x] **Step 3: 运行 ReleaseSmall、focused 和完整仓库验证.**

Run: `cd src && zig build --prefix .. -Doptimize=ReleaseSmall`

Run: `zig test src/build/codegen_component_recursive_producer.zig --test-filter 'recursive producer option-list'`

Run: `./examples/p3-runtime/test_rust_recursive_producer.sh`

Run: `./src/build/test/run_tests.sh`

Expected: ReleaseSmall build、focused analyzer tests、全部 recursive producer Wasmtime cases 和完整仓库 harness 通过.

- [x] **Step 4: 按设计审查完整 diff 并运行 `git diff --check`.** 确认 default GC route 与既有 descriptors 有覆盖, 没有新增 public ownership syntax, 所有 malformed payload cases 都由 test-generated Core WAT 注入.

- [x] **Step 5: 提交 status record, 并按此前授权将已验证 commits 推送到 `origin/main`.**

Commit: `docs: record recursive option-list producer evidence`

Push: `git push origin main`

## Completion Contract

只有 pinned WIT probe 确认 package/type/source Core signature, 所有 drift tests 通过, 且 Task 3 的 pinned Component/Wasmtime gate 确认 proposed measured tree 后才准入 descriptor. Generated WAT 只访问并释放 active list payload. Wasmtime 验证原值、容量失败、物理 span 失败、inactive slot 处理、终态生命周期和空 `ResourceTable`. ReleaseSmall、focused runtime gate、完整仓库 harness、formatting、WIT snapshot/hash checks 与 `git diff --check` 全部通过. 最终状态记录精确的 private descriptor 边界, 并明确后续 shape 仍需单独选择.
