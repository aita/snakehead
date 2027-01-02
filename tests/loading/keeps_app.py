# SPDX-License-Identifier: MIT
"""Containers that typed code of the program goes on with while a loaded module reads and changes them, and what the module gives typed code (tests/loading_test.py; plugins/keeps.py)."""
import importlib
import sys
from collections.abc import Iterator
from typing import Any

sys.path.insert(0, sys.argv[1])


class Box:
    def __init__(self) -> None:
        self.d: dict[str, int] = {}
        self.by: dict[int, list[str]] = {}
        self.a: dict[str, Any] = {}
        self.free: dict[Any, Any] = {}
        self.s: set[int] = set()
        self.fz: frozenset[int] = frozenset({3, 4})
        self.t: dict[tuple[int, int], str] = {}
        self.f: dict[str, float] = {}
        self.n: dict[str, dict[str, int]] = {}


class Store:
    kinds = []
    n = 5

    @staticmethod
    def st(a: Any) -> Any:
        return a

    @classmethod
    def cl(cls, a: Any) -> Any:
        return (cls.__name__, a)

    def me(self) -> int:
        return self.n


def ret(x: Any) -> Any:
    return x


def total(d: dict[str, int]) -> int:
    n = 0
    for k, v in d.items():
        n += v + len(k)
    d["total"] = n
    return n


def total_or_none(d: dict[str, int] | None) -> int:
    if d is None:
        return -1
    n = 0
    for k, v in d.items():
        n += v + len(k)
    d["total"] = n
    return n


def anys(it: Iterator[Any]) -> int:
    n = 0
    for x in it:
        n += 1
    return n


def show(d: dict[str, Any]) -> str:
    d["shown"] = True
    return ",".join(sorted(d))


def main() -> None:
    m = importlib.import_module("keeps")
    b = Box()
    m.fill(b)
    for i in range(3):
        b.d["x" + str(i)] = i
        b.by[i] = ["t"]
        b.a["k" + str(i)] = i * 1.5
        b.free[i] = str(i)
        b.s.add(i + 100)
        b.t[(i, i)] = "p"
        b.f["f" + str(i)] = i / 2
        b.n["n" + str(i)] = {"q": i}
    m.fill(b)
    n = 0
    for k, v in b.d.items():
        n += v
        n += len(k)
    for i2, ys in b.by.items():
        n += i2 * len(ys)
    for a, w in b.a.items():
        print(a.upper(), w)
    for q in b.s:
        n += q
    for p, z in b.t.items():
        n += p[0] + p[1] + len(z)
    fl = 0.0
    for g in b.f.values():
        fl += g
    for name, inner in b.n.items():
        inner["z"] = n
        n += len(name) + sum(inner.values())
    print(n, fl)
    print(m.text(b))
    del b.d["x1"]
    b.a.pop("k1")
    b.s.discard(101)
    b.d.update({"u": 9})
    b.free.clear()
    print(m.text(b), "x0" in b.d, b.d.get("nope", 3), 100 in b.s, len(b.d), b.s == {1})
    e = {"one": 1, "three": 3}
    print(total(e))
    print(m.totals(total), m.shows(show))
    print(m.totals(total_or_none), total_or_none(None))
    print(anys(m.gen(4)), anys(iter([1, 2])))
    print(b.d, dict(b.d) == b.d, b.d | {"v": 2}, list(reversed(b.d)), b.d == {"a": 1})
    c = b.d.copy()
    c["copy"] = 1
    print(len(c) - len(b.d), sorted(b.d.items())[0], b.d.popitem())
    for k in list(b.d):
        b.d[k] += 1
    print(b.d, m.K is b.d, m.same(b.d), max(b.d, key=b.d.__getitem__))
    print(m.walk(b.d, b.a))
    lists(m)
    m.a_class(ret, Store)
    print(Store.kinds, Store.n)


def lists(m: Any) -> None:
    xs: list[Any] = [1, "a", 2.5]
    print(m.grow(xs))
    xs.append(7)
    n = 0
    for x in xs:
        n += 1
        print(x)
    xs[0] = "z"
    print(xs, len(xs), xs[-1], xs[1:3], n)
    d: dict[str, Any] = {"a": 1}
    print(m.put(d, "b", [1]))
    d["c"] = 3
    for k in d:
        print(k + "!", d[k])
    print(d, sorted(d), m.put(d, "f", 1))
    ys: list[int] = [1, 2]
    m.keep(ys)
    ys.append(3)
    m.kept().append(4)
    print(ys, m.kept(), m.kept() is ys)
    o: list[Any | None] = [None, 1]
    m.grow(o)
    print(o)


main()
