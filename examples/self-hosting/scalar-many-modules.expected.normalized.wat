(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (type (;2;) (func (param i32 i32) (result i32)))
  (type (;3;) (func (param i32)))
  (type (;4;) (func (param i32 i32) (result i32)))
  (type (;5;) (func (param i32 i32 i32 i32) (result i32)))
  (type (;6;) (func (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
  (type (;7;) (func (param i32 i32)))
  (type (;8;) (array (mut i8)))
  (import "wasi_snapshot_preview1" "proc_exit" (func (;0;) (type 3) (param i32)))
  (import "wasi_snapshot_preview1" "args_sizes_get" (func (;1;) (type 4) (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "args_get" (func (;2;) (type 4) (param i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "path_open" (func (;3;) (type 6) (param i32 i32 i32 i32 i32 i64 i64 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_read" (func (;4;) (type 5) (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write" (func (;5;) (type 5) (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_close" (func (;6;) (type 0) (param i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit" (func (;7;) (type 3) (param i32)))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 9))
  (func (;8;) (type 0) (param i32) (result i32)
    local.get 0
    return
  )
  (func (;9;) (type 1)
    i32.const 40
    call 10
    drop
  )
  (func (;10;) (type 0) (param i32) (result i32)
    local.get 0
    i32.const 1
    i32.add
    return
  )
  (func (;11;) (type 7) (param i32 i32)
    (local (ref null 8))
    i32.const 65
    array.new_fixed 8 1
    local.set 2
  )
)
