# Wasm GC Self-Hosting First Target Design

**Status:** Phase 0 and Core WASI prerequisite gates completed on 2026-12-14. Stage 1 Do compiler implementation remains pending.

## Goal

Make a Do-implemented compiler compile its own source to one Wasm GC Core
Module, then use Wasmtime AOT to produce and execute the host-specific compiled
module. Correct bootstrap behavior is the first release criterion. Performance
optimization is outside this milestone.

## Current Repository Evidence

- The checked-in compiler entry point and lexer, parser, semantic analysis, and
  WAT code generator are implemented in Zig under `src/`.
- `do build` writes WAT. `do run` parses that WAT into Core Wasm and executes
  it through the Node runner.
- The typed toolchain adapter already exposes `compile-core-gc`, mapped to
  `wasmtime compile -W gc=y`, and `run-core-gc`.
- No Do implementation of the compiler exists in `src/` or `lib/`. The new
  `examples/self-hosting/` files are Phase 0 probes, not a compiler.
- The roadmap previously left compiler self-hosting unresolved in
  `docs/design/2026-08-04-automatic-decision-summary.md`.

## Decisions

1. The first self-hosted target is Wasm GC Core. The existing GC-only default
   compiler route remains the basis for Stage 0. ARC remains a test oracle.
2. The existing Zig compiler serves as Stage 0 during bootstrap. The Stage 1
   compiler implementation is written in Do and compiles its own source.
3. Stage 1 writes Core Wasm binary bytes directly. WAT is a diagnostic view
   produced by `wasm-tools print`. Binaryen `wasm-opt` is optional before
   `wasmtime compile -W gc=y` produces the host-specific AOT artifact.
4. The Stage 1 compiler runs as a Wasmtime WASI command module with a
   preopened workspace for source and output files. The ordinary GC Core route
   now admits a fixed `wasi_snapshot_preview1` import set and explicit
   linear-memory operations used by `lib/wasi_p1_core.do`.
5. The first Do compiler subset must compile the compiler source and a small
   Core GC smoke program. It does not need parity with every current Do
   feature. A capability inventory will define the required language subset
   before compiler implementation begins.
6. The canonical portable artifact is Core Wasm. Wasmtime's `.cwasm` artifact
   is specific to the target host and is recorded separately.
7. Tool versions and paths are resolved through the current explicit
   environment overrides or `PATH`; each bootstrap gate records probe output
   and tool versions.

## Bootstrap Model

```mermaid
flowchart LR
    D[Do compiler source] --> Z[Stage 0 Zig compiler]
    Z --> W0[Stage 0 WAT]
    W0 --> P0[wasm-tools parse]
    P0 --> M0[Stage 1 Wasm GC Core]
    M0 --> A0[Wasmtime AOT]
    A0 --> C1[Stage 1 compiler]
    D --> C1
    C1 --> W1[Stage 1 WAT]
    W1 --> P1[wasm-tools parse]
    P1 --> M1[Stage 2 Wasm GC Core]
    M1 --> A1[Wasmtime AOT]
    A1 --> C2[Stage 2 compiler]
    D --> C2
    C2 --> W2[Stage 2 Wasm]
```

Stage 1 and Stage 2 must emit identical normalized WAT for the same compiler
source and arguments. Both AOT compilers must compile and run the same smoke
program under Wasmtime.

## Phase Gates

| Phase                      | Exit condition                                                                                                                                                                                              |
| -------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0. Bootstrap prerequisites | A Wasm GC Core WASI command module reads and writes within a preopened directory after Wasmtime AOT. A Do-language capability probe exercises the data structures and text generation needed by a compiler. |
| 1. Do compiler subset      | The Do source contains lexer, parser, semantic checks, module loading, diagnostics, and direct Core Wasm emission sufficient to compile itself and the selected smoke program.                              |
| 2. Stage 0 build           | The current Zig compiler compiles the Do compiler source to WAT, and the host driver assembles and AOT-compiles it.                                                                                         |
| 3. Stage 1 self-compile    | The AOT Stage 1 compiler reads its source from the preopened workspace and emits Stage 2 Core Wasm that matches Stage 1 after canonical `wasm-tools print`.                                                 |
| 4. Stage 2 execution       | The AOT Stage 2 compiler repeats the same compile and runs the Core GC smoke program with the expected output.                                                                                              |

## Phase 0 Evidence

- Tool versions were Zig `0.17.1`, `wasm-tools 1.263.0`, Wasmtime `51.0.1`,
  and Node `v26.15.0`.
- Stage 0 is the checked-in Zig executable `bin/do`. The Do probe artifacts
  were `compiler-primitives.wat`, `compiler-primitives.wasm`, and the
  host-specific `compiler-primitives.cwasm`. A Stage 1 compiler has not been
  produced. Its planned artifact sequence is `<compiler>.wat`,
  `<compiler>.wasm`, and `<compiler>.cwasm`.
- The WASI command fixture imports Preview 1 functions from
  `wasi_snapshot_preview1`, exports linear memory as `memory`, and passes
  `wasm-tools parse`, Core validation, Wasmtime `compile -W gc=y`, and AOT
  execution through `run-core-gc --allow-precompiled`.
