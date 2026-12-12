# G6.2 通用 Producer/Resource 递归 Lowering 设计

状态: 已实施并验证当前登记 descriptor 矩阵 (2026-12-12)

本设计细化 `docs/superpowers/specs/2026-11-21-g6-2-generic-producer-resource-design.md` 中已选择的共享基础方案, 并纳入 `docs/superpowers/specs/2026-12-08-recursive-producer-variant-ownership-guard-design.md` 的 variant ownership 证据.

## 1. 意图

将已登记 producer route 收敛到一条共享的 source 分析,payload 规范化,ownership 推导,契约校验和生命周期 lowering 路径. WIT descriptor 提供 capability 和 ABI 事实, payload 组合由统一递归模型处理. 精确类型组合以 ABI/runtime conformance fixture 验证, 不再为每个具体类型分别建立设计和 emitter.

统一实现的判断标准是, 新的 payload 组合只增加 descriptor 数据与 conformance case, 不增加按完整类型形状分支的 contract builder,ownership builder 或 emitter.

## 2. 当前实现证据

- 生产 Component dispatcher 将 20 个当前登记 producer descriptor 导向一个 `.producer_stream` target；非 producer stream-reader target 保持原路径.
- `ProducerPlan` 解析 descriptor、source/sink host binding、producer input role、source invocation 与 output construction. Analyzer 对 host binding 数量、外部身份、Core signature、producer-entry role 顺序及完整 payload ABI 类型递归校验.
- `ProducerContract` 持有 typed input policy、measured `PayloadPlan`、derived ownership/list allocation facts 与 terminal contract. Construction validator 和共享 emitter 按同一 output tree 生成 source 调用、payload stores、stream writes 及 cleanup.
- 当前 registry 的 12 条 legacy routes 与 8 条 recursive routes 均有显式 `OutputConstruction`, 并通过 compiler fixture matrix、Component validation、canonical marker/WIT parity 和 Rust/Wasmtime lifecycle gates.
- 验证结果为 producer plan 193/193、async-shape 655/655、recursive producer 41/41、完整 harness 14/14 build steps 和 48/48 Zig tests、general producer gate 12 routes/8 canonical parity/12 lifecycle groups、recursive runtime 82 cases，以及 ReleaseSmall build.
- 支持范围仍由登记 descriptor 与完整 measured evidence 限定. 未登记 payload 组合、borrowed resource、arbitrary producer expression、general async/resource lowering 与 public ownership syntax 仍在范围外.

## 3. 目标与边界

目标如下.

1. 用 descriptor,Do source plan,`AbiType`,`ValuePlan` 和 measured canonical facts 构造统一 producer contract.
2. 递归遍历 payload tree, 推导资源叶,variant guard,list allocation,presence,transfer group 和 cleanup order.
3. 让生命周期状态机和 Component payload emitter 消费同一种 normalized contract.
4. 将 descriptor 专属内容限制为 WIT identity/hash,source/sink signature,producer input policy,stream capacity,resource action 和 allocation facts.
5. 用一个 conformance matrix 覆盖当前所有已准入 producer route 的 ABI,WAT,Component 和 Wasmtime lifecycle 行为.
6. 对缺少完整 measured facts,未知 resource action,错误路径,间接布局或不匹配 descriptor 的输入在 WAT emission 前 fail closed.

本设计覆盖 `ProducerContract` producer routes 和 recursive producer 的 payload/ownership/lifecycle lowering. Source expression 仍通过已登记的 producer capability 进入分析. 当前 `AbiTypeKind` 所表示的 unit,scalar,text,tuple,record,option,result,variant,list,map 和 resource 由统一 visitor 递归处理, 但只有具有完整 canonical measurement 和明确 cleanup action 的输入可以进入 route. Borrowed resource admission 需要 pinned async Component ABI 与 lifecycle 证据后才进入支持矩阵.

公共 ownership syntax,任意 Do producer expression,general D2 filesystem/HTTP async 和未测量的 WIT value forms 不属于这轮 contract/lowering 范围. 它们继续在对应 admission boundary fail closed.

## 4. 方案比较

### A. 继续按具体 shape 扩展 private route

每个新组合继续增加 `LoweringShape` case,专用 contract builder,source matcher 和 runtime branch. 这能以较小改动快速获得局部证据, 但仍让同一资源/布局语义在多个路径重复表示, 与 G6.2 的共享基础目标冲突.

### B. 建立递归通用 contract 和 lowering

把 descriptor 事实与 payload type algebra 分开. 一个 analyzer 生成 source/sink facts, 一个递归 normalizer 对齐 `AbiType`, `ValuePlan` 和 measured layout, 一个 validator 推导 ownership/cleanup plan, 一个 lifecycle/WAT 路径消费结果. 具体 route 通过同一 conformance suite 证明兼容性. 这是本设计选择的方案.

