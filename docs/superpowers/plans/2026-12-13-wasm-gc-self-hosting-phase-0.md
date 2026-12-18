# Wasm GC Self-Hosting Phase 0 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Prove the Wasmtime AOT/WASI file-I/O path and inventory the Do language features required to implement the first self-hosted compiler.

**Architecture:** Extend the typed Wasmtime Core-GC runner with one preopened workspace and guest arguments. Add a Core WAT fixture that reads and writes files through the installed Wasmtime WASI CLI, then compile it through Core Wasm and AOT. Compile a focused Do compiler-primitives probe through the current Zig Stage 0 path. Record the observed tool versions and use the evidence to freeze the Stage 1 compiler subset before implementing the compiler.

**Tech Stack:** Existing Zig Stage 0 compiler, Do, WAT, `wasm-tools`, Wasmtime CLI AOT, WASI command imports, shell integration tests.

**Spec:** `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`

## Global Constraints

- The only compiler target in this milestone is Wasm GC Core.
- WAT remains the textual code-generation format. `wasm-tools parse` assembles it into Core Wasm.
- Wasmtime `compile -W gc=y` creates the AOT artifact. Preserve the portable Core Wasm artifact separately.
- The Stage 1 compiler runs with a single preopened workspace and explicit guest arguments.
- Resolve tools from explicit environment overrides or `PATH` and record versions for every gate.
- Do not add performance acceptance criteria.

## Review Focus

- The Wasmtime preopen must not expose files outside the selected workspace.
- Host paths containing spaces must remain one adapter argument.
- AOT compilation and execution must retain Wasm GC feature configuration.
- The Do probe must exercise actual GC Core execution, not only front-end type checking.
- Current Do feature gaps must be reported before choosing compiler representations.

### Task 1: Add a typed Wasmtime Core-GC execution option

**Files:**

- Modify: `src/build/toolchain.zig`
- Modify: `src/build/toolchain_cli.zig`
- Modify: `src/build/test/toolchain_adapter_test.zig`
- Modify: `src/build/test/check_toolchain_adapter_test.sh`

**Interface:**

- Extend `run-core-gc` to accept `run-core-gc <module> [--allow-precompiled] [--dir <host-dir>::<guest-dir>] [-- <guest-args...>]`.
- Permit zero or one preopened directory. Keep the directory argument before `--` and pass later values as guest arguments.
- Keep `--allow-precompiled` explicit and opt-in. Wasmtime warns that precompiled modules must come from a trusted Wasmtime compile step.
- Produce Wasmtime argv in the order `run -W gc=y [--allow-precompiled] [--dir <host-dir>::<guest-dir>] <module> [-- <guest-args...>]`.

- [x] Add adapter tests for no preopen, one preopen, guest arguments, repeated preopen rejection, malformed option order, and a host path containing spaces.
- [x] Run the adapter tests and verify the fake Wasmtime executable receives the exact argv.
- [x] Implement the typed argument shape and fixed argv builder in `toolchain.zig`, then expose its parser in `toolchain_cli.zig`.
- [x] Re-run the adapter tests and `bash src/build/test/check_toolchain_adapter_test.sh`.

### Task 2: Prove Core GC AOT and WASI workspace access

**Files:**

- Create: `examples/self-hosting/aot-wasi-workspace.wat`
- Create: `examples/self-hosting/test_aot_wasi_workspace.sh`

- [x] Add a Core module that opens a known file under `/workspace`, reads its bytes, writes them to stdout and a second file, and reports nonzero status on a failed operation.
- [x] Run `bin/do-toolchain parse-core` on the fixture and verify Core validation.
- [x] Run `bin/do-toolchain compile-core-gc` to create a `.cwasm` AOT artifact.
- [x] Run the compiled artifact with the workspace preopened as `/workspace` and compare stdout and output-file bytes.
- [x] Add a negative case proving a path outside `/workspace` cannot be read.
- [x] Run the script from the repository root and an unrelated temporary current directory.

### Task 3: Measure the Do compiler-primitives subset

**Files:**

- Create: `examples/self-hosting/compiler-primitives.do`
- Create: `examples/self-hosting/compiler_primitives_expected.do`
- Create: `examples/self-hosting/compiler-primitives.expected.txt`
- Create: `examples/self-hosting/compiler-primitives-wasi-preview1-unsupported.do`
- Create: `examples/self-hosting/compiler-primitives-wasi-preview1-unsupported.expect`
- Create: `examples/self-hosting/compiler-primitives-record-array-unsupported.do`
- Create: `examples/self-hosting/compiler-primitives-dynamic-parser-unsupported.do`
- Create: `examples/self-hosting/compiler-primitives-gc-unsupported.expect`
- Create: `examples/self-hosting/compiler_primitives_text_expected.do`
- Create: `examples/self-hosting/test_compiler_primitives.sh`
- Create: `examples/self-hosting/native-build-primitives.do`
- Create: `examples/self-hosting/native-build-imports.do`
- Create: `examples/self-hosting/native-build-loop-unsupported.do`
- Create: `examples/self-hosting/native-build-parser-invalid.do`
- Create: `examples/self-hosting/native-build-record-array-unsupported.do`
- Create: `examples/self-hosting/native-build-record-array-unsupported.expect`
- Create: `examples/self-hosting/test_native_gc_primitives.sh`
- Create: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

- [x] Make the Do probe exercise token-like records, a growable token sequence, nested expression representation and traversal, deterministic text emission, tail-recursive packed-token parsing control flow, local module imports, and compiler diagnostics.
- [x] Compile the probe with the current Stage 0 compiler, assemble its WAT, AOT-compile it, and run it through `run-core-gc`.
- [x] Verify the ordinary `do build` Stage 1 entry with native GC/AOT fixtures containing SoA arrays, a token record, a simple array scan, and local imported `[u8]` helpers. Record the nested-parser and record-array rejection boundary separately.
- [x] Compare the compiled test-runner report with checked-in expected output and add compile-time negative cases for unsupported WASI Preview 1 imports, record arrays, and dynamic token-array parser iteration.
- [x] Record each supported and blocked compiler requirement in the subset spec. Stage 1 remains pending until the Core command I/O and managed byte-buffer bridge have an explicit scope, and compiler-grammar fixtures cover the full token/state range.

### Task 4: Record the Phase 0 decision gate

**Files:**

- Modify: `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Modify: `docs/master_plan.md`
- Modify: `README.md`

- [x] Record the verified WASI import version, Wasmtime AOT command, preopen behavior, Stage 0/Stage 1 artifact names, tool versions, and smoke results.
- [x] Record Do compiler subset coverage, any blocker, its impact on self-hosting, and the minimum language change required.
- [x] Keep the full compiler implementation as a separate follow-up plan derived from the measured subset.
- [x] Run `git diff --check`, the adapter test, all three self-hosting smoke scripts, and `./src/build/test/run_tests.sh`.

## Phase 0 Completion Gate

Phase 0 is complete when the Core GC WASI module survives parse, AOT compile,
preopened file read/write, and boundary rejection, and the Do subset report
records either a tested compiler-source representation or an explicitly scoped
language change for every required construct. Phase 0 does not claim that the
compiler is self-hosted.
