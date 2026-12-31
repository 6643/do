# Wasm GC Self-Hosting Stage 1 Do Compiler Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Implement the first compiler in Do and prove the Zig Stage 0 compiler can build it to Wasm GC Core, after which the AOT Stage 1 compiler compiles its own source and a selected smoke program.

**Architecture:** Keep the compiler sources in `src/selfhost/` and use the Core WASI wrappers from `lib/wasi_p1_core.do`. The measured Stage 0 route cannot return records containing arrays or multiple managed-array results, so store tokens, modules, AST nodes, and semantic facts in caller-owned linear-memory SoA regions. Pass their bases/capacities explicitly and return scalar indexes and diagnostics. Implement only the statically selected Do subset needed by the compiler source and smoke program, then close the Stage 0 -> Stage 1 -> Stage 2 bootstrap loop with direct Core Wasm output and canonical `wasm-tools print` comparison.

**Tech Stack:** Existing Zig Stage 0 compiler, Do, Wasm GC Core/WAT, `wasm-tools`, Wasmtime CLI AOT, WASI Preview 1.

**Specs:** `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md` and `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`.

当前进度、续做入口和复现命令见 [Stage 1 交接记录](../../../.superpowers/sdd/2026-12-14-wasm-gc-self-hosting-stage-1/progress.md).

## Global Constraints

- The only compiler target in this milestone is Wasm GC Core.
- Stage 1 codegen writes Core Wasm binary bytes directly into the caller-owned output arena. WAT is retained only as a diagnostic/normalization view.
- Wasmtime `compile -W gc=y` creates the host-specific AOT artifact.
- The Zig compiler in `bin/do` is Stage 0 and builds the Do implementation in `src/selfhost/`.
- Stage 1 runs as a Wasmtime WASI command module with the preopened workspace mapped to `/workspace`.
- `lib/wasi_p1_core.do` uses the fixed `wasi_snapshot_preview1` imports and explicit `wasi_scratch_init` base contract.
- Keep SoA token arrays and flat-state parser control flow. Do not use `[Token]` record arrays or nested-branch scan loops.
- Store internal dynamic tables in explicit linear-memory SoA regions. Managed arrays may be used as local byte buffers inside a function, but Stage 0 does not support returning managed arrays from local functions.
- Stage 1 reserves a 440-page compiler arena after the one-page WASI scratch allocation. The flattened module source graph is capped at 1,300,000 bytes and 64 modules. The binary output is capped at 2,097,152 bytes. Reject capacity overflow before writing a partial output file.
- Support only the grammar exercised by `src/selfhost/` and the checked-in smoke program. Do not add Component/WIT, async/resource, optimization, or another backend work.
- Resolve tools from explicit environment overrides or `PATH`, and record versions in the final gate.

## Review Focus

- An unterminated string, invalid byte, or malformed declaration must return a stable source diagnostic and produce no partial WAT.
- An import cycle, missing module, missing symbol, or alias collision must fail before code generation.
- Guest source and output paths with spaces must remain single arguments under the preopen.
- Source and output files larger than one 4096-byte I/O chunk must be read and written without byte loss.
- Invalid scratch bases, Core import signature drift, and `memory.grow` failure must stop before memory-backed WASI buffers are accessed.

---

### Task 1: Add the Stage 1 SoA lexer

**Files:**

- Create: `src/selfhost/lexer.do`
- Create: `src/selfhost/probe_lexer_memory.do`
- Create: `examples/self-hosting/test_stage1_compiler.sh`
- Modify: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

**Interface:**

