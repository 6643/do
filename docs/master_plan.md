# do 编译器主计划

状态: v1 子集发布候选已收口; G5c 15-row capability inventory 已全部闭环且最终门禁通过; 当前登记的 20 个 G6.2 producer descriptor 已接入共享 lowering，未登记 producer/resource 仍受边界限制；Task 6 GC-first backend cutover 同时是当前实现事实和 v1 源码内存契约。普通 Do 对象由 Wasm GC 按可达性回收，词法块退出不释放普通对象；函数参数默认只读借用；普通赋值、`@set`、Future 和外部 resource 分别遵循值语义、显式消费和显式 close/drop 规则。
更新时间: 2026-12-13

实时接手入口: `docs/start_here.md`。
执行证据与历史勾选不再维护在本文; 需要追溯时查 git 与 `CHANGELOG.md`。

## 0.5 2026-11-21 G6.2 producer lifecycle foundation

内部 producer contract/frame/lifecycle validation 已迁移到两个既有 private
golden route: direct `stream<resource-entry>` producer 与 resource-free
`stream<list<u32>>` producer。direct route 保持 canonical WAT/WIT byte parity;
scalar/list route 保持 pointer `64`、length `68`、stride `4`、capacity `3`，并把
list backing 作为独立 lifecycle asset。normal/pending/error/cancel/early-drop/
repeat cleanup paths 继续由统一 state IR 验证。

focused Zig tests、Do Component、canonical/generated equivalence、ABI 和
Rust/Wasmtime gates 均通过。该项只建立内部复用，不扩大 default route，不新增
GC inventory row，不开放 generic producer/resource、borrowed payload 或 public
ownership syntax。通用 G6.2 仍按 `docs/pending_blocked.md` 的边界 pending。

## 0.6 2026-11-22 D2 `descriptor.write-via-stream` bounded route

该 route 已完成 ABI snapshot、manifest/target admission、固定 source grammar
和 compiler-generated Component assembly。Rust/Wasmtime lifecycle gate 也已通过
ready、pending、method-error、sink-error、cancel-before-completion、
cancel-after-close、Store-disposal early-drop、repeat；正常完成路径对 writer、
method completion 和 descriptor 各清理一次，host 观察到 offset `1234` 与 byte
`[65]`。它锁定
`wasi:filesystem/types@0.3.0-rc-2025-09-16`、WIT hash
`8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f` 以及
`(i32, i32, i64, i32) -> i32` 的 method import。当前实现不生成
`stream.forward`，而标准 route 被 `wasm-tools 1.263.0` 拒绝。sink-error 是
host trap + Store disposal，early-drop 在 Store disposal 后不再访问 Store；该
bounded private route 已关闭，但不开放通用 filesystem async、真实 OS 文件修改、
外部写入回滚或 public ownership syntax。

## 0.7 2026-11-22 synchronous scalar list canonical marshal

同步、value-only 的 canonical marshal route 已从既有 `list<u8>` / `list<u32>`
扩展到 measured `list<bool>`、`list<u16>`、`list<i32>`、`list<i64>`、
`list<u64>`、`list<f32>` 和 `list<f64>`。实现按元素类型选择 GC typed array、线性
内存 load/store、自然宽度/对齐/stride，并在 WAT emission 前校验 measured facts；
canonical ABI 仍是 `(ptr, len)`，零长度和现有 `cabi_realloc`/free 顺序保持不变。

该项只关闭同步 scalar list 的 bounded route，不表示任意 `list<T>`、text/record/
resource 元素、nested list、async/stream payload 或任意 tuple/map lowering 已完成。
`i8/i16` 仍 fail-closed。focused marshal tests 与 `zig build test --summary all`
已通过。

## 0.0 2026-09-16 G5c final verification and G6.2 pilot closeout

单 route private pilot 的 Task 6 artifact、default-route parity、rollback 与
repository inventory gate 已完成。`598f2a0` 修复 G6.2 pilot guard/test-oracle
引用的 ARC inventory 分类；当前 pre-cutover/post-cutover scan 为
`rows=55 matches=492 unclassified=0`、`normal_route_matches=0`，生产依赖闭包为
`modules=164 forbidden=0`。项目专用 Zig cache 下全量 `zig test main.zig` 为 `1743/1743`，
`./src/build/test/run_tests.sh` 为 `14/14 steps; 56/56 tests`，ReleaseSmall
与 release smoke 通过。

最终 G5c inventory gate 为 `complete_rows=15 pending_rows=0`、退出码 `0`。
GC default gate 为 `87 fixtures`，semantic-equivalence 为 `26 rows; 0 pending`；
`check_gc_migration_evidence_test.sh` 与 ARC post-cutover gate 均通过。上述
验证使用隔离 Zig cache；全局用户 cache 缺失 `libcompiler_rt.a` 时，直接使用默认
cache 的 `zig test`/Release 命令会失败，但不影响隔离 cache 的源码验证。

