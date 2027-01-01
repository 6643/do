# P3 Runtime Probes

`--p3-async-component` is the explicit unified source-to-Component target. It
classifies the pinned descriptor before selecting a lowering: scalar/unit
clocks, `wasi:cli/run.run` with `Result<nil, nil>`, the private two-word
resource `Result` probe, the fixed `wasi:http/client.send` service, the fixed
`wasi:filesystem/types.descriptor.read-directory` one-to-three-entry slice, or
the private fixed `ResourceTriple` and owned-record producer routes, or the
private recursive producer's scalar, tuple/list, recursive-record, and exact
measured variant routes. It emits Core WAT plus a WIT sidecar for component
assembly. Generic Stream, generic
record streams, arbitrary list/producer shapes, HTTP `error-code` shapes
outside the fixed `wasi:http/client.send` service route, and every unclassified
descriptor are rejected rather than falling into a probe template. Ordinary
`do build` keeps its async-lowering guard.

Component assembly for the verified v1 path is centralized in
`assemble_async_component.sh`. It uses the current-only `bin/do-toolchain`
adapter, whose lock pins `wasm-tools 1.258.0` and the SHA-256; the adapter owns
the current tool's `--dummy-names legacy` async naming mode. The output target
is `wasmtime-p3`; there is no 1.254.0 compatibility assembler or legacy binary
path. Run `bash test_wasmtime_p3_assembly.sh` for the
Core-WAT -> Component -> Rust/Wasmtime golden gate. This target does not claim
standard32 or complete WASI support.

The 2026-09-11 G6.2 list-owned-record gate adds a private
`ListEntry { values: list<u32>, ticket: own<Ticket> }` producer route. The
hash-pinned descriptor `do:g6-2-owned-record-list-producer@0.1.0` accepts only
capacity-one `stream<list-entry>`, measures the record as 12 bytes/alignment 4
with `values.ptr/len` at offsets `0/4` and `ticket` at `8`, and measures list
stride/capacity as `4/3`. The generated/canonical WIT hash is
`cf7d047069cd9b30066debc88ce8edc159c9d2a90a310e56e384bb42c19cd6eb`.
Run `bash test_rust_g6_2_list_owned_record_producer.sh` for the ten-mode
Rust/Wasmtime lifecycle gate and
`bash test_g6_2_list_owned_record_producer_equivalence.sh` for byte-identical
canonical/generated WIT/WAT and lifecycle parity. List backing storage is a
separate cleanup fact; valid paths release list and ticket exactly once,
invalid performs no allocation, and every mode leaves `table-empty=true`.
This is private fixed-shape evidence only: generic/arbitrary producers,
borrowed/variant payloads, public ownership syntax, and general async/resource
lowering remain unsupported.

The 2026-09-11 G6.2 two-list owned-record gate adds a separate private
`TwoListEntry { first: list<u32>, second: list<u32>, ticket: own<Ticket> }`
producer route. Its pinned descriptor is
`do:g6-2-owned-record-two-list-producer@0.1.0` with WIT hash
`14ba67e070346a127e75c7dfd73c71d6082ad7d9385c7d803834319dabc6404a`.
The record is 20 bytes/alignment 4 with `first.ptr/len` at `0/4`,
`second.ptr/len` at `8/12`, and `ticket` at `16`; both lists use stride/capacity
`4/3` and the stream capacity is `1`. Run
`bash test_g6_2_two_list_owned_record_producer_abi.sh`,
`bash test_do_g6_2_two_list_owned_record_producer.sh`,
`bash test_do_g6_2_two_list_owned_record_producer_negative.sh`,
`bash test_rust_g6_2_two_list_owned_record_producer.sh`, and
`bash test_g6_2_two_list_owned_record_producer_equivalence.sh` for canonical
ABI, fail-closed admission, ten-mode Rust/Wasmtime lifecycle, and
canonical/generated parity. The two list backing spans are independent cleanup
facts; valid paths release both lists and the ticket exactly once, invalid
performs no allocation, and every mode leaves `table-empty=true`. This remains
fixed-shape private evidence and does not open generic producer lowering,
borrowed/variant payloads, public ownership syntax, or general async/resource
lowering.

The 2026-09-04 G6.2 consolidation gate now routes the nine existing private
producer shapes through one immutable internal `ProducerContract`: direct
record, fixed pair, parameterized pair, triple, nested record, list-resource,
dynamic-list, batched-list, and scalar-list. The contract carries measured
source/sink facts, payload layout, ownership paths, transfer-commit state, and
terminal cleanup authority. `bash test_g6_2_general_producer_contract.sh`
reports `routes=9 canonical-parity=5 lifecycle=9 table-empty=true`; the
route-specific templates, hashes, markers, and lifecycle counts are unchanged.
The companion negative gate rejects arbitrary expressions, shared leases,
borrowed async payloads, and hop overflow before WAT. This is internal reuse
only: generic producer lowering, public ownership syntax, unmeasured list or
variant shapes, and general async/resource lowering remain unsupported.

