# 模式匹配与解构

状态: `match` 的 Stage 0 parser 与 Wasm GC scalar lowering 已开始实现. 当前可编译子集和未实现设计分开说明. Union、enum 和错误声明见 [联合类型、枚举与错误](./union.md).

## `match` 分支结构

一个 `match` 先求值一次被匹配值, 再按源码顺序检查各分支. 无守卫分支写作 `pattern => body`. 有守卫分支写作 `pattern => bool_expr -> body`.

```do
match value {
    (x u8) => @gt(x, 10) -> handle_large(x)
    _ => handle_other(value)
}
```

`pattern => bool_expr` 是当前分支的内联谓词部分. 它在模式匹配成功、模式绑定就绪后求值, 必须返回 `bool`. `->` 表示谓词通过后执行分支体. 谓词为 false 时继续检查下一个分支. 第一个模式和谓词都成功的分支执行后, `match` 结束.

这里的 `->` 是 Match arm 的分支体分隔符. 它与函数签名中的返回类型箭头处于不同语法位置.

分支之间以换行分隔, 不写逗号. 单行分支体可直接写调用或控制转移语句. 多条语句使用块体.

## 模式形式

| 模式 | 含义 |
| --- | --- |
| `_` | 匹配任意值, 不创建绑定 |
| `(x u8)` | 匹配 `u8`, 并把值绑定为 `x` |
| `(1 \| 2 \| 3 u8)` | 匹配列出的 `u8` 值, 类型注解作用于全部备选值 |
| `(.{name, id: user_id} User)` | 匹配 `User`, 绑定 `name` 与 `id` |
| `FileNotFound` | 匹配错误枚举或值枚举的指定分支值 |
| `nil` | 匹配 nil 分支 |
| `Text(bytes)` | 匹配载荷枚举 case 并绑定载荷 |
| `Quit` | 匹配无载荷枚举 case |

括号内的类型模式沿用 Do 参数的类型顺序, 模式在前, 类型在后. 它在 union 中同时完成成员测试和局部绑定. 被匹配值已经是该类型时, 模式直接绑定其值.

`Text(bytes)` 的载荷类型来自载荷枚举声明. `FileNotFound` 匹配一个具体错误分支值. `(err FileError)` 则匹配整个 `FileError` 类型分支并绑定错误值.

## 结构体字段模式

结构体模式使用 `.{...}` 标出字段形状.

```do
(.{name, id: user_id} User)
```

`name` 把同名字段绑定到 `name`. `id: user_id` 把 `id` 字段绑定到 `user_id`. 模式只选择列出的直接字段, 其他字段不参与匹配. 未知字段、重复字段和重复绑定名都是错误.

大括号前的点作为结构体模式标记. 它与右值中的 `.{field = value}` 聚合构造共用形状标记, 具体含义由语法位置和内部分隔符决定. 模式使用 `:` 写字段到绑定名的映射, 构造仍使用 `=`.

保留点号的好处是字段模式能与现有的 `.{...}` 聚合记法形成视觉联系, 也能在赋值左侧区别于块体. 去掉点号会得到更短的 `{name, id}`, 解析器可依赖参数、`match` 或赋值左侧的位置识别模式, 但这种写法容易与 Do 块体和聚合构造混淆. `User{...}` 形式与构造器相似, 类型位置则和 Do 参数的“模式在前, 类型在后”顺序不一致. 本提案选择统一保留点号.

模式字段写实际字段名, 字段名本身不加点. 可选择的字段仍受当前模块字段可见性约束. 同模块可选择私有字段, 外部模块只能选择 public 字段. 例如私有字段 `token` 在其定义模块内写作 `.{token}`.

第一阶段只解构一层具名结构体字段. 嵌套字段模式、忽略其余字段的显式 `..` 语法和 Tuple 位置模式留待单独设计.

## 守卫和绑定作用域

```do
match result {
    (.{name, id: user_id} User) => @eq(name, "zhangsan") -> {
        show_user(user_id)
    }
    FileNotFound => report_missing()
    _ => report_other()
}
```

模式绑定在当前分支的谓词和分支体内可读, 离开分支后结束. 绑定遵守普通局部名的唯一性和遮蔽规则. 绑定是只读值, 与函数参数的读写语义一致. 谓词表达式和分支体也可以读取外围作用域中已有的名字.

模式先匹配, 谓词后执行. 字段读取只在相应类型或 case 已确认后发生. 带谓词的分支不计入穷尽覆盖, 因为谓词可能为 false.

## 具名谓词函数

