# SPDX-License-Identifier: MIT
"""Random loops over a dict or a set that change it on the way (fuzz.py --kind loops).

Each unit walks one table, in functions with hints or in dynamic code, and at some steps deletes,
pops, inserts or replaces: which entries the walk still meets, and when it ends with "changed size"
or "keys changed", depends on where CPython's tables keep their entries and when they move.
"""
from __future__ import annotations

import random
import sys

HEAD = {
    True: '''\
from collections.abc import Callable


def run(n: int, f: Callable[[], None]) -> None:
    try:
        f()
    except Exception as e:
        print(n, type(e).__name__, e)


''',
    False: '''\
# snakehead: mode=python
def run(n, f):
    try:
        f()
    except Exception as e:
        print(n, type(e).__name__, e)


''',
}


class Loops:
    def __init__(self, seed: int) -> None:
        self.r = random.Random(seed)
        self.typed = seed % 2 == 0
        self.lines: list[str] = []

    def put(self, depth: int, text: str) -> None:
        self.lines.append("    " * depth + text)

    def key(self) -> str:
        n = self.r.randrange(self.keys)
        return {"int": str(n), "str": f'"k{n}"', "mixed": self.r.choice([str(n), f'"k{n}"', f"({n}, 1)"])}[self.kind]

    def change(self, depth: int) -> None:
        """Statements that change the table, most of which keep its size."""
        r, k, j = self.r, self.key(), self.key()
        if self.table == "s":
            some = [[f"if {k} in s:", f"    s.discard({k})", f"    s.add({j})"], [f"s.add({k})"], [f"s.discard({k})"],
                    ["a = s.pop()", "s.add(a)"], ["s.clear()"], [f"s.add({k})", f"s.discard({k})"]]
            weights = [8, 1, 1, 5, 1, 3]
        else:
            some = [[f"if {k} in d:", f"    del d[{k}]", f"    d[{j}] = {r.randrange(99)}"], [f"d[{k}] = {r.randrange(99)}"],
                    [f"d.pop({k}, None)"], ["a, b = d.popitem()", "d[a] = b"], ["a, b = d.popitem()", f"d[{k}] = b"],
                    ["d.clear()"], [f"d[{k}] = 7", f"del d[{k}]"], [f"if {k} not in d:", f"    d[{k}] = 5", "    d.popitem()"],
                    [f"for j in range({r.choice([2, 5, 20])}):", f"    b = d.pop({k}, 1)", f"    d[{k}] = b"]]
            weights = [8, 2, 1, 6, 3, 1, 3, 4, 4]
        for line in r.choices(some, weights)[0]:
            self.put(depth, line)

    def unit(self, i: int) -> None:
        r = self.r
        self.kind = r.choice(["int", "str"] if self.typed else ["int", "str", "mixed"])
        self.table = "d" if self.typed or r.random() < 0.7 else "s"   # (typed code has no walk over a set)
        self.keys = r.choice([2, 4, 6, 12, 40])
        self.put(0, f"def u{i}(){' -> None' if self.typed else ''}:")
        size = r.choice([1, 1, 2, 3, 5, 6, 10, 11, 21, 30])
        keys = [self.key() for _ in range(size)]
        if self.table == "s":
            self.put(1, f"s = {{{', '.join(keys)}}}")
            walked = r.choice(["s", "s", "enumerate(s)"])
        else:
            hint = f": dict[{self.kind}, int]" if self.typed else ""
            self.put(1, f"d{hint} = {{{', '.join(f'{k}: {r.randrange(99)}' for k in keys)}}}")
            walked = r.choice(["d", "d", "d.keys()", "d.values()", "d.items()", *([] if self.typed else ["reversed(d)", "reversed(d.items())"])])
            if r.random() < 0.4:
                more = f"{{{', '.join(f'{self.key()}: {r.randrange(99)}' for _ in range(r.choice([1, 4, 8, 20])))}}}"
                self.put(1, r.choice(["d = d.copy()", f"d.update({more})", f"d = d | {more}", f"d |= {more}",
                                      "d = {k: v for k, v in d.items()}", f"d = {{**d, {self.key()}: 1}}", "d = {**d}"]))
        for _ in range(r.choice([0, 0, 1, 3])):
            self.change(1)
        self.put(1, "n = 0")
        self.put(1, "try:")
        self.put(2, f"for x in {walked}:")
        self.put(3, "n += 1")
        self.put(3, "print(n, x)")
        self.put(3, "if n > 60:")
        self.put(4, "break")
        for _ in range(r.randint(1, 3)):
            when = r.choice(["", "", f"if n == {r.randint(1, 6)}:", f"if n % {r.randint(2, 4)} == 0:"])
            if when:
                self.put(3, when)
            self.change(4 if when else 3)
        self.put(1, "except (RuntimeError, KeyError) as e:")
        self.put(2, "print(n, repr(e))")
        self.put(1, f"print({self.table}, len({self.table}))")
        self.put(0, "")
        self.put(0, "")

    def program(self) -> str:
        units = 12
        for i in range(units):
            self.unit(i)
        for i in range(units):
            self.put(0, f"run({i}, u{i})")
        return HEAD[self.typed] + "\n".join(self.lines) + "\n"


def program(seed: int) -> str:
    return Loops(seed).program()


if __name__ == "__main__":
    print(program(int(sys.argv[1])), end="")