- `lex_to_memory(source_base usize, source_length usize, token_base usize, token_capacity usize, token_start usize) -> usize, i32, usize` reads source bytes from linear memory, appends token kinds/source starts/source lengths into three `i32` SoA columns, and returns this source's token count, diagnostic code, and diagnostic byte offset.
- Column addresses are `token_base + (token_start+index)*4`, `token_base + token_capacity*4 + (token_start+index)*4`, and `token_base + token_capacity*8 + (token_start+index)*4`. Token starts and lengths use the Wasm32 `i32` representation. The fixed capacity lets module tokens append without changing the SoA column pitches.
- Require `source_length <= 1,100,000`, `token_start <= token_capacity`, and `source_length + 1 <= token_capacity - token_start`, with `token_capacity <= 1,300,000`. The extra slot is required for EOF even when every source byte is punctuation.
- `token_base` is 64 KiB page-aligned. Both spans cover current memory, and their enclosing page ranges must be disjoint. `source_base` may point to any byte within the source pool.
- Token kinds are `identifier=1`, `integer=2`, `string=3`, `eof=4`; one-byte punctuation uses its ASCII value.
- String-token spans include the opening and closing quotes. Identifiers and decimal integers are ASCII. `//` comments end at LF or CR, and ASCII whitespace is skipped.
- Consume: the Phase 0 SoA arrays, source spans, arrays, loops, flat-state predicates, and scalar multi-result assignments.
- Produce: deterministic token SoA columns and source-located lexical errors for Tasks 2 and 3. The source and token columns remain in the caller's arena.

- [x] Write `probe_lexer_memory.do` for identifiers, decimal integers, printable punctuation, strings and supported escapes, LF/CR comments, empty input/EOF, unterminated strings, invalid bytes, unknown escapes, insufficient capacity, token-plane append, unaligned source, misaligned token base, overlapping source/token page ranges, and out-of-bounds storage.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh lexer` and confirm the probe cannot import `lex` before implementation.
- [x] Confirm Stage 0 rejects both a record containing SoA arrays (`UnsupportedGcSyncType`) and a multi-result signature with multiple array results (`UnsupportedGcSyncResult`). Store the columns in linear memory and return scalar metadata.
- [x] Implement `lex_to_memory` using parallel scalar arrays. Return the first lexical error code and byte offset without dropping prior source-span information.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh lexer` through Stage 0 build, Core parse/validation, Wasmtime AOT, and execution.
- [x] Record the exact accepted byte/escape behavior in the compiler subset spec.

### Task 2: Parse the compiler-source grammar into flat nodes

**Files:**

- Create: `src/selfhost/parser.do`
- Create: `src/selfhost/probe_parser.do`
- Modify: `examples/self-hosting/test_stage1_compiler.sh`
- Modify: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

**Interface:**

- `parse_module(source_base usize, source_length usize, token_base usize, token_capacity usize, token_start usize, token_count usize, node_base usize, node_capacity usize, node_start usize, module_index usize, delimiter_stack_base usize, delimiter_stack_capacity usize) -> usize, i32, usize` writes node columns to memory and returns node count and the first parse diagnostic.
- Store six `i32` SoA columns for node kind, first token index, token count, first child index, next sibling index, and owner module index at `node_base + (node_start+index)*4 + column*node_capacity*4`. Use `4294967295` as the no-index sentinel. Node and token indexes in AST links include the global `token_start` and `node_start` offsets.
- Use `delimiter_stack_base` as a byte stack. Push the expected closing byte for each `(`, `[`, or array-literal `{` encountered in a declaration/statement span. Reject unmatched or mismatched closers with code `2`, reporting that closer's source offset. An unclosed span reports code `2` at its final token end. Stack exhaustion returns code `3` before writing beyond the supplied region.
- Node kinds are `module=1`, `import=2`, `function=3`, `parameter=4`, `result=5`, `local=6`, `assignment=7`, `if=8`, `loop=9`, `break=10`, `return=11`, `expression_statement=12`, `block=13`, and `continue=14`. Child order follows source order. Expression bytes remain available through each owning declaration/statement's source token span.
- Parse module imports, Core imports, function signatures, typed locals, multi-assignment, `if/else`, `loop`, `break`, `return`, expression statements, and simple assignments. Keep expressions as source token spans for Tasks 4 and 5 to inspect.
- Parse signed decimal literals and nested `@` calls inside expression spans without constructing expression nodes.
- Parser diagnostics are `1` for unexpected token, `2` for missing/mismatched delimiter, and `3` for node-capacity overflow. Report the offending token start, or EOF start for a missing closing delimiter.
- Keep the scanner/parser source in the already tested flat-state form. The compiler source itself uses no structs, unions, generics, async syntax, or record arrays.
- Consume: Task 1 token columns at explicit linear-memory offsets and diagnostics.
- Produce: source-span-preserving nodes for module loading, semantic analysis, and code generation.

