#!/usr/bin/env python3
"""Wrap the recursive producer's realloc export with test-only failure tracing."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


ALLOCATOR_START = '  (func $cabi-realloc (export "cabi_realloc") (type $cabi-realloc)\n'
ALLOCATOR_ORIGINAL_START = "  (func $cabi-realloc-original (type $cabi-realloc)\n"
MEMORY_PATTERN = re.compile(r'^  \(memory \(export "memory"\) [^)\n]+\)\n', re.MULTILINE)
TEST_TRACE_IMPORT = '  (import "do:recursive-producer/test-trace@0.1.0" "trace-event" (func $test-trace (param i32 i32)))\n'

TEST_GLOBALS = """  (global $__test_realloc_count (mut i32) (i32.const 0))
  (global $__test_release_count (mut i32) (i32.const 0))
  (global $__test_release_order (mut i32) (i32.const 0))
  (global $__test_pointer_1 (mut i32) (i32.const 0))
  (global $__test_pointer_2 (mut i32) (i32.const 0))
  (global $__test_pointer_3 (mut i32) (i32.const 0))
  (global $__test_seed_pointer (mut i32) (i32.const 0))
  (global $__test_source_return_count (mut i32) (i32.const 0))
"""

TEST_TRACE_MEMORY_WRITER = """  (func $test-record-allocator-state
    (local $base i32)
    memory.size
    i32.const 65536
    i32.mul
    i32.const 36
    i32.sub
    local.set $base
    local.get $base
    global.get $__test_realloc_count
    i32.store
    local.get $base
    global.get $__test_release_count
    i32.store offset=4
    local.get $base
    global.get $__test_release_order
    i32.store offset=8
    local.get $base
    global.get $__test_pointer_1
    i32.store offset=12
    local.get $base
    global.get $__test_pointer_2
    i32.store offset=16
    local.get $base
    global.get $__test_pointer_3
    i32.store offset=20
    local.get $base
    global.get $__test_source_return_count
    i32.store offset=24
    local.get $base
    global.get $__test_seed_pointer
    i32.store offset=28
    local.get $base
    i32.const 0x52505244
    i32.store offset=32
  )
"""

TEST_OOB_THIRD_ALLOCATION = """        memory.size
        i32.const 65536
        i32.mul
        i32.const 4
        i32.add
        local.tee $ptr
        global.set $__test_pointer_3
        __TEST_RECORD_OOB__
        local.get $ptr
        return
"""

TEST_OOB_FIRST_ALLOCATION = """        memory.size
        i32.const 65536
        i32.mul
        i32.const 4
        i32.add
        local.tee $ptr
        global.set $__test_pointer_3
        call $test-record-allocator-state
        local.get $ptr
        return
"""

TEST_GROWTH_FAILURE_THIRD_ALLOCATION = """        call $test-record-allocator-state
        local.get $old
        local.get $old-size
        local.get $align
        i32.const 131072
        call $cabi-realloc-original
        return
"""

TEST_SEED_FREE_BLOCK = """  (func (export "test-seed-free-block")
    (local $ptr i32)
    i32.const 0
    i32.const 0
    i32.const 4
    i32.const 64
    call $cabi-realloc-original
    local.tee $ptr
    global.set $__test_seed_pointer
    local.get $ptr
    i32.const 64
    i32.const 4
    i32.const 0
    call $cabi-realloc-original
    drop
  )
"""

TEST_ALLOCATOR = """  (func $cabi-realloc (export "cabi_realloc") (type $cabi-realloc)
    (param $old i32)
    (param $old-size i32)
    (param $align i32)
    (param $size i32)
    (result i32)
    (local $ptr i32)
    (local $free-id i32)
    local.get $size
    i32.eqz
    if
      local.get $old
      i32.eqz
      if
        local.get $old
        local.get $old-size
        local.get $align
        local.get $size
        call $cabi-realloc-original
        return
      end
      global.get $__test_release_count
      i32.const 1
      i32.add
      global.set $__test_release_count
      __TEST_TRACE_RELEASE__
      local.get $old
      global.get $__test_pointer_1
      i32.eq
      if (result i32)
        i32.const 1
      else
        local.get $old
        global.get $__test_pointer_2
        i32.eq
        if (result i32)
          i32.const 2
        else
          i32.const 0
        end
      end
      local.set $free-id
      global.get $__test_release_order
      i32.const 4
      i32.shl
      local.get $free-id
      i32.or
      global.set $__test_release_order
      __TEST_RECORD_RELEASE__
      local.get $old
      local.get $old-size
      local.get $align
      local.get $size
      call $cabi-realloc-original
      return
    end
    local.get $old
    i32.eqz
    if
      global.get $__test_realloc_count
      i32.const 1
      i32.add
      global.set $__test_realloc_count
      __TEST_TRACE_REQUEST__
      global.get $__test_realloc_count
      i32.const 1
      i32.eq
      if
__TEST_FIRST_ALLOCATION__
      end
      global.get $__test_realloc_count
      i32.const 3
      i32.eq
      if
__TEST_THIRD_ALLOCATION__
      end
      local.get $old
      local.get $old-size
      local.get $align
      local.get $size
      call $cabi-realloc-original
      local.set $ptr
      global.get $__test_realloc_count
      i32.const 1
      i32.eq
      if
        local.get $ptr
        global.set $__test_pointer_1
      end
      global.get $__test_realloc_count
      i32.const 2
      i32.eq
      if
        local.get $ptr
        global.set $__test_pointer_2
      end
      __TEST_RECORD_VALID_ALLOCATION__
      local.get $ptr
      return
    end
    local.get $old
    local.get $old-size
    local.get $align
    local.get $size
    call $cabi-realloc-original
  )
