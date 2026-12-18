# Recursive Producer Variant Ownership Guard Design

状态为已批准. 日期为 2026-12-08.

## 意图

为 descriptor-driven recursive producer 加入通用的 variant ownership guard, 让资源 leaf 的转移和清理受其所在 variant case 限定. 第一个生产 descriptor 固定为根 `option<own<ticket>>`, 用来验证 `none` 与 `some` 生命周期.

设计目标是把 variant case 条件放入内部 ownership contract, 并让 measured WAT visitor 按实际 tag 执行资源清理. 该 guard 可表达嵌套 option/result/variant 和多个资源分支. 它不扩大 recursive producer 的 descriptor admission 范围.

## 当前证据

- `OwnershipLeaf` 记录 source path、handle offset、drop import 和 ownership bit, 但没有 variant 条件. `OwnershipParent` 用于聚合父路径, 不表示 active case. 见 `src/build/codegen_component_producer_contract.zig:82`.
- measured contract 验证已通过 `type_at_path` 解析 option、result 和一般 variant, 但 ownership leaf 没有声明或验证相应 active case 条件. 见 `src/build/codegen_component_producer_contract.zig:189` 和 `src/build/codegen_component_producer_contract.zig:309`.
- recursive producer 的 `build_ownership` 只沿 record、tuple、list 和 map 构造资源路径. 见 `src/build/codegen_component_recursive_producer.zig:179`.
- payload WAT emitter 当前只接受三个根 option layout, 且 tag dispatch 固定为 `none` 与 `some`. Resource leaf emitter 会在 drop 操作时调用 drop import 并清空 handle. 见 `src/build/codegen_component_producer_payload_wat.zig:138`, `src/build/codegen_component_producer_payload_wat.zig:258` 和 `src/build/codegen_component_producer_payload_wat.zig:269`.
- `ValuePlan` 为 variant payload path 保留 source case index, `MeasuredNode.children` 只紧凑存放有 payload 的 case. 因此多 case emitter 必须把 case index 映射到 child ordinal, 不能把二者当作同一个下标. 见 `src/build/codegen_component_value_plan.zig:504`.
- recursive producer WAT 的 ownership lookup 尚未遍历 variant child. 见 `src/build/codegen_component_recursive_producer_wat.zig:114`.
- `ProducerLeaseEnv` 与 legacy lifecycle IR 按 leaf 和 parent 数量建立静态状态. 它们不读取运行时 variant tag. 见 `src/build/sema_stream_lease.zig:150` 和 `src/build/codegen_component_producer_lifecycle_state_probe.zig:128`.
- existing option-list 设计明确规定其精确 descriptor 外的 variant payload 仍 fail closed. 本设计保留该 admission 边界, 只扩展 ownership 表达和内部 measured visitor. 见 `docs/superpowers/specs/2026-12-07-recursive-producer-option-list-design.md:160`.
- 本机 pinned `wasm-tools 1.263.0` 已解析下方 WIT. JSON type graph 显示 source 和 sink 均使用 `own<ticket>` handle 包在 option 中. 该 probe 验证 WIT type graph, 不确认 canonical memory layout.

## 方案与选择

### A. 只为根 option 增加 route-specific 分支

在 option-u32/text/list 路径旁添加 option-resource matcher 和单一 `some` cleanup 特例. 变更面最小, 但无法在 OwnershipTransferPlan 中准确表示嵌套和多 case 的资源条件.

### B. 增加通用 variant ownership guard, 当前选择

在每个 ownership leaf 上携带有序 guard 链. Contract validator 从 source type 校验 guard, recursive producer 从 `ValuePlan` 构造 guard, payload visitor 按 measured case tag 产生分支清理. 生产 admission 仍只新增一个 hash-pinned `option<own<ticket>>` descriptor. Synthetic unit tests 覆盖嵌套与多 case guard.

### C. 放开 recursive producer 的任意 variant descriptor

