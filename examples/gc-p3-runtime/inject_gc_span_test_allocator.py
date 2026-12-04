#!/usr/bin/env python3
"""Inject a test-only realloc stub into generated GC marshal WAT."""

from __future__ import annotations

import argparse
import re
from pathlib import Path


ALLOCATOR_START = "  (func $cabi_realloc (type $cabi_realloc_type)\n"
ALLOCATOR_EXPORT = '  (export "cabi_realloc" (func $cabi_realloc))\n'
START_EXPORT = '  (export "_start" (func $_start))\n'

TEST_GLOBALS = """  (global $__test_allocation_count (mut i32) (i32.const 0))
  (global $__test_free_count (mut i32) (i32.const 0))
  (global $__test_free_mask (mut i32) (i32.const 0))
  (global $__test_free_order (mut i32) (i32.const 0))
  (global $__test_cleanup_trap (mut i32) (i32.const 0))
  (global $__test_pointer_1 (mut i32) (i32.const 0))
  (global $__test_pointer_2 (mut i32) (i32.const 0))
  (global $__test_pointer_3 (mut i32) (i32.const 0))
"""

REALLOC_STUB = """  (func $cabi_realloc (type $cabi_realloc_type)
    (param $old i32)
    (param $old_size i32)
    (param $align i32)
    (param $size i32)
    (result i32)
    (local $ptr i32)
    (local $free_id i32)
    local.get $size
    i32.eqz
    if (result i32)
      local.get $old
      i32.eqz
      if (result i32)
        i32.const 0
      else
        global.get $__test_free_count
        i32.const 1
        i32.add
        global.set $__test_free_count
        local.get $old
        global.get $__test_pointer_3
        i32.eq
        if (result i32)
          i32.const 3
        else
          local.get $old
          global.get $__test_pointer_2
          i32.eq
          if (result i32)
            i32.const 2
          else
            local.get $old
            global.get $__test_pointer_1
            i32.eq
            if (result i32)
              i32.const 1
            else
              i32.const 0
            end
          end
        end
        local.set $free_id
        global.get $__test_free_order
        i32.const 4
        i32.mul
        local.get $free_id
        i32.add
        global.set $__test_free_order
        local.get $free_id
        i32.eqz
        if
        else
          global.get $__test_free_mask
          i32.const 1
          local.get $free_id
          i32.const 1
          i32.sub
          i32.shl
          i32.or
          global.set $__test_free_mask
        end
        i32.const 0
      end
    else
      global.get $__test_allocation_count
      i32.const 1
      i32.add
      global.set $__test_allocation_count
      global.get $__test_allocation_count
      i32.const __FAIL_ALLOC_INDEX__
      i32.eq
      if (result i32)
        memory.size
        i32.const 65536
        i32.mul
      else
        global.get $__marshal_heap
        local.get $align
        i32.const 1
        i32.sub
        i32.add
        local.get $align
        i32.const 1
        i32.sub
        i32.const -1
        i32.xor
        i32.and
        local.tee $ptr
        local.get $size
        i32.add
        global.set $__marshal_heap
        local.get $ptr
      end
      local.set $ptr
      global.get $__test_allocation_count
      i32.const 1
      i32.eq
      if
        local.get $ptr
        global.set $__test_pointer_1
      end
      global.get $__test_allocation_count
      i32.const 2
      i32.eq
      if
        local.get $ptr
        global.set $__test_pointer_2
      end
      global.get $__test_allocation_count
      i32.const 3
      i32.eq
      if
        local.get $ptr
        global.set $__test_pointer_3
      end
      local.get $ptr
    end)
"""

TEST_EXPORTS = """  (func $__test_stats (result i32)
    global.get $__test_cleanup_trap
    i32.const 31
    i32.shl
    global.get $__test_allocation_count
    i32.const 24
    i32.shl
    i32.or
    global.get $__test_free_count
    i32.const 16
    i32.shl
    i32.or
    global.get $__test_free_mask
    i32.const 12
    i32.shl
    i32.or
    global.get $__test_free_order
    i32.const 255
    i32.and
    i32.or
  )
  (export "stats" (func $__test_stats))
  (func (export "run") (result i32)
    call $_start
    call $__test_stats
  )
"""


def replace_once(text: str, old: str, new: str, description: str) -> str:
    count = text.count(old)
    if count != 1:
        raise SystemExit(f"expected one {description}, found {count}")
    return text.replace(old, new, 1)


def instrument(wat: str, mode: str) -> str:
    if mode == "empty-span":
        memory_match = re.search(r"^  \(memory \(export \"memory\"\) \d+\)$", wat, re.MULTILINE)
        if memory_match is None:
            raise SystemExit("generated WAT has no exported memory declaration")
        memory_line = memory_match.group(0)
        wat = replace_once(wat, memory_line, '  (memory (export "memory") 0)', "memory declaration")
        failure_index = 0
    elif mode == "third-allocation-out-of-bounds":
        failure_index = 3
    else:
        raise SystemExit(f"unsupported test allocator mode: {mode}")

    heap_pattern = re.compile(r"^  \(global \$__marshal_heap \(mut i32\) \(i32.const \d+\)\)\n", re.MULTILINE)
    wat, heap_count = heap_pattern.subn(lambda match: match.group(0) + TEST_GLOBALS, wat, count=1)
    if heap_count != 1:
        raise SystemExit(f"expected one marshal heap global, found {heap_count}")

    allocator_start = wat.find(ALLOCATOR_START)
    if allocator_start < 0:
        raise SystemExit("generated WAT has no cabi_realloc function")
    export_start = wat.find(ALLOCATOR_EXPORT, allocator_start)
    if export_start < 0:
        raise SystemExit("generated WAT has no cabi_realloc export")
    allocator = REALLOC_STUB.replace("__FAIL_ALLOC_INDEX__", str(failure_index))
    wat = wat[:allocator_start] + allocator + wat[export_start:]

    if mode == "third-allocation-out-of-bounds":
        production_trap = "    local.get $__gc_cleanup_trap\n    if unreachable end\n"
        test_trace = "    local.get $__gc_cleanup_trap\n    global.set $__test_cleanup_trap\n"
        wat = replace_once(wat, production_trap, test_trace, "final cleanup trap")

    if '(export "stats"' in wat or '(export "run"' in wat:
        raise SystemExit("generated WAT already contains a test export")
    wat = replace_once(wat, START_EXPORT, START_EXPORT + TEST_EXPORTS, "_start export")
    return wat


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("mode", choices=("empty-span", "third-allocation-out-of-bounds"))
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()

    source = args.input.read_text(encoding="utf-8")
    result = instrument(source, args.mode)
    args.output.write_text(result, encoding="utf-8")


if __name__ == "__main__":
    main()