pilot 的 runtime counter residual 已关闭。canonical WAT/WIT/default dispatch、
capability inventory 和公开语言能力均未改变；test-only counter world 通过
`runtime-counter-event` callback 在 `$frame-alloc/$frame-free` 观察十模式精确
alloc/free delta。`ready`、`pending`、四种 sink/cancel/early-drop mode 为 `1/1`，
`repeat` 为 `2/2`，`invalid` 为 `0/0`。A 裁定要求 `mode=255` 在 frame allocation
前直接返回，因而不创建 frame/stream/resource。旧 `runtime-counters` Core-global
tuple 在 Wasmtime async Component 边界保留为诊断，不能作为 runtime 证据。
12-route migration、generic/arbitrary producers、public ownership syntax、semantic-parity
rewrite 和 D2 general async 保持 deferred。详见
`docs/superpowers/specs/2026-09-14-g6-2-pilot-runtime-counter-gate-design.md`。

## 0.1 2026-09-09 GC-first runtime cutover (历史快照)

Task 6 已闭环。生产入口改为 `src/build/codegen_runtime_api.zig`，普通
`do build`/`do test` 路径只选择 Wasm GC；ARC emitter 不再作为隐式 fallback，
仅由 `src/build/test/gc_arc_equivalence_oracle.zig` 显式调用，用于保留语义等价
快照。当前证据为 ARC inventory post-cutover `rows=49 matches=480
unclassified=0 normal_route_matches=0`、生产依赖闭包 `modules=153 forbidden=0`、
GC default gate `87 fixtures`、semantic-equivalence `26 rows; 0 pending`。

当前工具链为 `wasm-tools 1.258.0`、Wasmtime `48.0.1`、Zig `0.16.0`、
Rust/Cargo `1.97.1`。默认及 `RUN_WASM=1 RUN_GC_CORE=1` harness 均为
`14/14 steps; 53/53 tests`，独立 `zig test main.zig` 为 `1561/1561`，
ReleaseSmall/release smoke 通过。`complete_rows=15 pending_rows=15` 仍是
能力矩阵状态，不能被解释为 cutover 失败或通过 cutover 自动关闭。

GC cutover 不开放 public `own<T>`、`borrow<T>`、`ref<T>`，也不扩大通用
async/map/producer/resource lowering；这些继续按各自 design、manifest、negative
和 Component lifecycle gate 推进。

## 0.2 2026-09-09 private async map compiler admission

`--p3-async-map-component` 只准入 pinned
`demo:map-async-probe/api@0.1.0.submit`：Do 输入是
`HashMap<u32,u32>`，严格 source matcher 要求两个固定 pair、一个 helper/root
await 拓扑和注册 descriptor，Core 形状为
`(i32 ptr, i32 len, i32 result_area) -> i32`。WAT/WIT snapshot、copy-before-call、
post-call overwrite、result-area/root return、cleanup markers 和五个 WAT 前负例
均通过 `UnsupportedP3AsyncMapComponent` 门禁；Component parse/embed/new/validate
及 Rust/Wasmtime `ready/pending/cancel/drop` 也通过。默认构建同一源仍返回
`AsyncLoweringUnavailable` 且不产生 WAT/WIT。该 private promotion 不开放通用
async map、其他 key/value、Stream 跨 poll buffer、arbitrary producer 或 public
ownership syntax。

## 0. 当前基线

当前 active toolchain adapter 由 `WASM_TOOLS_BIN` / `WASMTIME_BIN` 覆盖，默认
从 `PATH` 解析，并在调用时检查工具可执行。最近记录的 Component 工具基线为
`wasm-tools 1.258.0 (5c6d31c78 2026-08-24)` 和 Wasmtime `48.0.1`，不作为
仓库内的版本或哈希约束。更早的 `wasm-tools 1.255.0` 仍作为历史验证证据。
Zig harness 的 compiler/GC、
WASI/component、Rust lifecycle 与 structural 编排已验证；`run_tests.sh` 现为
薄入口 `cd src && zig build test --summary all`，默认及 `RUN_WASM=1` /
`RUN_GC_CORE=1` opt-in 回归均为 `14/14` steps、`56/56` tests；项目专用 Zig cache 下独立
`zig test main.zig` 为 `1743/1743`；WIT map 的
`wit_abi_types`/bounded Core WAT lower/lift probe 与精确同步
`map<u32,u32>` manifest-backed Component lower/lift gate 已通过 current
toolchain parse/validate 和 Rust/Wasmtime host execution；精确 async
`map<u32,u32>` capability 与 private `--p3-async-map-component` compiler route
也已通过固定 WIT/WAT、负例和四模式 lifecycle gate，但通用 Component/WIT map
runtime lowering 仍独立阻断。

## 0.3 2026-09-10 mixed scalar/owned producer compiler admission

