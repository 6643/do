# G6.2 Payload Error ABI Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use `superpowers:executing-plans` for inline execution or `superpowers:subagent-driven-development` for task-by-task delegation. Execute the checkboxes in order and stop at the first unmet gate.

**Goal:** Establish a reproducible pinned Component probe for payload-bearing `wasi:http` errors, preserve the current explicit trap boundary while it is blocked, and admit only ABI shapes that pass exact payload-lift and runtime gates.

**Status:** Superseded as an execution checklist by
`2026-08-04-g6-2-payload-error-next-phase.md`. The pinned probe and bounded
two-variant lowering results are retained here as historical design evidence;
the current completion state and residual cancellation boundary are recorded in
the successor plan.

**Architecture:** The first phase is independent of the Do compiler: a pinned full-WIT package, hand-authored Core WAT candidates, and a Rust/Wasmtime runner characterize task-return lift. The compiler remains unchanged while the probe is blocked. If a single payload mapping passes, lowering is added descriptor-first in two bounded increments: `internal-error(option<string>)`, then `DNS-error(DNS-error-payload)`.

**Tech Stack:** Zig compiler and WAT emitter, pinned `wasm-tools 1.254.0`, Wasmtime `47.0.2`, Rust `wasmtime` component bindgen, Bash regression harness, pinned WIT at `src/build/p3_wit/wasi-http-0.3.0-rc-2025-09-16`.

## Global Constraints

- Keep `wasm-tools 1.254.0 (bb58fdf91 2026-07-20)` and Wasmtime `47.0.2` unchanged for this gate.
- The full pinned `wasi:http/types.error-code` definition is authoritative; do not use a shortened variant as evidence for the real HTTP task-return shape.
- The probe must identify one exact payload mapping; a candidate that traps or changes `Some` to `None` is rejected even if another candidate avoids a trap.
- Until the probe is green, keep the HTTP emitter's explicit `unreachable` guards for every registered payload-bearing error tag.
- Do not add public `own<T>`, `borrow<T>`, `ref<T>`, pointer, or reference syntax.
- Do not add general producer leases, borrowed resources, arbitrary stream sources, scheduler work, or real D2 host integration.
- Cancellation keeps the existing no-rollback semantics and exactly-once cleanup contract.
- Preserve all unrelated dirty worktree changes; stage only files belonging to the current task.

## File Map

| File                                                                                                                        | Responsibility                                                                                               |
| --------------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------ |
| `examples/p3-runtime/wit/http-payload-error-probe.wit`                                                                      | Minimal reproduction world that keeps the complete nested `error-code` cases used by the probe.              |
| `examples/p3-runtime/http-payload-error-canonical.wat`                                                                      | Core candidate that supplies the canonical flat task-return words directly.                                  |
| `examples/p3-runtime/http-payload-error-host-lowered.wat`                                                                   | Core candidate that supplies the host-lowered candidate words directly.                                      |
| `examples/p3-runtime/test_http_payload_error_abi.sh`                                                                        | Pinned assembly, validation, and expected-blocker/green status gate.                                         |
| `examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs`                                                    | Wasmtime runner that observes the decoded error variant and exact payload.                                   |
| `examples/p3-runtime/rust-host-runner/Cargo.toml`                                                                           | Binary registration for the payload runner.                                                                  |
| `src/build/codegen_component_wasi_http.zig`                                                                                 | Existing HTTP task-return emitter and negative payload-tag trap tests; later the bounded lowering increment. |
| `src/build/p3_async_manifest.zig`                                                                                           | Descriptor validation and payload-layout metadata; later the nested payload descriptor.                      |
| `examples/p3-runtime/test_do_http_payload_error_boundary.sh`                                                                | Compiler-generated WAT negative lowering gate.                                                               |
| `examples/p3-runtime/test_do_http_payload_error_lowering.sh`                                                                | First positive Do lowering/assembly gate, enabled only after the probe is green.                             |
| `examples/p3-runtime/test_rust_http_payload_error.sh`                                                                       | First positive Rust/Wasmtime runtime matrix.                                                                 |
| `docs/host_abi_blockers.md`, `docs/roadmap_status.md`, `docs/start_here.md`, `docs/wit/wasi_p3_lowering.md`, `CHANGELOG.md` | Evidence, status, and admitted-shape documentation.                                                          |

---

### Task 1: Add the pinned nested-error probe inputs

**Files:**

- Create: `examples/p3-runtime/wit/http-payload-error-probe.wit`
- Create: `examples/p3-runtime/http-payload-error-canonical.wat`
- Create: `examples/p3-runtime/http-payload-error-host-lowered.wat`
- Test: `examples/p3-runtime/test_http_payload_error_abi.sh`

