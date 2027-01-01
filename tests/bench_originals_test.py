# SPDX-License-Identifier: MIT
"""That the benchmarks run the original programs: beside them, type hints at most (bench/originals.py).

    python tests/bench_originals_test.py            # the programs of this repository, and the comparison itself
    python tests/bench_originals_test.py --fetch    # also those of others, as the scripts build them (from the network at the first run)

The programs of this repository are held to the text they were reviewed with (bench/own.json).
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path[:0] = [str(ROOT / "bench"), str(ROOT / "bench" / "awfy")]
import originals  # noqa: E402
import typed  # noqa: E402

ORIGINAL = '''"""A program."""
import os


class Box:
    def __init__(self, size=0):
        self.items = None if size == 0 else [None] * size

    def at(self, i):
        x = self.items[i]
        return x


def first(b):
    return b.at(0)
'''
HINTS = {"imports": "Any", "Box": "T", "Box.__init__(size)": "int", "Box.__init__": "None", "Box.__init__ self.items": "list[T | None] | None",
         "Box.at(i)": "int", "Box.at": "T | None", "Box.at x": "T | None", "first[]": "T", "first(b)": "Box[T]", "first": "Any"}
HINTED = '''"""A program."""
from __future__ import annotations

from typing import Any

import os


class Box[T]:
    def __init__(self, size: int=0) -> None:
        self.items: list[T | None] | None = None if size == 0 else [None] * size

    def at(self, i: int) -> T | None:
        x: T | None = self.items[i]
        return x


def first[T](b: Box[T]) -> Any:
    return b.at(0)
'''
# Edits that are more than hints: each was in the typed programs of are-we-fast-yet once, or is like one that was
MORE = [
    ("        x = self.items[i]\n", "        assert self.items is not None\n        x = self.items[i]\n"),
    ("None if size == 0 else [None] * size", "[None] * size"),
    ("[None] * size", "[None for _ in range(size)]"),
    ("size=0", "size=1"),
    ("size == 0", "size is 0"),
    ("        return x\n", "        return x or None\n"),
    ("class Box:", "class Box(list):"),
    ("import os\n", "import os\nfrom json import loads\n"),
    ("    def at(self, i):", "    @staticmethod\n    def at(self, i):"),
    ("def first(b):\n    return b.at(0)\n", ""),
]


def differs(a: str, b: str) -> bool:
    try:
        originals.same(a, b, "it")
    except SystemExit:
        return True
    return False


def main() -> int:
    bad = []
    if typed.hinted(ORIGINAL, HINTS) != HINTED:
        bad.append(f"hinted() wrote:\n{typed.hinted(ORIGINAL, HINTS)}")
    if differs(ORIGINAL, HINTED):
        bad.append("a program with hints alone is said to differ")
    for old, new in MORE:
        if ORIGINAL.count(old) != 1:
            bad.append(f"the test's own text does not hold once: {old!r}")
        if not differs(ORIGINAL, ORIGINAL.replace(old, new)):
            bad.append(f"not seen: {old!r} became {new!r}")
    # (a field of a dataclass is code: taking one away is no change of hints)
    record = "@dataclass\nclass P:\n    x: int\n    y: int\n"
    if not differs(record, record.replace("    y: int\n", "")):
        bad.append("not seen: a dataclass without a field")
    bad += originals.problems()
    if "--fetch" in sys.argv[1:]:
        bad += originals.fetched()
    for b in bad:
        print(f"FAIL {b}")
    print(f"{len(originals.programs())} programs of this repository, {len(MORE) + 3} comparisons: {'FAIL' if bad else 'ok'}")
    return int(bool(bad))


if __name__ == "__main__":
    sys.exit(main())
