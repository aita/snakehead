# SPDX-License-Identifier: MIT
"""Where a firmware's code and constants go, from the linker map build.py writes.

    python runtime/mcu/sizes.py DIR/program.map [-n ROWS]

Each input section of code or constants is counted once, by the part of the runtime or the library
it belongs to. What leaving a part out would save can be more (what only it uses) or nothing (what
something else still uses): only a link without it says.
"""
from __future__ import annotations

import argparse
import re

PARTS: list[tuple[str, str, str]] = [
    # (a part, a pattern of the section's name, one of the file's name)
    ("float text: libstdc++'s tables and ryu", r"ryu|POW10|POW5|DOUBLE_POW|floating_to_chars|floating_from_chars", r"floating_|fast_float"),
    ("float text: newlib's printf and strtod", r"", r"_dtoa|mprec|nano-vfprintf_float|strtod|gdtoa|vfprintf|vfscanf|ldtoa|strtorx|strtold"),
    ("unwinding and C++ exceptions", r"exidx|extab|gcc_except|eh_frame", r"unwind|eh_|libunwind|pr-support|cp-demangle|vterminate|del_op|new_op|tinfo|guard|bad_|cxx11-|functexcept|stdexcept|cow-"),
    ("unicode tables", r"unicode", r"core_unicode"),
    ("big integers", r"bigint", r"bigint\.rt"),
    ("the VM", r"", r"\.vm-|program_image"),
    ("the collector", r"", r"mini\.rt"),
    ("exceptions' reports and tracebacks", r"", r"report\.rt"),
    ("errors and exception objects", r"", r"errors\.rt"),
    ("dynamic values", r"", r"dynamic\.rt"),
    ("reflection", r"", r"reflect\.rt"),
    ("strings and formatting", r"", r"(str|text|bytes|core_bytes|core_text)\.rt"),
    ("the runtime's core and built-ins", r"", r"\.rt-"),
    ("the program", r"", r"\.gen-"),
    ("64-bit and float arithmetic", r"", r"libgcc\.a"),
    ("libm", r"", r"libm(_nano)?\.a"),
    ("libstdc++, the rest", r"", r"libstdc\+\+|libsupc"),
    ("newlib, the rest", r"", r"libc(_nano)?\.a"),
    ("the board", r"", r"\.c-|snakehead_bare"),
]
SECTION = re.compile(r"^ (\.(?:text|rodata|fast|header|ARM\.ex\w+|gcc_except_table|init_array|ctors|time_critical)\S*)(?:\s+0x([0-9a-f]+)\s+0x([0-9a-f]+)\s+(\S.*))?$")
REST = re.compile(r"^\s+0x([0-9a-f]+)\s+0x([0-9a-f]+)\s+(\S.*)$")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("map")
    ap.add_argument("-n", type=int, default=20)
    a = ap.parse_args()
    lines = open(a.map, encoding="utf-8", errors="replace").read().split("Linker script and memory map", 1)[1].splitlines()
    sizes: dict[str, int] = {}
    name = ""
    for line in lines:
        m = SECTION.match(line)
        if m and m[2] is None:
            name = m[1]   # (a long name: its address and size are on the next line)
            continue
        if m:
            found = (m[1], int(m[2], 16), int(m[3], 16), m[4])
        else:
            r = REST.match(line)
            if not (name and r):
                name = ""
                continue
            found = (name, int(r[1], 16), int(r[2], 16), r[3])
        name = ""
        section, address, size, file = found
        if address == 0 or size == 0:
            continue
        for part, by_section, by_file in PARTS:
            if (by_section and re.search(by_section, section)) or (by_file and re.search(by_file, file.replace("/", " "))):
                break
        else:
            part = "other"
        sizes[part] = sizes.get(part, 0) + size
    total = sum(sizes.values())
    for part, size in sorted(sizes.items(), key=lambda s: -s[1])[:a.n]:
        print(f"{size:>8} {100 * size / total:5.1f}%  {part}")
    print(f"{total:>8}         in all")


if __name__ == "__main__":
    main()
