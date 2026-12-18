# Wasm GC Self-Hosting Core WASI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let an ordinary Do GC command module read and write files within a Wasmtime preopen through a small pinned WASI Preview 1 Core interface.

**Architecture:** Add a fail-closed `@core_import` declaration for a fixed set of WASI Preview 1 functions and typed Core linear-memory primitives. Implement safe bounded wrappers in `lib/wasi_p1_core.do` using one explicitly allocated scratch page whose base is retained by the caller and passed to each wrapper, SoA/flat-state loops, and Do `[u8]` arrays. Prove argument, file read/write, descriptor cleanup, and preopen boundary behavior after Wasmtime AOT.

**Tech Stack:** Existing Zig Stage 0 compiler, Do, Wasm GC Core/WAT, `wasm-tools`, Wasmtime CLI AOT, WASI Preview 1, shell integration tests.

**Spec:** `docs/superpowers/specs/2026-12-14-wasm-gc-self-hosting-core-wasi-design.md`

## Global Constraints

- The only compiler target in this milestone is Wasm GC Core.
- WAT remains the textual code-generation format. `wasm-tools parse` assembles it into Core Wasm.
- Wasmtime `compile -W gc=y` creates the host-specific AOT artifact.
- `--allow-precompiled` stays typed, explicit, and opt-in for `.cwasm` execution.
- Wasmtime preopens the workspace as guest `/workspace`.
- Core imports accept only namespace `wasi_snapshot_preview1` and the pinned members/signatures in the design.
- Keep SoA token arrays and flat-state parser control flow for the self-host critical path.
- Resolve tools from existing explicit environment overrides or `PATH`.

## Review Focus

- Unknown Core namespaces, members, and signature mutations must fail before WAT output.
- `memory.grow` failure must stop execution before any scratch address is used.
- Path, iovec, read-count, and output-count addresses must stay within the allocated scratch page.
- The caller must grow one fresh private scratch page with `wasi_scratch_init`, retain its base, and pass it to every wrapper. The wrapper checks page alignment and current bounds but cannot prove provenance. Callers reserve that page and serialize access to it. The wrapper preserves caller-owned pages and keeps using the supplied base after later caller growth.
- Short reads must append exactly the bytes reported. Short writes must resume at the unwritten byte.
- Guest arguments and paths containing spaces remain single logical values.
- An outside-workspace symlink must not expose host files.
- Returned `[u8]` values and their byte counts agree for empty, embedded-NUL, and full-chunk values.

---

### Task 1: Add pinned Core WASI import declarations

**Files:**

- Modify: `docs/grammar.peg`
- Modify: `docs/spec_rules.md`
- Modify: `src/build/parser.zig`
- Modify: `src/build/sema_imports.zig`
- Create: `src/build/codegen_core_imports.zig`
- Modify: `src/build/codegen_runtime_api.zig`
- Modify: `src/build/codegen_gc_sync.zig`
- Create: `src/build/test/compile_ok/828_core_wasi_fd_write_import.do`
- Create: `src/build/test/compile_ok/828_core_wasi_fd_write_import.expect`
- Create: `src/build/test/compile_err/828_core_wasi_unpinned_import.do`
- Create: `src/build/test/compile_err/828_core_wasi_unpinned_import.expect`
- Create: `src/build/test/compile_err/829_core_wasi_signature_drift.do`
- Create: `src/build/test/compile_err/829_core_wasi_signature_drift.expect`
- Create: `src/build/test/compile_err/832_core_wasi_unknown_member.do`
- Create: `src/build/test/compile_err/832_core_wasi_unknown_member.expect`
- Create: `src/build/test/compile_err/833_core_wasi_result_drift.do`
- Create: `src/build/test/compile_err/833_core_wasi_result_drift.expect`

**Interface:**

- Source declaration: `alias = @core_import("wasi_snapshot_preview1", "member", signature)`.
- Pinned signatures: `args_sizes_get(i32,i32)->i32`, `args_get(i32,i32)->i32`, `path_open(i32,i32,i32,i32,i32,i64,i64,i32,i32)->i32`, `fd_read(i32,i32,i32,i32)->i32`, `fd_write(i32,i32,i32,i32)->i32`, `fd_close(i32)->i32`, and `proc_exit(i32)->nil`.
- `CoreImport` fields in `codegen_core_imports.zig` are `source module`, `alias`, `member`, `params`, and `result`.
- Imports from the entry source and reachable local modules are collected together. Exact same member/signature pairs share one emitted WAT import, and source aliases resolve to that import.
- Consumes: ordinary module imports and the GC synchronous code-generation route.
- Produces: exact WAT Core imports with namespace `wasi_snapshot_preview1` and stable member names.

- [x] Write the accepted `fd_write` Core import fixture and exact WAT expectation.
- [x] Run the compile-ok fixture and confirm it fails before WAT emission because the Core import declaration is not implemented.
- [x] Write negative fixtures for an unpinned namespace, unknown member, parameter drift, and result drift, then confirm each fails before WAT output.
- [x] Implement the `CoreImport` shape and exact allowlist collector in `codegen_core_imports.zig`.
- [x] Implement WAT import emission and direct scalar call lowering in `codegen_gc_sync.zig`.
- [x] Run the compiler fixture matrix and `./src/build/test/run_tests.sh`.

