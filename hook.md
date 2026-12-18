```do
fib(n i32) -> i32 {
	if le(n, 1) return n
	return fib(n-1) + fib(n-2)
}

start{
    n i32 = 123
    fib(n) a {
        print(n, a)
    }
    fib(n)

    add(n, a i32) result {
        print("add", n, a, result)
    }
}


```
