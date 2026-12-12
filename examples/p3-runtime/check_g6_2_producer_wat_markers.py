#!/usr/bin/env python3
"""Check that generated producer WAT retains canonical producer markers."""

from collections import Counter
from pathlib import Path
import re
import sys


MARKER_LINE = re.compile(r"^\s*;;\s*(\[producer-[^\r\n]*)\s*$")


def read_markers(path: Path) -> Counter[str]:
    markers: Counter[str] = Counter()
    for line in path.read_text(encoding="utf-8").splitlines():
        match = MARKER_LINE.match(line)
        if match is not None:
            markers[match.group(1)] += 1
    return markers


def main() -> int:
    if len(sys.argv) != 3:
        print(f"usage: {sys.argv[0]} CANONICAL_WAT GENERATED_WAT", file=sys.stderr)
        return 2

    canonical_path, generated_path = map(Path, sys.argv[1:])
    canonical = read_markers(canonical_path)
    generated = read_markers(generated_path)
    missing = canonical - generated
    if missing:
        for marker, count in sorted(missing.items()):
            print(f"missing {count} occurrence(s) of {marker}", file=sys.stderr)
        return 1

    print(f"producer WAT marker subset passed markers={sum(canonical.values())}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