把通用 guard、source expression admission、任意 payload layout 和 Component host lifecycle 一次性扩大. 该范围超过当前已选的单一 producer shape, 需要另外的 descriptor 和生命周期设计.

选择 B 的理由是它把分支条件作为内部 contract 事实, 并可直接复用到后续嵌套或多 case ownership lowering. 选择 A 会继续把 ownership 事实留在 emitter 特例中. 选择 C 会把尚未设计的 source 和 host contract 一并纳入本切片.

## 目标与边界

目标:

- 为 `OwnershipLeaf` 添加可选的 variant guard 链. 现有不穿过 variant 的 leaf 使用空链, 行为保持兼容.
- Guard 链按 root-to-leaf 排序, 每一项标识 variant node path、payload case name 和该 case 的 tag.
- Contract validation 检查 guard 链完整、无重复、顺序正确, 且每个 case 都包含通向对应 resource leaf 的 payload.
- WAT visitor 使用 measured variant facts. 只访问 active case payload, 对非法 tag 在 sink write 前 trap.
- Pre-transfer cleanup 只 drop active case 的 own resources. Transfer commit 后, guest 只释放仍由 guest 拥有的 linear storage, 不 drop 已转移资源.
- Production analyzer 只接纳本文件固定的 root `option<own<ticket>>` descriptor.
- 保留现有 option-u32、option-text、option-list 和非 variant resource descriptor 行为.

非目标:

- 不增加 Do public ownership syntax 或新的用户可见 ownership type.
- 不接纳任意 producer expression、任意 WIT variant descriptor、borrowed resource、通用 async/resource lowering.
- 不改变 `OwnershipParent` 的聚合语义或 transfer commit point.
- 不处理 indirect variant payload. Indirect root/node layout 继续 fail closed.
- 不改变 host canonical lowering 失败清理语义.

## Ownership guard contract

计划增加以下内部事实:

```zig
pub const VariantOwnershipGuard = struct {
    variant_path: []const []const u8,
    case_name: []const u8,
    tag: u32,
};

pub const OwnershipLeaf = struct {
    path: []const []const u8,
    resource: []const u8,
    handle_offset: u32,
    drop_import: []const u8,
    bit: u8,
    absence_sentinel: ?u32 = null,
    variant_guards: []const VariantOwnershipGuard = &.{},
};
```

`variant_path` 指向 variant node 本身. Root variant 使用空 path. `case_name` 是 payload-bearing arm 的 source name. `tag` 必须与 source type 和 measured case 的 tag 一致. Guard 链顺序与 leaf path 从外到内穿过的 variant 顺序一致.

根 `option<own<ticket>>` 的预期 ownership leaf 为:

```text
path = ["some"]
variant_guards = [{ variant_path = [], case_name = "some", tag = 1 }]
resource = "ticket"
handle_offset = 4
drop_import = "[resource-drop]ticket"
```

Contract validator 从 `source_type` 重新推导 leaf 穿过的 variant path, 并与显式 guard 链逐项比较. 缺失 guard、额外 guard、错误 case、错误 tag、错误顺序或无 payload 的 case 都拒绝. Measured validation 再将 `case_name` 与 `tag` 对照该节点的 `VariantMeasurement.cases`.

Guard 表示资源 leaf 的条件存在性, 不占用额外 ownership bit. 每个资源 occurrence 仍有唯一 `bit`. Variant tag 决定本次 payload 中哪些 occurrence 实际存在. `OwnershipParent` 和 aggregate ownership state 保持原有职责.

`ProducerLeaseEnv` 继续跟踪整个 payload 的潜在 ownership leaf, 因而 guard 不额外创建 lease slot. 新 recursive producer visitor 消费 guard 并按运行时 tag 执行资源动作. 不处理 guard 的 legacy record emitter 和 lifecycle-map route 必须 fail closed, 不能丢弃非空 guard 再发出 WAT. 这保留了共享 contract 的静态 transfer 模型, 同时明确限制哪些 emitter 能消费分支条件.

## Lowering 与生命周期