### C. 直接接受任意 WIT shape

移除 descriptor capability boundary, 让任意 WIT type 自动进入 lowering. 这需要为所有 Component async,ownership 和 resource semantics 推断运行时行为, 现有 ABI evidence 与 G6.2 的 fail-closed 约束不足以支撑该范围.

## 5. 统一数据流

```mermaid
flowchart LR
    D[Registered descriptor facts] --> A[Generic source analyzer]
    S[Do source and sink syntax] --> A
    T[AbiType tree] --> N[Recursive payload normalizer]
    M[MeasuredNode and ValuePlan] --> N
    A --> C[Normalized ProducerContract]
    N --> C
    C --> V[Contract and lifecycle validation]
    V --> I[LifecycleStateIR]
    V --> P[Recursive payload WAT visitor]
    I --> E[Shared Component emitter]
    P --> E
```

`AbiType` 描述 source value constructors. `MeasuredNode` 提供 pinned canonical layout. `ValuePlan` 提供 node paths,resource leaves,linear assets 和 cleanup ledger. Descriptor 提供固定 WIT hash,import/member identity,source/sink Core signature,resource drop action,capacity 和 producer input policy. Normalizer 必须验证四者的 identity 与路径对应, 不得按字段名推测布局或 ownership.

## 6. Contract 结构

统一 contract 保留五类稳定事实.

1. `SourceContract` 保存 source import 与 Core 参数/结果.
2. `SinkContract` 保存 sink member,capacity,stream read/write/drop imports.
3. `PayloadPlan` 保存 source type,measured tree,`ValuePlan` identity 和 linear asset facts.
4. `OwnershipTransferPlan` 保存从递归 resource action 推导的 leaf path,variant guard chain,parent presence,transfer group 和 reverse pre-transfer cleanup.
5. `TerminalContract` 保存 close,abort,cancel 和 cleanup order.

`ProducerPlan` 还保存 Do local binding 到 descriptor import identity 的映射,以及按 ABI 顺序排列的 producer-entry 参数 role map. Source/sink 的本地变量名可以变化, 但每个外部 locator/member/signature 必须唯一匹配 descriptor. Producer-entry 参数则必须按已登记 role 顺序匹配, 即使多个参数的 Core type 相同也不能仅按类型放行.

Producer-entry role map 作为 `canonical.producer_entry_params` 存入 descriptor,每项记录语义 role、Do 参数名和 Core type. 它与 `ProducerInputPolicy` 分开,因为 entry 参数可能存在但不参与 source input policy,而 policy 本身也不能证明同类型 seed 的 ABI 顺序.

Producer input behavior 如 mode,count,batch 或 seed 应在 producer semantics 子结构中表达为有类型数据, 避免继续增加一组可同时为空的 route-specific optional fields. 该结构只描述已有静态 producer call forms, 不引入任意 source expression evaluator.

Scalar-list producer 的 runtime count 另外登记 control modes 10-14. 这些值保留为 cancellation/control input, 同时将输出 list length 规范化为已测最大值 3. 其余大于 maximum 的 count 仍在 payload construction 时 fail closed.

`PayloadLayout` 的 legacy scalar/record/list representation 在迁移期间可由 compatibility adapter 转入 `PayloadPlan`. 新 route 只构造 canonical measured form. `measured_payload` 与 `.measured` 标记必须最终收敛到一个类型安全的表示, 让不完整状态无法进入 validator.

## 7. 递归推导规则

Normalizer 同步遍历 `AbiType`, measured tree 和 `ValuePlan` node path.

- 每个 node 必须匹配 type kind,child count,field/case identity,layout size/alignment,offset,Core words 和 indirect facts.
- tuple/record 按 measured child 映射, 不从 source 字段顺序猜 measured ordinal.
- option/result/named variant 按 measured case name/tag 推导 guard. Payloadless case 不产生 resource leaf, 但保留 source case index 与 measured child ordinal 的映射.
- list/map 从 measured allocation/free actions 推导 backing span 和 stride. 每个 resource occurrence 保持独立 cleanup entry.
- resource leaf 必须匹配 registered resource action 的 type,path 和 drop import. Borrow mode 只有在 route capability 与 ABI/lifecycle gate 均确认后才能准入.
- layout overlap,indirect slot,depth,length 和 arithmetic bounds 在 contract construction 期间验证.

Ownership bits,canonical handle zero semantics,complete-write transfer commit 和 pre-transfer reverse cleanup 继续由 shared contract invariant 表达. Variant cleanup 只遍历当前 active arm. Unknown tag 在 payload access 和 sink write 前 trap.

## 8. Admission 与错误路径

Generic analyzer 从 registered descriptor 读取 source/sink capability, 并检查 Do source 只使用该 capability 声明的 call/member/argument form. Descriptor hash 必须与 `ValuePlan.descriptor` identity 相同.