"""

TEST_EXPORTS = """  (func (export "test-realloc-count") (result i32)
    global.get $__test_realloc_count
  )
  (func (export "test-release-count") (result i32)
    global.get $__test_release_count
  )
  (func (export "test-release-order") (result i32)
    global.get $__test_release_order
  )
  (func (export "test-source-return-count") (result i32)
    global.get $__test_source_return_count
  )
"""

TEST_OOB_EXPORTS = """  (func (export "test-oob-pointer") (result i32)
    global.get $__test_pointer_3
  )
  (func (export "test-memory-pages") (result i32)
    memory.size
  )
"""

TEST_PROBE = """  (func $test-allocator-span-valid (result i32)
    i32.const 0
    i32.const 0
    i32.const 4
    i32.const 4
    call $cabi-realloc
    i32.const 1
    i32.const 4
    i32.const 4
    call $payload-span-valid
  )
"""

PRODUCER_VALIDATION = """    call $host-result-allocation-begin
    local.get $mode
    local.get $frame
    i32.const 64
    i32.add
    call $make-entry
    call $host-result-allocation-commit
    local.get $frame
    i32.const 20
    i32.add
    i32.const 1
    i32.store
    local.get $frame
    i32.const 64
    i32.add
    call $validate-payload
"""

PRODUCER_VALIDATION_WITH_TEST_PROBE = """    call $host-result-allocation-begin
    local.get $mode
    local.get $frame
    i32.const 64
    i32.add
    call $make-entry
    call $host-result-allocation-commit
    global.get $__test_source_return_count
    i32.const 1
    i32.add
    global.set $__test_source_return_count
    local.get $frame
    i32.const 20
    i32.add
    i32.const 1
    i32.store
    call $test-allocator-span-valid
    i32.eqz
    if
      i32.const -1
      return
    end
    local.get $frame
    i32.const 64
    i32.add
    call $validate-payload
"""

PRODUCER_VALIDATION_WITHOUT_TEST_PROBE = """    call $host-result-allocation-begin
    local.get $mode
    local.get $frame
    i32.const 64
    i32.add
    call $make-entry
    call $host-result-allocation-commit
    global.get $__test_source_return_count
    i32.const 1
    i32.add
    global.set $__test_source_return_count
    __TEST_RECORD_SOURCE_RETURN__
    __TEST_SOURCE_RETURN_TRACE__
    local.get $frame
    i32.const 20
    i32.add
    i32.const 1
    i32.store
    local.get $frame
    i32.const 64
    i32.add
    call $validate-payload
"""


def replace_once(text: str, old: str, new: str, description: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"expected exactly one {description}, found {count}")
    return text.replace(old, new, 1)


def instrument(wat: str, boundary: str) -> str:
    if wat.count('(export "cabi_realloc"') != 1:
        raise SystemExit('expected exactly one "cabi_realloc" export')
    if "$cabi-realloc-original" in wat:
        raise SystemExit("generated WAT already contains $cabi-realloc-original")
    for name in (
        "$__test_realloc_count",
        "$__test_release_count",
        "$__test_release_order",
        "$__test_pointer_1",
        "$__test_pointer_2",
        "$__test_pointer_3",
        "$__test_source_return_count",
    ):
        if name in wat:
            raise SystemExit(f"generated WAT already contains test global {name}")
    if "$test-allocator-span-valid" in wat:
        raise SystemExit("generated WAT already contains the test allocation probe")
    for name in (
        "test-realloc-count",
        "test-release-count",
        "test-release-order",
        "test-oob-pointer",
        "test-memory-pages",
    ):
        if f'(export "{name}"' in wat:
            raise SystemExit(f"generated WAT already exports {name}")

    memory_matches = list(MEMORY_PATTERN.finditer(wat))
    if len(memory_matches) != 1:
        raise SystemExit(f"expected exactly one exported memory declaration, found {len(memory_matches)}")
    if boundary in (
        "host-result-canonical-lowering",
        "host-result-allocation-failure",
        "list-entry-first-allocation-oob",
    ):
        memory = memory_matches[0]
        memory_declaration = replace_once(
            memory.group(),
            " 2)",
            " 3 3)",
            "test allocator memory size",
        )
        wat = wat[: memory.start()] + memory_declaration + wat[memory.end() :]
        memory_matches = list(MEMORY_PATTERN.finditer(wat))
        if boundary != "list-entry-first-allocation-oob":
            memory_position = memory_matches[0].start()
            wat = (
                wat[:memory_position]
                + TEST_TRACE_IMPORT
                + wat[memory_position:]
            )
            memory_matches = list(MEMORY_PATTERN.finditer(wat))
    memory = memory_matches[0]
    wat = wat[: memory.end()] + TEST_GLOBALS + wat[memory.end() :]

    if boundary == "payload-validation":
        replacement = PRODUCER_VALIDATION_WITH_TEST_PROBE
    else:
        replacement = PRODUCER_VALIDATION_WITHOUT_TEST_PROBE
        replacement = replace_once(
            replacement,
            "__TEST_RECORD_SOURCE_RETURN__",
            "call $test-record-allocator-state"
            if boundary
            in (
                "host-result-canonical-lowering",
                "host-result-allocation-failure",
                "list-entry-first-allocation-oob",
            )
            else "",
            "source-return memory trace",
        )
        replacement = replace_once(
            replacement,
            "__TEST_SOURCE_RETURN_TRACE__",
            """    i32.const 3
    i32.const 0
    call $test-trace
