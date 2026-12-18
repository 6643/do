(module
  (type (;0;) (array (mut i8)))
  (type (;1;) (func (param i32)))
  (type (;2;) (func (param i32) (result i32)))
  (type (;3;) (func))
  (import "wasi_snapshot_preview1" "proc_exit" (func (;0;) (type 1) (param i32)))
  (memory (;0;) 1)
  (export "memory" (memory 0))
  (export "_start" (func 2))
  (func (;1;) (type 2) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add
  )
  (func (;2;) (type 3)
    (local (ref null 0) i32 i32)
    i32.const 1
    array.new_default 0
    local.set 0
    local.get 0
    ref.as_non_null
    i32.const 0
    i32.const 65
    array.set 0
    local.get 0
    ref.as_non_null
    i32.const 0
    array.get_u 0
    local.set 1
    i32.const 41
    call 1
    local.set 2
    local.get 2
    i32.const 42
    i32.eq
    if ;; label = @1
      i32.const 0
      call 0
    end
  )
)
