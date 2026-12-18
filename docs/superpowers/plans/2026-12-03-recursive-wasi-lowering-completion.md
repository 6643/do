# Recursive WASI Lowering Completion Plan

> **For agentic workers:** Execute this plan inline in the existing checkout. Each task uses a test-first cycle and preserves inherited worktree changes.

**Goal:** Close the remaining recursive WASI lowering gaps by consuming the approved measured-tree contract across generic producers and async/resource payloads.

**Architecture:** Keep the canonical registry hash and recursive measured layout as admission inputs. Derive producer payload types, linear assets, and ownership paths from those inputs, then pass them to the existing recursive payload emitter and lifecycle adapters. Keep the source expression to one registered call whose result flows unchanged to the registered stream sink.

**Tech Stack:** Zig compiler, canonical ABI registry, WebAssembly Component WIT/WAT, Rust and Wasmtime integration harness.

**Spec:** `docs/superpowers/specs/2026-11-30-recursive-wasi-lowering-completion-design.md`

## Global Constraints

- Reject unsupported, malformed, or unmeasured layouts before WAT or Component construction.
- Preserve the configured `cabi_realloc` symbol and reverse-order, exactly-once cleanup.
- Keep GC as the production route and make ownership transfer of external resources explicit.
- Admit only registered, hash-pinned source/sink bindings and the unchanged single-source-call producer expression.
- Preserve existing cancellation, terminal cleanup, and resource-table behavior.
- Do not add public ownership syntax, arbitrary source expressions, cyclic type graphs, or a new compiler default route.

## Review Focus

- A malformed nested node or missing cleanup action must fail before any WAT is emitted.
- A nested indirect pointer must be validated before access and freed with measured size and alignment.
- An empty child list/map with a null pointer must bypass dereference and release safely.
- Two same-shaped sibling payload paths must receive distinct locals, types, and cleanup identities.
- Resource ownership in nested containers must transfer or drop exactly once on success, error, cancellation, and early drop.

---

### Task 57: Represent Generic Recursive Producer Payload Metadata

**Files:**

- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/p3_async_registry.json`
- Modify: `src/build/p3_async_manifest.zig` (manifest parsing and its unit tests)
- Test: the manifest unit tests in `src/build/p3_async_manifest.zig`

**Interfaces:**

- Consumes: `wit_abi_types.AbiType`, `marshal_types.MeasuredNode`, and canonical descriptor hashes.
- Produces: an owned recursive payload type/layout tree that can be converted to an `AbiType` and `MeasuredNode` without descriptor-specific emitter code.

- [x] Add RED test `recursive producer metadata parses nested aggregate type and layout trees` for a nested tuple/list descriptor. Assert each parsed child offset, stride, storage action, and resource path.
- [x] Run `zig test src/build/p3_async_manifest.zig --test-filter "recursive producer metadata parses nested aggregate"` and confirm the new metadata is rejected or unavailable before implementation.
- [x] Add RED test `recursive producer metadata rejects malformed child layout` with an out-of-bounds child and a missing allocation/free action. Require descriptor validation failure.
- [x] Run `zig test src/build/p3_async_manifest.zig --test-filter "recursive producer metadata rejects malformed child layout"` and confirm the expected validation error.
- [x] Implement generic recursive payload metadata parsing and validation. Preserve registry hash pinning and ensure type and layout child counts/kinds agree.
- [x] Run `zig test src/build/p3_async_manifest.zig` and `zig fmt --check src/build/p3_async_manifest.zig`.

### Task 58: Analyze Registered Producer Calls From Their Measured Descriptors

**Files:**

- Modify: `src/build/codegen_component_recursive_producer.zig`
- Modify: `src/build/codegen_component_producer_expression.zig` only if required by the existing expression contract
- Modify: `src/build/codegen_component_recursive_producer_wat.zig`
- Test: recursive producer analysis tests and source fixtures

**Interfaces:**

- Consumes: Task 57's recursive descriptor payload metadata and `producer_contract.MeasuredPayload` validation.
- Produces: producer plans for any registered supported scalar/record/tuple/list/map payload, including explicitly measured owned-resource leaves.

- [x] Add RED test `recursive producer admits distinct measured scalar and aggregate descriptors` for scalar, tuple/list, and nested map/tuple/list resource payloads. Each Do source calls one registered function and forwards the value unchanged.
- [x] Run `zig test src/build/codegen_component_recursive_producer.zig --test-filter "recursive producer admits distinct measured"` and confirm alternate registered descriptors reject before generic admission exists.
- [x] Add RED test `recursive producer rejects source descriptor and ownership drift` covering hash drift, source/stream mismatch, unknown calls, transformations, branches, and missing ownership paths. Require rejection before WAT.
- [x] Run `zig test src/build/codegen_component_recursive_producer.zig --test-filter "recursive producer rejects source descriptor and ownership drift"` and confirm the expected rejection.
- [x] Replace the exact descriptor, host name, record name, source type, and measurement construction with descriptor-driven type/layout conversion.
- [x] Build `ValuePlan` and `ProducerContract` from that tree, then route all admitted cases through the recursive payload emitter.
- [x] Run `zig test src/build/codegen_component_recursive_producer.zig`, `zig test src/build/codegen_component_producer_payload_wat_test.zig`, and the producer Wasmtime gate. Parse and validate each generated Core Wasm and Component.

### Task 59: Support Measured Indirect Producer Payload Slots

**Files:**

- Modify: `src/build/codegen_component_producer_payload_wat.zig`
- Modify: `src/build/codegen_component_producer_payload_wat_test.zig`
- Test: generated producer Component validation and Wasmtime host execution

**Interfaces:**

- Consumes: Task 58's generic `ValuePlan` and indirect `LinearAsset` entries.
- Produces: producer lower/cleanup WAT that reads and releases indirect slots using measured pointer words, result-area offsets, size, and alignment.

- [x] Add RED test `producer payload WAT lowers measured indirect aggregate slots` for indirect scalar record fields, a padded map pair, and two sibling indirect assets.
- [x] Run `zig test src/build/codegen_component_producer_payload_wat_test.zig --test-filter "measured indirect aggregate slots"` and confirm current indirect rejection.
- [x] Add RED test `producer payload WAT rejects malformed indirect metadata` for pointer-word, bounds, and allocation/free drift. Require failure before WAT emission.
- [x] Run the focused test and confirm rejection occurs at validation.
- [x] Implement recursive indirect-slot traversal and exact reverse cleanup while preserving parent-span guards.
- [x] Run `zig test src/build/codegen_component_producer_payload_wat_test.zig`; parse/validate generated modules and run a Wasmtime producer case with non-default offsets and padded stride.

### Task 60: Generalize Async Resource Payload Adapters Around The Measured Tree

**Files:**

- Modify: `src/build/codegen_component_resource_async.zig`
- Modify: `src/build/codegen_component_resource_plan.zig`
- Modify: `src/build/codegen_component_async_plan.zig` only where its payload contract is incomplete
- Modify: the relevant async/resource registry descriptor and tests
- Test: Wasmtime resource success, error, cancellation, and early-drop cases

**Interfaces:**

- Consumes: Task 57's recursive measured metadata and existing `ValuePlan`/resource ownership plans.
- Produces: async/resource payload adaptation that traverses measured aggregate paths and derives resource transfers and cleanup from explicit ownership facts.

- [x] Add RED test `nested async resource result traverses a second measured aggregate tree` with distinct layout and multiple owned-resource paths. Assert type, offsets, and ownership paths are obtained from the descriptor's recursive tree.
- [x] Run `zig test src/build/codegen_component_resource_async.zig --test-filter "second measured aggregate tree"` and confirm the current adapter rejects it before the shared measured-tree traversal is added.
- [x] Add RED test `nested async resource result rejects ownership and layout drift` for resource path, result tag, pointer offsets, and cleanup action. Require rejection before Component construction.
- [x] Run the focused test and confirm rejection occurs before Component construction.
- [x] Replace shape-specific payload word and offset assumptions with the same measured-tree traversal for both resource payload descriptors. Do not add a branch keyed on the second shape.
- [x] Run `zig test src/build/codegen_component_resource_async.zig` plus the resource Wasmtime gate for ready, pending, error, cancel, early drop, and repeat. Assert exactly-once drops and an empty `ResourceTable`.

### Task 61: Verify Composed Finite Aggregate Trees And Failure Cleanup

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig` only for a reproduced rejection
- Test: generated lower/lift modules and producer Wasmtime cases

**Interfaces:**