G6.2 新增的 private mixed owned-record producer compiler admission 已闭环。
精确 descriptor `do:g6-2-owned-record-mixed-producer@0.1.0` 仅在
`--p3-async-component` 下接受 `MixedEntry { code: u32, ticket: own<Ticket> }`
与 capacity-one `stream<mixed-entry>`；record size/alignment 为 `8/4`，字段
offset 为 `code=0`、`ticket=4`，source 为 `(i32) -> (i32)`，ticket seed 为
`111`，WIT SHA-256 为
`5fe1c2ed6a0c348bf6f0e96596afc419bbbd379345421f02fa36f05aa472d9ed`。内部
immutable `ProducerContract` 只为 `ticket` 建立 bit `0` ownership leaf，scalar
`code` 不进入 ownership mask；完整 record 写入后才提交 transfer，转移前后
均 exactly once cleanup，handle `0` 仍可作为有效值。

正向 Do/Component gate、9 个 WAT 前负例 (`762`–`770`)、canonical ABI、生成
Rust/Wasmtime 生命周期和 canonical/generated parity 均通过；十模式覆盖
ready/pending、sink error、transfer 前后 cancel/early-drop、repeat 与 invalid，
有效路径为 `1/1` ticket cleanup（repeat `2/2`），invalid 不创建资源且所有
模式 `table-empty=true`。canonical/generated WAT 与 WIT 保持字节一致，生成
WAT 不含 `__arc_`。这是 private fixed-shape evidence，不新增 GC inventory row，
不开放 public `own<T>`/`borrow<T>`/`ref<T>`、generic/arbitrary producer、
borrowed/list/variant payload 或 general async/resource lowering。

## 0.4 2026-09-11 list-owned-record producer compiler admission

G6.2 新增的 private list-owned-record producer compiler/runtime gate 已闭环。
精确 descriptor `do:g6-2-owned-record-list-producer@0.1.0` 仅在
`--p3-async-component` 下接受
`ListEntry { values: list<u32>, ticket: own<Ticket> }` 与 capacity-one
`stream<list-entry>`；WIT SHA-256 为
`cf7d047069cd9b30066debc88ce8edc159c9d2a90a310e56e384bb42c19cd6eb`。
record size/alignment 为 `12/4`，`values.ptr/len` offset 为 `0/4`，`ticket`
offset 为 `8`，list stride/capacity 为 `4/3`，stream capacity 为 `1`，边界
不暴露 Wasm GC reference。immutable `ProducerContract` 将 list backing
allocation 作为独立 cleanup fact，ownership mask 仅覆盖 `ticket`，完整
record 写入后才提交 transfer。

Do/Component、10 个 WAT 前负例、canonical ABI、生成 Rust/Wasmtime 十模式
lifecycle、canonical/generated parity、完整 harness 与 release smoke 均通过。
完整 harness 为 `14/14 steps; 53/53 tests`，独立 `zig test main.zig` 为
`1575/1575`；valid/invalid、cancel/early-drop、repeat 均满足 exactly-once
list/resource cleanup，所有模式 `table-empty=true`，生成 WAT 不含 `__arc_`。
该项不新增 GC inventory row，不开放 public ownership syntax、generic/arbitrary
producer 或 general async/resource lowering。

已完成并可作为后续依赖的能力:

