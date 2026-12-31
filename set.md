```do
set(users, .{0, 1}, (item){
  c = get(item, .count) + 1
  level = match c {
    x => gt(x, 100) => 3,
    x => gt(x, 50)  => 2,
    _               => 1,
  }
  return .{count: c, level: level }
})

```

```do
set(users, .{0, 1}, (.{count, total} User) -> {
  count = @add(count, 1)
  total = @add(total, count, 10)
  return count, total
})
```

```do
set(users, (.{id} User) => @eq(id, 10), .{
  count: c => @add(c, 1),
  done: true
})
```

```do
set(users, 1, .{
  count: c => c + 1,
  done: true
})

set(users, 1, (.{count} User) => .{
    count: count + 1,
    done:  @eq(count, 0)
})


```

find_all(items, (.{count} item) => @eq(count, 0))
find_first(items, (.{count} item) => @eq(count, 0))
find_last(items, (.{count} item) => @eq(count, 0))
