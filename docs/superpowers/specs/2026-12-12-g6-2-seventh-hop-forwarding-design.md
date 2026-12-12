# G6.2 Seventh-Hop Static Forwarding Design

## Goal

Extend the existing parameterized `StreamWriter<u8>` producer admission from six to seven statically resolved forwarding hops. Preserve the pinned descriptor, WIT, Core imports, producer parameters, write/close behavior, cancellation behavior, and host lifecycle.

## Approaches

1. Raise the bounded forwarding limit to seven and add a seven-hop producer fixture. Keep an eight-hop rejection case and run the existing Component and Rust/Wasmtime lifecycle matrix. This reuses the current descriptor and proves one additional statically known helper edge. Recommended.
2. Add a separate descriptor and WIT package for the same producer chain. This duplicates ABI and runtime evidence without changing the source or host contract.
3. Remove the forwarding bound or admit arbitrary helper graphs. This expands call-graph analysis beyond the requested bounded case and loses the existing explicit rejection boundary.

## Constraints and decisions

- Count only statically resolved forwarding calls that preserve the same `StreamWriter<u8>`, `count`, and `value` parameters and result type.
- Preserve the current sink descriptor identity, WIT snapshot, Core ABI, output bytes, and producer runtime behavior.
- Keep unknown calls, reordered or transformed parameters, changed signatures, branches, and an eighth forwarding hop rejected before WAT emission.
- Do not add a descriptor, public ownership syntax, arbitrary producer support, or general async/resource lowering.

## Verification

- Add a RED/GREEN analyzer case accepting seven hops and rejecting eight.
- Add a seven-hop Do fixture and pin its generated WIT to the existing stream-probe WIT.
- Validate generated Core and Component, verify helper functions are not exported, and run the existing pending/ready/error/cancel-after-transfer Rust/Wasmtime cases against the seven-hop producer.
- Update the existing seventh-hop negative gate to assert that the new eighth-hop case remains rejected, then run the full compiler harness.
