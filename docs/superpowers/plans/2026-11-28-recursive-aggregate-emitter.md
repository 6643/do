# Recursive Aggregate Emitter Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make synchronous canonical lower/lift emitters handle arbitrary finite nesting of measured records, tuples, lists, and maps.

**Architecture:** Keep `MarshalNode` and `ValuePlan` as the type/layout source of truth. Replace list-record's bounded nested list/map helpers with recursive node emission, sharing path-based naming and cleanup state. Generate GC aggregate types from the same measured tree. Async, resources, and generic producers remain later consumers.

**Tech Stack:** Zig compiler, canonical ABI measured layouts, WebAssembly GC WAT, repository Zig and integration tests.

**Spec:** `docs/superpowers/specs/2026-11-28-recursive-aggregate-emitter-design.md`

## Global Constraints

- Validate each parent linear-memory span before loading child pointers or lengths.
- Use measured child offsets, pair offsets, strides, alignments, and allocation/free actions at every node.
- Free each nested temporary span before its containing span; failed child guards use the established cleanup route.
- Use the configured realloc symbol for every allocation and free.
- Keep GC as the production runtime route; do not reintroduce ARC or region management.
- Do not claim async/resource or arbitrary producer lowering is complete.

## Review Focus

- A malformed child span must not be read before its parent span is validated; test the generated guard order.
- A child guard failure after earlier siblings were copied must release accepted children and parents exactly once; test emitted cleanup ordering and runtime behavior where the harness supports it.
- Zero-length child lists/maps may have a null pointer; test that they pass the empty-span rule without dereference.
- Nested aggregate padding must use measured pair stride and field offsets; test a padded record nested in a map value.
- Repeated instances of the same nested type at different paths must not alias generated locals or GC type names; test two same-shaped fields.

---

### Task 1: Recursive Aggregate Type And Local Planning

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: `marshal.MarshalNode`, `value_plan.ValuePlan.linear_assets`, and measured facts.
- Produces: internal path-based recursive traversal helpers used by lower, lift, and GC type generation.

- [x] Add `canonical marshal WAT plans locals and GC types for three-level list-record maps`. Assert distinct path-derived map/value array names for each level and measured child map assets.
- [x] Run `zig test src/build/codegen_component_marshal_wat.zig --test-filter "three-level list-record maps"` and confirm it fails because the current local/type collector rejects a nested map value.
- [x] Implement recursive type and local collection for scalar, record, tuple, list, and map nodes. Derive every local/type identity from the full measured path and validate node/asset agreement before emission.
- [x] Run the focused test and `zig test src/build/codegen_component_marshal_module.zig`; confirm local names are path-unique. Verify three-level GC type declarations end-to-end with Task 2's generated module test, because module emission currently continues into the bounded lower helper.

### Task 2: Recursive Canonical Lower

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 1 path-based recursive node/type planning.
- Produces: recursive lower traversal for root lists of records/tuples containing arbitrarily nested lists and maps.

- [x] Add `canonical marshal WAT lowers three-level maps and mixed nested aggregates`. Assert generated code uses measured offsets, loops each dynamic child inside its parent entry, and frees children before parents.
- [x] Run the focused test and confirm the current bounded nested-map lowering rejects the three-level shape.
- [x] Replace the map-value list/map lower helper dispatch with recursive node emission. Keep parent span validation before traversal, initialize result storage before child writes, and route all partial-allocation failures through reverse cleanup.
- [x] Run the focused test plus the existing two-level list-record lower regression; validate emitted WAT with `wasm-tools parse` and `wasm-tools validate`.

### Task 3: Recursive Canonical Lift

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 1 path-based asset locals/types and Task 2 cleanup conventions.
- Produces: recursive lift traversal for root lists of records/tuples containing arbitrarily nested lists and maps.

- [x] Add `canonical marshal WAT lifts three-level maps and mixed nested aggregates`. Assert parent guard precedes child slot loads, each child span is copied and freed inside its parent loop, and cleanup runs in reverse order.
- [x] Run the focused test and confirm the current lift helper rejects the deeper nested map.
- [x] Replace bounded map-value lift helpers with recursive node emission. Check each child span before dereferencing it, construct GC values from measured offsets, and free child spans before advancing the parent entry.
- [x] Run the focused test plus the existing two-level list-record lift regression; validate emitted WAT with `wasm-tools parse` and `wasm-tools validate`.

### Task 4: Connect Root Record And Tuple Routes

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig` only if recursive operation validation rejects a valid measured tree
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 1 recursive path/type planning and Tasks 2-3 lower/lift node traversal.
- Produces: root record and tuple canonical paths that use the same recursive visitor as root-list aggregates.

- [x] Add `canonical marshal WAT routes root record and tuple nested aggregates recursively`. Cover a root record with an indirect map field whose value is a nested map and a tuple with list/map children.
- [x] Run the focused test and identify route-specific guards that prevent the shared visitor from consuming the measured layout.
- [x] Verify eligible root record and tuple lower/lift paths consume their measured path plans; preserve ABI-specific adapters and canonical result-area checks, and reject unsupported layouts before emission.
- [x] Run the focused test and existing root-record nested-map and tuple-list tests; parse and validate all generated modules.

### Task 5: Mixed Shapes And Failure Boundaries

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig` only if recursive operation validation rejects a valid measured tree
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Tasks 2-4 recursive lower/lift traversal.
- Produces: regression coverage for arbitrary nesting depth and measured-layout rejection boundaries.

- [x] Add cases for map values containing list-of-tuple, tuple fields containing maps, two same-shaped nested fields, a padded record map value, and zero-length nested spans.
- [x] Run the new cases first and record which fail by unsupported emitter branch versus invalid measured layout.
- [x] Extend only recursive emitter cases whose layout validates; keep malformed offsets, strides, pair sizes, and missing allocation actions rejected before WAT.
- [x] Run the focused WAT, module, and operation-plan tests; parse and validate representative lower and lift modules.

### Task 6: Full Regression And Status

**Files:**

- Modify: `docs/superpowers/plans/2026-11-28-recursive-aggregate-emitter.md`
- Modify: `docs/superpowers/specs/2026-11-28-recursive-aggregate-emitter-design.md` only if the supported boundary changes
- Modify: current status documentation only after the full gates pass and only for the implemented synchronous canonical boundary

- [x] Run `cd src && zig build test --summary all`.
- [x] Run `./src/build/test/run_tests.sh`.
- [x] Record exact remaining unsupported boundaries, including async/resource and producer routes, without calling them arbitrary aggregate support.
- [x] Run `git diff --check` and review the final diff, preserving unrelated worktree changes.

### Task 7: Dynamic List Fields In List Aggregates

**Files:**

