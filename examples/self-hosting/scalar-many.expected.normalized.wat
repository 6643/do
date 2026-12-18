(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (type (;2;) (func (param i32 i32) (result i32)))
  (type (;3;) (func (param i32 i32 i32) (result i32)))
  (type (;4;) (func (result i32 i32)))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 0))
  (func (;0;) (type 1)
    (local i32)
    i32.const 0
    local.set 0
    i32.const 40
    call 3
    drop
  )
  (func (;1;) (type 0) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add
    return
  )
  (func (;2;) (type 0) (param i32) (result i32)
    local.get 0
    return
  )
  (func (;3;) (type 0) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add
    return
  )
  (func (;4;) (type 2) (param i32 i32) (result i32)
    local.get 0
    local.get 1
    i32.add
    return
  )
  (func (;5;) (type 3) (param i32 i32 i32) (result i32)
    local.get 2
    return
  )
  (func (;6;) (type 4) (result i32 i32)
    i32.const 7
    i32.const 1
    return
  )
)