具名函数可以在谓词位置复用.

```do
is_vip(user User) -> bool {
    return @gt(@get(user, .score), 10)
}

match value {
    is_vip -> println("VIP")
    _ => println("other")
}
```

在 `match value` 中, `is_vip` 的目标签名是 `(type_of(value)) -> bool`. 如果需要绑定整个值, 可以显式写类型 pattern.

```do
需要运行时环境值时, 谓词函数把环境写成显式后续参数. 谓词位置中的 `is_user_id(wanted_id)` 表示选择签名为 `(User, u32) -> bool` 的 `is_user_id`, 并把 `wanted_id` 绑定为环境参数. 当前分支的匹配值作为第一个参数传入.

```do
is_user_id(user User, wanted_id u32) -> bool {
    return @eq(@get(user, .id), wanted_id)
}

match value {
    is_user_id(wanted_id) -> println("found")
    _ => println("other")
}
```

具名谓词按目标参数类型解析. 重载候选不能唯一确定时报告调用歧义. 环境参数表达式在该分支被检查时从左到右求值一次.

## 语句型 `match`

语句型 `match` 用于控制流和副作用. 简单分支可以直接调用函数、`return`、`break` 或 `continue`.

```do
match result {
    (.{name} User) => @eq(name, "zhangsan") -> return 1
    FileNotFound => return 0
    _ => return -1
}
```

`return` 离开当前函数. `break` 和 `continue` 作用于词法上包围 `match` 的循环, 也可以使用循环标签. `match` 本身不创建函数边界或循环边界.

循环标签写在 `loop` 前一行.

```do
#outer
loop {
    match value {
        (x u8) => @eq(x, 0) -> continue #outer
        (x u8) => @gt(x, 10) -> break #outer
        _ => process(value)
    }
}
```

需要赋值、局部声明或多条动作时使用块体.

```do
match value {
    (x u8) => @gt(x, 10) -> {
        log_large(x)
        process(x)
    }
    _ => {}
}
```

## 值型 `match`

值型 `match` 可以出现在需要值的表达式位置. 每个可到达分支都产生一个值, 类型必须兼容.

```do
v = match value {
    (1 | 2 | 3 u8) => small(value)
    (x u8) => @gt(x, 10) -> big(x)
    _ => other(value)
}
```

值分支可以是单行表达式, 也可以是带尾值的块. 块中最后一个表达式是分支结果.

```do
v = match value {
    (x u8) => @gt(x, 10) -> {
        log_large(x)
        big(x)
    }
    _ => other(value)
}
```

值型 `match` 必须穷尽, 每条能够正常结束的分支都要产生一个兼容值. 语句型 `match` 也按穷尽规则处理. `_` 可覆盖开放值域. 有谓词的分支不覆盖对应模式的全部值域.

## 各位置的结构体解构

结构体解构在不同位置共享字段模式. 可匹配失败的模式只放在 `match` 分支中. 局部解构、函数参数、Lambda 参数和集合循环绑定要求类型已知且模式对该类型成立.

### 局部绑定和赋值

```do
.{name, id: user_id} = new_user()
consume(name, user_id)
```

右侧必须静态定型为一个结构体类型. 每个绑定名沿用普通赋值规则, 已有名字会更新, 未绑定名字会创建局部绑定. 右侧为 union 时先用 `match` 选中结构体成员.

### 函数参数

```do
get_name(.{name} User) -> text {
    return name
}
```

函数参数里的结构体模式需要显式类型, 因为类型属于函数签名. 解构字段成为只读参数绑定. 若函数体还需要完整 `User`, 则用普通 `user User` 参数绑定整个值, 再在函数体中读取或解构字段.

### Lambda 回调参数

```do
map(users, (.{name} User) => name)
```

Lambda 模式参数遵守现有回调 Lambda 的目标类型推导规则. 参数类型可省略的场景仍须由目标 `FuncType` 唯一提供具体结构体类型. Lambda 的其他位置限制保持不变.

### 集合循环绑定

```do
loop .{name, id: user_id}, index = users {
    consume(name, user_id, index)
}
```

循环源必须是 `[User]` 或其他可静态确认元素类型为 `User` 的连续序列. 每个元素都能按此模式解构. 若元素类型是 `User | nil` 这类 union, 先用普通元素绑定, 再在循环体中使用 `match`.

### 多返回值绑定

现有 `a, b = pair()` 按返回位顺序绑定多个结果, 不使用结构体字段模式. Tuple 的命名或位置解构不由本设计隐式加入.

## `@set` 选择和多字段更新

`@set(target, path..., value)` 保留有序路径链. 普通索引和字段段表示逐层访问. selector 可在当前位置的一层 `[T]` 上选择多个索引, 或在一个 struct 上选择多个直接字段. updater 为选中的目标生成新值.

```do
// 选择同一集合中的多个索引
@set(users, .{0, 1}, update_user)