- 规范: `docs/spec.md`、`docs/spec_rules.md`、`docs/grammar.peg`、`docs/syntax/*`、`docs/memory.md`、`docs/wit/*`。
- 工具链: `do build` / `do test` / `do test --compiled` / `do check` / `do run` / `do fmt` / `do lsp`。
- Component assembly tooling is current-only: `wasm-tools 1.258.0 (5c6d31c78 2026-08-24)`, SHA-256 `282e0014d38daf233cb10fb92815813b339e2b7f8b4734f6698f0176c7d99424`; `--dummy-names legacy` is a current async naming mode, not a legacy binary route.
- `do lsp`: diagnostics + formatting + semantic tokens + hover + completion + definition (无 rename)。
- `do fmt`: stdout / check-only / write 单文件。
- `do check`: lexer/parser/sema/import diagnostics only; 诊断收集在 `src/build/diagnostics.zig`。
- 阶段 A–F、H 已完成; D 可推进项与 D2.1 已收口; D2 真实本地 file/dir/CLI stream、compiler-generated TCP/UDP socket create/bind/drop loopback smoke 与私有 `descriptor.get-type`/`descriptor.sync`/`descriptor.get-flags`/`descriptor.stat`/`descriptor.sync-data`/`descriptor.metadata-hash`/`descriptor.metadata-hash-at`/`descriptor.stat-at`/`descriptor.open-at`/`descriptor.set-size`/`descriptor.read-via-stream`/`descriptor.advise`/`descriptor.write-via-stream` async slices 已收口；D2 总项仍受通用 filesystem async/external HTTP 阻断; G1–G5、G6.4 已完成; **阶段 I (I1+I2) 已关闭**。
- 架构扁平拆分已落地: `type_name` / `sema_error` / `diagnostics` / `gen_*` 域竖切 / `sema_*` 域竖切 (见 `AGENTS.md`)。
- 2026-11-21 fresh release-candidate maintenance: `./src/build/test/run_tests.sh` 为 `14/14 steps`；HTTP payload-error all-variant gate、request-header-size canonical cancellation probe、HTTP producer write-error lowering/runtime gates、`./src/build/test/run_release_smoke.sh` 的 ReleaseSmall build 与 CLI smoke、`git diff --check` 均通过。本轮未重跑独立 `zig test main.zig`、GC default、ARC inventory、semantic-equivalence 或 migration inventory。
- 最近一次完整 GC/inventory evidence 仍记录为：隔离 cache 下 `zig test main.zig` `1743/1743`；GC default gate `87 fixtures`；ARC post-cutover（`rows=55 matches=492 unclassified=0 normal_route_matches=0`）、生产依赖闭包（`modules=164 forbidden=0`）、semantic-equivalence（26 rows; 0 pending）通过；migration inventory `complete_rows=15 pending_rows=0`，退出码 `0`。这些结果不是本轮重新执行的门禁。
- G6.2 私有 direct owned-record producer 已通过独立 canonical ABI、Do/Component、Rust/Wasmtime 与 canonical/generated Component 生命周期等价门禁：精确 `stream<resource-entry>`、4-byte `ticket: own<ticket>` record、offset `0`、capacity `1`、WIT hash `6c1406962ee4c4e3eec5b3b4a866acfd1d8eb6ee159ce5b4077df113063d1ace`；十模式 valid/invalid cleanup 均闭环。该单 route Component 等价证据不计入 ARC/GC 语义矩阵；当前登记 producer 的共享 lowering 状态见 2026-12-12 条目，公开 ownership syntax 仍未开放。
- G6.2 私有 two-owned-field record producer 已通过独立 canonical ABI、Do/Component、negative admission、generated Rust/Wasmtime 与 canonical/generated Component 生命周期等价门禁：精确 `stream<resource-pair>`、8-byte `left/right: own<ticket>` record、offset `0/4`、capacity `1`、WIT hash `89345a5213936735d7f065cd54ed42b83d159b80305a1a900ae00df2e811704d`；presence mask 只在完整写入成功后原子转移两个 handle，十模式 valid/invalid cleanup 均闭环，valid 为 `2/2` drops、repeat 为 `4/4`，invalid 不创建资源；ABI 还观测 host `callback-calls`、stream poll/finish（`finish-calls=0`）及取消模式的 `cancel-calls=1` 与 pending future drop。该独立 Component 生命周期证据不计入 ARC/GC 语义矩阵；当前登记 producer 的共享 lowering 状态见 2026-12-12 条目。arbitrary expression、borrowed/list/variant payload、general async/resource lowering 与公开 ownership syntax 仍未开放。
- G6.2 私有参数化 two-owned-field record producer 已通过独立 canonical ABI、Do/Component、十个 fail-closed negative fixtures、generated Rust/Wasmtime 与 canonical/generated Component 生命周期等价门禁：精确 descriptor `do:g6-2-owned-record-pair-parameterized-producer@0.1.0`、WIT hash `e7abd3cf7b7543325865a0b4be4b32ae50a2470ac5083169250719f89b7ce53a`、`stream<resource-pair>`、8-byte `left/right: own<ticket>` record、offset `0/4`、capacity `1`、producer inputs `(mode,left-seed,right-seed)`；presence mask 只在完整写入成功后原子转移两个 handle，十模式 valid/invalid cleanup 均闭环，valid 为 `2/2` drops、repeat 为 `4/4`，invalid 不创建资源，`table-empty=true`。该独立 Component 生命周期证据不计入 ARC/GC 语义矩阵；当前登记 producer 的共享 lowering 状态见 2026-12-12 条目。arbitrary expression、borrowed/list/variant payload、general async/resource lowering 与公开 ownership syntax 仍未开放。
- G6.2 固定三字段 `ResourceTriple` private compiler admission 已通过精确 manifest/source matcher/lowering、13 个负例 fixture (`712`–`724`)、生成 WAT/WIT、Component validate、Rust/Wasmtime lifecycle 与 canonical/generated parity gate：package `do:g6-2-owned-record-triple-producer@0.1.0`、WIT hash `73fd57dc8f34f13023b48f2b82e439b212eab52192886f0d07a37d86e63658b1`、12-byte/alignment-4 `left/middle/right: own<ticket>` record、offset `0/4/8`、capacity `1`、producer inputs `(mode,left-seed,middle-seed,right-seed)`；presence mask 仅在完整写入后转移，转移前按 `right -> middle -> left` 释放，转移后 host 各释放一次，十模式 valid/invalid cleanup 均闭环，valid 为 `3/3` drops、repeat 为 `6/6`，所有模式 `table-empty=true`，invalid 不创建资源。该私有 route 仍不计入 ARC/GC 语义矩阵，不开放 generic/arbitrary producer、borrowed/list/variant payload、general async/resource lowering、公开 ownership syntax 或 GC inventory row。
- G6.2 nested-owned-record producer private compiler admission 已通过精确 manifest/source matcher/lowering、21 个负例 fixture (`725`–`745`)、生成 WAT/WIT、Component validate、Rust/Wasmtime lifecycle 与 canonical/generated parity gate：package `do:g6-2-owned-record-nested-producer@0.1.0`、WIT hash `9662440709b01044544d4c4350f3e6f783a8f06aaa5c884a96a1e43a935a7543`、`Outer { inner: Inner }` / `Inner { ticket: own<ticket> }`、4-byte/alignment-4 outer record、语义路径 `inner.ticket` flattened 到 offset `0` 的 `i32`、capacity `1`、source `(i32) -> (i32)`、seed `111`。ownership mask 为 `guest=1 transferred=2`，完整写入前 nested cleanup exactly once，成功转移后 host exactly once；十模式 valid/invalid cleanup 均闭环，valid 为 `1/1` drops、repeat 为 `2/2` 且观察 `[111,111]`，取消/早退各有一次 cancel 与 pending-future drop，invalid 不创建资源，所有模式 `table-empty=true`。该固定 route 不计入 ARC/GC 语义矩阵或 inventory row，不开放 public ownership syntax、generic/arbitrary producer、borrowed/list/variant payload 或 general async/resource lowering。
- G6.2 general producer/resource internal contract consolidation 已通过：不可变 `ProducerContract` 及 `SourceContract`、`SinkContract`、`PayloadLayout`、`OwnershipTransferPlan`、`TerminalContract` 统一了已测量的 source/sink、payload layout、ownership path、transfer commit 和 terminal cleanup facts；九条既有 private route（direct record、fixed pair、parameterized pair、triple、nested、list-resource、dynamic-list、batched-list、scalar-list）均由 route-specific adapter 重放，既有 WAT/WIT/template/hash/marker 保持不变。consolidated gate 覆盖 9 routes、5 canonical/generated parity、9 lifecycle groups；valid/invalid cleanup、cancel、pending future 与 `table-empty=true` 保持既有计数。四条负例在 WAT 前拒绝，未开放 public `own<T>`/`borrow<T>`/`ref<T>`、arbitrary producer expression、generic producer、borrowed async payload 或 unmeasured list/variant/mixed-resource shape；该内部整理不新增 GC inventory row。
- 2026-12-12 G6.2 generic producer recursive lowering 接入全部 20 个当前登记 descriptor (12 条 legacy route, 8 条 recursive route) 的共享 `.producer_stream` analyzer/emitter. 递归 `OutputConstruction`, measured payload, ownership, typed input policy, ordered stream writes 与 cleanup 由共享路径消费. Non-producer stream-reader 保持原 target. 验证通过 producer plan 193/193, async-shape 655/655, `./src/build/test/run_tests.sh` 14/14 build steps 和 69/69 tests (6 process, 15 structural, 48 toolchain), negative admission 4 fixtures, general producer runtime 12 routes / 8 canonical parity / 12 lifecycle groups, recursive producer Rust/Wasmtime 82 cases, 以及 ReleaseSmall build. 工具版本为 Zig 0.17.1, wasm-tools 1.263.0, Rust/Cargo 1.100.0, Wasmtime CLI 51.0.1, Rust host runner Wasmtime crate 50.0.0. Producer lowering 仍限于完整登记且验证的 descriptor; 未登记形状, borrowed payload, public ownership syntax, 一般 async/resource lowering 与 GC inventory 扩展不在本次准入内.
- 2027-01-01 合并额外两种 hash-pinned recursive variant descriptor, 通过同一 producer 入口生成 Component。当前登记总数为 22 (12 条 legacy route, 10 条 recursive route)。生命周期和后续状态见 `docs/roadmap_status.md`。
- 2026-12-13 G6.2 参数化 `StreamWriter<u8>` producer 已接受恰好八条静态 helper forwarding edge。descriptor、WIT、Core ABI、`(writer, count, value)` 顺序及 producer 行为保持不变；八跳 Do/Component gate 与 Rust/Wasmtime pending/ready/sink-error/cancel-after-transfer lifecycle gate 通过，九跳 fixture 在 WAT emission 前拒绝。该 bounded route 不开放 arbitrary producer calls 或一般 async/resource lowering。
- G6.2 private HTTP body producer write-error probe 已闭环。它只接受固定 `request.new` + `client.send` + capacity-one `StreamWriter<u8>` 形状；第二次写入在 consumer close 后触发 bounded failure，取消 pending send、关闭 writer 一次并返回 private `ProducerError`。Wasmtime `Dropped` 映射为 `StreamClosed`，`Cancelled` 粗略映射为 `StreamWriteFailed`，未知非零状态 trap。failure gate 验证 `[65]`、一次 send cancellation、无 response、exactly-once Future/stream cleanup 和 `table-empty=true`；原成功 producer gate 仍验证 `[65,66]`。该 route 不计入 GC inventory 或通用 producer/resource 能力，不开放一般错误 payload 映射或 public ownership syntax。
- G6.2 pinned HTTP error payload compiler ABI closeout 已完成。`wasi:http/client.send` 的 pinned `error-code` 中全部 15 个 payload-bearing variants 均有 typed Rust/Wasmtime host ABI case，Do-generated matrix 全部覆盖 pending/ready。该测试 host 合成错误值, 不证明生产 provider 的实际错误产生行为；手写 canonical WAT 只覆盖代表性 `DNS-error`/`internal-error`。variant 级证据见 `docs/wit/wasi_http_error_payload_evidence.md`。该能力只适用于 pinned `wasi:http@0.3.0-rc-2025-09-16` `client.send`，不开放 generic WIT error lowering 或 cancellation world 的泛化。
- 精确同步 manifest-backed `map<u32,u32>` lower/lift route 已通过：两个
  hash-pinned WIT world、pair-list measured layout、`HashMap<u32,u32>`
  host-boundary admission、Do/Rust/Wasmtime fixtures、负例签名漂移和 Zig
  harness gate 均通过；lower/lift 各一次 host call 与一次 allocation/free。
  该固定 shape 不开放通用 map、async 参数 copy、Stream 跨 poll buffer 或
  其他 map key/value 组合。
