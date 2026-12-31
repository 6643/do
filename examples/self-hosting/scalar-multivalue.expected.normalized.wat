(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (type (;2;) (func (param i32 i32) (result i32)))
  (type (;3;) (func (param i32) (result i32 i32)))
  (type (;4;) (func (param i32 i32)))
  (type (;5;) (array (mut i8)))
  (memory (;0;) 0)
  (export "memory" (memory 0))
  (export "_start" (func 0))
  (func (;0;) (type 1)
    i32.const 7
    call 1
    drop
  )
  (func (;1;) (type 0) (param i32) (result i32)
    local.get 0
    return
  )
  (func (;2;) (type 3) (param i32) (result i32 i32)
    i32.const 7
    i32.const 1
    return
  )
  (func (;3;) (type 2) (param i32 i32) (result i32)
    local.get 0
    local.get 1
    i32.add
    return
  )
  (func (;4;) (type 4) (param i32 i32)
    (local (ref null 5) i32 i32 i32 i32)
    i32.const 65
    i32.const 10
    i32.const 34
    i32.const 92
    i32.const 9
    i32.const 13
    i32.const 48
    i32.const 49
    i32.const 50
    i32.const 51
    i32.const 52
    i32.const 53
    i32.const 54
    i32.const 55
    i32.const 56
    i32.const 57
    i32.const 97
    i32.const 98
    i32.const 99
    i32.const 100
    i32.const 101
    i32.const 102
    i32.const 103
    i32.const 104
    i32.const 105
    i32.const 106
    i32.const 107
    i32.const 108
    i32.const 109
    i32.const 110
    i32.const 111
    i32.const 112
    array.new_fixed 5 32
    local.set 2
    local.get 0
    i32.const 1
    i32.eq
    if ;; label = @1
      i32.const 115
      i32.const 104
      i32.const 111
      i32.const 114
      i32.const 116
      array.new_fixed 5 5
      local.set 2
    end
    local.get 1
    i32.const 2
    i32.eq
    if ;; label = @1
      i32.const 109
      i32.const 101
      i32.const 100
      i32.const 105
      i32.const 117
      i32.const 109
      array.new_fixed 5 6
      local.set 2
    end
    local.get 0
    i32.const 3
    i32.eq
    if ;; label = @1
      i32.const 108
      i32.const 111
      i32.const 110
      i32.const 103
      array.new_fixed 5 4
      local.set 2
    end
    i32.const 0
    local.set 3
    i32.const 0
    local.set 4
    i32.const 0
    local.set 5
    i32.const 0
    local.set 6
    i32.const 7
    call 2
    local.set 6
    local.set 5
    local.get 5
    drop
    local.get 6
    drop
  )
)