The private recursive producer route separately admits scalar, tuple/list,
recursive-record, and two measured variant descriptors. The
`do:recursive-producer-variant@0.1.0` descriptor has WIT hash
`ad7a6a7430ab77f6c2a97a3ef5e635ae49b6278166fd586091c4f7ce2d485e64` and accepts
only `ticket(own<ticket>) | idle | value(u32)` with tags `0/1/2`, tag offset
`0`, payload offset `4`, size `8`, and alignment `4`.
Its Rust/Wasmtime cases check active-case cleanup, transfer, sink failure,
cancellation, early drop, repeat calls, and an injected unknown tag. The unknown
tag returns `Err(InvalidMode)` without a guest destructor or sink call, leaves
the ResourceTable non-empty until Store destruction, then drops the host Rust
ticket once.

The `do:recursive-producer-variant-list@0.1.0` descriptor has WIT hash
`2bcd2da670fc41c47b46b0e80447601e808cea5d18924659675e1c02aed33da6` and accepts
only `ticket(own<ticket>) | idle | values(list<u32>) | value(u32)` with tags
`0/1/2/3`. Its variant tag and payload offsets are `0/4`, with size `12` and
alignment `4`. The `values` list stores pointer/length at offsets `0/4`, uses
element stride and alignment `4`, and has capacity `3`. The descriptor
records the measured list lengths `0`, `1`, and `3`. Before WAT emission, the analyzer pins case names, tags,
payload kinds, scalar signedness, and the owned ticket type to the descriptor.

Run `bash test_rust_recursive_producer.sh` for the 100-case Rust/Wasmtime gate.
The toolchain uses the host executables resolved from its environment or PATH.
The list cases cover all four tags, empty and non-empty values, over-capacity
rejection, pre-transfer sink failure, and repeated calls. Empty values allocate
and release `0/0` spans, non-empty values use `1/1`, over-capacity returns
`Err(InvalidMode)` without calling the sink and releases `1/1`, pre-transfer
sink failure returns `Err(Pipe)` and releases `1/1`, and four repeated values
release `4/4` spans. Each supported terminal path leaves `table-empty=true`.
The same gate retains the scalar and tuple/list host values, allocator rollback,
and Host OOB Store-disposal probes. Generic producer/resource lowering,
borrowed payloads, other variant shapes, and general async/resource lowering
remain pending.

The colorless async-call probe is a separate opt-in target:
`async-call-component.do` with `--p3-async-call-component`. It keeps `helper()`
and `run()` as ordinary functions. The target accepts the existing child-only
root and one exact leading inline `helper()` followed by
`child Future<nil> = @async(helper())`; only the explicit `@async` creates a
user-function Future. The bounded scalar companion accepts exactly one `u32`
literal in both calls and reuses frame slot `12`; it does not add a WIT
argument. The compiler owns both host phases in the root frame and does not
export `helper`. Run `test_do_async_call_component.sh` for the unit gate,
`test_do_async_call_inline_scalar_argument.sh` for the scalar-inline pinned
Core/WIT/Component gate, and `test_rust_async_call_component.sh` for ready,
pending, `cancel-inline`, and `cancel-child` cleanup observations. Payloads,
resources, streams/lists, arbitrary producer expressions, and general
async-call composition remain rejected.

The C embedder uses one active `wasmtime_call_future_t` per Store. The
`test_c_api_host_drive_queue.sh` probe queues two logical calls, polls and drops
the first before starting the second, and asserts `active-futures-max=1` with
zero nested call attempts. This is an adapter scheduling proof only; it does
not add a compiler-level scheduler or operation-ID ABI.

The pinned `wasi:cli/stdin.read-via-stream` `u8` slice is the current admitted
Stream exception. `test_do_cli_stream_stdin_lowering.sh` validates its artifacts
and `test_rust_cli_stream_stdin.sh` validates direct unread-Future drop for both
pending and already-ready host futures, EOF handling, and endpoint cleanup. This is
not general Stream, backpressure, or arbitrary WIT future lowering. The reader
emitter now derives a bounded one-to-three read plan and WIT export name from
the source; `cli-stream-stdin-one-read.do` covers the one-read assembly path.

The stdin runner also has a host-only 32-byte admission probe: its scheduler
case rejects a second live frame and re-admits after release, while the private
sidecar case verifies Component-side limits of 32 (success) and 31
(pre-provider rejection). These checks do not define a generic scheduler or
endpoint quota.

`stream-probe-component.do` exercises the same reader lowering through the
descriptor-owned `do:stream-probe@0.1.0` package. Run
`test_do_stream_reader_descriptor.sh` for custom module/import and WIT checks,
then `test_rust_stream_reader_descriptor.sh` for Wasmtime execution. The host
verifies two items, EOF, an unread completion future, and exactly-once stream
and future disposal. This remains a bounded `Stream<u8>` slice, not general
WIT Stream or producer support.