- Modify: `src/build/codegen_component_marshal_plan.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured `MarshalNode` paths and `ValuePlan.linear_assets` from Tasks 1-5.
- Produces: synchronous lower/lift for a list-valued field inside a root list record/tuple, with matching type collection, span checks, and reverse cleanup.

- [x] Add `canonical marshal WAT lowers a list nested in a list-record field` for `list<record{values: list<u32>}>` with measured 8-byte record slots and 4-byte list elements.
- [x] Run the focused test and confirm it fails at the current shape admission boundary.
- [x] Extend operation validation for this measured shape, then extend GC type/local collection and lower/lift visitors for the nested list field.
- [x] Ensure every accepted child span is validated before access and freed before its parent on success and failure paths.
- [x] Add the lift counterpart and test zero-length child lists, including a null pointer through the empty-span guard and zero-iteration loop assertions.
- [x] Parse and validate generated lower/lift modules with `wasm-tools`; focused WAT/module suites pass 184/184 and operation-plan suite passes 73/73.
- [x] Run `./src/build/test/run_tests.sh`; it passed 14/14 build steps and the complete integration harness.

### Synchronous Shape Work

- `List<Map<u32,u32>>` planner, operation admission, and lower/lift coverage are included in Task 51's measured transition matrix. Map keys remain constrained by the map ABI contract.
- [x] Task 51: Define the admitted finite type tree against `AbiType` and `MapLayoutPlan` contracts, then build a lower/lift transition matrix for every legal parent-child edge. Map keys remain constrained by the map ABI contract. Keep variant/resource payloads on their existing boundaries.
- [x] Task 52: Replace route-specific indirect-layout shape predicates with traversal over measured direct slots, indirect pointers, core words, alignment, and result areas. Include direct-to-indirect and nested-indirect cases in both lower and lift, plus malformed and incomplete metadata negatives.
- [x] Task 53: Run runtime lower/lift probes for null pointer plus zero length, out-of-bounds spans, and failure on the Nth allocation. Assert exactly-once reverse cleanup after partial construction.

### Payload And Producer Work

- [x] Task 54: Make async/resource payload lowering consume the same measured recursive tree and lifecycle contracts. Add Wasmtime host lifecycle coverage for nested aggregate payloads.
- [x] Task 55: Admit the first hash-pinned recursive producer shape through the measured emitter. Remove only that shape's source gate after end-to-end producer tests pass.
- [x] Reconcile the full G5c cutover status against its residual gate and default-route evidence, then close any remaining cutover gate with end-to-end evidence. The 15-row migration inventory (`complete_rows=15 pending_rows=0`) is a separate evidence inventory and is not itself proof of full cutover. Run full Zig and integration gates and review the complete diff.

### Scope Rulings

- “Arbitrary finite aggregate” means every finite tree admitted by the language and the canonical ABI measurement contract, subject to implemented lower/lift lifecycle support. It does not imply arbitrary map key types, variant/resource payloads, or unknown layouts.
- G5c inventory closure and full G5c production-route cutover are tracked separately. The 15-row inventory, default-route/equivalence gates, post-cutover ARC inventory and production dependency closure now pass. This does not establish arbitrary aggregate support.
- Tuple map keys were probed during planning and rejected before WAT by the `MapLayoutPlan` scalar/text-key contract. This is evidence for the current ABI boundary, not a request to widen it.

### Task 8: Lists Inside Map Aggregate Values

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured map pair layouts and recursive aggregate traversal from Tasks 1-7.
- Produces: synchronous lower/lift for a scalar list field inside a record/tuple stored as a map value under a root list aggregate.

- [x] Add a RED regression for `list<record{entries: map<u32, record{values: list<u32>}>>>` in both lower and lift directions.
- [x] Admit only measured scalar-list fields in inline map-value records/tuples, with bounds checked against both the aggregate and map pair.
- [x] Emit path-derived GC types/locals and copy/validate/free loops for nested list payloads under each map entry.
- [x] Test zero-length nested lists, padded pair/value offsets, sibling map entries, and reverse cleanup; parse and validate both modules.
- [x] Run focused WAT/module/operation suites and both full repository gates.

### Task 9: Nested Lists Inside Map-Value Aggregate Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 8 map-value aggregate list traversal and path-derived nested GC type planning.
- Produces: synchronous lower/lift for `list<list<T>>` fields nested inside map-value records/tuples, using every measured list slot and preserving reverse cleanup.

- [x] Add a RED lower/lift regression for `list<record{entries: map<u32, record{values: list<list<u32>>}>}>`.
- [x] Extend measured validation and recursive GC type/local collection for the inner list element slots.
- [x] Emit nested child span guards, copy loops, and reverse cleanup for both lower and lift.
- [x] Cover empty outer and inner lists, padded map pair/value offsets, and multiple map entries; parse and validate both modules.
- [x] Run focused WAT/module/operation suites and both full repository gates.

### Task 10: Record Elements Inside Nested Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 7 nested list traversal and path-derived aggregate type planning.
- Produces: synchronous lower/lift for a list-valued record field whose element is a measured record.

- [x] Add lower/lift coverage for `list<record{values: list<record{value: u32>>}>>`.
- [x] Emit the nested record element type before its containing list array type and use `$`-prefixed WAT type references.
- [x] Emit measured element field stores/loads and preserve child-before-parent cleanup ordering.
- [x] Parse and validate both generated modules.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

This is a tested recursive edge. It does not establish arbitrary finite aggregate
support; map keys, arbitrary indirect layouts, async/resource payloads, generic
producer lowering, and the full G5c cutover remain pending.

### Task 11: Nested Record List Fields

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 10 nested record list locals and list element field emission.
- Produces: synchronous lower/lift for `list<record{values: list<record{value: list<u32>>>>>`.

- [x] Add a RED lower/lift regression for a record element whose nested record field also owns a list span.
- [x] Collect independent locals for each measured list path and emit nested record list fields from measured offsets.
- [x] Free nested list spans before their containing record-list span on lower cleanup; clear lift valid flags after successful frees.
- [x] Hoist scalar GC array declarations before aggregate type declarations and validate both generated modules.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

This remains a finite tested edge. Arbitrary node transitions, arbitrary indirect
layouts, async/resource payloads, generic producer lowering, and the full G5c
cutover remain pending.

### Task 12: Padded Nested Record List Layouts

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 11 recursive list field emission and measured field offsets.
- Produces: synchronous lower/lift for the same nested shape with padded record
  fields and list strides.

- [x] Add a RED fixture with root and nested record-list strides larger than their element sizes and nonzero field offsets.
- [x] Admit only strides that contain the measured element and are aligned to the measured element alignment.
- [x] Preserve measured offsets in lower stores, lift loads, and reverse cleanup.
- [x] Parse and validate padded lower/lift modules.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

This validates one padded recursive layout. It does not establish arbitrary
indirect layouts or runtime malformed-span/partial-allocation behavior.

### Task 13: Nested Lists In Root List Record Fields

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 12 path-derived list locals, measured offsets, and reverse cleanup.
- Produces: synchronous lower/lift for `list<record{values: list<list<u32>>}>`.

- [x] Add lower/lift coverage for the nested list field and generate both module directions.
- [x] Free inner list spans before outer spans during lower cleanup; clear lift valid flags after each successful free.
- [x] Hoist nested list GC array declarations before aggregate structs and keep generated branch labels path-specific.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

This validates one nested list transition under a root list record. Arbitrary
node transitions, arbitrary indirect layouts, runtime malformed-pointer and
partial-allocation probes, async/resource payloads, generic producer lowering,
and the full G5c cutover remain pending.

### Task 14: Record Leaves At The End Of Nested Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 13 nested-list fields and path-derived aggregate type/local planning.
- Produces: synchronous lower/lift for `list<record{values: list<list<record{value: u32}>>}>`.

- [x] Add lower/lift coverage for a record element at the end of two nested list levels.
- [x] Emit measured nested-list spans and record fields with path-derived locals and GC types.
- [x] Preserve child-before-parent cleanup and the lift array/index/store stack order.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run WAT/module tests (191/191), operation-plan tests (73/73), marshal-plan tests (44/44), and value-plan tests (58/58).
- [x] Run `cd src && zig build test --summary all` and `./src/build/test/run_tests.sh`; both completed with 14/14 steps.
- [x] Run `git diff --check`.

This verifies another finite node transition. It does not prove arbitrary list
depth because the current lower/lift handlers still contain bounded nested-list
cases.

### Task 15: Arbitrary Nested-List Depth

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 14 recursive path/type planning and measured cleanup contract.
- Produces: synchronous lower/lift for a list-valued record field with at least three nested list levels and a record leaf, generated by depth-independent traversal.

- [x] Add a RED lower/lift regression for `list<record{values: list<list<list<record{value: u32}>>>}>`.
- [x] Replace the two-level list special cases on this route with recursive list-node emission using measured offsets, strides, and path-derived locals.
- [x] Preserve parent-span validation and reverse child cleanup at every depth.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

### Task 16: Map Fields Inside Map-Value Aggregates

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig` only if path-derived GC type collection rejects the shape
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 15 path-derived list locals, measured nested-span cleanup, and the existing scalar-key map representation.
- Produces: synchronous lower/lift for `list<record{entries: map<u32, record{nested: map<u32, u32>}>}>` using measured map field offsets and pair strides.

- [x] Add lower/lift regressions for a map field nested inside a map value record. Assert the child map guard and copy loop are inside the parent map-entry loop, and the child span is freed before the parent span.
- [x] Run the focused test and confirm the current measured-shape validator rejects the nested map field before WAT emission.
- [x] Extend measured validation, path-local collection, lower/lift emission, and cleanup traversal for the nested map field while preserving scalar-only map keys and fail-closed pair-layout checks.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and both full repository gates.

### Task 17: Scalar Lists As Map Values

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig` only if shared scalar array types are missing
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 16 recursive map fields, measured pair layouts, and list asset paths.
- Produces: synchronous lower/lift for `list<record{entries: map<u32, list<u32>>}>`, with map values referencing the shared `$do_u32` GC array type.

- [x] Add lower/lift and module-type regression coverage for the scalar-list map value shape.
- [x] Validate the measured map stride, value offset, list span, and cleanup actions.
- [x] Fix list locals to use the list asset index from the recursive measured path, not the enclosing map asset index.
- [x] Assert child list spans are freed before parent map spans; parse and validate both generated modules with `wasm-tools`.
- [x] Run WAT/module/operation/planner suites and both full repository gates; `zig build test` reports 14/14 steps and 58/58 tests.

This adds one more synchronous node transition. It does not establish arbitrary
list/map/tuple shapes, arbitrary indirect layouts, async/resource payloads,
generic producer lowering, or complete G5c cutover.

### Task 18: Lists In Map-Value List Records

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 17 map-value list traversal and recursive path-derived locals.
- Produces: synchronous lower/lift for `list<record{entries: map<u32, list<record{id: u32, values: list<u32>}>>}>`.

- [x] Add lower/lift regression coverage for a scalar list field nested in each record of a map-value list.
- [x] Emit field list spans from measured offsets/strides and validate them before copying.
- [x] Clear newly allocated map and record-list spans before child construction, and free child lists before their containing spans.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run WAT (196/196), operation (74/74), marshal plan (44/44), and value plan (59/59) suites; run `./src/build/test/run_tests.sh` (14/14 steps, 58/58 tests).
- [x] Run `git diff --check`.

This is a finite synchronous node transition. Arbitrary indirect layouts,
runtime partial-allocation probes, async/resource payloads, generic producer
lowering, and full G5c cutover remain pending.

### Task 19: Nested Lists In Map-Value List Record Fields

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 18 map-value list record traversal, measured list slots, and path-derived list locals.
- Produces: synchronous lower/lift for a record field `list<list<u32>>` inside each record stored in a map-value list.

- [x] Add a RED lower/lift regression for `list<record{entries: map<u32, list<record{id: u32, values: list<list<u32>>}>>}>`.
- [x] Lower both list levels using measured pointer/length slots and zero initialized outer spans.
- [x] Lift and validate both spans before reading child elements; clear each valid flag after its allocation is freed.
- [x] Free inner spans before outer field lists and map-value list spans.
- [x] Route nonzero allocations returning address zero to cleanup before publishing slots or writing memory.
- [x] Parse and validate generated lower/lift modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This is one additional synchronous node transition, not arbitrary finite-shape
support. Arbitrary list/map/tuple combinations, arbitrary indirect layouts,
runtime partial-allocation probes, async/resource payloads, generic producer
lowering, and full G5c cutover remain pending.

### Task 20: Arbitrary Nested-List Depth In Map-Value Record Fields

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 19 measured field paths, recursive list assets, and zero-initialized partial-allocation cleanup.
- Produces: synchronous lower/lift for scalar-leaf list fields at arbitrary finite depth inside map-value records.

- [x] Parameterize the map-value list-record fixture by list depth and add lower/lift cases at depths three and four.
- [x] Replace the two-level lower and lift emitters with recursive measured-node traversal.
- [x] Recurse through child lists during cleanup, freeing inner spans before parent spans at every depth.
- [x] Assert nonzero allocation failure reaches cleanup before publishing the failed child slot.
- [x] Parse and validate generated lower/lift modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This task makes one list-only map-value field route depth-independent. Arbitrary
list/map/tuple interleavings, indirect layouts, async/resource payloads, generic
producer lowering, runtime fault injection, and full G5c cutover remain pending.

### Task 21: Map Fields In Map-Value List Records

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 20 path-derived assets and the measured map/list layouts.
- Produces: synchronous lower/lift for `list<record{entries: map<u32, list<record{id: u32, nested: map<u32, u32>}>>}>`.

- [x] Add a RED lower/lift regression for a map field inside a record nested in a map-value list.
- [x] Emit the nested map GC type before the containing list-record GC type.
- [x] Lower and lift the field map using its measured pair stride and key/value offsets.
- [x] Guard the nested map span before reading pairs, and free it before the containing record-list and outer map spans.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This adds a map child beneath a map-value list record. Other mixed list/map/tuple
paths, arbitrary indirect layouts, async/resource payloads, generic producer
lowering, runtime fault injection, and full G5c cutover remain pending.

### Task 22: Tuple-Nested Map Fields In Map-Value List Records

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 21 map-field lowering/lifting, map type naming, and list-record cleanup.
- Produces: lower/lift for a scalar map field nested in tuple field 1 of a record stored in a map-value list.

- [x] Add a lower/lift regression with record offset 8, tuple map offset 8, map pair stride 20, and key/value offsets 4/12. The recursive emitter already handles this shape, so the regression passed on its first run and no production change was needed.
- [x] Use the recursive tuple path for nested map type names, asset locals, and measured address calculations.
- [x] Assert the generated map span guard precedes pair reads and nested map cleanup precedes list-record and outer-map cleanup.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This validates one tuple-to-map path below a map-value list record. Other mixed
aggregate transitions, arbitrary indirect layouts, async/resource payloads,
generic producer lowering, runtime fault injection, and full G5c cutover remain
pending.

### Task 23: Sibling Map And List Fields Under A Map-Value Record Tuple

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 22 tuple path lookup, map child lowering, and measured list-record layout.
- Produces: synchronous lower/lift for sibling map and scalar-list fields in the same tuple nested under a map-value list record.

- [x] Add a lower/lift regression where the tuple contains both `map<u32,u32>` and `list<u32>` fields, with measured offsets and independent asset paths.
- [x] Assert map and list slots use their distinct measured absolute addresses and their child spans are guarded before reads.
- [x] Assert both child resources are cleaned before the containing map-value list and outer map, in reverse asset order.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This tests sibling heterogeneous children under one tuple path. It is a finite
shape probe and does not establish arbitrary indirect layouts or async/resource
payload support.

### Task 24: Tuple Elements In A List Nested Under Map-Value Records

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 23 measured tuple sibling paths and recursive map-value list traversal.
- Produces: lower/lift for a `list<tuple<u32,u32>>` field nested in a tuple of a map-value list record.

- [x] Add a RED lower/lift fixture with the map sibling retained and the list element changed from scalar to a two-field tuple.
- [x] Emit the list tuple GC type, copy each tuple field at measured offsets, and reject malformed child layouts before emission.
- [x] Assert list bounds guard tuple field reads and reverse cleanup covers list, map, and containing spans.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This adds one previously fail-closed list element transition. It does not
establish all nested node combinations or async/resource payload support.

### Task 25: Nested List Field In Tuple List Elements Under Map-Value Records

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 24 tuple-list GC type declarations, measured tuple offsets, and map-value list traversal.
- Produces: lower/lift for `list<tuple<u32, list<u32>>>` nested in a tuple field of a record stored in a map-value list.

- [x] Add a RED lower/lift fixture retaining the sibling map and making tuple field 1 a `list<u32>` with measured tuple offset 4, list pointer/length offsets 0/4, and scalar element stride 4.
- [x] Lower nested list spans before storing tuple slots; lift spans with a bounds guard before element reads and construct the tuple's list field.
- [x] Assert allocation failure reaches cleanup before publishing child pointers and reverse cleanup frees the nested scalar-list span before its tuple-element parent span and sibling map.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This adds one nested linear-resource edge below a tuple-list element. It does
not establish arbitrary aggregate interleavings, indirect layouts, or
async/resource payload support.

### Task 26: Nested Tuple Fields In Tuple-List Elements

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 24 tuple-list element construction and Task 25 recursive tuple field traversal.
- Produces: lower/lift coverage for `list<tuple<u32, tuple<u32,u32>>>` inside a map-value record tuple.

- [x] Extend the measured fixture to select a nested tuple child with element stride 12 and nested field offsets 0/4.
- [x] Assert lower/lift recursively load/store the nested tuple fields and the module declares both tuple GC types in dependency order.
- [x] Parse and validate lower/lift modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

The validator probe exposed an incorrect aggregate type prefix in lower WAT:
the field lookup could name the nested tuple type while reading its parent
field. The emitter now derives each lookup type from the current path prefix.
This closes this nested tuple edge and fixes the type mismatch for that path;
it does not establish arbitrary mixed-node support.

### Task 27: Tuple Elements In Lists Nested Under Tuple-List Elements

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig` only if recursive GC type collection misses the measured nested array/tuple types
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 25 nested scalar-list fields and Task 26 tuple-list nested tuple type paths.
- Produces: lower/lift for `list<tuple<u32, list<tuple<u32,u32>>>>` inside the map-value record tuple.

- [x] Add a RED fixture with an outer tuple-list stride of 12, its nested list pointer/length at offsets 4/8, and nested tuple-list stride 8 with scalar offsets 0/4.
- [x] Lower each nested tuple field using measured offsets and path-derived GC type names; lift by validating the child span before reading and rebuilding the nested tuple array.
- [x] Assert nested list span guards precede reads and cleanup frees nested spans before tuple-list, map sibling, and enclosing spans.
- [x] Parse and validate lower/lift modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This addresses one explicit gap in the current tuple-list nested-list helpers,
which accept only scalar list elements. It remains a measured shape probe and
does not prove arbitrary aggregate interleavings or indirect layouts.

### Task 28: Nested Tuple Fields In Nested Tuple-List Elements

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 27 nested tuple-list lower/lift and Task 26 path-derived tuple type names.
- Produces: lower/lift for `list<tuple<u32, list<tuple<u32, tuple<u32,u32>>>>>` in the map-value record tuple.

- [x] Add a RED measured fixture where the nested list element tuple has stride 12 and its nested tuple field begins at offset 4 with scalar offsets 0/4.
- [x] Recursively flatten nested tuple scalar leaves during lower using measured child offsets and construct nested GC tuples during lift.
- [x] Assert nested tuple references are narrowed before field reads, child spans are validated before traversal, and cleanup preserves reverse asset order.
- [x] Parse and validate lower/lift modules with `wasm-tools`.
- [x] Run focused WAT/module/operation/planner suites and `./src/build/test/run_tests.sh`.

This advances recursive tuple depth within nested lists. It remains a measured
shape and does not by itself establish arbitrary record/map/variant mixes.

### Task 29: Bind A Map As A List Element In The Measured Value Plan

**Files:**

- Modify: `src/build/codegen_component_marshal_plan.zig`
- Test: `src/build/codegen_component_marshal_ops.zig`

**Interfaces:**

- Consumes: recursive `AbiType` trees and measured list/map child facts.
- Produces: a measured `MarshalNode` tree for `list<map<u32,u32>>`; operation-plan admission and WAT emission are follow-up work.

- [x] Add a regression with list pointer/length facts and a measured map pair child; confirm the list-element whitelist rejects `.map`.
- [x] Admit map elements in recursive measured binding and bind the map key/value offsets, pair stride, and map span metadata.
- [x] Assert the resulting tree preserves list -> map -> scalar key/value nodes and measured pair facts.
- [x] Run the marshal operation/layout and value-plan suites, formatting checks, and `./src/build/test/run_tests.sh`.

This closes only the type-plan construction boundary. The operation plan and
canonical WAT route still reject this root shape.

### Task 30: Plan Operations For A List Of Maps

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig` only to keep exhaustive shape dispatch explicit
- Test: `src/build/codegen_component_marshal_ops.zig`

**Interfaces:**

- Consumes: Task 29's measured list -> map -> scalar tree and recursive linear assets.
- Produces: a distinct `list_map_elements` operation plan with lower/lift order from the recursive asset and cleanup ledgers.

- [x] Extend the regression to build the operation plan and assert recursive list/map allocation, copy, call, and reverse cleanup order.
- [x] Validate root list/map measured offsets, stride, alignment, and scalar key/value contracts before admitting the shape.
- [x] Keep WAT dispatch exhaustive and fail closed until Task 31 provides the emitter.
- [x] Run focused operation and value-plan tests plus the repository integration gate. `zig test src/build/codegen_component_marshal_ops.zig` passes 75/75; `./src/build/test/run_tests.sh` passes 14/14 build steps and all integration cases.

This admits lifecycle planning only; it does not yet generate WAT or claim
end-to-end `List<Map<...>>` support.

### Task 31: Emit A List Of Scalar Maps

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 30's `list_map_elements` measured operation plan.
- Produces: canonical lower/lift WAT and module GC types for `list<map<u32,u32>>`.

- [x] Add lower/lift regressions for a list whose elements are scalar-key/scalar-value maps; verify map pair stride, key/value offsets, guards, and parent/child cleanup order.
- [x] Emit a GC list of map references and path-derived map/key/value array types from the measured node tree.
- [x] Lower each map's key/value arrays into a measured pair span; lift each pair span into a GC map while freeing the span exactly once.
- [x] Cover empty list/maps and a child allocation failure after the root list allocation; verify reverse cleanup in emitted WAT.
- [x] Parse/validate generated WAT and run focused suites plus `./src/build/test/run_tests.sh`.

This closes the first end-to-end list -> map recursive edge. Deeper map values,
other aggregate interleavings, and indirect layouts remain separate coverage.

### Task 32: Recursively Lower Values Of Root-List Maps

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 31's `list_map_elements` root-list route, measured map pair
  facts, and path-derived GC types.
- Produces: lower/lift for `list<map<u32,list<u32>>>` with recursive child
  assets and reverse cleanup through child list, map pair span, and root list.

- [x] Add the fixture with root list stride 8, map pair stride 12, key offset
      0, map value slot offset 4, and nested list pointer/length offsets 0/4 with
      scalar element stride 4.
- [x] Emit path-derived GC array types and locals for each list value stored in
      a map pair; use the measured child asset path for lower, lift, and cleanup.
- [x] Validate each child span before reading or publishing it; zero new spans
      before writes and free nested list spans before their map pair span and root
      list span on success and partial failure.
- [x] Assert empty root/map/list loops and the allocation-failure branch after
      root allocation reach reverse cleanup; assert each successful span has one
      free site in the generated control flow.
- [x] Parse/validate generated lower/lift modules, run focused WAT/module/ops
      suites, formatting checks, and `./src/build/test/run_tests.sh`.

This closes one dynamic map-value transition. Record/tuple values, nested maps,
other mixed paths, indirect layouts, async/resource payloads, producer lowering,
and full G5c cutover remain pending.

### Task 33: Root-List Map Record Values

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 32 root-list map lower/lift and measured aggregate value facts.
- Produces: lower/lift for `list<map<u32, record{code: u32}>>`, using the root
  map value array and path-derived aggregate type.

- [x] Add lower/lift regression coverage and observe the current empty-map-path
      source lookup fail during WAT generation.
- [x] Emit aggregate value reads through the root map GC object and derive its
      aggregate type from root map path `[0]`.
- [x] Assert lower field extraction and lift aggregate construction, then parse
      and validate both generated modules.
- [x] Run focused WAT/module/ops/planner suites, formatting checks, and
      `./src/build/test/run_tests.sh`.

Verification: WAT and module suites pass 210/210 each, operation-plan tests
pass 75/75, marshal-plan tests pass 44/44, Zig formatting and `git diff
--check` pass, and the integration gate passes 14/14 build steps with all
integration cases.

### Task 34: Nested Map Values In Root-List Maps

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: Task 31 root-list map GC type planning and Task 32 recursive map
  lower/lift paths.
- Produces: lower/lift for `list<map<u32, map<u32,u32>>>` with measured outer
  and nested map pair layouts.

- [x] Add a RED lower/lift fixture for root-list maps whose values are maps.
- [x] Resolve root-list map source references and nested type paths while
      keeping linear asset paths relative to the root list.
- [x] Declare nested map locals from both the measured asset path and GC type
      path, then emit lower/lift loops for the nested pairs.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run WAT/module/ops/plan suites, formatting checks, and the repository
      integration gate.

Verification: WAT and module suites pass 211/211 each, operation-plan tests
pass 75/75, marshal-plan tests pass 44/44, generated lower/lift modules pass
`wasm-tools parse` and `validate`, and `./src/build/test/run_tests.sh` passes
14/14 build steps and 37/37 tests with all integration cases.

This adds one nested map edge under a root-list map. The implementation still
uses route-specific helper families and does not yet establish arbitrary
finite aggregate trees or arbitrary indirect placement.

### Task 35: Map Elements In Root-List Map Value Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured root-list maps, map-value lists, scalar-key map pair
  layouts, path-derived type names, and the reverse cleanup ledger.
- Produces: lower/lift for `list<map<u32,list<map<u32,u32>>>>`.

- [x] Add a lower/lift fixture and observe measured-shape validation reject a
      map as the map-value list element.
- [x] Admit and validate the measured map element, emit its GC map and array
      types, and collect locals from the measured list/map asset paths.
- [x] Lower and lift each nested map using measured pair offsets, stride,
      alignment, pointer/length fields, and the configured `cabi_realloc`.
- [x] Assert the four measured asset paths, reverse cleanup-ledger order, and
      nested-map/list/outer-map/root-list free ordering.
- [x] Parse and validate both generated modules with `wasm-tools`.
- [x] Run formatting checks and `./src/build/test/run_tests.sh`.

Verification: WAT/module suites pass 212/212 each, operation-plan tests pass
75/75, and marshal-plan tests pass 44/44. Both generated modules pass
`wasm-tools parse` and `validate`; `zig fmt --check` and `git diff --check`
pass; `./src/build/test/run_tests.sh` passes 14/14 build steps, 58/58 tests,
and all integration cases.

This covers one direct map-element transition. It does not establish arbitrary
nesting, mixed siblings, indirect placement, async/resource payloads, generic
producer lowering, or full G5c cutover.

### Task 36: Shared Measured-Tree Walker For GC Type Declarations

**Files:**

- Add: `src/build/codegen_component_marshal_walk.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_walk.zig`
- Test: `src/build/codegen_component_marshal_module.zig`

**Interfaces:**

- Consumes: validated recursive `MarshalNode` trees and measured child facts.
- Produces: one depth-first traversal interface with stable child paths,
  migrated GC aggregate type discovery, and tests over mixed list/map/tuple/
  record shapes.

- [x] Add traversal tests first for mixed nested shapes, verifying each node's
      parent path, child index, and preorder exactly once.
- [x] Implement an allocator-aware visitor over the validated tree, using a
      dynamic path stack and propagating callback errors without a fixed depth cap.
- [x] Migrate recursive map-type discovery to consume this walker.
- [x] Add a module regression containing mixed siblings and at least four
      aggregate transitions; assert every reachable GC reference type is declared
      before use and validate the emitted module.
- [x] Run focused walker/module tests, formatting checks, the repository
      integration gate, and `wasm-tools parse/validate` on the mixed three-level
      lower/lift modules.

Current evidence: the walker suite passes 45/45 tests and the marshal module
suite passes 215/215 tests. The module suite imports and executes the walker
test. The mixed three-level lower/lift modules pass `wasm-tools parse` and
`wasm-tools validate`; `zig fmt --check` and `git diff --check` pass; the
repository gate passes 14/14 build steps and all integration cases. The initial
consumer migrates only recursive map-type discovery; lower/lift operation
emission, arbitrary indirect placement, async/resource and producer adapters
remain later work.

### Task 37: Remove The 31-Asset Cleanup Mask Limit

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured recursive linear assets for root result-area and scalar
  indirect record lift paths.
- Produces: per-asset cleanup state that does not encode asset indexes in a
  fixed-width integer mask.

- [x] Add a RED result-area lift regression with 32 measured list fields and
      observe the current 31-asset rejection.
- [x] Add a RED flat indirect-field lift regression with 32 measured scalar
      fields and observe the same fixed-width rejection.
- [x] Replace both routes' bit-mask state with an `i32` local per asset. Mark
      each asset eligible for cleanup only after its span guard passes, then free
      accepted spans in reverse asset order.
- [x] Correct list-valued result construction to leave only the GC array
      reference on the operand stack; text still builds a length/bytes struct.
- [x] Generate and pass both modules through `wasm-tools parse` and
      `wasm-tools validate`; assert 32 cleanup flags and reverse cleanup ordering.
- [x] Run focused WAT/module/ops/plan tests and formatting checks.
- [x] Run `./src/build/test/run_tests.sh` and record the result.

Focused verification: WAT/module suites pass 215/215 each, ops pass 75/75,
marshal plan passes 44/44, and walker passes 45/45. Both 32-asset generated
modules pass `wasm-tools parse` and `validate`; `zig fmt --check` and
`git diff --check` pass. The full integration gate passes 14/14 build steps and
all integration cases.

This removes the asset-count ceiling in these two indirect lift routes. Other
route-specific shape limits and async/resource and producer gaps remain.

### Task 38: Shared Linear Text Elements In Root Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_plan.zig`
- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_ops.zig`
- Test: `src/build/codegen_component_marshal_plan.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: the measured `MarshalNode`/`ValuePlan` tree, linear asset paths,
  and the existing recursive root-list dispatch.
- Produces: a shared root-list linear-child transition for `list<text>` in
  both lower and lift directions, with one measured text span per element and
  reverse cleanup before the root list span.

- [x] Add RED operation and WAT regressions for `list<text>` with text
      pointer/length offsets `0/4`, element stride `8`, and empty/nonempty cases.
- [x] Run the focused tests and confirm failure at the operation or emitter
      boundary, recording the actual boundary in the ledger.
- [x] Extend the operation plan and GC type collection to represent text as a
      linear child of a root list without widening scalar-only map keys or
      admitting unmeasured layouts.
- [x] Extend lower/lift emission through the root-list path: guard
      each text span before access, publish child slots only after successful
      allocation, and free text children before the containing list.
- [x] Parse and validate generated lower/lift modules with `wasm-tools`, then
      run the focused operation/WAT/module suites and the full repository gate.
- [x] Record the remaining unsupported transitions. Commit is deferred because
      this turn inherits an existing multi-file uncommitted worktree; do not create
      a commit that would sweep in unrelated earlier tasks.

Verification: plan/operation/WAT/module suites pass 45/45, 77/77, 218/218,
and 218/218. Generated lower/lift modules both pass `wasm-tools parse` and
`wasm-tools validate`; `zig fmt --check` and `git diff --check` pass. The full
`./src/build/test/run_tests.sh` gate passes 14/14 build steps and all
integration cases. This is an additional root `list<text>` route. It remains
route-specific and does not establish the shared arbitrary-tree emitter,
runtime partial-failure cleanup, arbitrary indirect layouts, async/resource
payloads, producer lowering, or full G5c cutover.

### Task 39: Clean Up Root List Span When Text Lift Fails

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: the measured root `list<text>` lift path and span guards.
- Produces: a child-span failure branch that exits traversal, frees the owned
  root list span, then traps; text spans already copied were released inline.

- [x] Add a regression requiring child-span failure to reach root cleanup and
      trap only after the root free.
- [x] Run the focused test and observe the missing cleanup block failure.
- [x] Route child-span validation through the lift cleanup block; release the
      root span before propagating the trap.
- [x] Validate generated lift WAT and run the complete repository test gate.
- [x] Record that runtime malformed-payload fault injection remains open.

Verification: focused Zig test for `canonical marshal WAT lowers and lifts a
list of text elements` passes; generated lift module passes `wasm-tools parse`
and `wasm-tools validate`; `zig fmt --check` and `git diff --check` pass;
`./src/build/test/run_tests.sh` passes 14/14 build steps and all integration
cases. This covers the malformed child-span cleanup branch in emitted WAT, but
runtime fault injection and general recursive lowering remain open.

### Task 40: Text Fields In Root List Records

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured recursive root-list record plans and text linear assets.
- Produces: lower/lift for text leaves in root list records, using each text
  node's measured pointer/length slots and the shared asset cleanup order.

- [x] Extend the scalar-record regression to `list<{u32, text, u64}>` with
      element size/stride 24, alignment 8, and field offsets 0/4/16.
- [x] Confirm the existing operation validator rejects the measured text leaf.
- [x] Admit measured text leaves and route their copy through root-list
      record lower/lift traversal.
- [x] Declare the GC text field and assert child cleanup precedes root cleanup.
- [x] Validate generated lower/lift modules with `wasm-tools parse/validate`;
      run ops/module/WAT suites, formatting, and the complete repository gate.
- [x] Record the runtime and arbitrary mixed-tree gaps that remain.

Verification: focused WAT regression passes; ops suite passes 77/77;
marshal module/WAT suite passes 218/218; generated lower/lift modules pass
`wasm-tools parse` and `validate`; `zig fmt --check` and `git diff --check`
pass; `./src/build/test/run_tests.sh` passes 14/14 build steps, 37/37 Zig
tests, and all integration cases. This enables this measured root-list text
field path only; arbitrary interleavings, runtime failure injection, indirect
layouts, async/resource payloads, producers, and G5c remain open.

### Task 41: Text Fields In Root List Tuples

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: recursive root-list tuple lower/lift and measured text child
  assets.
- Produces: regression coverage for a tuple text leaf followed by a scalar,
  including generated lower/lift module validation.

- [x] Add `list<tuple<text,u32>>` with element stride 12 and field offsets
      0/8; verify measured text span slots at offsets 0/4.
- [x] Run focused WAT test and verify lower/lift construction plus child
      cleanup before the root span.
- [x] Generate lower/lift modules and pass both through
      `wasm-tools parse` and `wasm-tools validate`.
- [x] Run the module/WAT suite and complete repository gate.
- [x] Record that arbitrary mixed trees and runtime fault injection remain
      open.

Verification: focused test passes; module/WAT suite passes 219/219; generated
lower/lift modules pass `wasm-tools parse` and `validate`; full repository
gate passes 14/14 build steps, 37/37 Zig tests, and all integration cases.
This confirms a second root aggregate transition but does not establish
unbounded aggregate admission or the other completion axes.

### Task 42: Text Under Record-Tuple List Elements

**Files:**

- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: recursive root-list record/tuple traversal and measured text
  linear assets.
- Produces: a two-level aggregate regression for
  `list<record{tuple<text,u32>,u64}>` with lower/lift module validation.

- [x] Add measured layouts with root list stride 24, nested tuple stride 12,
      record offsets 0/16, tuple offsets 0/8, and text pointer/length offsets 0/4.
- [x] Verify lower/lift create the nested GC values and free the text span
      before the root list span.
- [x] Generate lower/lift modules and pass `wasm-tools parse/validate`.
- [x] Run the module/WAT suite and complete repository gate.
- [x] Keep arbitrary interleavings and runtime fault injection marked open.

Verification: focused test passes; module/WAT suite passes 220/220; generated
lower/lift modules pass `wasm-tools parse` and `validate`; full repository gate
passes 14/14 build steps, 37/37 Zig tests, and all integration cases. This
confirms one finite mixed path through record and tuple nodes; it does not
prove arbitrary tree support or close the remaining axes.

### Task 43: Text Under Nested Record-List Elements

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured recursive list/record paths, text linear assets, and
  existing nested-record list cleanup.
- Produces: lower/lift for
  `list<record{items:list<record{label:text,code:u32}>}>` with measured offsets
  and text-before-list cleanup.

- [x] Add the lower/lift fixture and observe the current measured validator
      reject the text field inside the nested list record.
- [x] Admit only a direct measured text slot with pointer/length metadata and
      a valid in-bounds record offset.
- [x] Emit nested record-list text lower/lift copies and declare their locals.
- [x] Verify lower cleanup frees text assets before their containing list,
      and lift cleanup handles text before list/root spans.
- [x] Parse and validate both modules, run focused and full marshal suites,
      formatting checks, and the repository integration gate.

Verification: focused regression passes; ops and module/WAT suites pass
77/77 and 221/221; generated lower/lift modules pass `wasm-tools parse` and
`validate`; `zig fmt --check` and `git diff --check` pass;
`./src/build/test/run_tests.sh` passes 14/14 build steps, 37/37 tests, and all
integration cases. This closes this nested text edge only. Arbitrary mixed
tree coverage, runtime allocation-failure injection, indirect layouts,
async/resource payloads, generic producers, and full G5c cutover remain open.

### Task 44: Discover Scalar List Types With The Measured-Tree Walker

**Files:**

- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_module.zig`

**Interfaces:**

- Consumes: measured `MarshalNode` trees and `marshal_walk.walk`.
- Produces: one walker-based scalar-list-array type collector shared by record
  and list-aggregate module type discovery. This does not widen operation
  admission or lower/lift support.

- [x] Add a module regression for a scalar list nested through a list element
      record and assert the scalar array declaration is emitted exactly once.
- [x] Run the focused regression and observe the current shape-specific
      collector reject the nested list element record.
- [x] Replace the duplicate record/list-aggregate scalar-array recursion with
      a walker callback. Preserve errors for list nodes without exactly one child
      and for scalar list nodes without a scalar kind.
- [x] Run focused module and walker tests, formatting checks, the complete
      repository gate, and `git diff --check`.

Verification: the focused regression first failed with
`UnsupportedMarshalShape`, then passed after both type-discovery paths shared
the measured-tree walker. Module tests pass 222/222 and walker tests pass
46/46. `zig fmt --check` and `git diff --check` pass. The repeated
`./src/build/test/run_tests.sh` gate passes 14/14 build steps, 37/37 tests, and
all integration cases. This consolidates scalar-list type discovery only; it
does not widen operation admission or lower/lift support.

### Task 45: Emit Nested Record Types Through A Postorder Walker

**Files:**

- Modify: `src/build/codegen_component_marshal_walk.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_walk.zig`
- Test: `src/build/codegen_component_marshal_module.zig`

**Interfaces:**

- Consumes: measured `MarshalNode` trees, child paths, and the existing record
  type field emitter.
- Produces: `walk_postorder` and walker-driven nested record type declarations,
  preserving child-before-parent WAT ordering and existing shape rejection.

- [x] Add a postorder walker regression over a mixed tree with exact node/path
      order, plus a module regression asserting nested record type definitions
      precede their parent.
- [x] Run the focused walker regression and observe that `walk_postorder` is
      unavailable.
- [x] Implement allocator-aware postorder traversal with dynamic paths and
      callback error propagation.
- [x] Replace record type declaration recursion with the postorder visitor;
      emit only records reached through record-parent paths and preserve all field
      validation.
- [x] Run focused walker/module tests, formatting checks, the complete
      repository gate, and `git diff --check`.

Verification: the focused postorder test first failed because
`walk_postorder` was unavailable, then passed. Module tests pass 223/223 and
walker tests pass 46/46. Nested record definitions remain child-before-parent.
`zig fmt --check` and `git diff --check` pass. The final
`./src/build/test/run_tests.sh` gate passes 14/14 build steps, 37/37 tests, and
all integration cases. This migrates one GC record-type family to the shared
visitor without widening admitted shapes.

### Task 46: Share Postorder Discovery For Record-Root Aggregate Types

**Files:**

- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_module.zig`

**Interfaces:**

- Consumes: `marshal_walk.walk_postorder`, record/tuple path naming, and the
  current aggregate field emitters.
- Produces: one postorder visitor for record and tuple GC type declarations
  reachable through record/tuple parents from a record root.

- [x] Add a focused regression for a record root containing a tuple with a
      nested record. Assert nested record, tuple, and root declarations appear in
      child-before-parent order.
- [x] Run the focused regression and observe that the shared record-root type
      traversal entrypoint is not present.
- [x] Extract per-node record and tuple field emission and dispatch reachable
      aggregate nodes from one postorder walk using measured child paths.
- [x] Keep list, map, and variant payload declaration ownership with their
      existing collectors, and preserve current unsupported-shape errors.
- [x] Run focused module and walker tests, formatting checks, the complete
      repository gate, and `git diff --check`.

Verification: the focused regression checks nested record, tuple, and root
declarations in child-before-parent order. Module tests pass 224/224 and walker
tests pass 46/46. `zig fmt --check` and `git diff --check` pass. The final
`./src/build/test/run_tests.sh` gate passes 14/14 build steps, 37/37 tests, and
all integration cases. Record-root aggregate declarations now share one
postorder walk while list, map, and variant payload declarations remain with
their existing collectors.

### Task 47: Respect Test-Only ARC Classification In The G5c Residual Gate

**Files:**

- Modify: `src/build/test/check_gc_g5c_residual_gate.sh`
- Modify: `src/run/run.zig`
- Test: `src/build/test/check_gc_g5c_residual_gate_test.sh`

**Interfaces:**

- Consumes: `check_gc_arc_inventory.sh --post-cutover`, which classifies
  retained test-oracle ARC sources and validates the GC production import
  closure.
- Produces: a cutover residual gate that rejects production ARC dependencies
  and unclassified residuals while allowing inventory-classified test oracles.

- [x] Add a regression requiring the residual gate to run the post-cutover ARC
      inventory check.
- [x] Verify the focused regression fails when the gate omits that check.
- [x] Replace the source-wide ARC token scan with the post-cutover inventory
      and dependency-closure check.
- [x] Run the focused gate regression, ARC inventory check, full G5c cutover
      gate, formatting checks, and `git diff --check`.

Verification: the regression fails when the post-cutover inventory invocation
is removed, then passes with the current gate. ARC inventory reports 55 rows,
494 matches, zero unclassified references, and zero normal-route matches; the
GC production dependency closure contains 168 modules with no forbidden
dependency. The full G5c cutover gate passes with the current compiler. The
default `bin/do` was stale and still accepted the removed `--gc-core` selector
before `./src/build/test/run_tests.sh` installed the current build. Afterward,
the gate passed with its default binary path. The full repository gate passes
14/14 build steps, 37/37 Zig tests, and all integration cases.
`zig build -Doptimize=Debug`, formatting checks, and `git diff --check` pass.

### Task 48: Root Lists Of Scalar Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Test: `src/build/codegen_component_marshal_ops.zig`
- Test: `src/build/codegen_component_marshal_module.zig`
- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: measured root-list assets, recursive cleanup ledger, path-based
  nested-array type naming, and the recursive root-list emitter boundary.
- Produces: synchronous lower/lift for `list<list<u32>>`, with measured
  pointer/length slots, child-span guards, and child-before-parent cleanup.

- [x] Add an operation-plan regression with an outer list stride of 8 and an
      inner `u32` list stride of 4. Observe `UnsupportedMarshalShape`, then admit
      the measured root-list/list-child transition and build recursive operations.
- [x] Add lower/lift WAT and module regressions for `list<list<u32>>`; assert
      path-derived GC array types, measured offsets, empty nested lists, and
      reverse child/root cleanup.
- [x] Run the focused WAT/module tests and identify the pre-existing root-list
      lift emitter stub as the first failing boundary.
- [x] Emit lower/lift code through an explicit measured child-list path. Guard
      each child span before reads, initialize parent storage before child slots,
      and release child spans before the root span on success and partial failure.
- [x] Generate both modules and pass `wasm-tools parse` and `validate`.
- [x] Run focused operations, WAT, module and walker tests, formatting checks,
      the full repository gate, and `git diff --check`.

This closes the root-list -> list transition only. Arbitrary mixed-tree
lower/lift, indirect placement, async/resource payloads, producer lowering,
and runtime fault-injection evidence remain separate work.

### Task 49: Nested Indirect Scalar Slots In Root-List Records

**Files:**

- Test: `src/build/codegen_component_marshal_wat.zig`

**Interfaces:**

- Consumes: the recursive root-list record emitter and measured indirect
  scalar assets from the existing synchronous operation plan.
- Produces: regression coverage for nested record paths containing an
  indirect `u64` slot, including measured offsets, allocation actions, and
  fail-closed metadata validation.

- [x] Add a nested root-list record layout with a 16-byte element stride, an
      inner record at offset 8, and an indirect `u64` field. Assert the asset path,
      lower/lift instructions, and child-before-parent cleanup.
- [x] Add negative cases for a non-pointer indirect core word and missing
      allocation/free actions.
- [x] Generate lower/lift modules and pass `wasm-tools parse` and
      `wasm-tools validate`.
- [x] Run focused tests, `zig fmt --check`, and `git diff --check`.
- [x] Run `./src/build/test/run_tests.sh` and record the full result.

The recursive field emitter already produces lower and lift for this measured
nested-u64 slot. This task records regression coverage and the existing
fail-closed metadata boundary. General indirect layouts and runtime allocation
failure coverage remain open.

Verification: focused nested-indirect tests pass, including the wrong-core-word
and missing-action negatives. The generated lower/lift modules pass
`wasm-tools parse` and `wasm-tools validate`. WAT tests pass 231/231, operation
tests 78/78, module tests 231/231, and walker tests 46/46. `zig fmt --check`
and `git diff --check` pass. `./src/build/test/run_tests.sh` passes 14/14 build
steps, 58/58 Zig tests, and all integration cases.

### Task 50: Map Elements In Nested Root-List Record Lists

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: the three modules above

**Interfaces:**

- Consumes: measured `MarshalNode` paths, `ValuePlan.linear_assets`, and the
  recursive root-list record traversal.
- Produces: validated and emitted lower/lift for
  `list<record{values: list<map<u32,u32>>}>` using measured offsets, strides,
  map allocation/free actions, and path-derived GC types.

- [x] Add `canonical marshal WAT lowers and lifts map elements inside root-list record lists`. Use a root record with one list-of-map field, map pair stride 8, key/value offsets 0/4, and lower/lift module assertions. Verify map assets are cleaned before their containing list spans.
- [x] Run the focused test and confirm it fails at measured-shape admission with `UnsupportedMarshalShape`.
- [x] Extend admission to validate map elements and their measured pair layout, then route the same measured node/path through module type discovery and lower/lift emission. Use the current parent `ListRecordLinearLocation` and preserve child-before-parent cleanup on success and partial failure.
- [x] Add malformed pair-layout and missing allocation/free-action negatives. Keep both rejected before WAT emission.
- [x] Generate lower/lift modules and pass `wasm-tools parse` and `wasm-tools validate`.
- [x] Run focused ops/module/WAT/walker tests, `zig fmt --check`, and `git diff --check`.
- [x] Run `./src/build/test/run_tests.sh` and record the full result.

Verification: the direct map child regression first failed at its expected field access, then passed after retaining the existing source-field path when no list node appears in the map path. The lower cleanup ordering assertion first failed with `MissingMapCleanup`; cleanup now walks nested map headers in reverse and frees their pair spans before the containing list and root spans. The focused malformed-layout and missing-action negatives pass. WAT tests pass 234/234, operations 78/78, module tests 234/234, and walker tests 46/46. Generated lower/lift modules pass `wasm-tools parse` and `wasm-tools validate`. `zig fmt --check` and `git diff --check` pass. `./src/build/test/run_tests.sh` passes 14/14 build steps, 37/37 Zig tests, and all integration cases.

### Task 51: Complete The Measured Aggregate Transition Matrix

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: the three modules above

**Interfaces:**

- Consumes: `MarshalNode`, `ValuePlan.linear_assets`, and `marshal_walk.walk` / `walk_postorder`.
- Produces: one measured-tree route for synchronous aggregate lower/lift and GC type discovery.

- [x] Add `component marshal plan admits every measured aggregate parent-child transition`. Cover record, tuple, list, and map-value parents with scalar, text, list, map, record, and tuple children. Exercise both lower and lift, scalar and text map keys, a depth-three tree, and two same-shaped sibling paths.
- [x] Run the focused transition matrix and record the first legal edge still rejected with `UnsupportedMarshalShape`.
- [x] Route supported aggregate plans through a recursive memory-plan case and the existing path-aware visitor. Use the measured tree and linear-asset paths for lower/lift emission, type collection, locals, and cleanup registration.
- [x] Add `canonical marshal WAT lowers and lifts every measured aggregate parent-child transition`. Assert measured offsets and strides, unique sibling paths, child-span guards before reads, and child-before-parent cleanup.
- [x] Keep map keys limited to scalar or text. Confirm unsupported variant/resource payload combinations and malformed measurements fail before WAT emission.
- [x] Generate representative lower/lift modules and pass `wasm-tools parse` and `wasm-tools validate`. Run focused ops/module/WAT/walker tests, `zig fmt --check`, and `git diff --check`.
- [x] Run `./src/build/test/run_tests.sh` and record the complete result.

All 60 measured parent/child cases passed with no `UnsupportedMarshalShape` rejection. Scalar and text map-key paths passed in lower and lift, and malformed map-pair measurements, missing allocation/free actions, and unsupported variant/resource boundaries remain rejected before WAT. The transition-map and same-shaped-sibling lower/lift modules pass `wasm-tools parse` and `wasm-tools validate`. Focused results are ops 81/81, module 240/240, WAT 240/240, walker 46/46, with `zig fmt --check` and `git diff --check` passing. The full harness passes 14/14 build steps, 37/37 Zig tests, and all 29 integration cases.

### Task 52: Traverse Measured Indirect Layouts At Every Aggregate Position

**Files:**

- Modify: `src/build/codegen_component_marshal_ops.zig`
- Modify: `src/build/codegen_component_marshal_wat.zig`
- Modify: `src/build/codegen_component_marshal_module.zig`
- Test: the three modules above

**Interfaces:**

- Consumes: Task 51's measured-tree lower/lift route and the existing indirect `MarshalNode` facts.
- Produces: lower/lift for direct and indirect slots at root, record/tuple child, list element, and map-pair positions.

- [x] Add lower/lift regressions for direct-to-indirect and nested-indirect placements at each listed position. Include padded aggregate fields, padded map-pair stride, and two sibling indirect assets.
- [x] Add malformed and incomplete metadata negatives for pointer core words, result-area offsets, alignments, and allocation/free actions. Require rejection before WAT emission.
- [x] Use measured-slot traversal for recursive aggregate indirection and derive pointer access, core words, alignment, and result-area handling from measured node paths.
- [x] Generate representative lower/lift modules and pass `wasm-tools parse` and `wasm-tools validate`. Run focused ops/module/WAT/walker tests, formatting checks, and `git diff --check`.
- [x] Run `./src/build/test/run_tests.sh` and record the complete result.

Task 52 validation passed with ops 89/89, WAT 255/255, module 255/255, and walker 46/46. Eight generated lower/lift modules passed `wasm-tools parse` and `wasm-tools validate`. The result-area map negatives reject malformed pointer core words, missing allocation/free actions, a non-pointer root result-area word, incomplete or out-of-range pointer/length offsets, and scalar alignment drift while `emit_sync_marshal_function` builds its memory plan before creating WAT output. `zig fmt --check` and `git diff --check` passed. The full harness passed 14/14 build steps, 37/37 Zig tests, and all 29 integration cases.

### Task 53: Exercise Runtime Span Failures And Partial Cleanup

**Files:**

- Add runtime fixture and host test under `examples/gc-p3-runtime/`
- Modify: `src/build/test/test_cases.zig`
- Modify: `src/build/test/test_harness.zig`
- Test: the new runtime case through `./src/build/test/run_tests.sh`

**Interfaces:**

- Consumes: Tasks 51-52's lower/lift cleanup ledger and the existing Wasmtime Component host harness.
- Produces: runtime evidence for empty spans, invalid spans, and partial aggregate construction cleanup.

- [x] Add host probes for null pointer with zero length and non-empty out-of-bounds spans. Confirm the empty span takes no load path and invalid spans stop before child access.
- [x] Add a test-only realloc stub that returns an out-of-bounds span on the Nth request. Record each accepted allocation and free, then assert reverse order, exactly once, for all accepted spans after partial construction.
- [x] Preserve production `cabi_realloc` failure-as-trap behavior. The injected host result exercises the generated span-guard cleanup path and does not claim recovery from an allocator trap.
- [x] Run the focused runtime scripts and verify failure reports identify the first incorrect access or cleanup event.
- [x] Run the complete integration harness and `git diff --check`.

Task 53 validation passed. The empty-span Component ran with zero memory pages and returned null pointers for zero-sized requests. The injected third allocation returned the linear-memory end with a non-zero span. The generated guard stopped before the host callback, recorded the cleanup flag, and freed all three returned allocations in reverse order exactly once. The raw production WAT retained its post-cleanup `unreachable`; the test-only WAT captures the trace instead because Wasmtime does not allow re-entering a component instance after a trap. The focused host script passed, and `./src/build/test/run_tests.sh` passed with 14/14 build steps and all 30 integration cases. Targeted `zig fmt --check`, `rustfmt --check`, and `git diff --check` passed.

### Task 54: Adapt Async And Resource Payload Lifecycles

**Files:**

- Modify: component async planning and payload lowering modules
- Modify: resource transfer and terminal cleanup modules
- Modify: `src/build/test/test_cases.zig` and `src/build/test/test_harness.zig` as required
- Test: async/resource plan tests and Wasmtime host lifecycle cases

**Interfaces:**

- Consumes: Task 51's measured aggregate tree and Task 53's partial cleanup semantics.
- Produces: async/resource adapters that reuse the synchronous payload layout and add explicit transfer, completion, cancellation, and terminal cleanup.

- [x] Add plan regressions for nested aggregate payloads crossing ready, pending, and error completion paths.
- [x] Add resource-bearing payload regressions for ownership transfer, cancellation, early drop, and repeated terminal notifications. Assert external resource cleanup occurs exactly once.
- [x] Adapt async/resource lowering to consume measured nodes and linear assets. Keep unsupported ownership combinations fail-closed before WAT or Component construction.
- [x] Add Wasmtime host lifecycle tests for each terminal path and nested aggregate payload shape.
- [x] Run focused planning/emission tests, generated component validation, the full integration harness, `zig fmt --check`, and `git diff --check`.

Task 54 validation passed. The nested measured resource `Result` plan carries four canonical words, one list asset, and two owned resource paths. Run completion covers ready success, pending success, error, empty list, and early drop. Cancel completion covers immediate success, immediate error, and pending cancellation. Host resource tables end empty, and each created response or error resource is dropped once. The repeated-terminal boundary is enforced by `ResourcePlan.claim_terminal`, which rejects a second claim with either the same or a different event. The cancel component was regenerated from the current compiler, parsed and validated as Core Wasm and a Component, then exercised by all three Wasmtime cancel-runner modes. `zig test src/build/codegen_component_resource_async.zig` passed 283/283, the focused repeated-terminal plan test passed, and `./src/build/test/run_tests.sh` passed with 14/14 build steps and 48/48 tests. Targeted `zig fmt --check`, `rustfmt --check` for the modified cancel runner, and `git diff --check` passed. A crate-wide `cargo fmt --check` reports pre-existing formatting differences in unrelated runner files, so only the touched runner was formatted and checked.

### Task 55: Lower Generic Producers Through The Measured Payload Route

**Files:**

- Modify: producer analysis and emission modules under `src/build/`
- Modify: source-shape gates and producer integration tests
- Test: producer analysis tests and Wasmtime host cases

**Interfaces:**

- Consumes: Task 51's recursive aggregate emitter and Task 54's async/resource lifecycle adapters where the producer is asynchronous.
- Produces: producer lowering for measured nested aggregate payloads with source and layout validation before WAT.

- [x] Add failing producer regressions for the hash-pinned nested `Entry` / `Details` / map-value tuple-list payload using a valid registered source-call expression.
- [x] Add invalid expression and malformed measured-layout negatives. Confirm they fail before WAT generation.
- [x] Route this measured producer payload through the recursive emitter and keep unrelated producer source shapes rejected.
- [x] Add Wasmtime end-to-end producer tests for successful values, empty nested collections, capacity failures, and terminal/error cleanup.
- [x] Run producer plan/emission tests, Component validation, the full integration harness, scoped formatting, and `git diff --check`.

Task 55 validation uses private descriptor `do:recursive-producer@0.1.0` with WIT SHA-256 `055f2a97788ddb59f12a4d6986748c2dc800aef054d200e02850f6f9e5d3c533`. Its admitted result is `Entry { data: Details { pairs: map<u32, tuple<u32, list<u32>>> }, ticket: own<Ticket> }`; the source-call result is forwarded unchanged to the registered stream sink. The Rust/Wasmtime gate passes all 14 cases, including empty map/list values, capacity rejection, sink error, cancellation, early drop, and repeat. Four overlapping repeat calls complete with 12 list allocations and 12 releases, and every case leaves the resource table empty. A test-only frame allocator probe checks that reusing a released frame does not overwrite another live frame. Independent review found the previous stack allocator could reuse a live frame; the free-list fix and overlap/probe regressions now cover that finding. This admits only the pinned payload and source-call form; arbitrary producer expressions and other shapes remain rejected.

### Task 56: Revalidate The Full G5c Production Cutover

**Files:**

- Modify: `docs/superpowers/plans/2026-11-28-recursive-aggregate-emitter.md`
- Modify: status documentation only if final gate evidence changes its current statement
- Verify: G5c residual, ARC inventory, default-route, equivalence, and integration gates

**Interfaces:**

- Consumes: completed Tasks 51-55 and the existing 15-row migration inventory.
- Produces: final evidence that recursive lowering changes preserve the GC-only production route and close the requested G5c cutover.

- [x] Run `./src/build/test/check_gc_g5c_residual_gate_test.sh` and `./src/build/test/check_gc_g5c_residual_gate.sh`.
- [x] Run the post-cutover ARC inventory and production dependency-firewall checks. Confirm zero production ARC matches and no forbidden dependency.
- [x] Verify default-route fixtures, equivalence cases, and every integration case with `./src/build/test/run_tests.sh`.
- [x] Review the complete diff against the design and all scope rulings. Record validated behavior, unverified behavior, and any remaining risk in this plan and `docs/roadmap_status.md`.

Task 56 validation: the G5c residual gate passes with 89 default GC fixtures, ARC inventory `55 rows / 494 matches / 0 unclassified / 0 normal-route matches`, production dependency closure `172 modules / 0 forbidden`, and migration inventory `15 complete / 0 pending`. The default route rejects `--gc-core`, and the residual, equivalence, and integration gates pass. This closes the stated G5c production cutover. Task 55 remains bounded to its single pinned recursive producer descriptor; arbitrary producer shapes and expressions are outside this change.