**Interfaces:**

- Consumes: the checked-in full WIT package and the task-return signature generated by `wasm-tools component embed`.
- Produces: two Core modules with the same imports and world, differing only in the candidate task-return payload words.

- [ ] **Step 1: Write the probe WIT and two candidate module skeletons.**

The probe package must import the full pinned `types` and `client` interfaces and export:

```wit
interface probe {
  use types.{response, error-code};
  run: async func() -> result<response, error-code>;
}

world http-payload-error-probe {
  import types;
  import client;
  export probe;
}
```

The shell fixture copies the pinned package's `deps/`, `deps.toml`, and
`deps.lock`, then appends this world to a temporary `worlds.wit`. Both WAT
files import the generated `[task-return]run` with the exact pinned type:

```wat
(type $task-return (func (param i32 i32 i32 i64 i32 i32 i32 i32)))
(import "[export]wasi:http/probe@0.3.0-rc-2025-09-16"
        "[task-return]run"
        (func $task-return (type $task-return)))
```

Keep the existing waitable-set, subtask, context, and `cabi_realloc` imports
required by the legacy async Component embedding. The canonical module uses
the exact flat words from the recorded blocker; the host-lowered module uses
the corresponding candidate words. The comments next to each word name its
role and candidate representation so the two files cannot silently drift.

- [ ] **Step 2: Run the assembly checks before adding the runner.**

Run:

```bash
WASM_TOOLS=wasm-tools bash examples/p3-runtime/test_http_payload_error_abi.sh --assemble-only
```

Expected before the runner exists: the script can parse, embed, component-new,
and validate both candidates, then exits with `runner-not-built` rather than
claiming a payload result. A failure in `component embed`, `component new`,
or `validate` is an assembly regression, not the payload-lift blocker.

- [ ] **Step 3: Commit the probe inputs.**

```bash
git add examples/p3-runtime/wit/http-payload-error-probe.wit \
  examples/p3-runtime/http-payload-error-canonical.wat \
  examples/p3-runtime/http-payload-error-host-lowered.wat \
  examples/p3-runtime/test_http_payload_error_abi.sh
git commit -m "Add pinned payload error ABI probe inputs"
```

### Task 2: Implement the Rust/Wasmtime observation runner

**Files:**

- Create: `examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs`
- Modify: `examples/p3-runtime/rust-host-runner/Cargo.toml`
- Test: `examples/p3-runtime/test_http_payload_error_abi.sh`

**Interfaces:**

- Consumes: a component path and a mode (`canonical` or `host-lowered`).
- Produces: one machine-checkable line per case:
  `payload-gate=<blocked|green> case=<name> observation=<value>`.

- [ ] **Step 1: Add the exact Rust payload types.**

Reuse the complete `DnsErrorPayload`, `TlsAlertReceivedPayload`,
`FieldSizePayload`, and `ErrorCode` definitions already proven in
`examples/p3-runtime/rust-host-runner/src/bin/http_response_consume_body.rs`
(the enum includes every pinned case, not only the three payload cases).
The payload arms that the new runner must exercise are:

```rust
let dns_error = ErrorCode::DnsError(DnsErrorPayload {
    rcode: Some("EAI".to_owned()),
    info_code: Some(7),
});
let internal_error = ErrorCode::InternalError(Some("x".to_owned()));
```

The actual runner uses the full `ErrorCode` enum copied from that existing
file. The bindgen world must be the pinned package's `service` world. Do not
use a shortened WIT package or a three-case custom enum for the runner.

- [ ] **Step 2: Install the host resources and controlled `client.send`.**

Register `request` and `response` resource drops in a `ResourceTable`, consume
each request exactly once, and return the selected error case from the async
host function. The runner must execute two calls in one Store: one
no-payload `DnsTimeout` control and one selected payload case. The host
function returns a typed value for the host-lowered candidate; the canonical
candidate is driven by the hand-authored Core callback.

The runner must print and assert these observations:

```text
control=DNS-timeout observation=Err(DNS-timeout)
payload=internal-error(None) observation=InternalError(None)
payload=internal-error(Some("x")) observation=InternalError(Some("x"))
payload=DNS-error observation=DNS-error(rcode=Some("EAI"),info-code=Some(7))
table-empty=true
```

If Wasmtime traps inside task-return lift, print `observation=trap:<message>`
and return the explicit blocked status. If a host-lowered candidate produces
`InternalError(None)` for the `Some("x")` input, print the mismatch and return
the blocked status; never normalize it to a passing `None` case.