The registered `do:result-probe@0.1.0` descriptor admits only scalar
`Future<Result<i32, i32>>` payload words. The tag and shared payload are stored
at descriptor-defined offsets and resumed through `task-return`; lists, text,
nested variants, and unregistered payload layouts remain rejected. The
`scalar-result-cancel.do` companion cancels that Result future from a `nil`
returning async root; its Rust host records one committed effect, one host
future drop, and no rollback. A non-`nil` root result after bare `@cancel` is
rejected because cancellation has no source-level result branch. The writer
work currently has an internal bounded FIFO/lease model with Zig coverage for
backpressure, FIFO order, transfer, close, abort, and wake state. Pinned
`wasi:cli/stdout.write-via-stream` WIT produces a complete async canonical ABI
through the current-only toolchain adapter; the descriptor and A-route forwarding wrapper are
now registered. The wrapper now emits a fixed-capacity writer frame and
explicit `writer-enqueue`/`writer-promote` backpressure helpers, while
preserving the existing reader forwarding path. `test_rust_stream_writer.sh`
verifies pending and immediately-ready callbacks plus a host `Err(pipe)` Result
with a Rust/Wasmtime host. The fixed guest-producer fixture
`cli-stream-stdout-guest-producer.do` creates a capacity-one `Stream<u8>`, writes
three bound `u8` locals as `[65, 66, 67]`, and is exercised by
`test_rust_guest_stream_writer.sh` for normal,
consumer-early-drop, and host-error paths. The general queue-to-stream pump,
arbitrary writable endpoints, arbitrary WIT stream shapes, and external WIT
`abort` error mapping remain pending.
The forwarding and guest-producer runners also expose host-only 64-byte
admission probes and private sidecar checks for the generated frame limit; they
remain descriptor-specific evidence.
Run `bash test_cli_stream_stdout_abi_surface.sh` to verify the pinned WIT hash
and all eight generated stdout stream imports.

`stream-probe-writer-component.do` exercises the same writer emitter with the
registered private `do:stream-probe@0.1.0` sink descriptor. Run
`test_do_stream_writer_descriptor.sh` to verify descriptor-owned Core/WIT
module names and Component validation; this is an assembly probe and has no
claim of a generic producer runtime.

`stream-probe-guest-producer-helper.do` is the narrow helper-mediated lease
probe. It transfers the capacity-one `StreamWriter<u8>` once to an async helper
that directly calls the private sink and closes the lease. Run
`test_do_stream_writer_guest_producer_helper_descriptor.sh` and
`test_rust_stream_writer_guest_producer_helper_descriptor.sh` for WIT/Component
and pending/ready/`Err(pipe)` Wasmtime coverage. The helper is folded into the
`produce` root; this does not enable general async function-call lowering.

`stream-probe-guest-producer-helper-owned.do` covers the adjacent helper-owned
shape: the helper receives the lease, writes the bounded `[65, 66]` sequence,
then calls the private sink and closes the lease. Run
`test_do_stream_writer_guest_producer_helper_owned_descriptor.sh` and
`test_rust_stream_writer_guest_producer_helper_owned.sh` for the same
pending/ready/`Err(pipe)` matrix. This remains one descriptor-specific helper
gate, not general async calls or dynamic producer lowering.

`stream-probe-guest-producer-helper-two-hop.do` adds one private forwarding hop
before that final helper. The forwarder only transfers the still-open lease;
the final helper performs the same bounded writes, sink call, and close. Run
`test_do_stream_writer_guest_producer_helper_two_hop_descriptor.sh` and
`test_rust_stream_writer_guest_producer_helper_two_hop.sh` for the pending/ready/
`Err(pipe)` matrix. This unparameterized helper path remains bounded; general
async function-call lowering remains
rejected.

The parameterized producer has a separate bounded three-hop checkpoint:
`stream-probe-guest-producer-parameterized-three-hop.do` accepts
`produce -> entry_stream -> forward_stream -> middle_stream -> finish_stream`.
Each forwarding helper transfers `(writer, count, value)` unchanged and only
awaits the next helper; `finish_stream` owns the countdown, sink call, and
`defer close(writer)`. Run
`test_do_stream_writer_guest_producer_parameterized_three_hop.sh` and
`test_rust_stream_writer_guest_producer_parameterized_three_hop.sh` for the
`count=0/1/3`, value `90`, pending/ready/`Err(pipe)` matrix. The separate
six-hop through eight-hop fixtures cover the longer bounded chains. Arbitrary async
calls and producer/resource shapes outside the registered route remain
rejected.

`stream-probe-guest-producer-parameterized-seven-hop.do` and
`stream-probe-guest-producer-eighth-forwarding.do` extend the same parameterized
route to seven and eight statically resolved helper forwarding edges while
preserving `(writer, count, value)`. Run the matching seven-hop and eight-hop
Do gates for pinned WIT comparison and Component validation, and the Rust gates
for pending/ready/sink-error/cancel-after-transfer lifecycle coverage. The
nine-hop fixture remains rejected before WAT emission; this does not enable
arbitrary producer calls or general async/resource lowering.