""" if boundary
            in (
                "host-result-canonical-lowering",
                "host-result-allocation-failure",
            )
            else "",
            "source-return trace marker",
        )
    wat = replace_once(wat, PRODUCER_VALIDATION, replacement, "producer payload validation boundary")

    wat = replace_once(wat, ALLOCATOR_START, ALLOCATOR_ORIGINAL_START, "$cabi-realloc definition")
    if not wat.rstrip().endswith(")"):
        raise SystemExit("generated core WAT does not end with a module delimiter")
    wat = wat.rstrip()
    test_allocator = TEST_ALLOCATOR
    third_allocation = (
        TEST_GROWTH_FAILURE_THIRD_ALLOCATION
        if boundary == "host-result-allocation-failure"
        else TEST_OOB_THIRD_ALLOCATION
    )
    test_allocator = replace_once(
        test_allocator,
        "__TEST_THIRD_ALLOCATION__",
        third_allocation,
        "third allocation behavior",
    )
    first_allocation = (
        TEST_OOB_FIRST_ALLOCATION
        if boundary == "list-entry-first-allocation-oob"
        else ""
    )
    test_allocator = replace_once(
        test_allocator,
        "__TEST_FIRST_ALLOCATION__",
        first_allocation,
        "first allocation behavior",
    )
    trace_request = ""
    test_allocator = replace_once(
        test_allocator,
        "__TEST_TRACE_REQUEST__",
        trace_request,
        "allocator request trace",
    )
    trace_release = ""
    test_allocator = replace_once(
        test_allocator,
        "__TEST_TRACE_RELEASE__",
        trace_release,
        "allocator release trace",
    )
    record_call = (
        "call $test-record-allocator-state"
        if boundary
        in (
            "host-result-canonical-lowering",
            "host-result-allocation-failure",
            "list-entry-first-allocation-oob",
        )
        else ""
    )
    for marker, description in (
        ("__TEST_RECORD_RELEASE__", "allocator release memory trace"),
        ("__TEST_RECORD_VALID_ALLOCATION__", "valid allocation memory trace"),
    ):
        test_allocator = replace_once(test_allocator, marker, record_call, description)
    if boundary != "host-result-allocation-failure":
        test_allocator = replace_once(
            test_allocator,
            "__TEST_RECORD_OOB__",
            record_call,
            "third allocation memory trace",
        )

    probe = TEST_PROBE if boundary == "payload-validation" else ""
    extra_exports = (
        TEST_OOB_EXPORTS
        if boundary == "list-entry-first-allocation-oob"
        else ""
    )
    seed_free_block = (
        ""
        if boundary == "list-entry-first-allocation-oob"
        else TEST_SEED_FREE_BLOCK
    )
    if boundary in (
        "host-result-canonical-lowering",
        "host-result-allocation-failure",
        "list-entry-first-allocation-oob",
    ):
        wat = (
            wat[:-1]
            + TEST_TRACE_MEMORY_WRITER
            + test_allocator
            + probe
            + seed_free_block
            + TEST_EXPORTS
            + extra_exports
            + ")\n"
        )
    else:
        wat = (
            wat[:-1]
            + test_allocator
            + probe
            + seed_free_block
            + TEST_EXPORTS
            + extra_exports
            + ")\n"
        )
    return wat


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--boundary",
        choices=(
            "payload-validation",
            "host-result-canonical-lowering",
            "host-result-allocation-failure",
            "list-entry-first-allocation-oob",
        ),
        default="payload-validation",
    )
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    source = args.input.read_text(encoding="utf-8")
    result = instrument(source, args.boundary)
    args.output.write_text(result, encoding="utf-8")


if __name__ == "__main__":
    main()