- [x] Write a probe with local and Core imports, multiple functions, a multi-result call, signed decimal, a nested `@` call, an array operation, an `if`, a loop, inline guard statements, a malformed delimiter, and capacity errors with expected offsets.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh parser` and confirm the parser probe fails when `parser.do` is absent.
- [x] Implement the flat node arrays and iterative source-span parser. Keep expression token spans for sema/codegen inspection and do not allocate expression nodes.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh parser` and verify exact node kinds, links, source spans, and diagnostics after AOT.
- [x] Update the subset spec with the grammar forms exercised by this probe and the expression-span boundary.

### Task 3: Load the static module graph and pinned Core imports

**Files:**

- Create: `src/selfhost/module_graph.do`
- Create: `src/selfhost/probe_module_graph.do`
- Modify: `examples/self-hosting/test_stage1_compiler.sh`
- Modify: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

**Interface:**

- `load_module_graph(entry_path [u8], scratch_base usize, graph_base usize, graph_capacity usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, delimiter_stack_base usize, delimiter_stack_capacity usize) -> usize, i32, usize` reads reachable sources, invokes `lex_to_memory` and `parse_module` with advancing token/node indexes, and returns module count plus the first diagnostic. Store total token, node, and import counts in the graph header.
- Graph source bytes occupy `[graph_base, graph_base+1300000)`. Path bytes occupy `[graph_base+3538880, graph_base+3801024)`, leaving the module and import columns at their existing offsets. Module columns begin at offset `1310720`, each with 64 entries: path starts, path lengths, source starts, source lengths, token starts, token counts, node starts, and node counts.
- Import columns begin at offset `1312768`, each with capacity 131072: source module, target module, alias token index, and symbol token index. Store six header words at `graph_base+3801024` for module/token/node/import counts and the first diagnostic code/offset. Total required graph capacity is 3801088 bytes.
- Resolve `@lib("file.do", symbol)` under `/workspace/lib` and `@lib("./file.do", symbol)` relative to the importing file. Preserve `(source module, alias)` identity.
- Deduplicate repeated imports by normalized guest path. Reject missing files, import cycles, path escapes, duplicate aliases, unknown Core members, and signature drift before WAT generation.
- Accept only the seven signatures in the Core WASI design. Keep source bytes in one buffer with module span arrays rather than arrays of token records or arrays of module records.
- Consume: Task 2 import-node SoA columns and Core WASI wrapper contracts.
- Produce: a stable ordered module graph and resolved import records for Task 4.

- [x] Write probes for two importing modules, repeated import deduplication, missing module/symbol, a cycle, duplicate aliases, path escape, all seven exact Core signatures, unknown Core member, and a drifted result type.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh modules` and confirm the probe cannot be built before `probe_module_graph.do` and `module_graph.do` exist.
- [x] Implement preopen-relative source loading, normalized module paths, cycle detection, alias binding, bounded source accumulation, and the fixed Core-import admission table.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh modules` and verify every invalid case fails before graph acceptance and the AOT probe validates successful records.
- [x] Update the subset spec with path normalization, aggregate capacity, Core-import signatures, and cycle policy.

### Task 4: Add type and name analysis for the selected subset

**Files:**

- Create: `src/selfhost/sema.do`
- Create: `src/selfhost/probe_sema.do`
- Modify: `examples/self-hosting/test_stage1_compiler.sh`
- Modify: `docs/superpowers/specs/2026-12-13-do-self-host-compiler-subset.md`

**Interface:**

- `analyze_module_graph(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize) -> usize, i32, usize` writes node-to-symbol and node-to-type SoA tables and returns symbol count and the first diagnostic.
- Store six `i32` columns at pitches of `semantic_capacity*4`: node symbol id, node type id, symbol name token index, symbol owner module index, symbol scope parent id, and symbol type id. Local names are scoped to their containing function. Function/import names are module-scoped.
- The type set is the subset used by the compiler source and smoke program: `u8`, `i32`, `u32`, `i64`, `u64`, `usize`, `bool`, `[u8]`, `[i32]`, and `[usize]`.
- Check duplicate declarations, unresolved names, call arity and argument types, result assignment arity, array element/index types, and the fixed signatures of builtins and Core imports.
- Consume: Tasks 1-3 linear-memory token, module, and parsed-node tables.
- Produce: explicit symbol/type tables and stable source diagnostics for Task 5.

