# Recursive WASI Lowering Completion Design

## Intent

Complete the existing GC-first WASI lowering work across arbitrary finite
list/map/tuple/record aggregates, measured indirect layouts, async/resource
payloads, producer expressions, and the full G5c production-route cutover.
The work must turn the existing measured `MarshalNode`/`ValuePlan` trees and
cleanup ledger into shared implementation inputs instead of treating each
shape as a separately admitted route.

## Goals

- Lower and lift every finite aggregate tree accepted by the canonical ABI
  layout validator, including mixed and nested list/map/tuple/record nodes.
- Honor measured field offsets, pair offsets, strides, alignment, result-area
  indirection, and allocation/free actions at every node.
- Reuse the same payload layout and cleanup facts for synchronous, async, and
  resource-bearing calls; preserve explicit ownership transfer and cancellation
  behavior for external resources.
- Route eligible production compilation through GC-first lowering and close
  G5c only when residual and end-to-end gates prove the cutover.
- Keep unsupported, malformed, or unmeasured shapes fail-closed before WAT.

## Non-goals

- Changing Do syntax, source-level value semantics, or the selected GC-first
  memory contract.
- Reintroducing ARC or lexical-region release into the production route.
- Accepting cyclic type graphs or layouts that the ABI validator rejects.
- Claiming support based only on inventory rows, generated WAT string matches,
  or private bounded probes.

## Approaches

1. Keep adding shape-specific lower/lift helpers. This gives small local
   changes but repeats lifecycle logic and cannot establish arbitrary finite
   shapes.
2. Use one recursive visitor over measured nodes for GC type emission,
   lower/lift traversal, and cleanup registration, then adapt sync, async,
   resource, and producer routes to that contract. This best matches the
   accepted type-tree/layout architecture and is selected.
3. Interpret runtime type descriptors in generated Wasm. This reduces static
   emitter branches but adds runtime dispatch and descriptor memory while
   weakening the measured-layout boundary.

## Design

The measured node tree is the single source of shape and layout facts. A shared
path identity names GC types, locals, and linear assets. Recursive emission
must validate a containing span before reading child slots, initialize owned
spans before publishing pointers, and execute child cleanup before parent
cleanup. Async and resource adapters consume the same payload plan and add
their transfer, completion, cancellation, and terminal cleanup actions around
the synchronous value traversal.

Each production capability opens only after three evidence layers pass:
layout/admission tests, generated module validation, and runtime host behavior
including partial failure or cancellation where applicable. Full G5c cutover
also requires its residual gate, default-route fixtures, production dependency
firewall, and complete integration suite to agree.

Completion is checked separately for each axis:

- Aggregate traversal: every supported parent/child node transition is
  exercised, recursion is tested at several depths, and no emitter branch
  rejects a tree solely because of its finite nesting shape.
- Indirect layouts: pointer/result-area placement and measured offsets are
  tested at root, aggregate child, list element, and map pair positions,
  including padded strides and multiple sibling assets.
- Async/resource payloads: lower/lift payloads use the same measured tree;
  ready, pending, error, cancellation, early drop, and repeat preserve exactly
  once cleanup and host-visible transfer semantics.
- Producers: admitted source expressions and payload shapes use the shared
  producer/payload contract; invalid expressions and layouts fail before WAT.
- G5c: residual, default-route, dependency-firewall, equivalence, and complete
  integration gates all pass; the 15-row inventory alone is insufficient.

The current implementation has measured sync coverage for root-list maps with
scalar, scalar-list, and record values, plus numerous nested record/list/map/
tuple paths. The emitters still contain route-specific visitors and helper
families, so these probes do not prove every finite type tree or arbitrary
indirect placement. The next work must replace those bounded shape dispatches
with the shared measured-node visitor before adapting async/resource and
producer routes.

## Task 55 producer admission boundary

The first generic producer route is private and one-shot. Its registered Do
expression invokes exactly one hash-pinned synchronous source binding, and the
returned value flows unchanged into the registered stream sink. The producer
contract carries the complete recursive `AbiType` and measured layout. The
generic route admits finite scalar, record, tuple, list, and map trees,
including map values and empty nested collections. Resource leaves require
explicit measured paths and ownership-transfer facts. The route rejects
branches, loops, value transformations, unknown calls, missing measurement
facts, and unclassified resource ownership before WAT. This boundary adds no
public syntax and does not promote a default compiler route.

## Constraints

- Keep the existing GC-first contract and configured `cabi_realloc` symbol.
- Do not release ordinary GC values at lexical scope exit.
- External resources are released by their host/resource API; transfer and
  cleanup remain explicit in the resource contract.
- Runtime cleanup is reverse acquisition order and exactly once per accepted
  linear asset or owned resource.
- Preserve fail-closed diagnostics for malformed layout facts and unsupported
  async/resource ownership paths.

## Remaining implementation decisions

The builder may choose module boundaries and internal visitor signatures while
keeping the shared measured-tree contract. Public ownership syntax and broad
language-level borrowing are outside this completion scope.