- A host workspace path containing spaces was mapped to guest `/workspace`.
  The AOT module copied known input bytes to stdout and a second file. A
  symlink to a file outside the preopen caused the module to exit nonzero.
- Wasmtime requires the explicit `--allow-precompiled` option for `.cwasm`.
  The typed runner keeps this option opt-in and the smoke test runs the artifact
  produced by its own AOT step.
- The Do primitive probe passed Stage 0 compilation, Core parsing and
  validation, the compiled test-runner expected-output comparison, Wasmtime AOT,
  and `run-core-gc` execution.
- Separate ordinary `do build` probes containing scalar SoA arrays, a token
  record, a bounded scan loop, flat-state nested-delimiter parsing, malformed
  token trap, and two locally imported `[u8]` helpers passed Core validation,
  Wasmtime AOT, and AOT execution. Ordinary GC build still rejects `[Token]`
  arrays and nested-branch parser spelling. Stage 1 will use the verified SoA
  and flat-state parser form.
- `bash src/build/test/check_toolchain_adapter_test.sh` and all three
  self-hosting smoke scripts passed from the repository root. All three smoke
  scripts also passed from an unrelated temporary current directory.
- Repeated `./src/build/test/run_tests.sh` runs, including the final parser
  probe update, reported `14/14` build steps and `test success`. An earlier
  complete run explicitly reported `74/74` tests passed. `git diff --check`,
  shell syntax checks, and targeted `zig fmt --check` passed.
- The measured representations and rejected imports are recorded in
  `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`.

## Core WASI Prerequisite Gate

- `@core_import` accepts exactly seven Preview 1 members in
  `wasi_snapshot_preview1`: `args_sizes_get(i32,i32)->i32`,
  `args_get(i32,i32)->i32`,
  `path_open(i32,i32,i32,i32,i32,i64,i64,i32,i32)->i32`,
  `fd_read(i32,i32,i32,i32)->i32`,
  `fd_write(i32,i32,i32,i32)->i32`, `fd_close(i32)->i32`, and
  `proc_exit(i32)->nil`. Unknown namespace/member/signature inputs fail before
  WAT emission.
- Core linear-memory intrinsics expose memory 0 page size/grow and `u8`/`u32`
  load/store operations with Wasm bounds traps. The command calls
  `wasi_scratch_init` once, retains the returned base, and passes it to wrappers.
  This grows one private 64 KiB scratch page per module instance, preserves
  caller pages, and keeps the argv pointer vector at offset 8 for up to
  64 entries, argv bytes at offset 512 for up to 16384 bytes, path bytes at
  offset 16896 for up to 4095 bytes plus NUL, the iovec at 20992, the result
  count at 21000, and the chunk buffer at 24576 for 4096 bytes.
- The linear-memory AOT probe attempts a 65537-page growth, verifies the
  Wasm32 `memory.grow` failure flag, then successfully grows one page and
  exercises byte/word access. A separate out-of-bounds load traps after AOT.
- `lib/wasi_p1_core.do` copies between GC `[u8]` values and linear memory in
  bounded chunks. Zero-capacity reads return `EINVAL` so they cannot report
  false EOF. `test_core_wasi_io.sh` compiles an ordinary Do command through
  Core parse/validate, Wasmtime AOT, and AOT execution. It verifies guest
  arguments containing spaces, embedded-NUL file contents, empty and
  multi-chunk files, stdout and output-file bytes, descriptor closes, malformed
  argument counts, missing input, and rejection of an outside-workspace symlink.
  The Wasmtime 51.0.1, `wasm-tools` 1.263.0, and Zig 0.17.1 gates passed on
  2026-12-14.
- `run-core-gc` passes typed guest arguments directly to WASI `argv` after
  consuming the adapter-level `--` delimiter. The AOT smoke passes from the
  repository root and an unrelated temporary working directory.

The separate Phase 0 paragraph remains historical evidence for the initial Do
representations. The combined prerequisite gates establish Do-source Core WASI
command I/O and its GC-array/linear-memory copy boundary. They do not establish
a complete Do compiler implementation.

## Scope Boundaries

- Keep one Wasm GC Core binary output target for this milestone. WAT is a
  diagnostic view produced by `wasm-tools print`.
- Keep Component Model, WIT P3, general async/resource lowering, and new
  producer shapes outside the self-host critical path.
- Keep optimizer work outside the milestone. Prefer readable Do compiler code
  and deterministic output.

## Stage 1 Follow-up Conditions

- Use the established Core WASI interface and bounded linear-memory/GC-array
  copy boundary from this design for compiler command I/O.
- Use local imports, SoA token arrays, flat-state parser control flow, and
  bounded byte buffers in `docs/superpowers/plans/2026-12-14-wasm-gc-self-hosting-stage-1.md`.
- Extend grammar coverage for the compiler's actual lexer/parser/sema/binary
  source as implementation slices are selected. `[Token]` record arrays and
  nested-branch parser spelling remain outside the measured build subset.
- Define normalized `wasm-tools print` comparison rules if source paths or
  non-semantic names vary between bootstrap stages.
