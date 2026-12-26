# Tuple 位置解构

状态: 设计提案. `Tuple<T0, T1, ...>` 类型、位置构造、`@get` 和 Tuple 值 `if` 已有实现. 下面的左值位置解构尚未实现.

## 声明式解构

```do
.{red, green, blue} Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
```

左侧按位置给 Tuple 的直接元素命名. 第 0 个元素绑定到 `red`, 第 1 个绑定到 `green`, 第 2 个绑定到 `blue`. `Tuple<u8, u8, u8>` 作为整组绑定的类型注解, 因此绑定名数量必须等于 Tuple arity, 每个槽位按对应的元素类型检查.

右侧是一个 Tuple 值表达式. `if` 的两个分支都必须生成相同的 Tuple 类型和 arity. 条件与分支表达式各求值一次, 不会把一个 Tuple 值当作多个函数返回值.

## 与现有 Tuple 用法的关系

当前可用的写法先绑定 Tuple, 再按字面量索引读取元素.

```do
colors Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
red u8 = @get(colors, 0)
green u8 = @get(colors, 1)
blue u8 = @get(colors, 2)
```

位置构造也可以显式写出 Tuple 类型.

```do
colors Tuple<u8, u8, u8> = Tuple<u8, u8, u8>{95, 17, 225}
```

多返回值赋值继续使用逗号分隔的左值, 例如 `a, b = pair()`. Tuple 解构使用 `.{...} Tuple<...>` 作为一个有序值的绑定形式, 两种语法表达不同的数据形态.

## 第一阶段边界

本提案先覆盖带显式 Tuple 类型的声明式、浅层、全分量位置绑定. 重新赋值、跳过元素、嵌套 Tuple 模式以及省略类型注解的推导规则需要单独确定.

当前编译器尚不接受开头示例. 已用 Stage 0 试编译, 目前在右侧 `if` 表达式报告 `MultiReturnInSingleValuePosition`. 现有 Tuple 构造、读取和 `if` 值表达式见 [类型](./type.md) 与 [控制](./control.md).
