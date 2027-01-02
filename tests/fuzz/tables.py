# SPDX-License-Identifier: MIT
"""Random operations on dicts and sets whose keys run code of the program (fuzz.py --kind tables).

Each unit has two dicts and two sets of one key type, and runs operations on them, in functions
with hints or in dynamic code. The keys' __hash__ and __eq__ log their calls, so their number and
order must be CPython's, and an __eq__ may change the very table it is compared for.
"""
from __future__ import annotations

import random
import sys

CLASSES = {
    True: '''\
from collections.abc import Callable
from dataclasses import dataclass

LOG: list[int] = []
LEFT: list[int] = [0]
ACTS: list[Callable[[], None]] = []


class K:
    def __init__(self, x: int, h: int) -> None:
        self.x = x
        self.h = h

    def __repr__(self) -> str:
        return f"K{self.x}"

    def __hash__(self) -> int:
        LOG.append(1000 + self.x)
        return self.h

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, K):
            return False
        LOG.append(self.x * 100 + other.x)
        if ACTS:
            LEFT[0] -= 1
            if LEFT[0] < 0:
                ACTS.pop()()
        return self.x == other.x


@dataclass(frozen=True)
class P:
    k: K
    n: int


def run(n: int, f: Callable[[], None]) -> None:
    try:
        f()
    except Exception as e:
        print("escaped", type(e).__name__, e)
    print(n, LOG)
    LOG.clear()
    ACTS.clear()


''',
    False: '''\
# snakehead: mode=python
from dataclasses import dataclass

LOG = []
LEFT = [0]
ACTS = []


class K:
    def __init__(self, x, h):
        self.x = x
        self.h = h

    def __repr__(self):
        return f"K{self.x}"

    def __hash__(self):
        LOG.append(1000 + self.x)
        return self.h

    def __eq__(self, other):
        if not isinstance(other, K):
            return self.x == other
        LOG.append(self.x * 100 + other.x)
        if ACTS:
            LEFT[0] -= 1
            if LEFT[0] < 0:
                ACTS.pop()()
        return self.x == other.x


@dataclass(frozen=True)
class P:
    k: object
    n: int


def run(n, f):
    try:
        f()
    except Exception as e:
        print("escaped", type(e).__name__, e)
    print(n, LOG)
    LOG.clear()
    ACTS.clear()


''',
}


