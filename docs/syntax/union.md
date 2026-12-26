# 联合类型、枚举与错误

Do 用平铺 union 表达同一个值可取的不同类型, 用 enum 表达有名字的分支集合. 错误枚举是专门的 enum 声明形式, 通常作为 union 的错误分支返回.

## 联合类型

源码没有顶层类型别名声明. 需要 union 时, 直接在返回位、字段、局部绑定、普通固定数据参数、storage 元素或 type args 中写平铺 union.

```do
// nullable union
user User | nil = nil
name text | nil = nil

// value or error
read_file(path text) -> [u8] | FileError {
    return FileNotFound
}

// multiple possible errors
load_config(path text) -> [u8] | FileError | ParseError | nil {
    return nil
}
```

普通固定数据参数可以写 union 或 nullable. 变参元素、函数类型约束参数、lambda 参数和接口约束参数不能写 union 或 nullable. `F | nil` 不能表达可选回调.

Union 分支按类型组成. 重复类型分支非法, 也没有顶层 union alias. `T | E` 要求 `T` 与 `E` 是不同类型. 如果两个语义分支需要相同载荷类型, 当前 Do 普通源码没有通用 `Result<T, E>` 替代形式.

对于具体载荷类型, 可以自行定义两个不同 case 的载荷枚举来保留分支身份.

```do
LookupOutcome = Found(User) | Rejected(User)
```

载荷枚举目前不支持泛型声明, 所以这不能替代通用的 `Result<T, E>`.

## 枚举

### 值枚举

值枚举由整数 carrier 和具名分支值组成. 每个分支必须显式指定 carrier 值.

```do
OrderStatus i32 = OrderCreated(1) | OrderPaid(2) | OrderClosed(3)
ByteKind u8 = ByteSpace(1) | ByteDigit(2) | ByteLetter(3)

status OrderStatus = OrderCreated
is_paid(status OrderStatus) -> bool {
    return @eq(status, OrderPaid)
}
```

值枚举分支用 `@eq/@ne` 精确比较. `@is` 判断类型, 不判断值枚举的具体分支. Enum 没有隐式默认值, carrier 的 `0` 也不构成默认值.

值枚举类型和分支都可以是 private. 声明 private 类型或 private 分支时在声明名上加点, 使用时写实际名字.

```do
.InternalStatus u8 = Ready(1) | .Hidden(2)

status InternalStatus = Ready
hidden InternalStatus = Hidden
```

Public enum 分支值是顶层值名, 必须全局无冲突. private 分支只能在定义模块中使用.

### 载荷枚举

载荷枚举是带 tag 的具名分支集合, 不是 union alias. 分支可不带载荷, 也可带一个载荷类型.

```do
Message = Quit | Text([u8]) | Binary([u8]) | TcpAddr(IpSocketAddress)

m Message = Quit
bytes [u8] = "hi"
m = Text(bytes)
```

载荷枚举分支按名字区分, 即使多个分支的 payload 类型相同也不会合并. 载荷分支构造写 `Case(value)`, 无载荷分支直接写 `Case`. 同一声明不能混用载荷枚举和带整数值的值枚举形式.

```do
if @is(m, Text) {
    text_bytes [u8] = m
    _ = text_bytes
}
```

`@is(m, Text)` 按载荷枚举的 case tag 判别. 在 true 分支中, `m` 收窄为该 case 的 payload 类型. 不支持裸类型分支、值约束分支或多 payload case. `match` 当前支持范围与未实现边界见 [模式匹配与解构](./match.md).

### 错误枚举

错误枚举是 public enum 的专门声明形式. 类型名必须以 `Error` 结尾, 分支使用裸的 UpperIdent 名称.

```do
FileError error = FileNotFound | FilePermissionDenied | FileClosed
ParseError error = ParseEmpty | ParseInvalid
```

错误枚举本身不带 payload. 不支持 private error enum. 需要领域错误时, 定义具体错误枚举, 不依赖全局错误类型.

## 错误返回

函数把领域错误类型作为普通 union 分支返回. Nil-success 使用 `E | nil`, value-success 使用 `T | E`.

```do
read_file(path text) -> [u8] | FileError {
    return FileNotFound
}

parse(input text) -> i32 | ParseError {
    return ParseInvalid
}

load(path text) -> [u8] | FileError | nil {
    return nil
}
```

调用方可以保留完整 union 值, 再按类型收窄.

```do
result [u8] | FileError = read_file("a.txt")

if @is(result, FileError) {
    return result
}

if @is(result, [u8]) {
    return result
}
```

当可失败操作组合出多个错误来源时, 可以在返回类型中显式列出各错误枚举, 例如 `T | FileError | ParseError`. 若模块要提供更稳定的单一错误边界, 应定义自己的领域错误 enum 并显式映射各来源.

Do 没有可在源码返回位使用的 universal `Error` carrier. `Error` 是编译器内部的诊断/工具聚合视图, 聚合当前可达模块中的 public error enum 类型, 不能作为源码类型或函数返回类型. Runtime trap 和 primitive safety failure 也不经由 `Error` 或普通错误枚举返回.

`Result<T, E>` 只用于已登记的私有 WIT/ABI 兼容形态, 不是普通 Do API. 普通 Do 函数返回位遵循 `ValueTypeExpr`, 所以 nullable error result 写成 `E | nil`. `@host_func` 签名另有 WIT 专用 grammar, 允许为 WIT result 写 `nil | E`.

## Union 分支判断与收窄

`@is(value, Type)` 用于类型分支. true 分支中原变量收窄为目标类型. 目标必须是静态 union 中实际存在且构成收窄的单个类型.

```do
if @is(result, FileError) {
    err FileError = result
    return err
}
```

Nil 是值分支, 用 `@eq/@ne` 判断. 当静态 union 只有一个非 nil 分支时, 条件可将非 nil 路径收窄为该类型.

```do
if @eq(user, nil) return nil
return user
```

`@is(value, A | B)` 目标集合暂不支持. `@and/@or/@not` 复合条件不传播类型收窄. `@eq(value, EnumBranch)` 只比较分支值, 不证明整个 enum 类型.

## 支持边界

- Union/nullable 可出现在返回位、字段、局部绑定、普通固定数据参数、storage 元素和 type args.
- Union 局部和单值 union 返回使用统一 payload + tag lowering.
- 未收窄的 union 不能隐式当作某个 payload 类型使用.
- 当前不支持 `@is(value, A | B)`、复合条件收窄或通用 union destructuring.
- 当前 payload enum 不支持 `match` 语法. 类型分支用 `@is`, 值枚举分支用 `@eq/@ne`. `match` 和解构设计提案见 [模式匹配与解构](./match.md).
