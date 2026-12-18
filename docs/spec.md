# do 语言规范入口 (spec v1)

本文是 `do` 语言规范入口, 不承载完整细则。完整规则、PEG、示例和运行时模型按职责拆到相邻扁平文档, 避免 `spec.md` 继续堆叠成单个不可读大文件。

## 0. 文档分工

1. `docs/spec.md`: 规范入口、阅读路径、核心边界和维护规则。
2. `docs/spec_rules.md`: 语义规则、静态约束、运行时边界、诊断和测试约定。
3. `docs/grammar.peg`: parser 可执行 PEG, 包括词法 token 形态和主文法。
4. `docs/spec_examples.md`: 正例、反例、推荐写法和回归提取素材。
5. `docs/syntax/`: 按功能拆分的语法速查, 只展示当前正确语法。
6. `docs/memory.md`: GC-first 生命周期、值语义和外部资源边界.
7. `docs/design/2026-08-11-gc-first-memory-decision.md`: GC-first v1 决策及当前 GC 实现证据.
8. `docs/design/2026-11-18-lexical-region-memory-decision.md`: 已被 GC-first 取代的历史 Region 方案.
9. `docs/memory_layout_structs.md`: 历史 ARC transition allocator block, managed object 和 layout table 的结构布局伪代码, 不是目标内存模型规范.
10. `docs/wit/wasi_p3_lowering.md`: 统一 `@host_func(locator, member, sig)` / WIT / component lowering 的 compiler-facing 合同和当前可验证产物。
11. `docs/wit/wasi_registry.json`: 当前已登记的 WIT target / record mirror registry, 供 manifest 校验和 component-plan 工具消费。
12. `docs/roadmap_status.md`: roadmap 项目的当前状态、证据、跳过原因和恢复条件。

## 1. 阅读路径

1. 查语法是否可解析: 先看 `docs/grammar.peg`, 再看 `docs/syntax/` 对应功能页。
2. 查语义是否允许: 看 `docs/spec_rules.md` 对应章节。
3. 查正反例: 看 `docs/spec_examples.md`。
4. 查目标内存生命周期和当前 GC 实现: 看 `docs/memory.md` 与 `docs/design/2026-08-11-gc-first-memory-decision.md`; 查被否决的历史 Region 方案看 `docs/design/2026-11-18-lexical-region-memory-decision.md`.
5. 查 `@host_func` / `@host_async_func` / WIT / component lowering 边界: 看 `docs/wit/wasi_p3_lowering.md`; 查当前已登记 target 和 record mirror 看 `docs/wit/wasi_registry.json`。
6. 查当前实现状态和暂跳过项: 看 `docs/roadmap_status.md`。
7. 查编译器模块边界: 流水线入口在 `src/build/lexer.zig` / `parser.zig` / `sema.zig` / `codegen_api.zig`; sema 域模块为 `sema_tokens` / `sema_shapes` / `sema_function_*` / `sema_structures` / `sema_type_checks` / `sema_imports` / `sema_control`; codegen 域模块以 `codegen_*` / `wat_*` 命名并保持单向依赖; 纯类型/布局 SSOT 在 `src/build/type_name.zig`; storage 指针与 payload/Tuple pack 的纯 WAT 在 `src/build/wat_storage.zig` / `src/build/wat_payload.zig` (见 `AGENTS.md` 与 `docs/start_here.md`)。
8. 改 parser 语法时, 同步 `docs/grammar.peg`、`docs/syntax/`、测试和必要的 `docs/spec_rules.md` 语义约束。
9. 改语义或静态约束时, 同步 `docs/spec_rules.md`、示例、测试和必要的 `docs/syntax/` 速查。

## 2. 规则索引

