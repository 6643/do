(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func (param i32)))
  (type (;2;) (func))
  (import "wasi_snapshot_preview1" "fd_close" (func (;0;) (type 0) (param i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func (;1;) (type 1) (param i32)))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 2))
  (func (;2;) (type 2)
    i32.const 0
    call 1
  )
  (func (;3;) (type 0) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add
    return
  )
  (func (;4;) (type 0) (param i32) (result i32)
    local.get 0
    return
  )
)
