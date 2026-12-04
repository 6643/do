(module
  (type $resource-drop (func (param i32)))
  (type $make-entry (func @SOURCE_SIGNATURE@))
  (type $async-lower (func (param i32 i32) (result i32)))
  (type $stream-new (func (result i64)))
  (type $stream-cancel (func (param i32) (result i32)))
  (type $stream-drop (func (param i32)))
  (type $stream-io (func (param i32 i32 i32) (result i32)))
  (type $task-cancel (func))
  (type $backpressure (func))
  (type $waitable-set-new (func (result i32)))
  (type $waitable (func (param i32 i32)))
  (type $waitable-poll (func (param i32 i32) (result i32)))
  (type $waitable-drop (func (param i32)))
  (type $subtask-drop (func (param i32)))
  (type $subtask-cancel (func (param i32) (result i32)))
  (type $context-get (func (result i32)))
  (type $context-set (func (param i32)))
  (type $async-run-u32 (func (param i32) (result i32)))
  (type $async-callback (func (param i32 i32 i32) (result i32)))
  (type $task-return (func (param i32 i32)))
  (type $cabi-realloc (func (param i32 i32 i32 i32) (result i32)))
  (type $initialize (func))

@RESOURCE_IMPORTS@
  (import "@PACKAGE@/source@@VERSION@" "@SOURCE_MEMBER@"
    (func $make-entry (type $make-entry)))
  (import "@PACKAGE@/sink@@VERSION@" "[async-lower]consume-via-stream"
    (func $sink-call (type $async-lower)))
  (import "@PACKAGE@/sink@@VERSION@" "[stream-new-0]consume-via-stream"
    (func $stream-new (type $stream-new)))
  (import "@PACKAGE@/sink@@VERSION@" "[stream-cancel-read-0]consume-via-stream"
    (func $stream-cancel-read (type $stream-cancel)))
  (import "@PACKAGE@/sink@@VERSION@" "[stream-cancel-write-0]consume-via-stream"
    (func $stream-cancel-write (type $stream-cancel)))
  (import "@PACKAGE@/sink@@VERSION@" "[stream-drop-readable-0]consume-via-stream"
    (func $stream-drop-readable (type $stream-drop)))
  (import "@PACKAGE@/sink@@VERSION@" "[stream-drop-writable-0]consume-via-stream"
    (func $stream-drop-writable (type $stream-drop)))
  (import "@PACKAGE@/sink@@VERSION@" "[async-lower][stream-read-0]consume-via-stream"
    (func $stream-read (type $stream-io)))
  (import "@PACKAGE@/sink@@VERSION@" "[async-lower][stream-write-0]consume-via-stream"
    (func $stream-write (type $stream-io)))

  (import "[export]$root" "[task-cancel]" (func $task-cancel (type $task-cancel)))
  (import "$root" "[backpressure-inc]" (func $backpressure-inc (type $backpressure)))
  (import "$root" "[backpressure-dec]" (func $backpressure-dec (type $backpressure)))
  (import "$root" "[waitable-set-new]" (func $waitable-set-new (type $waitable-set-new)))
  (import "$root" "[waitable-set-wait]" (func $waitable-set-wait (type $waitable-poll)))
  (import "$root" "[waitable-set-poll]" (func $waitable-set-poll (type $waitable-poll)))
  (import "$root" "[waitable-set-drop]" (func $waitable-set-drop (type $waitable-drop)))
  (import "$root" "[waitable-join]" (func $waitable-join (type $waitable)))
  (import "$root" "[thread-yield]" (func $thread-yield (type $waitable-set-new)))
  (import "$root" "[subtask-drop]" (func $subtask-drop (type $subtask-drop)))
  (import "$root" "[subtask-cancel]" (func $subtask-cancel (type $subtask-cancel)))
  (import "$root" "[context-get-0]" (func $context-get (type $context-get)))
  (import "$root" "[context-set-0]" (func $context-set (type $context-set)))
  (import "[export]$root" "[task-return]produce" (func $task-return (type $task-return)))

  (memory (export "memory") 2)
  (global $frame-next (mut i32) (i32.const 1024))
  (global $frame-free-head (mut i32) (i32.const 0))
  (global $heap-next (mut i32) (i32.const 65536))
  (global $host-result-allocation-active (mut i32) (i32.const 0))
  (global $host-result-allocation-top (mut i32) (i32.const 0))
  (global $list-release-count (export "producer-list-release-count") (mut i32) (i32.const 0))
  (global $list-allocation-count (export "producer-list-allocation-count") (mut i32) (i32.const 0))

  ;; Frame: 0 result tag, 4 result payload, 8 waitable set, 12 readable,
  ;; 16 writable, 20 record ownership state, 32 sink subtask,
  ;; 36 pending-write state, 40 mode, 64 list-entry slot
  ;; (values.ptr + values.len + ticket).
  (func $frame-alloc (result i32)
    (local $frame i32)
    global.get $frame-free-head
    local.tee $frame
    i32.eqz
    if
      global.get $frame-next
      local.set $frame
      global.get $frame-next
      i32.const @FRAME_SIZE@
      i32.add
      global.set $frame-next
    else
      local.get $frame
      i32.load
      global.set $frame-free-head
    end
    local.get $frame
  )

  (func $frame-free (param $frame i32)
    local.get $frame
    global.get $frame-free-head
    i32.store
    local.get $frame
    global.set $frame-free-head
  )

  (func $layout-markers
    ;; [producer-record-byte-size] @SIZE@
    i32.const @SIZE@
    drop
    ;; [producer-record-alignment] @ALIGNMENT@
    i32.const @ALIGNMENT@
    drop
@FIELD_MARKERS@
    ;; [producer-stream-capacity] 1
    i32.const 1
    drop
    ;; [producer-measured-payload-nodes] @NODES@
    i32.const @NODES@
    drop
    ;; [producer-record-transfer]
    ;; [producer-list-release-exactly-once]
    ;; [producer-resource-drop-exactly-once]
    ;; [producer-child-before-parent-cleanup]
  )


  (func $wait-on-subtask (param $frame i32) (result i32)
    local.get $frame
    i32.const 32
    i32.add
    i32.load
    local.get $frame
    i32.const 8
    i32.add
    i32.load
    call $waitable-join
    local.get $frame
    i32.const 8
    i32.add
    i32.load
    i32.const 4
    i32.shl
    i32.const 2
    i32.or
  )

@HELPERS@

  (func $release-guest-record (param $frame i32)
    local.get $frame
    i32.const 20
    i32.add
    i32.load
    i32.const 3
    i32.eq
    if
      unreachable
    end
    local.get $frame
    i32.const 20
    i32.add
    i32.load
    i32.const 1
    i32.eq
    if
      local.get $frame
      i32.const 64
      i32.add
      i32.const 1
      call $release-payload
    end
    local.get $frame
    i32.const 20
    i32.add
    i32.const 3
    i32.store
  )

  (func $transfer-record (param $frame i32)
    local.get $frame
    i32.const 20
    i32.add
    i32.load
    i32.const 1
    i32.eq
    if
      local.get $frame
      i32.const 64
      i32.add
      i32.const 0
      call $release-payload
      local.get $frame
      i32.const 20
      i32.add
      i32.const 2
      i32.store
    end
  )

  (func $post-transfer-cancel (param $frame i32)
    local.get $frame
    i32.load offset=40
    i32.const 4
    i32.eq
    local.get $frame
    i32.load offset=40
    i32.const 6
    i32.eq
    i32.or
    if
      local.get $frame
      i32.load offset=32
      call $subtask-cancel
      drop
    end
  )

  (func $cleanup (param $frame i32) (param $tag i32) (param $payload i32) (result i32)
    local.get $frame
    i32.const 32
    i32.add
    i32.load
    i32.eqz
    if
    else
      local.get $frame
      i32.const 32
      i32.add
      i32.load
      call $subtask-drop
      local.get $frame
      i32.const 32
      i32.add
      i32.const 0
      i32.store
    end
    local.get $frame
    i32.const 16
    i32.add
    i32.load
    i32.eqz
    if
    else
      local.get $frame
      i32.const 16
      i32.add
      i32.load
      call $stream-drop-writable
      local.get $frame
      i32.const 16
      i32.add
      i32.const 0
      i32.store
    end
    local.get $frame
    i32.const 12
    i32.add
    i32.load
    i32.eqz
    if
    else
      local.get $frame
      i32.const 12
      i32.add
      i32.load
      call $stream-drop-readable
      local.get $frame
      i32.const 12
      i32.add
      i32.const 0
      i32.store
    end
    local.get $frame
    call $release-guest-record
    local.get $frame
    i32.const 8
    i32.add
    i32.load
    call $waitable-set-drop
    local.get $tag
    local.get $payload
    call $task-return
    local.get $frame
    call $frame-free
    i32.const 0
  )

  (func $mode-length (param $mode i32) (result i32)
    local.get $mode
    i32.eqz
    if (result i32)
      i32.const 0
    else
      local.get $mode
      i32.const 1
      i32.eq
      if (result i32)
        i32.const 2
      else
        local.get $mode
        i32.const 2
        i32.eq
        if (result i32)
          i32.const 1
        else
          local.get $mode
          i32.const 3
          i32.eq
          if (result i32)
            i32.const 3
          else
            local.get $mode
            i32.const 4
            i32.eq
            if (result i32)
              i32.const 1
            else
              local.get $mode
              i32.const 5
              i32.eq
              if (result i32)
                i32.const 2
              else
                local.get $mode
                i32.const 6
                i32.eq
                if (result i32)
                  i32.const 3
                else
                  local.get $mode
                  i32.const 7
                  i32.eq
                  if (result i32)
                    i32.const 2
                  else
                    i32.const -1
                  end
                end
              end
            end
          end
        end
      end
    end
  )

  (func $mode-element (param $mode i32) (param $index i32) (result i32)
    local.get $mode
    i32.const 1
    i32.eq
    if (result i32)
      local.get $index
      i32.eqz
      if (result i32)
        i32.const 11
      else
        i32.const 22
      end
    else
      local.get $mode
      i32.const 2
      i32.eq
      if (result i32)
        i32.const 12
      else
        local.get $mode
        i32.const 3
        i32.eq
        if (result i32)
          local.get $index
          i32.eqz
          if (result i32)
            i32.const 13
          else
            local.get $index
            i32.const 1
            i32.eq
            if (result i32)
              i32.const 14
            else
              i32.const 15
            end
          end
        else
          local.get $mode
          i32.const 4
          i32.eq
          if (result i32)
            i32.const 16
          else
            local.get $mode
            i32.const 5
            i32.eq
            if (result i32)
              local.get $index
              i32.eqz
              if (result i32)
                i32.const 17
              else
                i32.const 18
              end
            else
              local.get $mode
              i32.const 6
              i32.eq
              if (result i32)
                local.get $index
                i32.eqz
                if (result i32)
                  i32.const 19
                else
                  local.get $index
                  i32.const 1
                  i32.eq
                  if (result i32)
                    i32.const 20
                  else
                    i32.const 21
                  end
                end
              else
                local.get $index
                i32.eqz
                if (result i32)
                  i32.const 22
                else
                  i32.const 23
                end
              end
            end
          end
        end
      end
    end
  )

  (func $mode-error-code (param $mode i32) (result i32)
    i32.const 1
  )

  (func $mode-seed (param $mode i32) (result i32)
    local.get $mode
    i32.const 1
    i32.eq
    if (result i32)
      i32.const 222
    else
      local.get $mode
      i32.const 2
      i32.eq
      if (result i32)
        i32.const 333
      else
        local.get $mode
        i32.const 3
        i32.eq
        if (result i32)
          i32.const 444
        else
          local.get $mode
          i32.const 4
          i32.eq
          if (result i32)
            i32.const 555
          else
            local.get $mode
            i32.const 5
            i32.eq
            if (result i32)
              i32.const 666
            else
              local.get $mode
              i32.const 6
              i32.eq
              if (result i32)
                i32.const 777
              else
                local.get $mode
                i32.const 7
                i32.eq
                if (result i32)
                  i32.const 888
                else
                  i32.const 111
                end
              end
            end
          end
        end
      end
    end
  )

  (func $host-result-allocation-register (param $block i32)
    global.get $host-result-allocation-active
    if
      local.get $block
      i32.const 2
      i32.store offset=4
      local.get $block
      global.get $host-result-allocation-top
      i32.store offset=16
      local.get $block
      global.set $host-result-allocation-top
    else
      local.get $block
      i32.const 1
      i32.store offset=4
      local.get $block
      i32.const 0
      i32.store offset=16
    end
  )

  (func $host-result-allocation-unlink (param $target i32) (local $block i32)
    local.get $target
    global.get $host-result-allocation-top
    i32.eq
    if
      local.get $target
      i32.load offset=16
      global.set $host-result-allocation-top
      return
    end
    global.get $host-result-allocation-top
    local.set $block
    (block $missing
      (loop $find-link
        local.get $block
        i32.eqz
        br_if $missing
        local.get $block
        i32.load offset=16
        local.get $target
        i32.eq
        if
          local.get $block
          local.get $target
          i32.load offset=16
          i32.store offset=16
          return
        end
        local.get $block
        i32.load offset=16
        local.set $block
        br $find-link
      )
    )
    unreachable
  )

  (func $host-result-allocation-begin
    global.get $host-result-allocation-active
    if unreachable end
    global.get $host-result-allocation-top
    if unreachable end
    i32.const 1
    global.set $host-result-allocation-active
  )

  (func $host-result-allocation-commit (local $block i32) (local $previous i32)
    global.get $host-result-allocation-active
    i32.eqz
    if unreachable end
    global.get $host-result-allocation-top
    local.set $block
    (block $done
      (loop $commit
        local.get $block
        i32.eqz
        br_if $done
        local.get $block
        i32.load offset=16
        local.set $previous
        local.get $block
        i32.const 1
        i32.store offset=4
        local.get $block
        i32.const 0
        i32.store offset=16
        local.get $previous
        local.set $block
        br $commit
      )
    )
    i32.const 0
    global.set $host-result-allocation-top
    i32.const 0
    global.set $host-result-allocation-active
  )

  (func $host-result-allocation-rollback
    (local $block i32) (local $previous i32) (local $old i32) (local $size i32)
    global.get $host-result-allocation-active
    i32.eqz
    if return end
    global.get $host-result-allocation-top
    local.set $block
    i32.const 0
    global.set $host-result-allocation-active
    i32.const 0
    global.set $host-result-allocation-top
    (block $done
      (loop $rollback
        local.get $block
        i32.eqz
        br_if $done
        local.get $block
        i32.load offset=16
        local.set $previous
        local.get $block
        i32.load offset=8
        local.get $block
        i32.add
        local.set $old
        local.get $block
        i32.load offset=12
        local.set $size
        local.get $old
        local.get $size
        i32.const 1
        i32.const 0
        call $cabi-realloc
        drop
        local.get $previous
        local.set $block
        br $rollback
      )
    )
  )

  (func $make-record (param $frame i32) (param $mode i32) (result i32)
    (local $count i32)
    (local $ptr i32)
    ;; Reject unknown modes before acquiring a source record.
    local.get $mode
    call $mode-length
    local.tee $count
    i32.const -1
    i32.eq
    if
      i32.const -1
      return
    end
    call $host-result-allocation-begin
@RECEIVE@
    call $host-result-allocation-commit
    local.get $frame
    i32.const 20
    i32.add
    i32.const 1
    i32.store
    local.get $frame
    i32.const 64
    i32.add
    call $validate-payload
    i32.eqz
    if
      i32.const -1
      return
    end
    i32.const 0
  )

  (func $write-record (param $frame i32) (result i32) (local $status i32)
    ;; [producer-record-transfer]
    ;; [mode-before-transfer]
    ;; [mode-before-stream-write]
    local.get $frame
    i32.const 16
    i32.add
    i32.load
    local.get $frame
    i32.const 64
    i32.add
    i32.const 1
    call $stream-write
    local.tee $status
    i32.const 15
    i32.and
    i32.eqz
    if (result i32)
      local.get $frame
      call $transfer-record
      local.get $frame
      i32.load offset=40
      i32.const 4
      i32.eq
      local.get $frame
      i32.load offset=40
      i32.const 6
      i32.eq
      i32.or
      if (result i32)
        local.get $frame
        call $post-transfer-cancel
        local.get $frame
        i32.const 1
        local.get $frame
        i32.load offset=40
        call $mode-error-code
        call $cleanup
      else
        local.get $frame
        i32.const 16
        i32.add
        i32.load
        call $stream-drop-writable
        local.get $frame
        i32.const 16
        i32.add
        i32.const 0
        i32.store
        local.get $frame
        i32.const 32
        i32.add
        i32.load
        i32.eqz
        if (result i32)
          local.get $frame
          i32.const 0
          i32.const 0
          call $cleanup
        else
          local.get $frame
          call $wait-on-subtask
        end
      end
    else
      local.get $status
      i32.const -1
      i32.eq
      if (result i32)
        local.get $frame
        i32.const 36
        i32.add
        i32.const 1
        i32.store
        local.get $frame
        i32.const 16
        i32.add
        i32.load
        local.get $frame
        i32.const 8
        i32.add
        i32.load
        call $waitable-join
        local.get $frame
        i32.const 8
        i32.add
        i32.load
        i32.const 4
        i32.shl
        i32.const 2
        i32.or
      else
        local.get $status
        i32.const 4
        i32.shr_u
        i32.eqz
        if (result i32)
          local.get $frame
          i32.const 1
          local.get $frame
          i32.load offset=40
          call $mode-error-code
          call $cleanup
        else
          local.get $frame
          call $transfer-record
          local.get $frame
          i32.const 16
          i32.add
          i32.load
          call $stream-drop-writable
          local.get $frame
          i32.const 16
          i32.add
          i32.const 0
          i32.store
          local.get $frame
          i32.const 32
          i32.add
          i32.load
          i32.eqz
          if (result i32)
            local.get $frame
            i32.const 1
            local.get $frame
            i32.load offset=40
            call $mode-error-code
            call $cleanup
          else
            local.get $frame
            call $wait-on-subtask
          end
        end
      end
    end
  )

  (func (export "[async-lift]produce") (type $async-run-u32) (param $mode i32) (result i32)
    (local $frame i32)
    (local $pair i64)
    (local $status i32)
    (local $subtask i32)
    call $frame-alloc
    local.tee $frame
    call $context-set
    local.get $frame
    call $waitable-set-new
    i32.store offset=8
    local.get $frame
    i32.const 0
    i32.store offset=12
    local.get $frame
    i32.const 0
    i32.store offset=16
    local.get $frame
    i32.const 0
    i32.store offset=20
    local.get $frame
    i32.const 0
    i32.store offset=24
    local.get $frame
    i32.const 0
    i32.store offset=28
    local.get $frame
    i32.const 0
    i32.store offset=32
    local.get $frame
    i32.const 0
    i32.store offset=36
    local.get $frame
    local.get $mode
    i32.store offset=40
    local.get $frame
    local.get $mode
    call $make-record
    local.tee $status
    i32.eqz
    if
    else
      local.get $frame
      i32.const 1
      i32.const 2
      call $cleanup
      return
    end
    call $stream-new
    local.tee $pair
    drop
    local.get $frame
    i32.const 12
    i32.add
    local.get $pair
    i32.wrap_i64
    i32.store
    local.get $frame
    i32.const 16
    i32.add
    local.get $pair
    i64.const 32
    i64.shr_u
    i32.wrap_i64
    i32.store
    local.get $frame
    call $context-set
    local.get $frame
    i32.load offset=12
    local.get $frame
    call $sink-call
    local.set $subtask
    ;; The async-lowered sink consumes the readable end when its parameter is
    ;; lowered.  Ownership has moved to the host task, so cleanup must not
    ;; attempt a guest drop for this handle.
    local.get $frame
    i32.const 0
    i32.store offset=12
    local.get $subtask
    i32.const 2
    i32.eq
    if
      local.get $frame
      i32.const 0
      i32.store offset=32
    else
      local.get $frame
      local.get $subtask
      i32.const 4
      i32.shr_u
      i32.store offset=32
    end
    local.get $frame
    i32.load offset=40
    i32.const 3
    i32.eq
    if
      local.get $frame
      i32.load offset=32
      call $subtask-cancel
      drop
      local.get $frame
      i32.const 1
      i32.const 1
      call $cleanup
      return
    end
    local.get $frame
    i32.load offset=40
    i32.const 5
    i32.eq
    if
      local.get $frame
      i32.load offset=32
      call $subtask-cancel
      drop
      local.get $frame
      i32.const 1
      i32.const 1
      call $cleanup
      return
    end
    local.get $frame
    call $write-record
  )

  (func (export "[callback][async-lift]produce") (type $async-callback)
    (param $event i32) (param $index i32) (param $payload i32) (result i32)
    (local $frame i32)
    call $context-get
    local.set $frame
    local.get $event
    i32.const 3
    i32.eq
    if (result i32)
      local.get $payload
      i32.const 15
      i32.and
      i32.eqz
      if (result i32)
        local.get $frame
        call $transfer-record
        local.get $frame
        i32.load offset=40
        i32.const 5
        i32.eq
        local.get $frame
        i32.load offset=40
        i32.const 7
        i32.eq
        i32.or
        if (result i32)
          local.get $frame
          call $post-transfer-cancel
          local.get $frame
          i32.const 1
          local.get $frame
          i32.load offset=40
          call $mode-error-code
          call $cleanup
        else
          local.get $frame
          i32.const 16
          i32.add
          i32.load
          call $stream-drop-writable
          local.get $frame
          i32.const 16
          i32.add
          i32.const 0
          i32.store
          local.get $frame
          i32.const 32
          i32.add
          i32.load
          i32.eqz
          if (result i32)
            local.get $frame
            i32.const 0
            i32.const 0
            call $cleanup
          else
            local.get $frame
            call $wait-on-subtask
          end
        end
      else
        local.get $frame
        i32.const 1
        local.get $frame
        i32.load offset=40
        call $mode-error-code
        call $cleanup
      end
    else
      local.get $event
      i32.const 1
      i32.eq
      if (result i32)
        local.get $payload
        i32.const 2
        i32.eq
        if (result i32)
          local.get $frame
          i32.const 0
          i32.const 0
          call $cleanup
        else
          local.get $frame
          i32.const 1
          local.get $frame
          i32.load offset=40
          call $mode-error-code
          call $cleanup
        end
      else
        unreachable
        i32.const 0
      end
    end
  )

  (func $cabi-realloc (export "cabi_realloc") (type $cabi-realloc)
    (param $old i32) (param $old-size i32) (param $align i32) (param $size i32) (result i32)
    (local $block i32) (local $ptr i32) (local $offset i32)
    (local $end i32) (local $pages i32) (local $copy-size i32) (local $replacement i32)
    local.get $align
    i32.eqz
    if unreachable end
    local.get $align
    local.get $align
    i32.const 1
    i32.sub
    i32.and
    if
      unreachable
    end
    local.get $old
    i32.eqz
    if
      local.get $size
      i32.eqz
      if
        i32.const 0
        return
      end

      ;; State 0 is free, 1 is committed, and 2 is provisional. Blocks store total size,
      ;; payload offset, request size, and the previous transaction block.
      ;; Reuse a freed block when its original capacity fits this aligned request.
      i32.const 65536
      local.set $block
      (block $append
        (loop $find-free
          local.get $block
          global.get $heap-next
          i32.ge_u
          br_if $append
          local.get $block
          i32.load offset=4
          i32.eqz
          if
            local.get $block
            i32.const 20
            i32.add
            local.get $align
            i32.const 1
            i32.sub
            i32.add
            local.get $align
            i32.const 1
            i32.sub
            i32.const -1
            i32.xor
            i32.and
            local.tee $ptr
            local.get $block
            i32.sub
            local.tee $offset
            local.get $size
            i32.add
            local.get $block
            i32.load
            i32.le_u
            if
              local.get $block
              local.get $offset
              i32.store offset=8
              local.get $block
              local.get $size
              i32.store offset=12
              local.get $block
              call $host-result-allocation-register
              global.get $list-allocation-count
              i32.const 1
              i32.add
              global.set $list-allocation-count
              local.get $ptr
              return
            end
          end
          local.get $block
          local.get $block
          i32.load
          i32.add
          local.set $block
          br $find-free
        )
      )

      ;; Allocate a new block, growing memory transactionally when required.
      global.get $heap-next
      local.set $block
      local.get $block
      i32.const 20
      i32.add
      local.get $align
      i32.const 1
      i32.sub
      i32.add
      local.get $align
      i32.const 1
      i32.sub
      i32.const -1
      i32.xor
      i32.and
      local.tee $ptr
      local.get $block
      i32.sub
      local.set $offset
      local.get $ptr
      local.get $size
      i32.add
      local.tee $end
      local.get $ptr
      i32.lt_u
      if unreachable end
      local.get $end
      i64.extend_i32_u
      i64.const 65535
      i64.add
      i64.const 16
      i64.shr_u
      i32.wrap_i64
      local.set $pages
      local.get $pages
      memory.size
      i32.gt_u
      if
        local.get $pages
        memory.size
        i32.sub
        memory.grow
        i32.const -1
        i32.eq
        if
          call $host-result-allocation-rollback
          unreachable
        end
      end
      local.get $block
      local.get $end
      local.get $block
      i32.sub
      i32.store
      local.get $block
      local.get $offset
      i32.store offset=8
      local.get $block
      local.get $size
      i32.store offset=12
      local.get $block
      call $host-result-allocation-register
      local.get $end
      global.set $heap-next
      global.get $list-allocation-count
      i32.const 1
      i32.add
      global.set $list-allocation-count
      local.get $ptr
      return
    end

    local.get $size
    i32.eqz
    if
      ;; Locate the block by payload pointer so releases may occur in any order.
      i32.const 65536
      local.set $block
      (block $invalid-free
        (loop $find-live
          local.get $block
          global.get $heap-next
          i32.ge_u
          br_if $invalid-free
          local.get $block
          i32.load offset=4
          if
            local.get $block
            i32.load offset=8
            local.get $block
            i32.add
            local.get $old
            i32.eq
            if
              local.get $block
              i32.load offset=12
              local.get $old-size
              i32.ne
              if unreachable end
              local.get $block
              i32.load offset=4
              i32.const 2
              i32.eq
              global.get $host-result-allocation-active
              i32.and
              if
                local.get $block
                call $host-result-allocation-unlink
              end
              local.get $block
              i32.const 0
              i32.store offset=4
              local.get $block
              i32.const 0
              i32.store offset=16
              global.get $list-release-count
              i32.const 1
              i32.add
              global.set $list-release-count
              i32.const 0
              return
            end
          end
          local.get $block
          local.get $block
          i32.load
          i32.add
          local.set $block
          br $find-live
        )
      )
      unreachable
    end

    ;; Reallocation preserves the old block if the replacement allocation traps.
    local.get $old
    local.get $old-size
    local.get $align
    i32.const 0
    call $cabi-realloc
    local.set $replacement
    local.get $old-size
    local.get $size
    i32.lt_u
    if (result i32)
      local.get $old-size
    else
      local.get $size
    end
    local.set $copy-size
    local.get $replacement
    local.get $old
    local.get $copy-size
    memory.copy
    local.get $old
    local.get $old-size
    local.get $align
    i32.const 0
    call $cabi-realloc
    drop
    local.get $replacement
  )

  (func (export "_initialize") (type $initialize))
)