`build_ownership` 在遍历 `ValuePlan.ResourceLeaf.path` 时同步遍历 source type. record、tuple、list 和 map 继续按原规则命名 path. option 映射为 `some`, result 映射为 `ok` 或 `err`, named variant 使用 WIT case name. 每经过一个 sum node, builder 添加对应 guard 和 tag.

`measured_ownership` 使用 variant measurement 将真实 case index 映射到压缩的 measured child index, 校验 case name、tag 和 guard path, 再确认资源 handle offset. 多 case payload 在 canonical memory 中会复用同一 payload region. 不同 arm 的 payload overlap 属于合法布局, 不能应用 record field 的互斥检查规则.

Payload visitor 对每个 measured variant 生成 tag dispatch. Tag load width 按最大 case tag 使用 canonical ABI 的最小 unsigned width, 分别为 8、16 或 32 位. 每个有 payload 的 arm 只在其 tag 匹配时访问对应 child. 无 payload arm 直接返回成功. 未知 tag 执行 `unreachable`. Child metadata 保留 source case index, 即使 child 没有 cleanup action, 以保证 case dispatch 不受紧凑 child ordinal 影响.

Resource child 在 `op=2` 时调用 `[resource-drop]ticket` 并清零 handle. `op=1` 表示 payload 已 transfer, 不调用 resource drop. Variant visitor 将该操作限制在 active case 下. Invalid tag 不读取或 drop 任一 inactive handle.

未知 tag 的行为固定为在读取 payload 前 trap, 不尝试资源清理. 未知 tag 无法证明哪个 case active, 对所有候选 arm 执行 drop 可能重复释放复用同一 payload 区域的 handle. Fixed descriptor 的 invalid-tag runtime case 必须先让 source 返回 `None`, 再由 test-only WAT 在 source-call commit 后把 root tag 改为 `2`. 该 case 断言没有 ticket 创建、没有 guest 或 host resource drop、没有 sink call, 且 `ResourceTable` 为空. 它验证未知 tag 的 trap 边界, 不验证一个已创建 ticket 的 tag 被破坏后如何回收. Ticket-bearing malformed tag 不属于本设计承诺的生命周期路径.

```mermaid
flowchart TD
    A[Measured payload root] --> B[Validate root span]
    B --> C[Read measured variant tag]
    C --> D{Tag matches a case?}
    D -->|No| E[Trap before sink write]
    D -->|Yes| F[Visit active payload only]
    F --> G{Cleanup operation}
    G -->|Pre-transfer op 2| H[Drop active own leaves once]
    G -->|Post-transfer op 1| I[Keep transferred resources]
    H --> J[Clear dropped handles]
```

The root owner state remains the existing payload-level state. Before transfer, failure follows guarded cleanup. At complete write, the payload transfers atomically. After transfer, cancellation and early drop do not return resource cleanup authority to the guest.

## 固定 descriptor 与 WIT

Descriptor 为 `do:recursive-producer-option-resource@0.1.0`, world 为 `recursive-producer-option-resource`, source member 为 `make-ticket`, sink member 为 `consume-via-stream`. WIT SHA-256 为 `ed308770ee6cfd857b6f496d28a1ce200a25a158de38ec9724828f6b4210705b`.

```wit
package do:recursive-producer-option-resource@0.1.0;

interface types {
  enum error-code { io, pipe, invalid-mode }
  resource ticket {}
}

interface source {
  use types.{ticket};
  make-ticket: func(seed: u32) -> option<own<ticket>>;
}

interface sink {
  use types.{ticket, error-code};
  consume-via-stream: async func(
    data: stream<option<own<ticket>>>
  ) -> result<_, error-code>;
}

world recursive-producer-option-resource {
  use types.{error-code};
  import source;
  import sink;
  export produce: async func(mode: u32) -> result<_, error-code>;
}
```