- [ ] **Step 3: Register the binary and compile it.**

Add this exact Cargo entry:

```toml
[[bin]]
name = "do-p3-http-payload-error-abi-host-runner"
path = "src/bin/http_payload_error_abi.rs"
```

Run:

```bash
cargo check --locked --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml
```

Expected: pass with the pinned lockfile and no changes to dependency versions.

- [ ] **Step 4: Finish the script's two status modes.**

The default script runs the control and both payload candidates. With the
current toolchain it must report the known blocker, for example:

```text
payload-gate=blocked canonical=task-return-trap host-lowered=InternalError(None)
```

It must exit nonzero for an unexpected trap in the no-payload control,
unexpected payload values, or a toolchain result that is neither the known
blocked observation nor the exact green mapping. `--assemble-only` from Task
1 remains independent of the Rust build.

- [ ] **Step 5: Commit the runner and script integration.**

```bash
git add examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs \
  examples/p3-runtime/rust-host-runner/Cargo.toml \
  examples/p3-runtime/test_http_payload_error_abi.sh
git commit -m "Add Wasmtime payload error ABI observation runner"
```

### Task 3: Lock the current negative lowering boundary

**Files:**

- Create: `examples/p3-runtime/test_do_http_payload_error_boundary.sh`
- Modify: `src/build/codegen_component_wasi_http.zig`
- Test: `examples/p3-runtime/test_do_http_payload_error_boundary.sh`

**Interfaces:**

- Consumes: `examples/p3-runtime/http-service.do` and the current HTTP emitter.
- Produces: generated WAT that retains an explicit trap for each registered
  payload-bearing error tag and never sends a fabricated empty payload.

- [ ] **Step 1: Add the failing assertions to the Zig emitter test.**

Add a focused test beside the existing HTTP service task-return tests. It
must assert the pinned eight-word task-return type and all current payload-tag
guards, including the discriminants already documented by the emitter:

```zig
const payload_tags = [_][]const u8{
    "i32.const 1", "i32.const 14", "i32.const 17", "i32.const 21",
    "i32.const 22", "i32.const 23", "i32.const 24", "i32.const 26",
    "i32.const 27", "i32.const 28", "i32.const 29", "i32.const 30",
    "i32.const 31", "i32.const 32", "i32.const 38",
};
for (payload_tags) |tag| {
    try std.testing.expect(std.mem.indexOf(u8, wat, tag) != null);
}
try std.testing.expect(std.mem.indexOf(u8, wat, "if unreachable end") != null);
```

The test must also assert that the no-payload tail is not used as the payload
branch's replacement. Keep the existing `task-return-zero-tail` test for the
`DNS-timeout` control.

- [ ] **Step 2: Add the shell-level generated-WAT gate.**

Build the existing service source and run `wasm-tools parse`:

```bash
DO_LIB_ROOT="$repo_root/lib" "$repo_root/bin/do" build \
  "$repo_root/examples/p3-runtime/http-service.do" \
  --p3-async-component --p3-wit-package-output "$wit_dir" -o "$core_wat"
wasm-tools parse "$core_wat" -o "$core_wasm"
```

The script greps for the eight-word task-return type, each payload tag's
`if unreachable end`, and the absence of any `InternalError(None)` or empty
payload marker. It does not claim runtime payload support.

- [ ] **Step 3: Run the focused negative gate and unit test.**

```bash
cd src && zig test build/codegen_component_wasi_http.zig
bash examples/p3-runtime/test_do_http_payload_error_boundary.sh
```

Expected: the current trap boundary passes. If a payload guard disappears,
stop before any positive lowering work and restore the guard in the smallest
emitter change.

- [ ] **Step 4: Commit the negative gate.**

```bash
git add src/build/codegen_component_wasi_http.zig \
  examples/p3-runtime/test_do_http_payload_error_boundary.sh
git commit -m "Lock HTTP payload error lowering boundary"
```

### Gate: stop or continue

- [ ] Run Task 1 through Task 3 with the pinned toolchain.
- [ ] If the output is `payload-gate=blocked`, update the blocker documents
      with the exact command and observations, then stop. Tasks 4-7 are not
      executed against a red payload gate.
- [ ] Continue to Task 4 only when one mapping passes every probe case with
      exact decoded values and `table-empty=true`.

### Task 4: Add descriptor-driven nested payload metadata

**Files:**

- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/codegen_component_async_plan.zig`
- Modify: `src/build/codegen_component_wasi_http.zig`
- Test: `src/build/p3_async_manifest.zig`

**Interfaces:**

- Consumes: the green probe's exact mapping and the existing `Descriptor` / `Canonical` manifest structures.
- Produces: validated `ErrorVariantPayload` metadata with discriminant, field offsets, optional representation, and completion words.

- [ ] **Step 1: Add exact metadata types and parsing.**

Extend the manifest model with these concrete records:

```zig
pub const ErrorVariantFieldKind = enum {
    optional_string,
    optional_u16,
};

pub const ErrorVariantField = struct {
    name: []const u8,
    kind: ErrorVariantFieldKind,
    core_words: []const []const u8,
    offset: u32,
};

pub const ErrorVariantPayload = struct {
    variant: []const u8,
    discriminant: u32,
    byte_size: u32,
    fields: []const ErrorVariantField,
};
```

The parser rejects zero-sized records, unsupported field kinds, empty core-word
lists, overlapping fields, duplicate names, unknown discriminants, or a
completion parameter list that does not match the green probe. Optional
strings use the exact pinned canonical representation discovered by Task 1;
the `core_words` list is copied from that probe, so no guessed pointer/length
pair is accepted.

- [ ] **Step 2: Add manifest unit tests for both accepted and rejected shapes.**

The accepted fixture must contain `internal-error` with its exact optional
string fields. The rejected fixtures must cover a missing descriptor, a
wrong field offset, and a host-lowered `None` substitution. Run:

```bash
cd src && zig test build/p3_async_manifest.zig
```

Expected: all existing tests plus the new metadata tests pass.

- [ ] **Step 3: Thread the descriptor through the async plan.**

`codegen_component_async_plan.zig` must carry the validated
`ErrorVariantPayload` without changing the existing scalar, resource, or
no-payload plan shapes. An absent or invalid payload descriptor returns the
existing unsupported lowering error before WAT is emitted.

- [ ] **Step 4: Commit metadata independently.**

```bash
git add src/build/p3_async_manifest.zig \
  src/build/codegen_component_async_plan.zig
git commit -m "Add descriptor metadata for nested error payloads"
```

### Task 5: Admit `internal-error(option<string>)`

**Files:**

- Modify: `src/build/codegen_component_wasi_http.zig`
- Create: `examples/p3-runtime/test_do_http_payload_error_lowering.sh`
- Create: `examples/p3-runtime/test_rust_http_payload_error.sh`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs`

**Interfaces:**

- Consumes: the green optional-string descriptor from Task 4.
- Produces: compiler-generated task-return words that preserve `Some("x")`
  and `None` exactly.

- [ ] **Step 1: Add a red emitter assertion for the first admitted arm.**

Extend the focused Zig test with the exact optional-string stores and the
expected `internal-error` discriminant. The test must fail until the emitter
has a descriptor-backed branch; it must not accept the old `unreachable` guard
as a passing implementation.

- [ ] **Step 2: Emit the descriptor-backed optional-string payload.**

Replace only the `internal-error` guard. The branch stores the exact canonical
optional representation selected by the probe, passes the complete eight-word
task-return signature, then performs the existing canonical-buffer release,
context clear, and frame free exactly once. All other payload tags remain
traps.

- [ ] **Step 3: Add Do assembly and runtime gates.**

`test_do_http_payload_error_lowering.sh` builds `http-service.do`, appends the
probe world to the generated full package, parses/embeds/new/validates the
Component, and asserts the `internal-error` guard is absent while every other
unsupported payload guard remains present.

`test_rust_http_payload_error.sh` runs the runner for pending and ready modes
and checks:

```text
internal-error-none=InternalError(None)
internal-error-some=InternalError(Some("x"))
success-response-created=1
response-drops=1
table-empty=true
```

It also runs explicit cancellation and checks no response is created after
cancellation.

- [ ] **Step 4: Run and commit the first positive shape.**

```bash
cd src && zig test build/codegen_component_wasi_http.zig
bash examples/p3-runtime/test_do_http_payload_error_lowering.sh
bash examples/p3-runtime/test_rust_http_payload_error.sh
git add src/build/codegen_component_wasi_http.zig \
  examples/p3-runtime/test_do_http_payload_error_lowering.sh \
  examples/p3-runtime/test_rust_http_payload_error.sh \
  examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs
git commit -m "Lower HTTP internal error string payload"
```

### Task 6: Admit `DNS-error(DNS-error-payload)`

**Files:**

- Modify: `src/build/p3_async_manifest.zig`
- Modify: `src/build/codegen_component_async_plan.zig`
- Modify: `src/build/codegen_component_wasi_http.zig`
- Modify: `examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs`
- Modify: `examples/p3-runtime/test_do_http_payload_error_lowering.sh`
- Modify: `examples/p3-runtime/test_rust_http_payload_error.sh`

