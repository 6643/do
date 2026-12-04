#!/usr/bin/env python3
"""Wrap the recursive producer's realloc export with test-only failure tracing."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


ALLOCATOR_START = '  (func $cabi-realloc (export "cabi_realloc") (type $cabi-realloc)\n'
ALLOCATOR_ORIGINAL_START = "  (func $cabi-realloc-original (type $cabi-realloc)\n"
MEMORY_PATTERN = re.compile(r'^  \(memory \(export "memory"\) [^)\n]+\)\n', re.MULTILINE)

TEST_GLOBALS = """  (global $__test_realloc_count (mut i32) (i32.const 0))
  (global $__test_release_count (mut i32) (i32.const 0))
  (global $__test_release_order (mut i32) (i32.const 0))
  (global $__test_pointer_1 (mut i32) (i32.const 0))
  (global $__test_pointer_2 (mut i32) (i32.const 0))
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
      global.get $__test_realloc_count
      i32.const 3
      i32.eq
      if
        memory.size
        i32.const 65536
        i32.mul
        i32.const 4
        i32.add
        return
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

PRODUCER_VALIDATION = """    local.get $frame
    i32.const 64
    i32.add
    call $make-entry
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

PRODUCER_VALIDATION_WITH_TEST_PROBE = """    local.get $frame
    i32.const 64
    i32.add
    call $make-entry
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


def replace_once(text: str, old: str, new: str, description: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"expected exactly one {description}, found {count}")
    return text.replace(old, new, 1)


def instrument(wat: str) -> str:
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
    ):
        if name in wat:
            raise SystemExit(f"generated WAT already contains test global {name}")
    if "$test-allocator-span-valid" in wat:
        raise SystemExit("generated WAT already contains the test allocation probe")
    for name in (
        "test-realloc-count",
        "test-release-count",
        "test-release-order",
    ):
        if f'(export "{name}"' in wat:
            raise SystemExit(f"generated WAT already exports {name}")

    memory_matches = list(MEMORY_PATTERN.finditer(wat))
    if len(memory_matches) != 1:
        raise SystemExit(f"expected exactly one exported memory declaration, found {len(memory_matches)}")
    memory = memory_matches[0]
    wat = wat[: memory.end()] + TEST_GLOBALS + wat[memory.end() :]

    wat = replace_once(
        wat,
        PRODUCER_VALIDATION,
        PRODUCER_VALIDATION_WITH_TEST_PROBE,
        "producer payload validation boundary",
    )

    wat = replace_once(wat, ALLOCATOR_START, ALLOCATOR_ORIGINAL_START, "$cabi-realloc definition")
    if not wat.rstrip().endswith(")"):
        raise SystemExit("generated core WAT does not end with a module delimiter")
    wat = wat.rstrip()
    wat = wat[:-1] + TEST_ALLOCATOR + TEST_PROBE + TEST_EXPORTS + ")\n"
    return wat


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    source = args.input.read_text(encoding="utf-8")
    result = instrument(source)
    args.output.write_text(result, encoding="utf-8")


if __name__ == "__main__":
    main()
