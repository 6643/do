# Recursive Producer `option<list<u32>>` Payload Design

状态为已批准. 日期为 2026-12-07.

## 意图

为 descriptor-driven recursive producer 增加一个固定的同步
`option<list<u32>>` payload. Registered source 每次 producer invocation
调用一次并返回 `none` 或 `some(list<u32>)`, producer 将结果原样写入
capacity-one stream sink. 本切片验证 option active arm 与现有 list span
visitor 的组合, 包括长度、线性内存边界和 exactly-once cleanup.

## 当前证据

- 当前 recursive producer 已覆盖根 `option<u32>`、根 `option<text>` 和
  record 内 `list<u32>`. Variant payload matcher 当前只接受前两种 option
  child layout. `emit_option` 已将 active child 交给 measured visitor.
- List span visitor 使用 measured pointer/length、stride、alignment 和
  capacity. 它在读取 element 前校验 span. Cleanup 独立检查物理内存边界,
  因此超过 registered capacity 但仍位于有效 guest memory 的返回 allocation
  仍可被释放.
- Resource ownership path 接受 record、tuple、list 和 map 路径, variant
  ownership path 仍 fail-closed. 本设计保留零资源边界.
- 仓库入口此前没有选定下一项 producer/resource shape. 用户在推荐
  `option<list<u32>>` 后继续要求推进, 本设计按该选择执行, 状态已批准.

## 方案

### A. 固定 `option<list<u32>>` descriptor, 当前采用

增加一个独立 hash-pinned descriptor, 精确匹配 `list<u32> | nil` source
与 `StreamWriter<list<u32> | nil>` sink. `some` 分支调用现有 measured list
visitor, `none` 分支不访问 payload. 该方案组合已验证的 option dispatch 与
list cleanup, 不引入条件资源转移.

### B. 固定 `option<own<ticket>>` descriptor

新增 variant-scoped resource transfer/drop state. 该方案直接推进
resource payload, 但要求扩展当前被 variant ownership path 拒绝的
ownership bookkeeping.

### C. 泛化 producer/resource contract

统一扩大 source admission、variant/list payload lowering 和 ownership
semantics. 该方案涉及多个 descriptor 与生命周期边界, 需要更宽的架构设计
和独立阶段安排.

采用方案 A 的理由是它让两个已有 visitor 组合, 同时保持 source matcher、
descriptor、ownership 和 runtime scope 有界.

## 固定 descriptor 与 WIT

Descriptor 为 `do:recursive-producer-option-list@0.1.0`, world 为
`recursive-producer-option-list`. WIT SHA-256 为
`657c9f5866047abd3bec77ff60237064c3b97877d6f157a7a16cede9fa7cea1a`.
Compiler 与 runtime WIT snapshots 必须字节一致.

```wit
package do:recursive-producer-option-list@0.1.0;

interface types {
  enum error-code { io, pipe, invalid-mode }
}

interface source {
  make-values: func(seed: u32) -> option<list<u32>>;
}

interface sink {
  use types.{error-code};
  consume-via-stream: async func(
    data: stream<option<list<u32>>>
  ) -> result<_, error-code>;
}

world recursive-producer-option-list {
  use types.{error-code};
  import source;
  import sink;
  export produce: async func(mode: u32) -> result<_, error-code>;
}
```

Do source type 为 `[u32] | nil`, source member 为
`make-values(seed: u32) -> option<list<u32>>`. Sink 接受
`StreamWriter<[u32] | nil>`. Producer 每次只允许一次 registered source call,
并原样传递结果. `ProducerError` 与现有私有 producer descriptor 使用同一
`Io | Pipe | InvalidMode` mapping.

## ABI 与 payload contract

实现前使用 pinned `wasm-tools 1.263.0` probe 此 descriptor. Probe 已确认
package/world、source 与 stream WIT types、source Core signature 为
`(i32, i32) -> []`, 且 dummy module 导出 memory 与 `cabi_realloc`. 该工具不
输出嵌套 canonical memory offsets, 因此以下 layout 仍是 proposed measurements,
不能仅凭 WIT parse 或内部 manifest validator 称为 runtime-confirmed:

- Root variant 的 tag offset 为 `0`, payload offset 为 `4`, size/alignment
  为 `12/4`. Case 顺序固定为 `none` tag `0` 和 `some` tag `1`.
- Root canonical words 为 `[i32, i32, i32]`. Source result-area call
  使用现有的两个 `i32` Core parameters 且无 Core results.
- `some` child 为 list, pointer/length offsets 为 `0/4`, byte size/alignment
  为 `8/4`, element stride/alignment 为 `4/4`, capacity 为 `3`, accepted
  lengths 为 `[0, 1, 2, 3]`.
- List allocation 与 free 均为 `cabi_realloc`. Resource actions、resource
  leaves 为空.

Registry 与 analyzer tests 固定这些 proposed values, manifest layout
validator 只验证其与递归 type tree 的结构一致. Task 3 的 pinned
Component/Wasmtime gate 必须独立确认生成 Component 实际遵循该 layout. 若
runtime evidence 与任一布局事实不同, 暂停并先更新本设计, 不将预期值记为实测值.

`some` 分支先验证 variant tag, 再进入 list visitor. List visitor 必须先
验证长度上限、pointer alignment、乘法溢出和完整物理 span, 然后才读取元素.
空 list 不读取元素或调用 `cabi_realloc`. 有效的非空 list 在 transfer 或
terminal cleanup 时恰好释放一次.

`none` 分支不读取、验证或释放 inactive list slot. Test-only Core WAT 会将
越界 pointer 与非零 length 写入该 inactive slot, 并确认 `none` 仍被 sink
接收.

Invalid tag 在 sink 前 trap. 超过 capacity 但物理 span 有效的 active list
必须在 sink 前拒绝, 随后依据物理边界释放该 source-owned allocation 一次.
物理越界的 active span 必须在 sink 前失败, 清零不可信 slot 并跳过
`cabi_realloc`, 因而 guest allocation 保留到 Component instance teardown.

## Runtime coverage

Rust/Wasmtime ready path 在同一 Store 中按序转发
`Some([])`, `Some([10])`, `Some([10, 20, 30])`, `None`. Sink 必须观察到
原顺序和原值. 非空 list 的 allocation/release 数量相等, empty list 与
`none` 不产生 list allocation.

保留 producer 的 ready、pending、sink error before/after transfer、cancel
before/after transfer、early drop before/after transfer、repeat 和 invalid
十种生命周期模式. 每种模式断言 source/sink 调用数、stream/future terminal
计数、list allocation/release、结果和空 `ResourceTable`.

Test-only Core WAT 增加以下 payload probe:

- Invalid tag 在 sink 前 trap, source call 为一次, sink call 为零.
- `some` 的物理越界 span 在 sink 前失败, allocation 为 `1`, release 为 `0`.
- `some` 的长度 `4` 超出 capacity `3`, 但 backing span 物理有效. Sink 不
  被调用, allocation/release 均为 `1`.
- `none` 的 inactive slot 含越界 pointer 和非零 length. Sink 收到 `None`,
  无 trap, allocation/release 均为 `0`.

## 范围边界

本切片只准入该 hash-pinned root `option<list<u32>>`, 容量为 `3`, list
element 类型为 `u32`, resource leaves 为零. 不扩大为 `option<resource>`、
borrowed payload、nested/general variant、任意 producer expression、任意
list type 或 general async/resource lowering. 这些能力各自需要新的需求确认、
descriptor 和 lifecycle design.