`g6-2-owned-record-producer.do` is the private direct owned-record producer
slice. It admits only `StreamWriter<ResourceEntry>`, where
`ResourceEntry` contains one `own` `Ticket` at record offset `0` in a four-byte
record; the stream capacity is `1` and each valid call creates at most one
ticket with seed `111`. Its WIT hash is
`6c1406962ee4c4e3eec5b3b4a866acfd1d8eb6ee159ce5b4077df113063d1ace`.
Run `bash test_g6_2_owned_record_producer_abi.sh`,
`bash test_do_g6_2_owned_record_producer.sh`, and
`bash test_rust_g6_2_owned_record_producer.sh` for the canonical ABI,
compiler-generated Component, and Rust/Wasmtime gates. The ten-mode matrix is
`ready`, `pending`, sink error before/after transfer, cancellation before/after
transfer, early drop before/after transfer, `repeat`, and invalid; every valid
row requires exactly one ticket drop, one stream drop, one future drop, and an
empty `ResourceTable` (the repeat row requires two of each). The companion
`bash test_g6_2_owned_record_producer_equivalence.sh` compares canonical and
generated Component lifecycle observations. This is not an ARC/GC semantic
equivalence row and does not add a generic producer route, borrowed/list/variant
payloads, or public `own<T>`/`borrow<T>`/`ref<T>` syntax.

`g6-2-owned-record-pair-producer.do` is the separate bounded two-owned-field
record producer slice. It admits only the private descriptor
`do:g6-2-owned-record-pair-producer@0.1.0` and
`StreamWriter<ResourcePair> -> Result<nil, ProducerError>`. `ResourcePair` is an
8-byte record with `left: own<Ticket>` at offset `0` and `right: own<Ticket>` at
offset `4`; the stream capacity is `1`, and the producer seeds are `111` and
`222`. A presence mask, independent of handle values, transfers both fields
atomically only after the complete record write succeeds; before transfer the
guest drops `right` then `left`, while after transfer the host drops both once.
The pinned WIT hash is
`89345a5213936735d7f065cd54ed42b83d159b80305a1a900ae00df2e811704d`.

Run `bash test_g6_2_owned_record_pair_producer_abi.sh` for canonical ABI and
Wasmtime validation, `bash test_do_g6_2_owned_record_pair_producer.sh` for the
compiler-generated Component, `bash test_do_g6_2_owned_record_pair_producer_negative.sh`
for fail-closed admission, `bash test_rust_g6_2_owned_record_pair_producer.sh`
for generated ten-mode lifecycle counters, and
`bash test_g6_2_owned_record_pair_producer_equivalence.sh` for canonical/generated
observational equivalence. Valid modes observe `2/2` ticket drops and one
stream/future cleanup with an empty `ResourceTable`; `repeat` observes `4/4`,
and `invalid` creates no tickets. The ABI runner also asserts one host
`callback-calls` per invocation, `finish-calls=0` for all modes, the measured
stream-consumer poll counts (`pending=2`, before-transfer cancel/early-drop `0`,
after-transfer `1`), and one `cancel-calls` plus one pending future drop for each
cancel/early-drop mode. This is an independent Component lifecycle
gate, not an ARC/GC equivalence row; generic producers, arbitrary expressions,
borrowed/list/variant payloads, general async/resource lowering, and public
ownership syntax remain unsupported.

The fixed `g6-2-owned-record-triple-producer` route now has private compiler
admission behind `--p3-async-component`. Its pinned WIT package is
`do:g6-2-owned-record-triple-producer@0.1.0` with hash
`73fd57dc8f34f13023b48f2b82e439b212eab52192886f0d07a37d86e63658b1`.
`ResourceTriple` is a 12-byte, 4-byte-aligned record with
`left/middle/right: own<Ticket>` at offsets `0/4/8`; the capacity-one stream
producer accepts `(mode, left-seed, middle-seed, right-seed)` as four `u32`
words. The independent presence mask transfers all three handles only after a
complete write, releases `right -> middle -> left` before transfer, and leaves
host cleanup to drop each transferred ticket exactly once; handle `0` is valid.

Run `bash test_g6_2_owned_record_triple_producer_abi.sh` for the pinned WIT,
canonical WAT, Component assembly, and validation gate;
`bash test_do_g6_2_owned_record_triple_producer.sh` and
`bash test_do_g6_2_owned_record_triple_producer_negative.sh` for positive and
13-case fail-closed compiler admission; `bash
test_rust_g6_2_owned_record_triple_producer.sh` for the generated ten-mode
Rust/Wasmtime lifecycle matrix; and `bash
test_g6_2_owned_record_triple_producer_equivalence.sh` for canonical/generated
WAT/WIT and observation parity. Valid rows observe `3/3` ticket cleanup,
`repeat` observes `6/6`, cancellation/early-drop rows record one cancel and
pending-future drop, invalid creates no resources, and every row leaves
`table-empty=true`. This remains private Component/compiler evidence, not an
ARC/GC equivalence row; generic/arbitrary producers, borrowed/list/variant
payloads, general async/resource lowering, public `own<T>`/`borrow<T>`/`ref<T>`
syntax, and full GC cutover remain unsupported.