Host import 的 Do local binding 名称不是外部 ABI identity. Analyzer 按 locator/member 和完整 signature 解析 alias, 拒绝重复或缺失 binding, 并将实际 local name 用于 source-call 解析. Producer-entry 参数按 descriptor view 中的有序 role map 校验名称、类型和位置. 若同类型 seed 参数发生换序, 必须在 WAT emission 前拒绝, 避免与固定 WIT export/template 参数映射错位.

缺失 measurement,source/measured path drift,未知 resource action,重复 ownership path,cleanup ledger mismatch,越界 span,无效 variant tag mapping 或未支持的 producer input form 均在 WAT emission 前返回 typed error. 现有用户可见诊断优先沿用既有 error mapping.

## 9. Producer 输出构造事实

Measured payload 只描述 ABI 类型和布局,不能说明 source result 应写入哪个字段,列表应重复调用 source 几次,或普通标量字段的值如何生成. `ProducerPlan` 因此必须携带由 descriptor 提供的递归 `OutputConstruction`.

该树只表达数据,不编码某个 payload 类型的 WAT 算法. 支持的节点包括 source call, producer-entry parameter, typed literal, generated index 与受限整数运算, record/tuple children, 指定 variant case, 以及带长度表达式和 element 子树的 list. Source call 只能引用已解析的 source binding,参数数目和 Core 类型必须匹配其签名. 容器 children 按字段名,tuple ordinal 或 case identity 对齐 `AbiType`, measured tree 和 `ValuePlan`.

List 节点的长度必须由固定值,登记的 runtime count,登记的 batch length 或有界表达式给出,并受对应 allocation limit 约束. Generated index 的算术在写入前验证范围. Variant 只可选择已测量 case,并保留 tag 与 payload 的一致性. 缺失节点,多余节点,不匹配的 source result,越界 count 或不安全的算术在 WAT emission 前拒绝.

Generic emitter 递归执行同一棵构造树,并将资源 source call 与已规范化 ownership path 关联. 每个结果先写入 payload,再登记 acquired ownership. 构造失败时按 lifecycle IR 的 reverse cleanup 释放已创建的资源和 backing allocation. Legacy route 的旧 metadata 只能在 analyzer 输入边界转换为这些通用节点,生产 WAT 路径不得依赖 shape-specific constructor.

## 10. Migration 与兼容验证

迁移按架构层分组, 由单一实施计划管理.

1. 先为 producer descriptor 建立数据驱动的 source/sink/input policy view, 保留现有 registry hash 和 route identity.
2. 将 ownership 推导扩展为共享的 `AbiType`/`ValuePlan` visitor, 覆盖现有 direct, mixed, pair, triple, nested, list, dynamic-list, batched-list, scalar-list 和 recursive variant resource routes.
3. 让以上 routes 经同一个 normalized contract,validator,lifecycle IR 和 payload WAT visitor.
4. 移除生产调用图中的 per-shape contract/ownership builder 分支. Legacy adapters 只作为输入兼容层保留到对应 route 完成切换, 不形成新的 type-specific lowering.
5. 以一个 conformance matrix 同时运行所有已准入 route, 并为新增 type composition 添加参数化 fixture, 不新建单类型 design.

兼容接受条件如下.

- 现有注册 route 的 WIT hash,canonical offsets/sizes/alignment,Core signature,WAT markers,error layer,resource drop counts 和 `ResourceTable` 状态保持已记录值.
- Source/sink local alias 在外部 locator/member/signature 相同且无重复时可准入. Producer-entry seed role 换序仍拒绝.
- 当前 recursive option-resource route 保持 `Some`, `None`, active-arm cleanup,unknown-tag trap 和 stale inactive payload 行为.
- Negative fixtures 继续证明 missing/mismatched facts 在 WAT emission 前拒绝.
- Component validation 与 Rust/Wasmtime lifecycle matrix 覆盖 ready,pending,sink error,cancel,early drop 和 repeat.
- ReleaseSmall,focused Zig suites,WASI/Component gates 和 repository harness 全部通过.

## 11. Review 重点

- Contract 是否仍藏有按具体 shape 分支的 optional fields 或 builder paths.
- `AbiType`, `MeasuredNode` 和 `ValuePlan` 是否各有唯一职责, 且没有重复保存可推导 layout/ownership facts.
- Descriptor 是否只声明 capability/evidence, 没有携带 emitter-specific algorithm.
- OutputConstruction 是否只包含受限 typed data,并且每个 accepted descriptor 都经过同一递归 validator 和 emitter.
- Recursive visitor 是否能正确处理 payloadless variant case,nested guard,list allocation,互斥 payload overlap 和 reverse cleanup.
- 所有现有 routes 是否能经同一执行路径验证, 还是只在测试中调用通用 helper.
- Borrowed resource,arbitrary producer expression 和 general async provider 的边界是否保持可判定且 fail closed.
