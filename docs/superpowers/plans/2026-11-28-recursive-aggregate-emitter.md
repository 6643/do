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

### Remaining Synchronous Shape Work

- [ ] Generalize recursive traversal so list/map/record/tuple children can appear at every finite path, including map keys/values and nested list elements; add matrix cases for each node transition and malformed measured layouts.
- [ ] Generalize indirect slots/layouts from measured facts rather than route-specific root/field shape predicates; preserve fail-closed validation for malformed offsets, strides, and allocation contracts.
- [ ] Run runtime lower/lift probes for null pointer plus zero length and partial child-allocation failure, asserting exactly-once reverse cleanup.

### Remaining Payload And Producer Work

- [ ] Make async/resource payload lowering consume the same measured recursive tree and lifecycle contracts; add Wasmtime host lifecycle coverage for nested aggregate payloads.
- [ ] Make generic producer lowering consume the recursive emitter for nested aggregates; remove only the corresponding source-shape gates after end-to-end producer tests pass.
- [ ] Complete G5c cutover gates and update status only from end-to-end evidence; run full Zig and integration gates and review the complete diff.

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