`g6-2-owned-record-nested-producer.do` is the private nested-owned-record
producer slice. It admits only descriptor
`do:g6-2-owned-record-nested-producer@0.1.0` and
`consume-via-stream`: `Outer { inner: Inner }` contains
`Inner { ticket: own<Ticket> }`. The pinned WIT hash is
`9662440709b01044544d4c4350f3e6f783a8f06aaa5c884a96a1e43a935a7543`.
The measured outer record is 4 bytes/alignment 4; semantic path
`inner.ticket` is flattened to the canonical `i32` slot at offset `0`, the
stream capacity is `1`, source ABI is `(i32) -> (i32)`, and the source seed is
`111`. An independent `guest=1/transferred=2` ownership mask keeps handle `0`
valid, releases the nested leaf exactly once before transfer, and leaves the
host to release it exactly once after a complete accepted write.

Run `bash test_g6_2_owned_record_nested_canonical.sh` for the pinned WIT/WAT
ABI and current `wasm-tools` Component gate,
`bash test_do_g6_2_owned_record_nested_producer.sh` for compiler-generated
Do/Component admission, and
`bash test_do_g6_2_owned_record_nested_producer_negative.sh` for 19 fail-closed
source/descriptor mutations. Local host-binding aliases remain resolved by the
registered locator/member/signature contract. Run
`bash test_rust_g6_2_owned_record_nested_producer.sh` for the ten-mode
Rust/Wasmtime lifecycle and
`bash test_g6_2_owned_record_nested_producer_equivalence.sh` for
canonical/generated WIT/WAT and lifecycle parity. Valid rows require one
ticket, stream, and future cleanup; cancellation/early-drop rows require one
cancel and pending-future drop with zero completion; `repeat` observes
`[111,111]`; `invalid` allocates no resources; every mode leaves
`table-empty=true`. This is private fixed-shape Component/compiler evidence,
not public `own<T>`/`borrow<T>`/`ref<T>` syntax, generic nested or arbitrary
producer lowering, general async/resource lowering, or a GC inventory row.

`g6-2-owned-record-pair-parameterized-producer.do` is the private,
hash-pinned parameterized pair producer slice. It keeps the same `ResourcePair` ABI as the
static route, but accepts independent `left-seed` and `right-seed` `u32`
inputs through `produce(mode, left_seed, right_seed)`. Its descriptor is
`do:g6-2-owned-record-pair-parameterized-producer@0.1.0`, the WIT hash is
`e7abd3cf7b7543325865a0b4be4b32ae50a2470ac5083169250719f89b7ce53a`, and the
record remains 8 bytes with `left/right: own<Ticket>` at offsets `0/4` and
stream capacity `1`. The independent presence mask still transfers both
handles only after a complete write and preserves `right -> left` cleanup
before transfer. Run `test_g6_2_owned_record_pair_parameterized_producer_abi.sh`,
`test_do_g6_2_owned_record_pair_parameterized_producer.sh`,
`test_do_g6_2_owned_record_pair_parameterized_producer_negative.sh`,
`test_rust_g6_2_owned_record_pair_parameterized_producer.sh`, and
`test_g6_2_owned_record_pair_parameterized_producer_equivalence.sh` for the
canonical ABI, fail-closed source admission, and ten-mode Rust/Wasmtime
lifecycle/equivalence gates. Generic producers, arbitrary expressions,
borrowed/list/variant payloads, general async/resource lowering, public
ownership syntax, and full GC cutover remain unsupported.

For `wasi:cli/run.run`, the source probe accepts either direct forwarding of
`Future<Result<nil, nil>>`, or one exact unit-result branch: bind
`await(pending)`, test `@is(replied, Ok)`, return `Err()` in that branch, then
return `Ok()`. The latter lowers the canonical unit Result tag through
`i32.eqz`; it proves source Result consumption, not arbitrary branch or
payload lowering.

`resource-probe.do` is a private `do:resource-probe@0.1.0` Component fixture.
It validates `ticket` ownership through `create`, `borrow-value`, `consume`,
and canonical resource drop. It is not a general WASI, HTTP, Future/Stream, or
Component-GC implementation.

Run `bash test_do_resource_probe_lowering.sh` for compiler and component
assembly, and `bash test_rust_resource_probe.sh` for Wasmtime execution.

The private async resource Result probe also records its fixed 8-byte canonical
result slot in the checked byte counter. Its result-buffer helper reserves before
`memory.grow` and releases after both immediate and resumed `task-return`; this
is accounting evidence only, not a configurable quota or general resource ABI.

