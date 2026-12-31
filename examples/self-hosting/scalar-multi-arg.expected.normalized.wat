(module
  (type (;0;) (func (param i32) (result i32)))
  (type (;1;) (func))
  (type (;2;) (func (param i32 i32) (result i32)))
  (type (;3;) (func (param i32 i32 i32) (result i32)))
  (type (;4;) (func (param i32 i32 i32 i32) (result i32)))
  (type (;5;) (func (param i32 i32 i32 i32 i32) (result i32)))
  (type (;6;) (func (param i32 i32 i32 i32 i32 i32) (result i32)))
  (type (;7;) (func (param i32 i32 i32 i32 i32 i32 i32) (result i32)))
  (type (;8;) (func (param i32 i32 i32) (result i32 i32)))
  (type (;9;) (func (param i32 i32 i32 i32 i32 i32 i32) (result i32 i32 i32)))
  (type (;10;) (func (param i32 i32)))
  (type (;11;) (func (param i32 i32 i32 i32)))
  (type (;12;) (array (mut i8)))
  (type (;13;) (func (param i32 i32 i32 i32 (ref null 12)) (result i32)))
  (type (;14;) (func (param i32 i32 (ref null 12)) (result i32 i32)))
  (type (;15;) (func (param i32 i32) (result (ref null 12))))
  (type (;16;) (func (param i32 i32 i32 i32 i32) (result (ref null 12) i32)))
  (type (;17;) (func (param i32 i32 i32) (result (ref null 12))))
  (type (;18;) (func (param i32 i32 i32 i32 i32) (result (ref null 12))))
  (type (;19;) (func (param (ref null 12) (ref null 12) i32 i32 i32) (result i32 i32)))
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
  (func (;2;) (type 10) (param i32 i32)
    (local (ref null 12) i32 i32 i32 i32)
    i32.const 120
    array.new_fixed 12 1
    local.set 2
    i32.const 0
    local.set 3
    i32.const 0
    local.set 4
    local.get 0
    i32.const 7
    local.get 1
    call 3
    local.set 4
    local.set 3
    i32.const 0
    local.set 5
    i32.const 0
    local.set 6
    local.get 0
    i32.const 7
    local.get 2
    call 4
    local.set 6
    local.set 5
  )
  (func (;3;) (type 8) (param i32 i32 i32) (result i32 i32)
    i32.const 0
    i32.const 0
    return
  )
  (func (;4;) (type 14) (param i32 i32 (ref null 12)) (result i32 i32)
    i32.const 0
    i32.const 0
    return
  )
  (func (;5;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    i32.const 1310720
    i32.add
    local.set 3
    local.get 3
    i32.const 256
    local.get 1
    i32.mul
    i32.add
    local.set 3
    local.get 3
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    return
  )
  (func (;6;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    local.get 1
    local.get 2
    call 5
    local.set 3
    local.get 3
    i32.load
    return
  )
  (func (;7;) (type 11) (param i32 i32 i32 i32)
    (local i32)
    local.get 0
    i32.const 1310720
    i32.add
    local.set 4
    local.get 4
    i32.const 256
    local.get 1
    i32.mul
    i32.add
    local.set 4
    local.get 4
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    local.get 3
    i32.store
  )
  (func (;8;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    i32.const 1312768
    i32.add
    local.set 3
    local.get 3
    i32.const 524288
    local.get 1
    i32.mul
    i32.add
    local.set 3
    local.get 3
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    return
  )
  (func (;9;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    local.get 1
    local.get 2
    call 8
    local.set 3
    local.get 3
    i32.load
    return
  )
  (func (;10;) (type 11) (param i32 i32 i32 i32)
    (local i32)
    local.get 0
    i32.const 1312768
    i32.add
    local.set 4
    local.get 4
    i32.const 524288
    local.get 1
    i32.mul
    i32.add
    local.set 4
    local.get 4
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    local.get 3
    i32.store
  )
  (func (;11;) (type 9) (param i32 i32 i32 i32 i32 i32 i32) (result i32 i32 i32)
    (local i32)
    local.get 0
    i32.const 3801024
    i32.add
    local.set 7
    local.get 7
    i32.const 0
    i32.add
    local.get 1
    i32.store
    local.get 7
    i32.const 4
    i32.add
    local.get 2
    i32.store
    local.get 7
    i32.const 8
    i32.add
    local.get 3
    i32.store
    local.get 7
    i32.const 12
    i32.add
    local.get 4
    i32.store
    local.get 7
    i32.const 16
    i32.add
    local.get 5
    i32.store
    local.get 7
    i32.const 20
    i32.add
    local.get 6
    i32.store
    local.get 1
    local.get 5
    local.get 6
    return
  )
  (func (;12;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    local.set 3
    local.get 3
    i32.load
    return
  )
  (func (;13;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    local.get 1
    i32.const 4
    i32.mul
    i32.add
    local.set 3
    local.get 3
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    i32.load
    return
  )
  (func (;14;) (type 3) (param i32 i32 i32) (result i32)
    (local i32)
    local.get 0
    local.get 1
    i32.const 8
    i32.mul
    i32.add
    local.set 3
    local.get 3
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    i32.load
    return
  )
  (func (;15;) (type 4) (param i32 i32 i32 i32) (result i32)
    (local i32)
    local.get 1
    local.get 2
    local.get 3
    call 14
    i32.const 4
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 0
    local.get 1
    local.get 2
    local.get 3
    call 13
    i32.add
    local.set 4
    local.get 4
    i32.load8_u
    i32.const 98
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 1
    i32.add
    i32.load8_u
    i32.const 111
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 2
    i32.add
    i32.load8_u
    i32.const 111
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 3
    i32.add
    i32.load8_u
    i32.const 108
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    i32.const 1
    return
  )
  (func (;16;) (type 13) (param i32 i32 i32 i32 (ref null 12)) (result i32)
    (local i32 i32 i32 i32 i32)
    local.get 4
    ref.as_non_null
    array.len
    local.set 5
    local.get 1
    local.get 2
    local.get 3
    call 14
    local.get 5
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 1
    local.get 2
    local.get 3
    call 13
    local.set 6
    i32.const 0
    local.set 7
    block ;; label = @1
      loop ;; label = @2
        local.get 7
        local.get 5
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 0
        local.get 6
        local.get 7
        i32.add
        i32.add
        i32.load8_u
        local.set 8
        local.get 4
        ref.as_non_null
        local.get 7
        array.get_u 12
        local.set 9
        local.get 8
        local.get 9
        i32.eq
        i32.eqz
        if ;; label = @3
          i32.const 0
          return
        end
        local.get 7
        i32.const 1
        i32.add
        local.set 7
        br 0 (;@2;)
      end
    end
    i32.const 1
    return
  )
  (func (;17;) (type 18) (param i32 i32 i32 i32 i32) (result (ref null 12))
    local.get 0
    local.get 1
    local.get 2
    local.get 3
    i32.const 34
    i32.const 112
    i32.const 97
    i32.const 116
    i32.const 104
    i32.const 95
    i32.const 111
    i32.const 112
    i32.const 101
    i32.const 110
    i32.const 34
    array.new_fixed 12 11
    call 16
    local.get 4
    i32.const 5
    i32.eq
    local.get 4
    i32.const 6
    i32.eq
    i32.or
    i32.and
    if ;; label = @1
      i32.const 105
      i32.const 54
      i32.const 52
      array.new_fixed 12 3
      return
    end
    i32.const 105
    i32.const 51
    i32.const 50
    array.new_fixed 12 3
    return
  )
  (func (;18;) (type 4) (param i32 i32 i32 i32) (result i32)
    (local i32)
    local.get 1
    local.get 2
    local.get 3
    call 14
    i32.const 5
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 0
    local.get 1
    local.get 2
    local.get 3
    call 13
    i32.add
    local.set 4
    local.get 4
    i32.load8_u
    i32.const 115
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 1
    i32.add
    i32.load8_u
    i32.const 116
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 2
    i32.add
    i32.load8_u
    i32.const 97
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 3
    i32.add
    i32.load8_u
    i32.const 114
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    local.get 4
    i32.const 4
    i32.add
    i32.load8_u
    i32.const 116
    i32.eq
    i32.eqz
    if ;; label = @1
      i32.const 0
      return
    end
    i32.const 1
    return
  )
  (func (;19;) (type 16) (param i32 i32 i32 i32 i32) (result (ref null 12) i32)
    (local (ref null 12) (ref null 12) i32 i32 i32 i32 i32 i32)
    i32.const 0
    array.new_default 12
    local.set 5
    local.get 1
    local.get 2
    i32.const 8
    i32.mul
    i32.add
    local.get 3
    i32.const 4
    i32.mul
    i32.add
    i32.load
    local.set 7
    local.get 1
    local.get 2
    i32.const 4
    i32.mul
    i32.add
    local.get 3
    i32.const 4
    i32.mul
    i32.add
    i32.load
    local.set 8
    i32.const 0
    local.set 9
    local.get 7
    local.set 10
    local.get 4
    if ;; label = @1
      local.get 7
      i32.const 2
      i32.lt_u
      if ;; label = @2
        local.get 5
        i32.const 0
        return
      end
      local.get 0
      local.get 8
      i32.add
      i32.load8_u
      i32.const 34
      i32.ne
      if ;; label = @2
        local.get 5
        i32.const 0
        return
      end
      local.get 0
      local.get 8
      i32.add
      local.get 7
      i32.const 1
      i32.sub
      i32.add
      i32.load8_u
      i32.const 34
      i32.ne
      if ;; label = @2
        local.get 5
        i32.const 0
        return
      end
      i32.const 1
      local.set 9
      local.get 7
      i32.const 1
      i32.sub
      local.set 10
    end
    local.get 9
    local.set 11
    block ;; label = @1
      loop ;; label = @2
        local.get 11
        local.get 10
        i32.ge_u
        br_if 1 (;@1;)
        local.get 0
        local.get 8
        i32.add
        local.get 11
        i32.add
        i32.load8_u
        local.set 12
        local.get 12
        i32.const 92
        i32.eq
        if ;; label = @3
          local.get 5
          i32.const 0
          return
        end
        local.get 5
        ref.as_non_null
        array.len
        local.set 7
        local.get 7
        i32.const 1
        i32.add
        array.new_default 12
        local.set 6
        local.get 6
        i32.const 0
        local.get 5
        i32.const 0
        local.get 7
        array.copy 12 12
        local.get 6
        local.get 7
        local.get 12
        array.set 12
        local.get 6
        local.set 5
        local.get 11
        i32.const 1
        i32.add
        local.set 11
        br 0 (;@2;)
      end
    end
    local.get 5
    i32.const 1
    return
  )
  (func (;20;) (type 17) (param i32 i32 i32) (result (ref null 12))
    (local (ref null 12) i32 i32 (ref null 12) i32)
    i32.const 0
    array.new_default 12
    local.set 3
    i32.const 0
    local.set 4
    block ;; label = @1
      loop ;; label = @2
        local.get 4
        local.get 2
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 0
        local.get 1
        i32.add
        local.get 4
        i32.add
        i32.load8_u
        local.set 5
        local.get 3
        ref.as_non_null
        array.len
        local.set 7
        local.get 7
        i32.const 1
        i32.add
        array.new_default 12
        local.set 6
        local.get 6
        i32.const 0
        local.get 3
        ref.as_non_null
        i32.const 0
        local.get 7
        array.copy 12 12
        local.get 6
        local.get 7
        local.get 5
        array.set 12
        local.get 6
        local.set 3
        local.get 4
        i32.const 1
        i32.add
        local.set 4
        br 0 (;@2;)
      end
    end
    local.get 3
    return
  )
  (func (;21;) (type 19) (param (ref null 12) (ref null 12) i32 i32 i32) (result i32 i32)
    (local i32 i32 (ref null 12) i32 i32 i32 i32 i32 i32 i32 i32 i32 i32 i32 i32 i32 (ref null 12) i32)
    local.get 0
    ref.as_non_null
    array.len
    local.set 5
    local.get 1
    ref.as_non_null
    array.len
    local.set 6
    local.get 5
    i32.const 0
    i32.eq
    if (result i32) ;; label = @1
      i32.const 1
    else
      local.get 5
      i32.const 4096
      i32.ge_u
    end
    if ;; label = @1
      i32.const 0
      i32.const 0
      return
    end
    local.get 0
    ref.as_non_null
    i32.const 0
    array.get_u 12
    i32.const 47
    i32.eq
    if ;; label = @1
      i32.const 0
      i32.const 0
      return
    end
    i32.const 0
    array.new_default 12
    local.set 7
    i32.const 0
    local.set 8
    i32.const 0
    local.set 9
    block ;; label = @1
      loop ;; label = @2
        local.get 8
        local.get 6
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 1
        ref.as_non_null
        local.get 8
        array.get_u 12
        local.set 9
        local.get 9
        i32.const 92
        i32.eq
        if ;; label = @3
          i32.const 0
          i32.const 0
          return
        end
        local.get 7
        ref.as_non_null
        array.len
        local.set 22
        local.get 22
        i32.const 1
        i32.add
        array.new_default 12
        local.set 21
        local.get 21
        i32.const 0
        local.get 7
        ref.as_non_null
        i32.const 0
        local.get 22
        array.copy 12 12
        local.get 21
        local.get 22
        local.get 9
        array.set 12
        local.get 21
        local.set 7
        local.get 8
        i32.const 1
        i32.add
        local.set 8
        br 0 (;@2;)
      end
    end
    local.get 6
    i32.const 0
    i32.eq
    i32.eqz
    if (result i32) ;; label = @1
      local.get 1
      ref.as_non_null
      local.get 6
      i32.const 1
      i32.sub
      array.get_u 12
      i32.const 47
      i32.eq
      i32.eqz
    else
      i32.const 0
    end
    if ;; label = @1
      local.get 7
      ref.as_non_null
      array.len
      local.set 22
      local.get 22
      i32.const 1
      i32.add
      array.new_default 12
      local.set 21
      local.get 21
      i32.const 0
      local.get 7
      ref.as_non_null
      i32.const 0
      local.get 22
      array.copy 12 12
      local.get 21
      local.get 22
      i32.const 47
      array.set 12
      local.get 21
      local.set 7
    end
    i32.const 0
    local.set 8
    block ;; label = @1
      loop ;; label = @2
        local.get 8
        local.get 5
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 0
        ref.as_non_null
        local.get 8
        array.get_u 12
        local.set 9
        local.get 9
        i32.const 0
        i32.eq
        if (result i32) ;; label = @3
          i32.const 1
        else
          local.get 9
          i32.const 92
          i32.eq
        end
        if ;; label = @3
          i32.const 0
          i32.const 0
          return
        end
        local.get 7
        ref.as_non_null
        array.len
        local.set 22
        local.get 22
        i32.const 1
        i32.add
        array.new_default 12
        local.set 21
        local.get 21
        i32.const 0
        local.get 7
        ref.as_non_null
        i32.const 0
        local.get 22
        array.copy 12 12
        local.get 21
        local.get 22
        local.get 9
        array.set 12
        local.get 21
        local.set 7
        local.get 8
        i32.const 1
        i32.add
        local.set 8
        br 0 (;@2;)
      end
    end
    i32.const 0
    local.set 10
    i32.const 0
    local.set 11
    i32.const 0
    local.set 12
    local.get 7
    ref.as_non_null
    array.len
    local.set 13
    block ;; label = @1
      loop ;; label = @2
        local.get 12
        local.get 13
        i32.ge_u
        if ;; label = @3
          br 2 (;@1;)
        end
        local.get 7
        ref.as_non_null
        local.get 12
        array.get_u 12
        i32.const 47
        i32.eq
        if ;; label = @3
          local.get 12
          i32.const 1
          i32.add
          local.set 12
        else
          local.get 12
          local.set 15
          block ;; label = @4
            loop ;; label = @5
              local.get 12
              local.get 13
              i32.ge_u
              if ;; label = @6
                br 2 (;@4;)
              end
              local.get 7
              ref.as_non_null
              local.get 12
              array.get_u 12
              i32.const 47
              i32.eq
              if ;; label = @6
                br 2 (;@4;)
              end
              local.get 12
              i32.const 1
              i32.add
              local.set 12
              br 0 (;@5;)
            end
          end
          local.get 12
          local.get 15
          i32.sub
          local.set 16
          local.get 16
          i32.const 1
          i32.eq
          if (result i32) ;; label = @4
            local.get 7
            ref.as_non_null
            local.get 15
            array.get_u 12
            i32.const 46
            i32.eq
          else
            i32.const 0
          end
          local.set 17
          local.get 16
          i32.const 2
          i32.eq
          if (result i32) ;; label = @4
            local.get 7
            ref.as_non_null
            local.get 15
            array.get_u 12
            i32.const 46
            i32.eq
            if (result i32) ;; label = @5
              local.get 7
              ref.as_non_null
              local.get 15
              i32.const 1
              i32.add
              array.get_u 12
              i32.const 46
              i32.eq
            else
              i32.const 0
            end
          else
            i32.const 0
          end
          local.set 18
          local.get 18
          if ;; label = @4
            local.get 11
            local.get 2
            i32.const 1
            i32.add
            i32.ge_u
            i32.eqz
            if ;; label = @5
              i32.const 0
              i32.const 0
              return
            end
            local.get 11
            i32.const 1
            i32.sub
            local.set 11
            i32.const 1
            local.set 19
            block ;; label = @5
              loop ;; label = @6
                local.get 19
                i32.eqz
                if (result i32) ;; label = @7
                  i32.const 1
                else
                  local.get 10
                  i32.const 0
                  i32.eq
                end
                if ;; label = @7
                  br 2 (;@5;)
                end
                local.get 3
                local.get 10
                i32.const 1
                i32.sub
                i32.add
                i32.load8_u
                local.set 20
                local.get 10
                i32.const 1
                i32.sub
                local.set 10
                local.get 20
                i32.const 47
                i32.eq
                if ;; label = @7
                  i32.const 0
                  local.set 19
                end
                br 0 (;@6;)
              end
            end
          else
            local.get 17
            i32.eqz
            if ;; label = @5
              local.get 11
              i32.const 1
              i32.add
              local.set 11
              local.get 11
              i32.const 0
              i32.eq
              i32.eqz
              if ;; label = @6
                local.get 11
                i32.const 2
                i32.ge_u
                if ;; label = @7
                  local.get 10
                  local.get 4
                  i32.ge_u
                  if ;; label = @8
                    i32.const 0
                    i32.const 0
                    return
                  end
                  local.get 3
                  local.get 10
                  i32.add
                  i32.const 47
                  i32.store8
                  local.get 10
                  i32.const 1
                  i32.add
                  local.set 10
                end
                i32.const 0
                local.set 14
                block ;; label = @7
                  loop ;; label = @8
                    local.get 14
                    local.get 16
                    i32.ge_u
                    if ;; label = @9
                      br 2 (;@7;)
                    end
                    local.get 10
                    local.get 4
                    i32.ge_u
                    if ;; label = @9
                      i32.const 0
                      i32.const 0
                      return
                    end
                    local.get 7
                    ref.as_non_null
                    local.get 15
                    local.get 14
                    i32.add
                    array.get_u 12
                    local.set 9
                    local.get 3
                    local.get 10
                    i32.add
                    local.get 9
                    i32.store8
                    local.get 10
                    i32.const 1
                    i32.add
                    local.set 10
                    local.get 14
                    i32.const 1
                    i32.add
                    local.set 14
                    br 0 (;@8;)
                  end
                end
              end
            end
          end
        end
        br 0 (;@2;)
      end
    end
    local.get 10
    i32.const 0
    i32.eq
    if ;; label = @1
      i32.const 0
      i32.const 0
      return
    end
    local.get 10
    i32.const 1
    return
  )
)