### Task 2: Add bounded Core linear-memory intrinsics

**Files:**

- Modify: `lib/_.do`
- Modify: `docs/grammar.peg`
- Modify: `docs/spec_rules.md`
- Modify: `src/build/sema_function_calls.zig`
- Modify: `src/build/sema_tokens.zig`
- Modify: `src/build/codegen_gc_sync.zig`
- Modify: `src/build/codegen_names.zig`
- Modify: `src/build/codegen_storage_layout.zig`
- Create: `src/build/test/compile_ok/829_core_linear_memory_ops.do`
- Create: `src/build/test/compile_ok/829_core_linear_memory_ops.expect`
- Create: `examples/self-hosting/native-core-linear-memory.do`

**Interface:**

- `@linear_memory_size_pages() -> usize`
- `@linear_memory_grow(pages usize) -> usize, bool`, where `bool` is false on Wasm `memory.grow` failure.
- `@linear_memory_load_u8(address usize) -> u8`
- `@linear_memory_store_u8(address usize, value u8) -> nil`
- `@linear_memory_load_u32(address usize) -> u32`
- `@linear_memory_store_u32(address usize, value u32) -> nil`
- Loads/stores lower to Core memory instructions and retain Core Wasm bounds-trap behavior.

- [x] Write WAT expectation coverage for size, grow, byte/word load, and byte/word store.
- [x] Run the focused compile fixture and confirm the new intrinsics fail before implementation.
- [x] Implement fixed core signatures and ordinary GC Core lowering for all six intrinsics.
- [x] Add a runtime probe that grows one page, stores/loads known words and bytes, and traps on a forced invalid access.
- [x] Run the compiler fixture matrix, the focused probe, and `./src/build/test/run_tests.sh`.

### Task 3: Implement the bounded WASI Preview 1 Do wrapper

**Files:**

- Create: `lib/wasi_p1_core.do`
- Create: `examples/self-hosting/native-core-wasi-io.do`
- Create: `examples/self-hosting/native-core-wasi-io.expected.txt`
- Create: `examples/self-hosting/test_core_wasi_io.sh`
- Modify: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

**Interface:**

- `wasi_scratch_init() -> usize, bool`
- `wasi_arg_count(scratch_base usize) -> usize, i32`
- `wasi_arg(scratch_base usize, index usize) -> [u8], usize, i32`
- `wasi_open_read(scratch_base usize, path [u8]) -> i32, i32`
- `wasi_open_write(scratch_base usize, path [u8]) -> i32, i32`
- `wasi_read(scratch_base usize, fd i32, capacity usize) -> [u8], usize, i32`
- `wasi_write(scratch_base usize, fd i32, bytes [u8]) -> usize, i32`
- `wasi_close(fd i32) -> i32`
- `wasi_exit(code i32) -> nil`
- `wasi_arg_count` returns count including guest `argv[0]`. WASI call statuses are raw errno values. Wrapper bounds errors, invalid scratch bases, and zero-capacity reads use `EINVAL`; `wasi_scratch_init` reports allocation failure with `success=false`; impossible read counts use `EIO`. Reads of zero bytes mean EOF. `wasi_write` returns status `-1` for zero progress or an impossible write count without errno.
- The caller allocates one checked private 64 KiB scratch page per module instance and passes the retained base to wrappers. The page is reserved to the wrapper for the instance lifetime. I/O chunks are 4096 bytes.
- Scratch layout is pinned by the design: `argc=0`, `argv-buffer-size=4`, pointer vector at `8` with 64 entries, argument bytes at `512` with 16384-byte capacity, path at `16896` with 4096-byte capacity, iovec at `20992`, byte count at `21000`, and I/O buffer at `24576` with 4096-byte capacity.

- [x] Write the ordinary `do build` command fixture and shell gate for `argv[1]` input path, `argv[2]` output path, workspace input read, stdout write, output-file write, and descriptor close.
- [x] Run the new gate first and confirm the pinned Core imports are still missing.
- [x] Implement argument decoding and relative `path_open` in `lib/wasi_p1_core.do`.
- [x] Implement chunked `fd_read` and `fd_write` wrappers with exact byte-count/error propagation.
- [x] Add positive byte comparison, empty-file handling, and negative malformed-argument, errno, and outside-workspace symlink cases. Unit-test write progress with zero, partial, and complete counts.
- [x] Verify initialization preserves caller pages, wrappers keep using the explicitly supplied page after later caller growth, and zero-capacity reads return `EINVAL`.
- [x] Parse, validate, compile to `.cwasm`, and execute the ordinary Do command fixture through `run-core-gc`.
- [x] Run the smoke from the repository root and an unrelated temporary current directory.

### Task 4: Close the Core WASI prerequisite gate

**Files:**

- Modify: `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Modify: `README.md`

- [x] Record the exact imported WASI members/signatures, scratch-page ownership, chunk cap, tool versions, and AOT results.
- [x] Record the flat-state SoA parser as the initial Stage 1 representation and retain the explicit `[Token]`/nested-branch boundaries.
- [x] Run `git diff --check`, Zig formatting checks, all three self-hosting smoke scripts, the adapter test, and `./src/build/test/run_tests.sh`.
- [x] Keep the full Do compiler lexer/parser/sema/WAT emitter as a separate implementation plan derived from this gate.