`http-service.do` is the admitted real HTTP slice. It accepts only the pinned
`handle(request HttpRequest) -> Result<HttpResponse, HttpError>` service
whose body transfers the request to the async host binding `send`, binds the
returned Future, and
either directly returns `@await(pending)` or directly returns an identically
typed binding of that await. The emitter performs the request drop,
returns either an owned response or one of the 15 payload-bearing `error-code`
variants from the pinned package, and emits the `wasi:http/handler.handle`
task-return ABI. Run
`bash test_http_service_abi_surface.sh` for compiler lowering, Component
assembly, and the Rust Wasmtime host regression. It does not admit HTTP body
streams, trailers, future package versions, general branching, or multiple
awaits. Run `bash test_do_http_payload_error_lowering.sh all` for exact payload
values through pending and ready completion. The Rust host synthesizes pinned
WIT `ErrorCode` values, so this is an ABI round-trip gate, not evidence that a
production HTTP provider emits each error. All 15 variants run in both pending
and ready modes; independent hand-authored canonical WAT coverage is limited to
representative cases. See `docs/wit/wasi_http_error_payload_evidence.md` for the
per-variant coverage and evidence boundaries.

`http-request-empty.do` is the bounded constructor companion. It creates empty
headers, no body, an immediate `Ok(None)` trailers future, and no request options;
`http-service-empty-request.do` transfers that request once to `client.send`.
Run `bash test_do_http_request_empty_lowering.sh` for Core/Component assembly,
`bash test_rust_http_request_empty.sh` for constructor lifecycle cleanup, and
`bash test_rust_http_service_empty_request.sh` for successful and no-payload
error service outcomes. These scripts use the complete pinned WIT package when
assembling the combined path. Request body producers, dynamic trailers, and
general HTTP resource methods remain unsupported.

`http-payload-cancel.do` is the separate bounded cancellation slice. It stores
the pinned `Future<Result<HttpResponse, HttpError>>` from `send` and explicitly
calls `@cancel(completion)`, covering pending, immediate `Ok`, `DnsTimeout`, and
the registered optional-string error payloads. The Rust/Wasmtime gate checks
exactly-once cleanup and an empty `ResourceTable`, including two sequential
nonempty payload calls in one component instance. Cancel-after-terminal, a
second cancellation of the same Future, implicit scope-drop, and unregistered
HTTP shapes remain rejected; concurrent calls on one instance are not covered by
this single-scratch gate. Run `bash test_do_http_payload_cancellation.sh`
and `bash test_rust_http_payload_cancellation.sh`.

`test_rust_http_payload_cancellation_request_header_size_probe.sh` is an
independent hand-authored canonical ABI probe for immediate
`HTTP-request-header-size(Some(field-size-payload))`. It checks the pinned
variant tag, nested optional payload, `field-name="content-type"`,
`field-size=42`, and exactly one 12-byte string allocation/release. This does
not change the generated cancellation emitter, which still rejects this
variant, and does not establish production HTTP provider behavior.

`http-request-body.do` is a deliberately fixed slice. It admits only the
pinned CLI stdin `Stream<u8>` descriptor, sends that reader as the request body, and then
transfers the request once to `client.send`. The Rust host supplies `[65,66]`
and runs one success plus one `DnsTimeout` call, checking source stream/future
cleanup and an empty resource table. The runtime script runs both ready and
one-poll-pending source-completion modes, and a Rust unit test drives both
future states. Run
`bash test_do_http_request_body_abi.sh`,
`bash test_do_http_request_body_lowering.sh`, and
`bash test_rust_http_request_body.sh`.

`http-request-body-producer-send-first.do` is the bounded guest-produced body
variant. It creates `new_stream<u8>(1)`, constructs the request and starts
`send` before writing `[65, 66]`, awaits each write, closes the writer, and
awaits the transmission future. Component stream writes are rendezvous-based,
so `http-request-body-producer.do` deliberately preserves the rejected
write-before-request order as a negative fixture. Run
`bash test_do_http_request_body_producer_abi.sh`,
`bash test_do_http_request_body_producer_lowering.sh`, and
`bash test_rust_http_request_body_producer.sh` for ABI, Component, and
Wasmtime coverage. This remains a fixed probe, not generic producer syntax or
dynamic body lowering.

`http-request-body-producer-write-error.do` checks the bounded failure path.
The host accepts byte 65 and closes the body consumer; the second writer
operation returns `StreamClosed`, the guest cancels the pending send and closes
the writer, and the exported probe returns that error. The lowering maps
Wasmtime stream status `Dropped` to `StreamClosed` and `Cancelled` coarsely to
`StreamWriteFailed`; unknown statuses trap. The runtime gate exercises the
`Dropped` path. Run
`bash test_do_http_request_body_producer_write_error_lowering.sh` and
`bash test_rust_http_request_body_producer_write_error.sh` for Component and
Wasmtime coverage.