| 主题                                                        | 详细规则                            | 速查 / 示例                                                                                                                 |
| ----------------------------------------------------------- | ----------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| 分层模型                                                    | `docs/spec_rules.md` 第 1 章        | `docs/grammar.peg`, `docs/memory.md`, `docs/design/2026-08-11-gc-first-memory-decision.md`, `docs/memory_layout_structs.md` |
| 词法、命名、保留名                                          | `docs/spec_rules.md` 第 2 章        | `docs/grammar.peg`, `docs/syntax/README.md`                                                                                 |
| 模块、导入、可见性                                          | `docs/spec_rules.md` 第 3 章        | `docs/syntax/module.md`                                                                                                     |
| Host ABI / `@host_func` / `@host_async_func` / WIT lowering | `docs/spec_rules.md` 第 3, 13-14 章 | `docs/wit/wasi_p3_lowering.md`, `docs/wit/wasi_registry.json`                                                               |
| 类型、结构体、union、enum、error                            | `docs/spec_rules.md` 第 4 章        | `docs/syntax/type.md`, `docs/syntax/struct.md`, `docs/syntax/union.md`, `docs/syntax/enum.md`, `docs/syntax/error.md`       |
| 表达式、字面量、定型                                        | `docs/spec_rules.md` 第 5 章        | `docs/syntax/expression.md`, `docs/spec_examples.md`                                                                        |
| 绑定、赋值、作用域                                          | `docs/spec_rules.md` 第 6 章        | `docs/spec_examples.md`                                                                                                     |
| 函数、调用、重载、返回                                      | `docs/spec_rules.md` 第 7 章        | `docs/syntax/function.md`                                                                                                   |
| 泛型与接口约束                                              | `docs/spec_rules.md` 第 8 章        | `docs/syntax/generic.md`                                                                                                    |
| 判断族、类型收窄、core 数值函数                             | `docs/spec_rules.md` 第 9-10 章     | `docs/syntax/builtin.md`                                                                                                    |
| `@get/@set` 路径 primitive                                  | `docs/spec_rules.md` 第 11 章       | `docs/syntax/expression.md`, `docs/syntax/builtin.md`                                                                       |
| 控制流、`defer`、loop                                       | `docs/spec_rules.md` 第 12 章       | `docs/syntax/control.md`, `docs/syntax/loop.md`                                                                             |
| 编译期、入口、运行时边界                                    | `docs/spec_rules.md` 第 13 章       | `docs/syntax/entry-test.md`, `docs/memory.md`, `docs/design/2026-08-11-gc-first-memory-decision.md`                         |
| 标准库边界                                                  | `docs/spec_rules.md` 第 14 章       | `lib/*.do`, `docs/roadmap_status.md`                                                                                        |
| 测试声明模型                                                | `docs/spec_rules.md` 第 15 章       | `docs/syntax/entry-test.md`, `src/build/test/README.md`                                                                     |
| PEG 主文法说明                                              | `docs/spec_rules.md` 第 16 章       | `docs/grammar.peg`                                                                                                          |
| 诊断与测试约定                                              | `docs/spec_rules.md` 第 17 章       | `src/build/test/README.md`                                                                                                  |
| 非目标                                                      | `docs/spec_rules.md` 第 18 章       | `docs/roadmap_status.md`                                                                                                    |

## 3. v1 核心边界摘要

1. `PEG` 只定义可解析结构; 静态约束只承载需要类型、作用域、可见性或数据流信息的判断。
2. 运行层按 `builtin -> core -> std` 分层; 依赖只能向下。
3. `docs/grammar.peg` 是 parser 可执行文法单一来源; `spec.md` 和 `spec_rules.md` 不再内嵌完整 PEG。
4. `builtin` special form、core 路径 primitive 和 core 固定函数名都必须通过保留形态调用, 不参与普通函数声明、重载、遮蔽或 import alias。
5. `[T]` 是 core 连续存储 primitive; `text` 是源码文本基础类型, 语义要求有效 UTF-8。二者边界必须显式转换。
6. 普通 Do 对象由 Wasm GC 按可达性回收，词法块退出不释放普通对象；函数参数默认只读借用。普通赋值保持逻辑独立值，允许共享不可变存储和 COW；`@set` 作为表达式产生新逻辑值，作为语句只修改当前作用域中的可变变量，参数不能作为修改目标。外部 resource 必须显式 close/drop；详见 `docs/memory.md`.
7. `Error` 是编译器内部合成诊断/工具视图, 源码类型位不能直接写 `Error`。
8. union 只以内联平铺类型表达式出现; 源码没有顶层类型别名声明。返回位、字段、局部绑定、storage 元素、type args 和普通固定数据参数可写 union/nullable; 变参元素、函数类型和接口约束参数不接收 union/nullable。
9. 函数重载只按参数类型序列决议; 返回类型不参与重载身份。
10. `@get/@set` 只承载结构字段和 `[T]` storage 路径 primitive; `List/HashMap` 等高层集合由 `std` 或用户库提供普通函数。
11. `loop` 分为无限循环、集合循环、消费循环和字段反射循环; v1 不提供通用 iterator 协议。
12. `@host_func` 与 `@host_async_func` 的 WASI locator/member 形态声明的是 WIT binding, 不是普通 core Wasm import。前者只表示普通 WIT `func`（包括显式返回 `Future<T>` 的普通 future），后者只表示 WIT `async func`（源签名写 payload，调用结果暴露为 `Future<T>`）；旧 `@host` 与 `@host_sync_func` 不再接受。当前只开放已登记的 scalar/record/list<u8> 与少量 result-area wrapper 子集进入 lowering, 完整 component/resource/future/variant 支持仍后置。Wasm GC 不负责 WIT resource 的 close/drop 或 Component terminal cleanup；这些仍由 ABI contract 管理.
13. 顶层入口固定为 `start() { ... }`; 测试声明固定为 `test "name" { ... }`。
14. runtime trap / safety failure 与源码可见错误枚举分离; 越界、primitive safety failure 不通过 `Error` 或普通错误枚举返回。

## 4. 维护规则

1. 不在 `docs/spec.md` 继续堆叠详细规则; 新规则默认进入 `docs/spec_rules.md` 的对应章节。
2. 不在 `docs/spec_rules.md` 内嵌大段 parser PEG; parser 结构进入 `docs/grammar.peg`。
3. 不在 `docs/spec_rules.md` 内堆叠大量正反例; 示例和推荐写法进入 `docs/spec_examples.md`。
4. `docs/syntax/` 只放当前正确语法速查, 不放长篇设计争论。
5. 改语法、语义或实现时, 必须同步对应测试; parser/semantic/build 变更默认用 `./src/build/test/run_tests.sh` 验证。
6. 文档引用章节号时优先引用 `docs/spec_rules.md`, 因为 `docs/spec.md` 只是入口。