- 精确 async `map<u32,u32>` capability probe 已通过：固定 WIT
  `async func(values: map<u32, u32>) -> u32`、Core `(i32 ptr, i32 len, i32 result_area) -> i32`
  观察形状、host Future 前输入复制、canonical WAT 输入覆盖，以及
  `ready/pending/cancel/drop` 的 exactly-once frame/future cleanup 和空
  `ResourceTable` 均有独立证据。该 probe 不开放通用 async map lowering、Stream
  跨 poll buffer、ownership syntax 或 GC inventory row；设计见
  `docs/superpowers/specs/2026-09-05-async-map-capability-design.md`。
- D2 `descriptor.sync` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel mirror hashes `18ce7dc9efb991cd8e5f945797aea73edeed79f0cfc51ea664cb81537e54e719` /
  `9898cd734708a2ab14760da706d69063e5cd6262a5e03d07d8eedd8074745f36`，ABI
  `(i32,i32)->i32`、fixtures `462`–`465` 与 ready/pending/error/cancel cleanup
  矩阵；完整证据见 `docs/host_abi_blockers.md`。
- D2 `descriptor.stat` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel mirror hashes `4f5ee39cad9280cdcd308550978ba0006503f5952d61304fc5130a74df5ea121` /
  `caf50d3fb78cca697ed05cbe02aa86794359ba1e8d576ba5156857d2ffb5af28`，ABI
  `(i32,i32)->i32`、record task-return layout and fixtures `498`–`510`; the
  opt-in compiler gate, generated regular Component, and Rust/Wasmtime matrix
  are green. Cancel and Store-disposal early-drop remain hand-authored oracle
  rows because the admitted Do source has no cancel export; generic filesystem
  async and host-future-drop cancellation remain pending.
