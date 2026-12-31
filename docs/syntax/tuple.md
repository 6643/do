# Tuple 位置解构

状态: 部分实现. 显式类型的浅层 Tuple 标量槽位解构已进入语法和 GC 同步后端. 托管槽位、嵌套 Tuple、结构体槽位、跳过槽位和已有变量重赋值尚未实现.

## 声明式解构

```do
.{red, green, blue} Tuple<u8, u8, u8> = if dark .{95, 17, 17} else .{95, 17, 225}
```

左侧按位置给 Tuple 的直接元素命名. 第 0 个元素绑定到 `red`, 第 1 个绑定到 `green`, 第 2 个绑定到 `blue`. `Tuple<u8, u8, u8>` 是整组绑定的显式类型注解, 绑定名数量必须等于 Tuple arity, 每个槽位按对应的元素类型检查.

当前解构支持数值、`bool` 和 value-enum 标量槽位. 右侧支持 Tuple 位置字面量、先由支持的值 `if` 初始化的同类型 Tuple 局部值, 以及两边都符合该 Tuple 类型的值 `if`. 绑定表达式和条件只求值一次, Tuple 字面量元素按从左到右顺序求值. 该语法产生一个 Tuple 值, 不会把它解释成函数多返回值.

## 与现有 Tuple 用法的关系

不使用位置解构时, 可以先绑定 Tuple, 再按编译期索引读取元素.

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

多返回值赋值继续使用逗号分隔的左值, 例如 `a, b = pair()`. Tuple 解构使用 `.{...} Tuple<...>` 绑定一个有序 Tuple 值, 两种语法表达不同的数据形态.

## 当前边界

Tuple 解构需要显式 `Tuple<...>` 类型, 并且声明所有直接槽位. `_` 跳过槽位、嵌套 Tuple、`text` 或 `[T]` 等托管槽位、具名结构体槽位和重新赋值尚未支持. 重新声明已有名字会触发 `DuplicateLocalBinding`.

构造和读取规则见 [类型](./type.md), 值 `if` 规则见 [控制](./control.md), 可执行语法见 [PEG](../grammar.peg).