- Consumes: Tasks 51-53's recursive sync traversal, indirect layouts, and runtime cleanup semantics.
- Produces: composed-tree regression evidence beyond the single-edge transition matrix.

- [x] Add test `canonical marshal WAT lowers and lifts composed finite aggregate trees` with deterministic repeated siblings and mixed list/map/record/tuple nesting at depths 1, 3, 5, and 8 in both directions.
- [x] Run `zig test src/build/codegen_component_marshal_wat.zig --test-filter "composed finite aggregate trees"` and record any tree rejected only due to composition or depth.
- [x] Require generated WAT to use measured fields/strides, validate parents before child reads, and free nested spans before parents.
- [x] Add test `recursive producer releases partial payload allocations before terminal failure` where the Nth test allocation returns a non-trapping out-of-bounds span. Capture reverse cleanup before the test trap and require the production WAT to retain `unreachable`.
- [x] Fix only failures reproduced by these regressions, using a RED/GREEN cycle for each.
- [x] Run the focused marshal/producer Zig suites, parse/validate generated modules, and `./src/build/test/run_tests.sh`.

### Task 62: Revalidate G5c And Publish The Accurate Completion Boundary

**Files:**

- Modify: this plan and `docs/roadmap_status.md`
- Verify: residual, inventory, dependency-firewall, equivalence, default-route, and full integration gates

- [x] Run the full G5c residual gate after implementation and confirm zero normal-route ARC matches and zero forbidden production dependencies.
- [x] Run `./src/build/test/run_tests.sh`, all recursive producer Wasmtime cases, and scoped formatting/diff checks.
- [x] Record capabilities verified, explicitly fail-closed shapes, and remaining out-of-scope language features.

### Task 62 已验证的完成边界

- **同步 lower/lift** 覆盖确定性的混合 list/map/record/tuple 聚合树, 深度为 1、3、5、8, 两个方向各生成一个模块. 回归检查 measured offsets/strides、父 span guard、子 span 先于父 span 释放. 八个 Core Wasm 模块均通过 `wasm-tools parse` 和 `wasm-tools validate`.
- **Producer** 三个 hash-pinned 注册项均经过 analyzer、Core Wasm 生成和 Component 验证, 分别为 `do:recursive-producer@0.1.0`、`do:recursive-producer-scalar@0.1.0` 和 `do:recursive-producer-tuple-list@0.1.0`. 输入表达式仍为一个已注册 source call, 返回值原样转发到注册 sink. 当前 Rust/Wasmtime gate 共通过 20 个场景, 包括嵌套 map/resource 的 14 个生命周期场景、scalar 的零值与高位值、tuple/list 的空与非空值、source-result payload-span failure, 以及 host-result canonical-lowering failure.
- **Async/resource** 使用递归 measured metadata 适配注册的嵌套结果和资源所有权路径. Wasmtime 覆盖 ready、pending、error、cancel、empty、early-drop 和 repeat, 并检查 exactly-once drops 与空 ResourceTable.
- **G5c** cutover gate 覆盖 89 个默认 GC fixture, 55 行 ARC inventory 的 normal-route matches 为 0, production dependency closure 为 172 modules / 0 forbidden, migration inventory 为 15 complete / 0 pending.
- **全量集成** `./src/build/test/run_tests.sh` 的日志记录 32 个 integration cases 全部通过, Build Summary 为 14/14 steps succeeded.

Malformed、cyclic、out-of-bounds 或 unmeasured layout, 缺失 cleanup action 或资源所有权路径, 未注册或 hash/signature drift 的 descriptor, 以及 producer 中的 unknown call、变换和分支保持 fail-closed. 本次聚合树测试验证了指定的确定性组合和深度, 不构成所有可能聚合拓扑的穷举证明. Standalone Core Wasm partial-allocation test 与两个 Component allocator-failure case 均已运行. Source-result payload-span failure 在 canonical lowering 完成后注入 OOB span, validator 返回 `Err(InvalidMode)`, 两个有效 span 按逆序释放, sink 未调用, ResourceTable 为空. Host-result canonical-lowering failure 在 Wasmtime 50.0.0 的观测为第三次 realloc 返回越界指针后 trap, 前两个 span 未释放, source resource 未 drop, sink 未调用, source-return marker 为零, ResourceTable 非空. Public ownership syntax、广义 borrowing、任意 producer expression 和 cyclic type graph 仍在本计划范围之外.