- D2 `descriptor.sync-data` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel probe WIT mirror hashes `ffc10164efb9a457637d56df111bb92844eef7b3258fec5dfb075b8e68dff8bb` /
  `2107a6283e8ae2b6f2cea296d91269c65d543456e39376ef4e70b0b69fd974e3`，ABI
  `(i32,i32)->i32`、unit/error-code Result、fixtures `511`–`515` 与
  ready/pending/error/cancel/repeat/Store-disposal early-drop cleanup matrix
  均通过；generic filesystem async and host-future-drop cancellation remain pending.
- D2 `descriptor.metadata-hash` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel probe WIT mirror hashes `6976359b3a4813d6771b3ef9a7fdcfb2ee9323e70c33b9ac7d6b628519fecfed` /
  `b6e98cf2ae6f76e105f53c7ea09666b1c5684d33edb9838d034862a27b09f5c3`，ABI
  `(i32,i32)->i32`、`(i32,i64,i64)` task-return、`metadata-hash-value` 两个
  `u64` 字段、fixtures `516`-`519` 与 ready/pending/error/repeat/hand-authored
  cancel/Store-disposal early-drop oracle matrix 均通过；`descriptor.metadata-hash-at`
  另以 `(i32,i32,i32,i32,i32)->i32`、UTF-8 path-copy、fixtures `520`-`529` 与
  generated Component/Rust/Wasmtime ready/pending/error/cancel/early-drop/repeat
  gate 闭环；generic filesystem async and host-future-drop cancellation remain
  pending.
