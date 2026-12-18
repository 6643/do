# Wasm GC Self-Hosting Core WASI Boundary

Status: designed from the Phase 0 evidence on 2026-12-14.

## Goal

Let an ordinary Do GC build read one guest-supplied source path from a Wasmtime
preopen and write one output file, then AOT-compile and execute that command
module. Keep the artifact a Wasm GC Core Module and preserve the
`wasm-tools parse` -> `wasmtime compile -W gc=y` pipeline.

## Phase 0 Evidence

- Wasmtime 51.0.1 executes Core modules importing `wasi_snapshot_preview1` with
  a preopened workspace. The module exports its linear memory as `memory`.
- Ordinary Do GC build can grow and scan SoA scalar arrays, build scalar Token
  records, call imported helpers returning `[u8]`, and parse nested delimiters
  with a flat-state predicate loop. A malformed delimiter sequence traps under
  Wasmtime AOT.
- Ordinary GC build rejects arrays of Token records and the nested-branch
  spelling of the delimiter parser. Stage 1 uses SoA and flat parser-state
  predicates.
- Do has no Core WASI import declaration or linear-memory address operations.
- Wasmtime requires explicit `--allow-precompiled` to execute `.cwasm`.

## Decisions

1. Import the pinned Core namespace `wasi_snapshot_preview1` directly. Keep
   command I/O in the Core module, without a custom Wasmtime host shim or WIT
   Component path.
2. Add a dedicated declaration
   `alias = @core_import("wasi_snapshot_preview1", "member", signature)`.
   The initial allowlist is `args_sizes_get`, `args_get`, `path_open`,
   `fd_read`, `fd_write`, `fd_close`, and `proc_exit`, each with its exact
   WASI Preview 1 Core signature. Reject other namespaces, members, arities,
   and types before WAT emission.
3. Add explicit Core linear-memory intrinsics with `usize` byte addresses:
   `@linear_memory_size_pages() -> usize`,
   `@linear_memory_grow(pages usize) -> usize, bool`,
   `@linear_memory_load_u8(address usize) -> u8`,
   `@linear_memory_store_u8(address usize, value u8) -> nil`,
   `@linear_memory_load_u32(address usize) -> u32`, and
   `@linear_memory_store_u32(address usize, value u32) -> nil`.
   These intrinsics expose the Core WASI ABI memory explicitly. Do wrappers
   check the address/length pair before every access.
4. Let the caller allocate one private scratch page per module instance using
   `wasi_scratch_init() -> usize, bool`, then retain and pass the returned base
   to every memory-using WASI wrapper. This avoids inferring ownership from
   `memory.size - 1`, which could select a caller-owned page, and keeps the
   scratch base stable when the caller later grows memory. The initializer
   always grows one fresh page, even when memory already has pages. Wrappers
   validate that the supplied base is page-aligned and refers to an existing
   page. They cannot prove its provenance, so callers must pass the retained
   initializer result. The caller reserves that page for the wrapper, must not
   access it directly, and must serialize wrapper calls using the same page.
   The initializer returns the old page count and a success flag
   derived from Wasm's all-ones failure sentinel. Scratch offsets are
   `argc=0`, `argv-buffer-size=4`,
   `argv-pointers=8` with a 64-pointer cap, `argv-strings=512` with a 16384-byte
   cap, `path=16896` with a 4096-byte cap, `iovec=20992`, `byte-count=21000`,
   and `io-buffer=24576` with a 4096-byte cap. Reject over-capacity arguments
   before using the vector/buffer.
   Read and write longer files in multiple chunks.
5. Keep file contents and token data in Do `[u8]` arrays. The Preview 1
   wrappers copy each bounded chunk between the Do array and the scratch page.
   Stage 1 stores tokens in SoA arrays and expresses nested parsing with the
   tested flat-state transition shape.
6. Open only paths relative to preopened descriptor 3. Read uses `oflags=0`
   and `FD_READ=2`. Output uses `oflags=O_CREAT|O_TRUNC=9` and `FD_WRITE=64`.
   The Stage 1 smoke accepts explicit input and output relative paths, checks
   read/write/close errno, validates short writes, compares output bytes, and
   checks escape rejection for an outside-workspace symlink.
7. Preserve the single GC Core target and the current explicit tool
   resolution. The new path does not change Component, WIT P3, async/resource,
   or arbitrary producer admission.

## Module Flow

```mermaid
flowchart LR
    A[Do command module] --> B[Do byte and SoA token arrays]
    B --> C[copy one 4096-byte chunk]
    C --> D[linear-memory scratch page]
    D --> E[WASI Preview 1 Core import]
    E --> D
    D --> C
    C --> B
    E --> F[Wasmtime preopened workspace]
```

## Error Semantics

- Each WASI Preview 1 call exposes its errno to the Do wrapper. The wrapper
  does not convert errno to success or discard it.
- Wrapper-generated bounds errors use `EINVAL` (28), scratch-page allocation
  failure uses `ENOMEM` (48), and an impossible read count uses `EIO` (29).
- `memory.grow` failure is surfaced as `success=false`. The wrapper checks
  this before computing a scratch address.
- A short read is successful and returns the byte count. A zero-byte read
  means EOF. `wasi_read` rejects zero capacity with `EINVAL` so callers cannot
  mistake a request that transferred no bytes for EOF.
- A short write remains visible and the wrapper continues at the unwritten
  suffix. Errno, zero progress on a non-empty write, or an impossible byte
  count fails the command. Zero progress and an impossible write count return
  status `-1` because the Core call supplied no errno for those cases.
- Invalid linear-memory accesses retain Wasm trap semantics. The wrapper
  derives all scratch addresses from its checked page allocation and validates
  offsets against the page size before copying.
- The command calls `proc_exit` with a nonzero value after a parse, I/O, or
  output failure.

## Do Wrapper API

`lib/wasi_p1_core.do` exposes these signatures:

```do
wasi_scratch_init() -> usize, bool
wasi_arg_count(scratch_base usize) -> usize, i32
wasi_arg(scratch_base usize, index usize) -> [u8], usize, i32
wasi_open_read(scratch_base usize, path [u8]) -> i32, i32
wasi_open_write(scratch_base usize, path [u8]) -> i32, i32
wasi_read(scratch_base usize, fd i32, capacity usize) -> [u8], usize, i32
wasi_write(scratch_base usize, fd i32, bytes [u8]) -> usize, i32
wasi_close(fd i32) -> i32
wasi_exit(code i32) -> nil
```

Every status result is a raw errno. A failed `wasi_scratch_init` reports
`success=false`. Callers allocate once, retain the returned base, and pass it
to each wrapper that uses linear memory and serialize use of that page. Invalid
wrapper bases return `EINVAL`.
`wasi_arg_count` includes guest `argv[0]`.
The test command uses `argv[1]` for the input path and `argv[2]` for the output
path. `wasi_arg` returns one NUL-free argument as a Do `[u8]` value.

## Exit Gate

The ordinary `do build` smoke must import only the pinned Preview 1 interface,
grow and reuse scratch memory, read a source file from the preopen in bounded
chunks, write the same bytes to another path, print a successful result, close
both descriptors, and trap/exit nonzero on malformed arguments, errno, a short
write that cannot be completed, or an outside-workspace symlink. Run the Core
module through parse, validate, Wasmtime AOT, and AOT execution. The Stage 0
adapter and complete repository suite remain green.
