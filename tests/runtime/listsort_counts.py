"""The expected numbers of tests/runtime/listsort_counts.cpp, from CPython: for each input, the
number of `<` calls list.sort makes and an FNV-1a hash of the order it leaves.

    python tests/runtime/listsort_counts.py

prints the table the .cpp holds (`expected`). The inputs are made by the same generator on both
sides (`values`); the elements are objects whose `__lt__` counts, so CPython's sort calls it for
every comparison. Run with CPython 3.14 (its listsort is the one ported).
"""
from __future__ import annotations

import math

MASK = (1 << 64) - 1
KINDS = ["random", "dups", "sorted", "reversed", "sawtooth", "nan", "nan_dups", "inf_zero"]
SIZES = [0, 1, 2, 3, 10, 63, 64, 65, 127, 128, 129, 500, 1000, 2000]


class Rng:
    """A 64-bit LCG (Knuth's MMIX constants), its high bits."""

    def __init__(self, seed: int) -> None:
        self.state = seed

    def next(self) -> int:
        self.state = (self.state * 6364136223846793005 + 1442695040888963407) & MASK
        return self.state >> 33


def values(kind: int, n: int) -> list[float]:
    rng = Rng(1000 * kind + n + 1)
    name = KINDS[kind]
    out: list[float] = []
    for i in range(n):
        r = rng.next()
        if name == "random":
            out.append(float(r % 1000000))
        elif name == "dups":
            out.append(float(r % 10))
        elif name == "sorted":
            out.append(float(i))
        elif name == "reversed":
            out.append(float(n - i))
        elif name == "sawtooth":
            out.append(float(i % 37))
        elif name == "nan":
            out.append(math.nan if r % 7 == 0 else float(r % 1000))
        elif name == "nan_dups":
            out.append(math.nan if r % 4 == 0 else float(r % 5))
        else:  # inf_zero
            out.append([math.inf, -math.inf, 0.0, -0.0, 1.0, -1.0][r % 6])
    return out


count = 0


class Counted:
    __slots__ = ("v", "i")

    def __init__(self, v: float, i: int) -> None:
        self.v = v
        self.i = i

    def __lt__(self, other: Counted) -> bool:
        global count
        count += 1
        return self.v < other.v


def fnv(order: list[int]) -> int:
    h = 1469598103934665603
    for i in order:
        h = ((h ^ i) * 1099511628211) & MASK
    return h


def main() -> None:
    global count
    for kind in range(len(KINDS)):
        for n in SIZES:
            vs = values(kind, n)
            # no key: the elements themselves
            count = 0
            xs = [Counted(v, i) for i, v in enumerate(vs)]
            xs.sort()
            plain = (count, fnv([x.i for x in xs]))
            # key=, reverse=False and True: the keys counted, the elements their indices
            rows = []
            for reverse in (False, True):
                count = 0
                idx = list(range(n))
                idx.sort(key=lambda i: Counted(vs[i], i), reverse=reverse)
                rows.append((count, fnv(idx)))
            print(f"    {{{kind}, {n}, {plain[0]}, {plain[1]}u, {rows[0][0]}, {rows[0][1]}u, {rows[1][0]}, {rows[1][1]}u}},")


if __name__ == "__main__":
    main()