`http-request-body-await-completion.do` is the serialized completion variant.
It awaits the source completion before constructing the request, then follows
the same one-transfer `client.send` path. Its lowering imports the pinned
`[async-lower][future-read-1]read-via-stream`; the runtime checks pending-once
and ready host futures with four and two total polls respectively across two
calls, plus the same response/resource cleanup. Run
`bash test_do_http_request_body_await_completion_lowering.sh` and
`bash test_rust_http_request_body_await_completion.sh`.

`wasi-filesystem-preopen.do` is a separate, fixed real WASI 0.3 resource
probe. It imports `wasi:filesystem/preopens@0.3.0` `get-directories`, takes
the first opaque `Dir` descriptor, borrows it for `descriptor.open-at`, checks
the owned `File` `Ok` payload, borrows that File for `descriptor.sync`, then
performs canonical File and Dir drops. Run
`bash test_do_wasi_filesystem_preopen_lowering.sh` for WIT/Core assembly and
`bash test_rust_wasi_filesystem_preopen.sh` for Wasmtime `ResourceTable`
execution. This is not generic preopen-list/result lowering, arbitrary
filesystem API support, or broader filesystem Component support.

`bash test_rust_wasi_filesystem_real.sh` runs the same generated preopen
Component against a temporary real directory and file. It covers successful
open/sync plus a missing-file error path, with exact ResourceTable cleanup.

`wasi-filesystem-read-directory.do` is the fixed G6.2 one-entry record-stream
slice. It imports the pinned `descriptor.read-directory`, reads one
`directory-entry` (`name = "alpha"` in the host), awaits the entry and
completion futures, and drops the stream, completion future, and directory
resource exactly once. Run
`bash test_do_wasi_filesystem_read_directory_abi.sh`,
`bash test_do_wasi_filesystem_read_directory_lowering.sh`, and
`bash test_rust_wasi_filesystem_read_directory.sh`; the runtime covers both
pending-once and immediately-ready completion.

`wasi-filesystem-read-directory-bounded.do` extends the same pinned descriptor
to three statically visible `@next(reader)` blocks: `alpha`, `beta`, and an
empty EOF probe. Run
`bash test_do_wasi_filesystem_read_directory_bounded_lowering.sh` and
`bash test_rust_wasi_filesystem_read_directory_bounded.sh`; the host verifies
three stream reads, both completion modes, exactly-once cleanup, and
`table-empty=true`. Dynamic record-stream loops, payload-bearing completion
errors, arbitrary stream sources, and other filesystem async methods remain
unsupported.

`bash test_rust_wasi_filesystem_read_directory_real.sh` runs the bounded
read-directory Component against a temporary OS directory (`alpha` file and
`bravo` directory), checking sorted names, pending/ready completion, and exact
stream/future/resource drops. This is still a pinned record-stream slice, not
general filesystem async support.

`record-resource-stream-nested-deep-probe-component.do` exercises the generic
record-stream reader with 64 wrapper records and one terminal `own<ticket>`
leaf. The private descriptor is
`do:record-resource-stream-nested-deep@0.1.0`, with WIT SHA-256
`139cfbe923f2374408fa74d4f2fb2f192c3689245aef183406671b006871b390`. Run
`bash test_do_record_resource_stream_nested_deep_probe_lowering.sh` to compare
the WIT snapshot, check the single owned handle slot/decode/drop/release, parse
Core, assemble the Component, and validate it. Run
`bash test_rust_record_resource_stream_nested_deep_probe.sh` for pending,
ready, and completion-error Wasmtime cases. Each receives `[111,222]`, creates
and drops two tickets, drops one stream and future, and leaves an empty
`ResourceTable`. Manifest parsing is separately tested at 1024 wrappers. The
64-wrapper descriptor passes the full Component and pending/ready/error runtime
gate with `wasm-tools 1.263.0` and Rust Wasmtime `50.0.0`. A temporary 91-wrapper
probe reuses the 64-wrapper Core module with extended WIT and a typed Rust host
runner. Component construction/validation and pending/ready/error lifecycle
pass, while `wasm-tools component new` rejects 92 wrappers with
`type nesting is too deep`. The 91-wrapper probe is not a checked-in gate. The
compiler path accepts any finite single-child chain subject to memory and
output limits. Branched paths, multiple owned leaves per path,
borrowed/list/variant resource fields, and unregistered descriptors remain
closed.

`bash test_d2_wasi_filesystem_advise_abi.sh` measures the pinned
`descriptor.advise` ABI in regular and cancel probe worlds. It checks the direct
`(i32,i64,i64,i32,i32)->i32` import, advice enum order, Component assembly, and
validation. `bash test_rust_wasi_filesystem_advise.sh` then covers the generated
and canonical executable Components: ready, pending, explicit error, all six
advice values, repeat, cancellation, Store-disposal early drop, and a test-only
raw discriminant `6` rejection before the host callback. The route is private
and exact; generic filesystem async and other unmeasured methods remain
unsupported. Wasmtime 50 cancellation uses task abort plus Store disposal for a
subtask already in a waitable set, so the gate proves cleanup without claiming
rollback of an advisory call.