**Interfaces:**

- Consumes: the record layout and discriminant proven by Task 1 and the
  optional-string branch proven by Task 5.
- Produces: exact `rcode` and `info-code` lift/lower with the same cleanup
  contract.

- [ ] **Step 1: Add record layout validation.**

Add the pinned `DNS-error` field order and offsets to the manifest fixture.
Reject a reordered field list, a non-4-byte-aligned offset, or a record size
that differs from the probe.

- [ ] **Step 2: Add a red codegen test and implement only the record branch.**

The WAT branch stores both optional fields, calls the eight-word task-return,
and follows the same terminal cleanup helper used by `internal-error`. The
existing unsupported guards remain for all other payload-bearing tags.

- [ ] **Step 3: Extend the runtime matrix.**

The Rust runner invokes `DNS-error` with `rcode=Some("EAI")` and
`info-code=Some(7)`, plus a `None`/`None` case. The shell gate checks exact
decoded fields, pending/ready delivery, one response drop on success, no
response on error, and an empty resource table after every call.

- [ ] **Step 4: Run and commit the record shape.**

```bash
cd src && zig test build/p3_async_manifest.zig
cd src && zig test build/codegen_component_wasi_http.zig
bash examples/p3-runtime/test_do_http_payload_error_lowering.sh
bash examples/p3-runtime/test_rust_http_payload_error.sh
git add src/build/p3_async_manifest.zig \
  src/build/codegen_component_async_plan.zig \
  src/build/codegen_component_wasi_http.zig \
  examples/p3-runtime/rust-host-runner/src/bin/http_payload_error_abi.rs \
  examples/p3-runtime/test_do_http_payload_error_lowering.sh \
  examples/p3-runtime/test_rust_http_payload_error.sh
git commit -m "Lower HTTP DNS error record payload"
```

### Task 7: Synchronize evidence and run the release matrix

**Files:**

- Modify: `docs/host_abi_blockers.md`
- Modify: `docs/roadmap_status.md`
- Modify: `docs/start_here.md`
- Modify: `docs/wit/wasi_p3_lowering.md`
- Modify: `CHANGELOG.md`

**Interfaces:**

- Consumes: the actual probe status and the exact admitted payload shapes.
- Produces: a roadmap entry that distinguishes green lowering from remaining
  payload, producer, borrow, and D2 boundaries.

- [ ] **Step 1: Record the probe result.**

For a blocked probe, record the exact canonical trap, host-lowered mismatch,
pinned versions, and the next toolchain revision requirement. For a green
probe, record the exact mapping, completion words, field offsets, and admitted
variants. Do not write a generic “payload supported” statement.

- [ ] **Step 2: Run focused and full verification.**

```bash
cd src && zig test main.zig
cd src && zig test build/p3_async_manifest.zig
cd src && zig test build/codegen_component_wasi_http.zig
bash examples/p3-runtime/test_http_payload_error_abi.sh
TMPDIR="$PWD/.tmp/do-tmp/payload-default-tmp" \
ZIG_LOCAL_CACHE_DIR="$PWD/.tmp/do-tmp/payload-zig-cache" \
ZIG_GLOBAL_CACHE_DIR="$PWD/.tmp/do-tmp/payload-zig-gcache" \
./src/build/test/run_tests.sh
RUN_WASM=1 SKIP_BUILD=1 ./src/build/test/run_tests.sh
cd src && zig build -Doptimize=ReleaseSmall
cargo check --locked --manifest-path examples/p3-runtime/rust-host-runner/Cargo.toml
git diff --check
```

Expected baseline is `232/232`, default `pass=1068 fail=0 skip=3`, and
WASM `pass=1070 fail=0 skip=3` unless a newly admitted shape has intentionally
expanded the documented count.

- [ ] **Step 3: Commit documentation only after the commands pass.**

```bash
git add docs/host_abi_blockers.md docs/roadmap_status.md docs/start_here.md \
  docs/wit/wasi_p3_lowering.md CHANGELOG.md
git commit -m "Record payload error ABI gate status"
```

## Completion Audit

- [ ] The pinned probe has a reproducible assembly result and an observable
      canonical/host-lowered comparison.
- [ ] A blocked payload never becomes an empty payload or a different WAT
      artifact.
- [ ] Every admitted payload shape has compiler, Component, and Rust/Wasmtime
      evidence for success, error, cancellation, cleanup, and `table-empty=true`.
- [ ] Existing G6.2 positive and negative gates remain green.
- [ ] The documentation names the exact admitted shapes and the exact
      remaining boundaries.
