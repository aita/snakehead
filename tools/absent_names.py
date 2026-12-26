# SPDX-License-Identifier: MIT
"""The names that CPython's objects have and that dynamic code may look for in vain, for `snakehead test`: runtime/src/absent_names.inc.

    python tools/absent_names.py [--check]

A missing name with two underscores at each end is a noted refusal by rule (dynamic.cpp, note_absent). What is here is the rest: the
names of dir() without them, of an object, a class, a function, a method, a module, an exception, a dataclass and an Enum, each with
its class. --check compares the file with what the CPython at hand has.
"""
from __future__ import annotations

import dataclasses
import enum
import sys
import types
from pathlib import Path

FILE = Path(__file__).resolve().parent.parent / "runtime" / "src" / "absent_names.inc"


class Plain:
    def method(self) -> None: ...


@dataclasses.dataclass
class Data:
    field: int = 1


class Member(enum.Enum):
    A = 1


def function() -> None: ...


OWN = {"method", "field", "A"}
KINDS: dict[str, list[object]] = {
    "object": [Plain(), Data()],
    "type": [Plain, Data],
    "function": [function, Plain().method],
    "module": [types.ModuleType("m")],
    "exception": [Exception("a")],
    "exception_type": [Exception],
    "enum": [Member.A],
    "enum_type": [Member],
}


def dunder(name: str) -> bool:
    return name.startswith("__") and name.endswith("__")


def text() -> str:
    lines = ["// SPDX-License-Identifier: MIT", "// Made by tools/absent_names.py: the names of CPython's dir() without two underscores at each end, by what has them"]
    for kind, values in KINDS.items():
        names: set[str] = set()
        for v in values:
            names |= set(dir(v)) | (set(dir(type(v))) if isinstance(v, type) else set())
        shown = " ".join(sorted(n for n in names if not dunder(n) and n not in OWN))
        lines.append(f'constexpr std::string_view absent_{kind} = " {shown} ";')
    return "\n".join(lines) + "\n"


def main() -> int:
    if "--check" in sys.argv[1:]:
        if FILE.read_text(encoding="utf-8") != text():
            print(f"{FILE.name} is not what this CPython has: python tools/absent_names.py")
            return 1
        print("absent_names.inc: as CPython's")
        return 0
    FILE.write_text(text(), encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
