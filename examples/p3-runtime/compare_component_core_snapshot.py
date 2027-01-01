#!/usr/bin/env python3
"""Compare Core WAT snapshots while ignoring wit-component's version stamp."""

import difflib
import re
import sys
from pathlib import Path

COMPONENT_TYPE = re.compile(r'(?m)^(\s*\(@custom "component-type" \(after code\) )"((?:[^"\\]|\\[0-9a-f]{2})*)"\)$')
WIT_COMPONENT_PRODUCERS = b"\x09producers\x01\x0cprocessed-by\x01\x0dwit-component"


def uleb(value):
    encoded = bytearray()
    while value >= 128:
        encoded.append((value & 127) | 128)
        value >>= 7
    encoded.append(value)
    return bytes(encoded)


def normalize_component_type(match):
    payload = bytearray()
    for item in re.findall(r'\\[0-9a-f]{2}|[^\\]', match[2]):
        payload.extend(bytes.fromhex(item[1:]) if item.startswith("\\") else item.encode())

    marker = payload.rfind(WIT_COMPONENT_PRODUCERS)
    if marker < 0:
        return match[0]
    version_offset = marker + len(WIT_COMPONENT_PRODUCERS)
    version = re.search(rb"[0-9]+\.[0-9]+\.[0-9]+(?:[-+][0-9A-Za-z.+-]+)?$", payload[version_offset:])
    if version is None or payload[version_offset:version_offset + version.start()] != uleb(len(version[0])):
        return match[0]
    section_header = b"\x00" + uleb(len(payload) - marker)
    section_start = marker - len(section_header)
    if section_start < 0 or payload[section_start:marker] != section_header:
        return match[0]

    # The producers custom section is the last section of the embedded WIT.
    # Compare every other byte, including the embedded type and world.
    normalized = "".join(f"\\{byte:02x}" for byte in payload[:section_start])
    return f'{match[1]}"{normalized}")'


def main():
    expected, actual = map(Path, sys.argv[1:])
    expected_text = COMPONENT_TYPE.sub(normalize_component_type, expected.read_text())
    actual_text = COMPONENT_TYPE.sub(normalize_component_type, actual.read_text())
    if actual_text == expected_text:
        return 0
    sys.stderr.writelines(difflib.unified_diff(
        expected_text.splitlines(keepends=True),
        actual_text.splitlines(keepends=True),
        fromfile=str(expected),
        tofile=str(actual),
    ))
    return 1


if __name__ == "__main__":
    sys.exit(main())