- [x] Write valid and invalid probes for shadowing, duplicate names, unknown names, call arity, mismatched assignments, and array element/index types.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh sema` and confirm expected failures before semantic analysis exists.
- [x] Implement symbol collection followed by reference/type validation over the flat module/node tables.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh sema` and verify exact error codes and offsets after AOT. The wrong-element probe records the observed diagnostic offset at the `@put` call start.
- [x] Record unsupported language forms as an explicit Stage 1 boundary in the subset spec.

### Task 5: Emit deterministic Wasm GC Core binary

**Files:**

- Create: `src/selfhost/codegen.do`
- Create: `src/selfhost/probe_codegen.do`
- Create: `examples/self-hosting/bootstrap-smoke.do`
- Modify: `examples/self-hosting/test_stage1_compiler.sh`

**Interface:**

- `emit_module_wasm(graph_base usize, token_base usize, token_capacity usize, node_base usize, node_capacity usize, semantic_base usize, semantic_capacity usize, output_base usize, output_capacity usize) -> usize, i32, usize` writes Core Wasm bytes into the output arena and returns output length or a source diagnostic.
- Emit function signatures, locals, direct calls, scalar operations, flat `if/loop` control flow, supported GC arrays, exact Core imports, memory export, and the required array runtime helpers.
- Preserve stable module/function ordering and stable generated names. Do not add optimization passes.
- Consume: Tasks 1-4 validated linear-memory module, token, node, symbol, and type tables.
- Produce: directly validatable Core Wasm for the smoke program and Stage 1 compiler source.

