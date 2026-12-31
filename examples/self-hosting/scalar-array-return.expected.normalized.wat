(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (type (;2;) (func (param i32 i32) (result i32)))
  (type (;3;) (array (mut i8)))
  (type (;4;) (func (param i32 i32) (result (ref null 3))))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 0))
  (func (;0;) (type 1)
    i32.const 0
    call 1
    drop
  )
  (func (;1;) (type 0) (param i32) (result i32)
    local.get 0
    return
  )
  (func (;2;) (type 4) (param i32 i32) (result (ref null 3))
    (local (ref null 3) i32 i32 (ref null 3) i32)
    i32.const 0
    array.new_default 3
    local.set 2
    i32.const 0
    local.set 3
    block ;; label = @1
      loop ;; label = @2
        local.get 3
        local.get 1
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 0
        local.get 3
        i32.add
        i32.load8_u
        local.set 4
        local.get 2
        ref.as_non_null
        array.len
        local.set 6
        local.get 6
        i32.const 1
        i32.add
        array.new_default 3
        local.set 5
        local.get 5
        i32.const 0
        local.get 2
        ref.as_non_null
        i32.const 0
        local.get 6
        array.copy 3 3
        local.get 5
        local.get 6
        local.get 4
        array.set 3
        local.get 5
        local.set 2
        local.get 3
        i32.const 1
        i32.add
        local.set 3
        br 0 (;@2;)
      end
    end
    local.get 2
    return
  )
)