- D2 `descriptor.stat-at` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel mirror hashes `92afa427efedc960fd60ce2edbd3ced26521225ae8857377554956646a1059bd` /
  `420fb95fae7505e568414e55f19dc2f89f5b32e015e8d999166e38b48e4a4a49`，ABI
  `(i32,i32,i32,i32,i32)->i32`、task-return
  `(i32,i32,i64,i64,i32,i64,i32,i32,i64,i32,i32,i64,i32)`、fixtures `530`-`539`；
  generated Component/Rust/Wasmtime ready/pending/error/repeat/cancel/early-drop
  path-copy and `symlink-follow` propagation matrix 均通过；两页 Core memory
  仅用于容纳 UTF-8 path allocation，generic filesystem async and host-future-drop
  cancellation remain pending.
- D2 `descriptor.open-at` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel mirror hashes `1e5f9131387015c4e650a64e02bb9f112d8266f4755aa6b605af038407ef807a` /
  `1c48fba03b569d91617efd834232fcccc553ca3001ffb0e0834b4134f93e4f52`，ABI
  `(i32,i32)->i32`、六词参数块、`(i32,i32)` task-return、fixtures `540`-`551`；
  generated Component/Rust/Wasmtime ready/pending/error/repeat/cancel/early-drop
  path-copy and exactly-once parent/child cleanup matrix 均通过；取消只清理状态,
  不回滚已发出的 host open, generic filesystem async and host-future-drop
  cancellation remain pending.
- D2 `descriptor.set-size` 的私有记录固定 upstream WIT hash
  `8421d2ac1b15d121ccce9e3596ee342a641043a8b4558f7a4f2893a3eee6359f`、regular/
  cancel mirror hashes `f09241f8fcf4b94e1a684553b439b592f254c83c7d23a3708930040a2324c3f4` /
  `7030161e35a18fe40220cb2701864141a00a6c8d897cdfc8291839f2b742cc67`，ABI
  `(i32,i64,i32)->i32`、`(i32,i32)` task-return、fixtures `552`-`563`；
  generated Component/Rust/Wasmtime ready/pending/error/cancel/early-drop/repeat
  mutation and exactly-once cleanup matrix 均通过；取消只清理状态, 不回滚已发出的
  host file-size mutation, generic filesystem async and host-future-drop cancellation
  remain pending.
- Colorless async / WIT bindgen 已形成有界可验证切片：`do wit check/bind`、生成 manifest 漂移校验、`@async/@await/@cancel` 前端契约、descriptor-backed generic/scalar、私有 root-owned local-frame async-call Component（unit inline 与单 `u32` inline scalar）、私有 `--p3-async-host-arg-component` scalar-argument compiler promotion、以及私有 `Future<Ticket>` -> `future<own<ticket>>` Component runtime 的 pending/ready/cancel gates 均通过；general async-call promotion contract 与 D2 filesystem/HTTP method recovery design 已冻结，但没有 compiler widening；自动 manifest-to-lowering 的通用化与任意 payload/Stream/resource lowering 仍是 pending。

当前禁止默认推进:

- 不重开 get / pkg / push。
- 不去掉内部函数 `@` 前缀。
- 不默认推进 direct wasm binary emitter。
- 不默认推进完整 WASI / Component Model (未决部分在 G6)。
- 不大规模重写 parser / sema / codegen; 必须先拆成可回归小任务。
- 不把 `codegen_ir` 在未独立立项前扩成主 emit 路径。

## 1. 推进协议

1. 每次只推进一个可验证小任务。
2. 完成后更新 `docs/start_here.md` 停点/基线, 必要时写 `CHANGELOG.md`。
3. 语法或语义变化同步 `docs/spec_rules.md`、`docs/grammar.peg`、相关 `docs/syntax/*.md` 与回归。
4. 工具行为变化同步 `README.md`、`src/build/test/README.md` 与黑盒 fixture。
5. 文档只保留当前有效入口; 不保留过期草案与空占位目录。

## 2. 阶段结论 (仅状态)