- [x] Write the smoke program and normalized Wasm expectations for scalar control flow, one local helper import, byte-array operations, and a pinned Core import.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh codegen` and confirm Stage 0 cannot call the Stage 1 emitter before implementation.
- [ ] Complete deterministic Core Wasm emission from the semantic tables and SoA node links for the smoke program and Stage 1 compiler source.
- [x] Run the bounded `codegen-empty`, `codegen-scalar`, `codegen-add`, `codegen-many`, `codegen-multivalue`, `codegen-many-modules`, and `codegen-core-imports` probes through Core validation, Wasmtime AOT, execution, and normalized WAT comparison. The multi-function probes verify source-order function indexes, a non-final `start`, arbitrary scalar parameter names, local `@lib` linking, pinned Core imports, and imported function indexes. The `codegen-many` gate covers a two-parameter `@add(first, second)` helper. The `codegen-many-modules` fixture puts the seven pinned Core imports from `wasi_p1_core.do` in the imported module and a duplicate `proc_exit` import in the root. The complete two-module smoke probe also passes its direct and optimized WAT gates.
- [x] Emit a no-parameter helper with two Core `i32`-carrier results from constant `i32` and `bool` values. The `codegen-many` gate checks the `184/185`-byte capacity boundary and compares the normalized module.
- [x] Emit a no-argument two-result helper call assigned to the first two zero-initialized scalar locals, and emit an empty two-parameter void helper. The `codegen-multivalue` gate checks reverse-order `local.set`, the `(i32, i32) -> nil` helper type, exact capacity rejection before writing, Core validation, Wasmtime execution, and normalized WAT.
- [x] Emit a cross-module three-argument call returning two scalar values into local targets. The `codegen-multi-arg` gate covers scalar local/literal arguments and a nullable GC `[u8]` argument, imported function index calculation, reverse-order result stores, Core validation, Wasmtime execution, and normalized WAT. The array-argument helper body in this gate returns constants, so the real `wasi_write` wrapper body remains uncovered.
- [x] Emit a GC `[u8]` local initialized from a string literal and support up to three sequential `if @eq(parameter, integer)` branches that replace it with string literals. The `codegen-multivalue` gate validates the emitted GC array type, each local assignment, capacity rejection, Wasmtime execution, and normalized WAT.
- [x] Emit multiple single-module scalar helper functions in source order, resolve a direct call to a later function, and compute the `_start` export index from the `start` function node.
- [x] Emit a cross-module scalar helper call when Core imports are declared in an imported module and the root repeats `proc_exit`. The gate checks all seven `wasi_p1_core.do` member signatures, duplicate import indexing, source-order function indexes, Core validation, Wasmtime AOT/execution, and normalized WAT.
- [x] Run the full smoke probe through direct Core validation, optional Binaryen `wasm-opt`, Wasmtime AOT, execution, and normalized WAT comparison.
- [x] Keep normalized direct and optimized Wasm comparisons with `wasm-tools print`.

The emitter writes Wasm section bytes directly into the caller-owned linear-memory output region and traverses the supplied graph for bounded source shapes. `codegen-empty` covers an empty `start() {}` module. `codegen-scalar` covers an `i32` parameter, `bool` result, an `@eq`-initialized `bool` local returned by name, a direct helper call with a source-derived name, and an empty `if`. `codegen-add` separately covers scalar `@add` and a direct call using a different function name. `codegen-many` covers a start function with a zero-initialized scalar local before scalar helper calls, one-, two-, and three-parameter helpers, source-order function indexes, a non-final start export, two-parameter return and `@add` helper bodies, a no-parameter helper returning constant `i32` and `bool` values, and a direct call to function index `3`. The multi-result helper path accepts two scalar results with Core `i32` carriers and bounded constant-return bodies. `codegen-multivalue` covers a no-argument call assigned to zero-initialized scalar locals, reverse-order result stores, a void helper, a GC string local, conditional string replacement, and scalar discard assignments. `codegen-multi-arg` covers cross-module three-argument calls with scalar locals, integer literals, and a nullable GC `[u8]` argument for a two-result helper. This verifies the GC parameter type and call lowering, while the helper body returns constants. `codegen-module-graph` covers `core_import_signature_matches` and `memory_ranges_overlap`, with Core validation, Wasmtime AOT compilation, and generated-module execution. Its `start` calls `identity`; the specialized helper bodies are present in the validated binary, while their runtime behavior remains unverified by this gate. The actual `wasi_write` wrapper body, general multi-statement `start` lowering, and the Stage 1 driver control flow remain outside the verified surface. `codegen-many-modules` covers local helper linking, all seven pinned Core imports, duplicate `proc_exit`, and a GC string local. `codegen-core-imports` covers `fd_close` and `proc_exit` imports and their function indexes. Stage 0 builds the compiler into a Core Wasm module and the AOT compiler loads and semantically analyzes the complete source graph. Task 5 remains open while the emitter is being compiled from source.

The module-graph gate validates both token-kind access arities, linked import addressing, byte serialization and top-level function scope lookup. The portable result of the full-source semantic pass was unchanged after moving from a flat node scan to the ordered root child list, with execution time dropping from 197.44 to 16.41 seconds on that input. The previous full-source rejection at `write_uleb` requires scalar locals, calls, loops and guard control. The complete Wasmtime-generated compiler, canonical comparisons and Stage 2 smoke remain pending.

### Task 6: Add the Stage 1 WASI command driver

**Files:**

- Create: `src/selfhost/main.do`
- Modify: `src/selfhost/lexer.do`
- Modify: `src/selfhost/parser.do`
- Modify: `src/selfhost/module_graph.do`
- Modify: `src/selfhost/sema.do`
- Modify: `src/selfhost/codegen.do`
- Modify: `examples/self-hosting/test_stage1_compiler.sh`

**Interface:**

- Guest arguments are exactly `<input-entry.do> <output.wasm>` at `argv[1]` and `argv[2]`; reject other counts with a nonzero exit.
- Call `wasi_scratch_init()` once, retain its returned base in `start`, and pass it to every memory-using wrapper from `lib/wasi_p1_core.do`.
- Grow the 440-page compiler arena after scratch initialization. Use `graph_base=arena_base`, `token_base=arena_base+58*65536`, `token_capacity=1300000`, `node_base=arena_base+298*65536`, `delimiter_stack_base=node_base+node_capacity*24`, `semantic_base=arena_base+348*65536`, and `output_base=arena_base+398*65536`. Capacities are graph `3801088` bytes, node/semantic `131136` entries, delimiter stack `65536` bytes, and output `2097152` bytes. The output region ends before page 430 of the 440-page arena. The token capacity reserves three `i32` SoA planes before the node region.
- Read source modules in 4096-byte chunks, copy each GC `[u8]` chunk into its linear-memory source pool, compile the full reachable graph to Core Wasm bytes, and open/truncate the binary output only after parsing and semantic analysis succeed. Run `wasm-opt` when configured and available before AOT.
- Write diagnostics to stderr and preserve raw WASI errno handling. Close every descriptor after successful open.
- Consume: all previous task interfaces plus the Core WASI API.
- Produce: a runnable Stage 1 command module that writes Core Wasm for a guest source path.

- [x] Write driver probes for valid arguments, too few/many arguments, paths with spaces, a source over 4096 bytes, a missing import, and malformed syntax. Verify malformed input leaves no partial output file.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh driver` and confirm the command path is not implemented.
- [x] Implement argument, chunked file, diagnostic, output, and descriptor lifecycle handling using the retained scratch base.
- [x] Run `./examples/self-hosting/test_stage1_compiler.sh driver` from the repository root and an unrelated current directory.
- [x] Connect the driver to source-driven code generation. The Stage 0-built driver compiles `bootstrap-smoke.do` to valid Core Wasm, matches its normalized WAT, and rejects malformed source before creating an output file.