`bash test_rust_cli_stream_stdin_real.sh` runs the pinned CLI stdin stream
Component through a Unix local socket-pair pipe, exercising pending/ready
completion and EOF cleanup with real bytes. It is a local Unix smoke, not a
portable stdin or general stream-provider implementation.

`cancel-wait-for-component.do` is a fixed Component async cancellation probe.
It lowers `@cancel(pending)` to the pinned `subtask.cancel` ABI operation,
waits for `RETURN_CANCELLED`, and only then drops the subtask. Run
`bash test_do_cancel_wait_for_lowering.sh` for the full Do-to-Component-to-
Wasmtime path, or `bash test_rust_cancel_wait_for.sh` for the standalone ABI
fixture. The host future stays pending and is dropped by cancellation; this
does not claim rollback or compensation of external side effects.

`two-await-component.do` is the first verified resumable-frame probe. It
stores the `u64` parameter and resume state in a GC `$async-frame` rooted by a
per-call Core table handle, then performs `monotonic-clock.wait-for` followed
by `wait-until`. Only the `i32` handle crosses the Component/context boundary.
Run
`bash test_do_two_await_lowering.sh` to verify Core/WIT assembly and a Rust
host that concurrently invokes the export with two distinct deadlines. The
host verifies that each call reaches both clock operations and that all four
pending/completion cycles complete without sharing a frame.
It covers only two sequential scalar clock awaits in the same pinned interface;
it is not general multiple-import, Result-payload, resource, Stream, or
Component-GC lowering.

`literal-two-await-component.do` verifies the same shape when both clock calls
take a typed `u64` local derived from `@add(input, 41)`. The compiler re-emits
the parameter and literal at the initial and resumed host call; the script
assembles and validates the resulting Component. General scalar expressions and
mutable local state are not part of this probe.

`if-await-component.do` is the first control-flow probe. It accepts only a
top-level `if @eq(input, u64-literal)` whose two branches each issue one scalar
clock await then return. The Component runner invokes both paths concurrently
and verifies one `wait-for` and one `wait-until`; nested branches, joins, and
general mutable control flow remain rejected.

`if-join-await-component.do` extends that probe with one common await after the
two branches. Both resume states dispatch the same third subtask before the
final callback returns; the runner verifies four pending/wake/completion cycles
across two concurrent calls. Nested branches, multiple joins, and general
mutable control flow remain rejected.

`three-await-component.do` extends that structural boundary to an arbitrary
ordered scalar/unit operation list. It reuses `wait-for` after `wait-until`,
so the generated WIT must declare the import once while the Core module retains
one distinct call site and resume state for each invocation. Run
`bash test_do_three_await_lowering.sh` for compiler output and Component
assembly plus a Rust Wasmtime adapter that observes all six pending/wake/
completion cycles from two concurrent calls. It does not cover branches,
loops, payload completion, resource Result, HTTP, list, or Stream.

`loop-countdown-component.do` is the one admitted loop shape. It initializes a
typed `u64` counter from either a non-zero literal, the entry parameter, or
`@add(parameter, u64-literal)`, awaits one registered scalar `Future<nil>` in
each iteration, decrements that counter by one, and breaks only when it reaches
zero. The GC frame retains both the input and the mutable counter; the literal
fixture makes two concurrent calls and observes four pending/wake/completion
cycles. The parameter fixture uses inputs `2` and `3`, while the addition
fixture uses `1` and `2`; each observes five, proving that the resumed callback
reuses the per-call counter rather than a static unroll. Run
`bash test_do_loop_countdown_lowering.sh` or
`bash test_do_loop_countdown_parameter_lowering.sh` or
`bash test_do_loop_countdown_parameter_add_lowering.sh`. Parameter callers
must provide a positive effective value; source-level zero underflows after the
first await. `wait_for` may take either the entry parameter or the countdown
counter; `test_do_loop_countdown_counter_argument_lowering.sh` verifies the
latter with aggregate host arguments `{3: 1, 2: 2, 1: 2}` across two calls.
Nested loops, `continue`, arbitrary assignments, other break conditions, and
general loop lowering remain rejected.

To terminate zero safely, the loop may instead start with the exact guard
`if @eq(remaining, 0) { break }` and omit the trailing break after decrement.
`loop-countdown-pre-guard-component.do` runs this form concurrently with
inputs `0` and `2`: the first completes without a host call, while the second
observes only `wait-for(2)` and `wait-for(1)`. Run
`bash test_do_loop_countdown_pre_guard_lowering.sh`.

`examples/wit-bindgen-do/test_generated_async_lowering.sh` is the generated
binding counterpart to the hand-written generic async probes. It generates the
private `do:generic-async-runtime-probe@0.1.0` WIT binding, validates the schema
2 `component-async-unit-v1` manifest, assembles a Component, and runs the
pending/ready/cancel Rust host modes. It admits only the zero-parameter unit
`work` member; payloads, streams, resources, and unrestricted WIT async
lowering remain unsupported.