Compiler 与 runtime WIT snapshots 必须字节一致. Do source type 为 `Ticket | nil`, source function 只允许一次直接 `make_ticket(mode)` 调用, sink 接受 `StreamWriter<Ticket | nil>`. `ProducerError` 与现有 recursive producer descriptor 使用相同 `Io | Pipe | InvalidMode` mapping.

Registry 只注册一个 resource action, `resource=ticket`, `path=["some"]`, `drop_import=[resource-drop]ticket`. Stream capacity 固定为 `1`. 不注册 nested 或 multi-case test descriptor.

## ABI 预期与验证界限

下表为 proposed measurement, 目前只有 WIT parse 证据. `wasm-tools component wit` 的 JSON 确认 source result 类型包含 `option` 与 `own<ticket>` handle.

| Fact                  | Proposed measurement                                                      |
| --------------------- | ------------------------------------------------------------------------- |
| Root layout           | variant, tag offset `0`, payload offset `4`, byte size `8`, alignment `4` |
| Cases                 | `none` tag `0`, no payload; `some` tag `1`, own resource payload          |
| `some` payload        | offset `4`, size `4`, alignment `4`, core type `i32`                      |
| Flattened words       | `[i32, i32]`                                                              |
| Source Core signature | `(i32, i32) -> []`, seed and result-area pointer                          |
| Resource drop         | `[resource-drop]ticket` from the package `types` interface                |

这些值必须由 pinned `wasm-tools 1.263.0` Component ABI probe 和 Wasmtime Rust runner `50.0.0` gate 独立确认. 若任一实测布局或 signature 不同, 暂停实现, 更新本设计和 registry proposal 后再审批.

## Runtime 与 regression coverage

- Contract tests 覆盖 root option guard、result case guard、nested guard chain、multi-case guards, 以及 missing/wrong/duplicate/out-of-order guard rejection.
- Ownership builder tests 断言 option、result、named variant case path 和 guard tag 来自 source type. Measured ownership tests 覆盖 payloadless case 之前和之间的 case-index 到 child-ordinal 映射.
- Payload WAT tests 覆盖 nested 与 multi-case variants, 包括互斥 arm 中多个相同资源类型的 own leaf. Drop import 按资源类型和 drop import 去重, 每个 resource occurrence 保留独立 path 和 bit.
- WAT tests 验证只有 active arm 的 cleanup 被调用, invalid tag 在 sink write 前 trap, inactive payload 不读取, tag width 与 case count 匹配, 且 generated WAT 可由 pinned toolchain parse.
- Legacy record-only emitters 和 lifecycle-map routes 在无法保留 guard 条件时拒绝非空 variant guard chain.
- Fixed descriptor host gate covers `Some(ticket)`, `None`, all ten existing lifecycle modes, an invalid tag injected after a `None` result, and a `None` payload whose inactive handle bytes contain a deliberately invalid nonzero value. Every case checks source/sink calls, guest/host resource drop count, result, and empty `ResourceTable`. The invalid-tag case creates no ticket and does not claim cleanup coverage for a resource-bearing payload whose tag was corrupted.
- For `Some(ticket)`, pre-transfer failures require one guest drop. After transfer, the sink owns and drops the ticket once. `None` must produce no resource drop.
- Existing option-u32, option-text, option-list, list-entry, and other resource producer tests remain in the full gate.

The runtime runner uses Wasmtime Rust crate `50.0.0` from `examples/p3-runtime/rust-host-runner/Cargo.lock`. The system `wasmtime` CLI currently reports `51.0.1` and is not the runtime version used by that Rust host gate.

## Documentation and implementation sequence

After this design is approved, write an implementation plan before touching code. The plan must include ownership contract validation, generic measured variant dispatch, the fixed WIT/registry route, Rust host lifecycle cases, compatibility tests, and a concise update to `docs/superpowers/specs/2026-11-21-g6-2-generic-producer-resource-design.md` so its shared ownership model records variant guards.

The first implementation step must verify the proposed canonical layout with the pinned ABI toolchain. Production code changes begin only after that measurement agrees with this design.