class Tables:
    def __init__(self, seed: int) -> None:
        self.r = random.Random(seed)
        self.typed = seed % 2 == 0
        self.lines: list[str] = []
        self.depth = 0

    def put(self, text: str) -> None:
        self.lines.append("    " * self.depth + text)

    def key(self) -> str:
        """One of a few keys, most of whose hashes are the same or near."""
        x = self.r.randrange(24)
        if self.kind == "mixed" and self.r.random() < 0.5:   # (a number that is equal to an object)
            return str(x)
        k = f"K({x}, {x % self.spread})"
        if self.kind in ("K", "mixed"):
            return k
        return f"({k}, {x % 2})" if self.kind == "tuple" else f"P({k}, {x % 2})"

    def hint(self, text: str) -> str:
        return f": {text}" if self.typed else ""

    def shown(self, table: str) -> str:
        """A table's elements in order. (Typed code has no way to walk a set of objects: which it holds.)"""
        if not self.typed or table in "de":
            return table
        k = f"K(x, x % {self.spread})"
        return f"len({table}), [x for x in range(24) if {k if self.kind == 'K' else f'P({k}, x % 2)'} in {table}]"

    def change(self) -> str:
        """A statement that changes a table (what an __eq__ does)."""
        r, k = self.r, self.key()
        t = r.choice("st")
        d = r.choice("de")
        return r.choice([
            f"{t}.clear()", f"{t}.add({k})", f"{t}.discard({k})", f"{d}.clear()", f"{d}[{k}] = {r.randrange(9)}",
            f"{d}.pop({k}, None)", f"grow_{t}()", f"grow_{d}()",
        ])

    def operation(self) -> str:
        r, k = self.r, self.key()
        s, t = r.choice(["st", "ts", "ss"] if r.random() < 0.3 else ["st"])
        d, e = r.choice(["de", "ed"])
        op = r.choice("|&-^")
        made = f"{s} {op} {t}"
        some = [
            f"{s}.add({k})", f"{s}.discard({k})", f"{s}.remove({k})", f"print({k} in {s})", f"print({k} not in {s})",
            f"{s} {op}= {t}", f"print(len({made}))" if self.typed else f"print({made})",
            f"{d}[{k}] = {r.randrange(99)}", f"print({d}[{k}])", f"del {d}[{k}]", f"print({k} in {d})", *([f"{d}[{k}] += 1"] if self.kind != "tuple" else []),   # (CPython keeps a tuple's hash: docs/differences.md)
            f"print({d}.get({k}, -1))", f"print({d}.pop({k}, -1))", f"print({d}.setdefault({k}, 5))", f"print({d}.popitem())",
            f"{d}.update({e})", f"print({d} | {e})", f"{d} |= {e}", f"print({d} == {e})", f"print(({k}, 3) in {d}.items())",
            f"print({k} in {d}.keys())", f"print({d}.copy(), len({d}))", f"print({{**{d}, {k}: 1}})",
            f"print(len({{{k}, {self.key()}, {k}}}))",
        ]
        if not self.typed:
            some += [
                f"print({made})", f"print({s} {r.choice(['==', '!=', '<=', '<', '>=', '>'])} {t})",
                f"{s}.{r.choice(['update', 'intersection_update', 'difference_update', 'symmetric_difference_update'])}({t})",
                f"print({s}.{r.choice(['union', 'intersection', 'difference', 'issubset', 'issuperset', 'isdisjoint'])}({t}))",
                f"print(len({s}), {s}.copy())", f"print({s}.pop())",
            ]
        return r.choice(some)

    def unit(self, i: int) -> None:
        r = self.r
        self.kind = r.choice(["K", "K", "K", "P", "P" if self.typed else "tuple", "K" if self.typed else "mixed"])
        self.spread = 24 if self.kind == "mixed" else r.choice([1, 2, 3, 8, 24])
        shown = {"K": "K", "mixed": "", "tuple": "tuple[K, int]", "P": "P"}[self.kind]
        nothing = " -> None" if self.typed else ""
        self.put(f"def u{i}(){nothing}:")
        self.depth = 1
        for name in "stde":
            keys = [self.key() for _ in range(r.choice([0, 1, 3, 5, 9, 9, 40]))]   # (one of 40 has more than 8 times the elements of one of 1)
            of = f"set[{shown}]" if name in "st" else f"dict[{shown}, int]"
            if name in "st":
                self.put(f"{name}{self.hint(of)} = " + (f"{{{', '.join(keys)}}}" if keys else "set()"))
            else:
                self.put(f"{name}{self.hint(of)} = {{{', '.join(f'{k}: {r.randrange(9)}' for k in keys)}}}")
        for name in "stde":
            self.put(f"def grow_{name}(){nothing}:")
            self.depth = 2
            self.put(f"for i in range({r.choice([3, 8, 30, 30, 300])}):")
            self.depth = 3
            k = {"K": "K(30 + i, i)", "mixed": "K(30 + i, i)", "tuple": "(K(30 + i, i), 0)", "P": "P(K(30 + i, i), 0)"}[self.kind]
            self.put(f"{name}.add({k})" if name in "st" else f"{name}[{k}] = i")
            self.depth = 1
        for n in range(r.randint(3, 7)):
            if r.random() < 0.6:
                self.put(f"def act{n}(){nothing}:")
                self.depth = 2
                for _ in range(r.choice([1, 1, 2])):
                    self.put(self.change())
                self.depth = 1
                self.put(f"LEFT[0] = {r.choice([0, 0, 1, 2, 4])}")
                self.put("ACTS.clear()")
                self.put(f"ACTS.append(act{n})")
            self.put("try:")
            self.depth = 2
            if r.random() < 0.15:
                walked = r.choice(["d" if self.typed else "s", "d", "d.keys()", "d.values()", "d.items()"])
                self.put(f"for v{n} in {walked}:")
                self.depth = 3
                self.put(f"print(v{n})")
                self.put(self.operation())
            else:
                self.put(self.operation())
            self.depth = 1
            self.put("except (KeyError, RuntimeError) as err:")
            self.put("    print(repr(err))")
            self.put("ACTS.clear()")
            self.put("print(LOG)")
            self.put(f"print({', '.join(self.shown(x) for x in 'stde')})")
            self.put("LOG.clear()")
        self.depth = 0
        self.put("")
        self.put("")

    def program(self) -> str:
        units = 10
        for i in range(units):
            self.unit(i)
        for i in range(units):
            self.put(f"run({i}, u{i})")
        return CLASSES[self.typed] + "\n".join(self.lines) + "\n"


def program(seed: int) -> str:
    return Tables(seed).program()


if __name__ == "__main__":
    print(program(int(sys.argv[1])), end="")