### Task 7: Build Stage 1 with Stage 0 and self-compile the compiler source

**Files:**

- Create: `examples/self-hosting/test_stage1_bootstrap.sh`
- Modify: `src/build/test/test_harness.zig`
- Modify: `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Modify: `README.md`

- [x] Write the bootstrap gate and verify it fails because the Stage 1 compiler source is not yet complete.
- [x] Build `src/selfhost/main.do` with `bin/do`, validate its direct Core Wasm output, optionally run `wasm-opt`, compile it with `wasmtime compile -W gc=y`, and execute it with `/workspace` preopened. The resulting compiler passes the smoke and malformed-source driver cases.
- [ ] Run the AOT Stage 1 compiler on `src/selfhost/main.do` and all reachable imported source modules. Validate the resulting Stage 2 Core Wasm binary.
- [ ] Canonicalize the Stage 0 and Stage 1 compiler binaries with `wasm-tools print` and require byte-for-byte equality of the printed WAT.
- [ ] Add the bootstrap gate to the repository's GC Core integration harness and run it from the repository root and an unrelated current directory.
- [ ] Record tool versions, artifact paths, canonical comparison rules, and the exact supported source subset in the design and roadmap.

### Task 8: Verify the Stage 2 fixed point and smoke program

**Files:**

- Modify: `examples/self-hosting/test_stage1_bootstrap.sh`
- Modify: `docs/superpowers/specs/2026-12-13-wasm-gc-self-hosting-design.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Modify: `README.md`

- [ ] Use the Stage 1 AOT compiler to compile the compiler source again and require canonical Stage 2/Stage 3 Wasm equality after `wasm-tools print`.
- [ ] Use the Stage 2 AOT compiler to compile `examples/self-hosting/bootstrap-smoke.do`, then validate, optionally optimize, AOT-compile, and execute it.
- [ ] Compare smoke stdout and exit status with checked-in expectations. Confirm invalid source exits nonzero and does not leave a partial Wasm file.
- [ ] Run `./examples/self-hosting/test_stage1_bootstrap.sh`, `./src/build/test/check_toolchain_adapter_test.sh`, targeted format and shell syntax checks, and `./src/build/test/run_tests.sh`.
- [ ] Record verified Stage 0, Stage 1, and Stage 2 artifact paths, exact canonical Wasm comparison, tool versions, tested boundaries, and any deferred gaps.

## Stage 1 Completion Gate

Stage 1 is complete when the Stage 0 Zig compiler builds the Do compiler into a validated Wasm GC Core module, the Wasmtime AOT Stage 1 compiler reads and emits direct Wasm for its own complete source graph, Stage 1 and Stage 2 canonical `wasm-tools print` views match, and the Stage 2 AOT compiler compiles and runs the selected smoke program with the expected output. Stage 1 completion does not claim parity with the full Do language.
