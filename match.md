```do
match v {
  (.{count: c, done: flag } Item) => @and(@gt(c, 10), @eq(flag, false)) => @println("Item"),
  (1 | 2 | 3 u8) =>  @println("u8, 1 | 2 | 3"),
  (x u8) => @gt(x, 10) => @println("u8"),
  _ => @println("???"),
}


User{
    id u32
    name text
    age u8
}


.{name} = new_user(...)
println(name)

.{name: name2} = new_user(...)
println(name2)

get_name(.{name} User)-> text{
    return name
}

match value{
    (.{name, id} User): @eq(name, "zhangsan") => println("zhangsan id: ", id)
    _ => nil
}

match result {
    (.{name, id} User) => {
        println(name, id)
    }
    FileNotFound => {
        println("missing")
    }
    nil => {}
}



v = match value {
    (1 | 2 | 3 u8) => s(value)
    (x u8) if @gt(x, 10) => big(10)
    _ => abc()
}

v = match value {
    (x u8) if @gt(x, 10) => {
        log_large(x)
        big(x)
    }
    _ => abc()
}


@set(users, is_vip, .{name, age}, (count u32, age u8)->{
   c = @add(count, 1))
   a = @add(age, 1)
   return .{c, a}
})



```