| 阶段                                                                           | 状态                                                                                                                                                                                                                                                                                                                                                                                                                           |
| ------------------------------------------------------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| A 工具链                                                                       | done                                                                                                                                                                                                                                                                                                                                                                                                                           |
| B 语法/语义冻结                                                                | done                                                                                                                                                                                                                                                                                                                                                                                                                           |
| C 标准库收口                                                                   | done                                                                                                                                                                                                                                                                                                                                                                                                                           |
| D ARC / ownership                                                              | done (可推进项)                                                                                                                                                                                                                                                                                                                                                                                                                |
| E 后端 IR / codegen                                                            | done                                                                                                                                                                                                                                                                                                                                                                                                                           |
| F LSP                                                                          | done (v1 无 rename)                                                                                                                                                                                                                                                                                                                                                                                                            |
| GC-first runtime cutover                                                       | **done** (Task 6); normal compiler route is GC-only, ARC is explicit test-only oracle                                                                                                                                                                                                                                                                                                                                          |
| G WASI / Component                                                             | G1-G5, G6.1, bounded G6.2 slices, G6.3, and G6.4 done. The 20 currently registered G6.2 producer descriptors use the shared recursive analyzer/emitter and pass lifecycle conformance. Unregistered producer shapes, borrowed payload, general async/resource lowering, general D2 methods, and root hard-cancel remain pending.                                                                                               |
| D2 `descriptor.set-size` / `descriptor.advise` / `descriptor.write-via-stream` | private bounded async method slices closed; `set-size` fixture `552` and mutation matrix, `advise` fixture `806`, and write-via-stream fixture `821` with direct `(i32,i64,i64,i32,i32)->i32` advise ABI and `(i32,i32,i64,i32)->i32` write ABI; six-advice, invalid-discriminant, stream write, cancellation, early-drop, repeat, and generated Component/Rust/Wasmtime gates green; general filesystem async remains pending |
| H 发布前治理                                                                   | done                                                                                                                                                                                                                                                                                                                                                                                                                           |
| I 语言扩展                                                                     | **closed** (I1 递归/TCO + I2 Tuple 第一版)                                                                                                                                                                                                                                                                                                                                                                                     |
| Colorless async / WIT bindgen                                                  | bounded unit/scalar runtime-manifest contracts, opt-in root-owned local-frame async-call contract including one inline `u32` scalar argument, private `--p3-async-host-arg-component` scalar-argument compiler promotion, and private `Future<Ticket>` -> `future<own<ticket>>` compiler contract verified; automatic manifest-to-lowering generalization and unrestricted generic async lowering pending                      |

## 3. 当前阻断与待处理

权威清单: **`docs/pending_blocked.md`** (G6 后续 producer/resource gates、语言 pending P2、deferred 非目标、skip)。

I2 已收窄: managed/`text` 叶子、pure-scalar struct 嵌套子槽、以及含 managed 字段的 struct 句柄槽 storage 已落地 (`compile_ok/273`, `ok/193`)。

## 4. 当前下一步

用户说 `go` / `next` 时 (细节见 `docs/pending_blocked.md` §6 与 `docs/start_here.md` §6):

1. **自托管优先目标** Phase 0 已验证 Wasmtime AOT/WASI Preview 1 预开放目录读写、Do 原语和普通 `do build` SoA/record/simple-loop/flat-state-parser AOT 闭环, 证据见 `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`。Core WASI command imports 和 linear-memory/GC-array byte bridge 已闭合。Do build 仍拒绝 `[Token]` arrays 和 nested-branch parser spelling。Stage 1 先沿用 SoA/flat-state 写法, 按 `docs/superpowers/plans/2026-12-14-wasm-gc-self-hosting-stage-1.md` 实现单一 Wasm GC Core 编译器子集和 Stage 0 -> Stage 1 -> Stage 2 自举验收。设计、Core WASI gate 和 Phase 0 计划见 `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`, `docs/superpowers/specs/2026-12-14-wasm-gc-self-hosting-core-wasi-design.md` 与 `docs/superpowers/plans/2026-12-13-wasm-gc-self-hosting-phase-0.md`。
2. 发布候选维护与文档基线已复核通过（显式项目缓存路径下）；后续继续运行完整回归和 release smoke，修复新出现的真实阻断。
3. G5c 的 15-row inventory 与 residual matrix 已重新逐行核验；当前为 `complete_rows=15 pending_rows=0`。新的 producer/resource shape 仍须另立设计、manifest/ABI、正负 fixtures、Component parity 和 Rust/Wasmtime cleanup gate。
4. 当前 G6.2 已登记的 20 个 producer descriptor 已通过共享 analyzer/emitter、负向准入、canonical parity 与 lifecycle gates。该能力不扩大 public ownership、GC inventory 或未登记 descriptor 准入。
5. D2 通用 filesystem async/external HTTP、JSON、Ownership、LSP 和 formatter 按独立设计和门禁排期, 不作为自托管 Stage 1 命令 I/O 桥接的前置项。

验收命令:

```bash
cd src && TMPDIR="$PWD/../.tmp/do-tmp" ZIG_LOCAL_CACHE_DIR="$PWD/../.tmp/zig-cache" ZIG_GLOBAL_CACHE_DIR="$PWD/../.tmp/zig-gcache" zig test main.zig
./src/build/test/run_tests.sh
./src/build/test/run_release_smoke.sh   # 发布前
```