// 按具名谓词选择元素
@set(users, is_vip, update_user)

// 按具名谓词选择元素, 再更新一个字段
@set(users, is_vip, .count, (count u32) => @add(count, 1))

// 按带显式环境的具名谓词选择元素
@set(users, is_user_id(wanted_id), update_user)
```

当当前位置是 `[T]` 时, `.{i, j}` 是多索引 selector. 当当前位置是 struct 时, `.{count, age}` 是多个直接字段的 selector. 普通扁平路径 `@set(matrix, 0, 1, value)` 仍表示两层嵌套索引. 索引 selector 按书写顺序选中元素, 谓词 selector 按集合顺序检查每个元素.

同一 struct 的多个直接字段可以作为一组更新. projection 写在 updater 前面, Lambda 参数按字段投影的书写顺序接收旧值. updater 返回按字段名对应的部分更新.

```do
@set(users, is_vip, .{count, age}, (count u32, age u8) => {
    next_count u32 = @add(count, 1)
    next_age u8 = @add(age, 1)
    return .{count: next_count, age: next_age}
})
```

`.{count, age}` 从每个选中 `User` 读取两个旧字段. 返回的 `.{count: next_count, age: next_age}` 是 updater 位置专用的部分更新值. 返回字段按名字对应, 未列出的字段从旧 `User` 保留. 两个新值可以在同一 updater 中互相依赖. 返回字段名同时避免把 Tuple 返回顺序误当作字段对应关系.

深层批量更新和多个不同路径的原子更新留待后续设计.

## 穷尽性

- Union 的 `match` 覆盖每个静态成员类型以及 `nil` 分支.
- 载荷枚举的 `match` 覆盖每个 case. 不同 case 的载荷类型相同时仍按 case 区分.
- 错误枚举和值枚举可以按已声明分支值覆盖.
- 结构体字段模式在显式类型成员成立后不可失败, 因为字段集合由类型声明固定.
- 数字、文本、其他开放值域和带任意谓词的模式需要 `_` 才能穷尽.
- 无守卫的不可失败模式之后, 后续分支不可达.

## 与 union 和错误的关系

`match` 按显式 union 成员、enum case、错误分支值和 nil 进行检查. 它不依赖通用 `Error` 返回类型. `Error` 仍是编译器内部诊断/工具视图, 普通错误 API 使用具体错误枚举和 union, 见 [联合类型、枚举与错误](./union.md).

## 当前实现边界

当前 Stage 0 parser 接受语句型和表达式型 `match`, 分支使用 `pattern => body`, `pattern => bool_expr -> body`, 或 `predicate(env...) -> body`. GC sync lowering 目前覆盖局部标量 subject 的数字/布尔字面量、`_`、值枚举分支、`(name Type)` 标量类型模式、标量 union 的 nil 分支和单标量 error-enum union 分支. 具名谓词支持普通 bool 函数及显式环境参数, 但不能与单独的类型绑定 pattern 组合. 值型 `match` 需要结果类型上下文.

当前不支持结构体字段解构、载荷枚举 payload 绑定、`1 | 2` 多字面量模式、任意 subject 表达式、穷尽性与 unreachable 检查. Pattern 与 branch 的 parser token span 结构已共享, 但 parser 接受不代表所有 pattern 都可进入语义分析或 codegen.

`@set(target, .{i, j}, value)` 当前支持已绑定 `[T]` scalar local 上的非空、非负十进制字面量索引列表, updater value 求值一次, 依次写入副本并返回新列表. 越界由 `array.set` 的运行时 trap 处理; 当 target 是直接聚合字面量时, sema 对每个 selector 索引做编译期检查, 但该 target 暂未进入 GC sync codegen. 当前不支持字段 selector、predicate selector、混合多路径 selector 或深层批量路径. 单索引 `@set(target, index, value)` 与现有字段/嵌套路径 lowering 仍可用.

结构体模式、函数和 lambda 参数解构、集合循环解构、`@set` 字段投影、predicate selector 和深层批量更新仍是设计方向, 不属于当前可编译子集. 当前 union 收窄仍可通过 `if @is(value, Type)` 完成, 见 [联合类型、枚举与错误](./union.md).
