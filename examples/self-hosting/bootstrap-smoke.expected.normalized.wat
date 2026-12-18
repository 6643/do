(module
  (type $do_u8 (;0;) (array (mut i8)))
  (type (;1;) (func (param i32)))
  (type (;2;) (func (param i32) (result i32)))
  (type (;3;) (func))
  (import "wasi_snapshot_preview1" "proc_exit" (func $proc_exit (;0;) (type 1) (param i32)))
  (memory (;0;) 1)
  (export "memory" (memory 0))
  (export "_start" (func $_start))
  (func $helper (;1;) (type 2) (param $value i32) (result i32)
    local.get $value
    i32.const 1
    i32.add
  )
  (func $_start (;2;) (type 3)
    (local $values (ref null $do_u8)) (local $byte i32) (local $result i32)
    i32.const 1
    array.new_default $do_u8
    local.set $values
    local.get $values
    ref.as_non_null
    i32.const 0
    i32.const 65
    array.set $do_u8
    local.get $values
    ref.as_non_null
    i32.const 0
    array.get_u $do_u8
    local.set $byte
    i32.const 41
    call $helper
    local.set $result
    local.get $result
    i32.const 42
    i32.eq
    if ;; label = @1
      i32.const 0
      call $proc_exit
    end
  )
)
