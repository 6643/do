(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 1))
  (func (;0;) (type 0) (param i32) (result i32)
    (local i32)
    local.get 0
    i32.const 42
    i32.eq
    local.set 1
    local.get 1
    return
  )
  (func (;1;) (type 1)
    i32.const 41
    call 0
    if ;; label = @1
    end
  )
)
