(module
  (import "wasi_snapshot_preview1" "path_open"
    (func $path_open
      (param i32 i32 i32 i32 i32 i64 i64 i32 i32)
      (result i32)))
  (import "wasi_snapshot_preview1" "fd_read"
    (func $fd_read (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_write"
    (func $fd_write (param i32 i32 i32 i32) (result i32)))
  (import "wasi_snapshot_preview1" "fd_close"
    (func $fd_close (param i32) (result i32)))
  (import "wasi_snapshot_preview1" "proc_exit"
    (func $proc_exit (param i32)))

  (memory (export "memory") 1)

  (func $check_status (param $status i32)
    local.get $status
    if
      i32.const 1
      call $proc_exit
      unreachable
    end)

  (func $exit_on_short_write (param $written i32) (param $expected i32)
    local.get $written
    local.get $expected
    i32.ne
    if
      i32.const 1
      call $proc_exit
      unreachable
    end)

  (func (export "_start") (local $bytes_read i32)
    ;; One iovec points at the fixed 128-byte input buffer.
    i32.const 32
    i32.const 256
    i32.store
    i32.const 36
    i32.const 128
    i32.store

    ;; Open input.txt relative to the preopened workspace descriptor.
    i32.const 3
    i32.const 0
    i32.const 0
    i32.const 9
    i32.const 0
    i64.const 2
    i64.const 0
    i32.const 0
    i32.const 200
    call $path_open
    call $check_status

    i32.const 200
    i32.load
    i32.const 32
    i32.const 1
    i32.const 204
    call $fd_read
    call $check_status
    i32.const 204
    i32.load
    local.set $bytes_read

    ;; Write the bytes to stdout and require the complete short buffer.
    i32.const 36
    local.get $bytes_read
    i32.store
    i32.const 1
    i32.const 32
    i32.const 1
    i32.const 208
    call $fd_write
    call $check_status
    i32.const 208
    i32.load
    local.get $bytes_read
    call $exit_on_short_write

    ;; Create or truncate output.txt in the same preopened workspace.
    i32.const 3
    i32.const 0
    i32.const 16
    i32.const 10
    i32.const 9
    i64.const 64
    i64.const 0
    i32.const 0
    i32.const 212
    call $path_open
    call $check_status

    i32.const 212
    i32.load
    i32.const 32
    i32.const 1
    i32.const 216
    call $fd_write
    call $check_status
    i32.const 216
    i32.load
    local.get $bytes_read
    call $exit_on_short_write

    i32.const 200
    i32.load
    call $fd_close
    call $check_status
    i32.const 212
    i32.load
    call $fd_close
    call $check_status)

  (data (i32.const 0) "input.txt")
  (data (i32.const 16) "output.txt"))
