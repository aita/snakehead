# SPDX-License-Identifier: MIT
"""What the VM asked MIR's compiler for, done again by CPython, without the VM: to look at a unit, or at where compiling takes its time.

    SNAKEHEAD_VM_MIR=1000 SNAKEHEAD_VM_MIR_KEEP=FILE shvm IMAGE ...      # keeps it (shim.cpp)
    python backend/vm/replay.py FILE                                     # each request, and what it gave
    python backend/vm/replay.py FILE --at N [--places] [--rows]  # the N-th: as MIR with where each value is; as instructions
    python backend/vm/replay.py FILE --profile                           # by Python's profiler

The compiler gives the same as in the VM, as it holds nothing but what it was asked before."""

from __future__ import annotations

import argparse
import cProfile
import pstats
import struct
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
import snkpy.unit  # noqa: E402
import snkx64.emit  # noqa: E402
from snkbe.flat import Flat  # noqa: E402
from snkgen.check import show_allocation  # noqa: E402
from snkpy.unit import Session  # noqa: E402
from snkx64.listing import text_of  # noqa: E402


class Kept:
    def __init__(self, data: bytes) -> None:
        self.data = data
        self.at = 0

    def number(self) -> int:
        self.at += 8
        return int(struct.unpack_from("<q", self.data, self.at - 8)[0])

    def raw(self, each: int = 1) -> bytes:
        n = self.number() * each
        self.at += n
        return self.data[self.at - n : self.at]

    def numbers(self) -> list[int]:
        some = self.raw(8)
        return list(struct.unpack(f"<{len(some) // 8}q", some))


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("file", type=Path)
    ap.add_argument("--at", type=int, default=-1)
    ap.add_argument("--places", action="store_true")
    ap.add_argument("--rows", action="store_true")
    ap.add_argument("--profile", action="store_true")
    a = ap.parse_args()
    kept = Kept(a.file.read_bytes())
    session = Session()
    signatures = (HERE.parent / "snkpy" / "natives.sig").read_text()
    compile_flat = snkpy.unit.compile_flat

    def shown(functions: list[Flat], registers: int = 99, near: list[str] | None = None) -> tuple[bytes, dict[str, int], list[tuple[int, str]]]:
        for f in functions:
            if a.places:
                print(show_allocation(snkx64.emit.allocate(f, registers, near)))
        if a.rows:
            print(text_of(snkx64.emit.write_rows(functions, registers, near, True)[0]))
        return compile_flat(functions, registers, near)

    profile = cProfile.Profile()
    n = 0
    while kept.at < len(kept.data):
        kind = kept.number()
        if kind == 0:
            session.open(kept.raw(), signatures)
            continue
        if kind == 2:  # (what the VM was given, and the time)
            kept.at += 16
            continue
        if kind == 3:
            number = kept.number()
            session.note(number, kept.numbers())
            continue
        image, head, fail, every, regs, lose, layout = [kept.number() for _ in range(7)]
        name = kept.raw().decode("utf-8", "surrogateescape")
        held, seen = kept.numbers(), kept.numbers()
        snkpy.unit.compile_flat = shown if n == a.at else compile_flat  # type: ignore[attr-defined]
        if a.profile:
            profile.enable()
        out = session.compile(image, name, head, held, fail, every, regs, lose & 1 != 0, layout, seen + ([-1, 1] if lose & 2 else []))
        profile.disable()
        if a.at < 0 or n == a.at:
            print(f"{n}: {name} at {head}: {len(out)} numbers" if out else f"{n}: {name} at {head}: {session.said}")
        if n == a.at:
            return
        n += 1
    if a.profile:
        pstats.Stats(profile).sort_stats("tottime").print_stats(45)


if __name__ == "__main__":
    main()
