# SPDX-License-Identifier: MIT
"""Lists of dynamic code with hints that say their items, which a loaded module is given, keeps and changes, or gives itself: neither side has a copy
(tests/loading_test.py; plugins/shares.py, shares_api.py)."""
import heapq
import importlib
import random
import sys
from collections import defaultdict, deque
from collections.abc import Callable, Iterable, Iterator, Sequence
from typing import Any, Dict, Final, List, NamedTuple, Optional

import shares_api
import shares_marked
import shares_typed

sys.path.insert(0, sys.argv[1])
shared: dict[int, list[str]] = {}
LIMITS: Final[list[int]] = [1, 2]


class Box:
    def __init__(self) -> None:
        self.xs: list[int] = []
        self.d: dict[str, list[int]] = {}


def var_in_dict(m: Any) -> None:
    d: dict[str, list[int]] = {}
    xs = [1, 2]
    d["a"] = xs
    m.see(d)
    xs.append(3)
    print(d, xs)


def any_var(m: Any) -> None:
    xs: Any = ["a"]
    shared[1] = xs
    m.see(shared)
    xs.append("b")
    print(shared, xs)


def any_dict(m: Any) -> None:
    d: Any = shared
    xs: Any = ["q"]
    d[2] = xs
    m.see(shared)
    xs.append("b")
    shared[2].append("c")
    print(shared[2], xs, shared[2] is xs)


def inner(m: Any) -> None:
    n: list[list[str]] = [["x"]]
    m.put_inner(n)
    n[0].append("t")
    n[-1].append("t")
    m.kept_append("k")
    print(n)


def inner_kept(m: Any) -> None:
    n: list[list[str]] = []
    m.put_kept(n)
    n[-1].append("typed")
    print(n, m.kept())
    m.kept_append("mod")
    print(n, m.kept())


def attr(m: Any) -> None:
    b = Box()
    m.set_xs(b)
    b.xs.append(5)
    m.kept_append(6)
    print(b.xs, m.kept())


def module_gives(m: Any) -> None:
    xs: list[int] = m.make()
    xs.append(9)
    m.kept_append(10)
    print(xs, m.kept())


def takes(xs: list[int]) -> None:
    xs.append(100)
    keep.append(xs)


keep: list[list[int]] = []


def callback(m: Any) -> None:
    m.call(takes)
    m.kept_append(11)
    keep[0].append(12)
    print(keep, m.kept())


def appends(m: Any) -> None:
    xs: list[int] = [1]
    m.see(xs)
    m.app(xs, 4)
    xs.append(5)
    print(xs, m.last() is xs)


def dict_of_module(m: Any) -> None:
    d: dict[int, list[str]] = {}
    m.fill(d)
    d[0].append("typed")
    m.kept_append("mod")
    print(d, m.kept())


class Holder[T]:
    def __init__(self, item: T) -> None:
        self.items: list[T] = [item]


class Seq:
    def __init__(self, xs: Sequence[int], ys: Iterable[str]) -> None:
        self.xs: Sequence[int] = xs
        self.ys = ys


class Sub(Seq):
    opt: list[int] | None = None
    pair: tuple[list[int], str] = ([1], "p")


def grow(xs: list[int], n: int = 1) -> int:
    for i in range(n):
        xs.append(i)
    return len(xs)


def own(m: Any) -> None:
    m.run()
    xs: list[int] = [3, 1, 2]
    s = Sub(xs, ["a"])
    m.same(s, s)
    print(m.same(s.xs, xs), m.same(xs, xs))
    grow(xs)
    s.opt = xs
    s.pair = (xs, "q")
    m.same(s.pair, xs)
    s.pair[0].append(5)
    print(s.xs, s.opt, s.pair, m.same(s.pair[0], s.opt))
    h: Holder[int] = Holder(1)
    h.items.append(2)
    print(h.items)
    nested: dict[str, dict[str, list[int]]] = {"a": {"b": xs}}
    m.same(nested, 1)
    nested["a"]["b"].append(6)
    nested.setdefault("c", {}).setdefault("d", []).append(1)
    print(nested, xs)


class Point(NamedTuple):
    xs: list[int]
    n: int


class P:
    def __init__(self) -> None:
        self._xs: List[int] = []

    @property
    def prop(self) -> list[int]:
        return self._xs

    @prop.setter
    def prop(self, xs: list[int]) -> None:
        self._xs = xs


def rows(n: int) -> Iterator[list[int]]:
    for i in range(n):
        yield [i]


def marked(m: Any) -> None:
    b = shares_marked.make()
    xs = [1]
    b.put(xs)
    m.hold(b.items)
    m.push(5)
    print(xs, b.items, b.by, m.apply(b.put, xs) is xs)
    ws: list[str] = ["a"]
    m.drop()
    m.hold(ws)
    print(shares_marked.join(ws, ["b"], ws[:]), m.apply(shares_marked.join, ws, ["c"]) is ws, ws)
    m.drop()


def hooks(m: Any) -> None:
    log: list[str] = []
    h = importlib.import_module("shares_derive").mine(log)
    xs: list[int] = [9]
    print(h.fire(xs), xs, log, shares_api.Hook.fire(h, xs))
    m.push(4)
    print(xs, shares_api.Hook(log).fire(xs), log)
    m.drop()


def others(m: Any) -> None:
    d: defaultdict[int, list[int]] = defaultdict(list)
    m.fill_key(d, 3)
    d[3].append(4)
    m.push(5)
    print(dict(d))
    m.drop()
    q: deque[list[int]] = deque()
    q.append([1])
    m.hold(q[0])
    m.push(2)
    print(list(q))
    m.drop()
    p = Point([1], 2)
    m.first(p).append(3)
    p.xs.append(4)
    print(p, p.xs)
    o = P()
    ys: Optional[List[int]] = [1]
    m.setp(o, ys)
    m.push(6)
    o.prop.append(7)
    print(o.prop, ys)
    m.drop()
    for r in rows(2):
        m.hold(r)
        r.append(8)
        m.push(9)
        print(r)
    m.drop()
    for x in m.gen([[1], [2]]):
        x.append(0)
        print(x)
    m.hold(LIMITS)
    m.push(3)
    print(LIMITS)
    fs: list[float] = [1.5]
    m.hold(fs)
    m.push(2)
    print(fs)
    t: Dict[str, tuple[list[int], int]] = {"a": ([1], 2)}
    m.first(t["a"]).append(1)
    print(t)
    grid: list[list[int]] = [[0] * 2 for _ in range(2)]
    m.drop()
    m.hold(grid[0])
    m.hold(grid)
    grid[0][1] = 5
    m.push([3])
    grid[-1].append(6)
    grid[0].sort(key=str)
    print(grid)


def typed(m: Any) -> None:
    """A list with a hint that typed code keeps, and the module too."""
    xs: list[int] = [3]
    k = shares_typed.Kept(xs)
    m.hold(xs)
    m.push(4)
    xs.append(5)
    k.add(6)
    print(k.xs, xs, m.same(k.xs, xs))
    m.drop()
    ys: list[int] = [3, 1, 2]
    m.hold(ys)
    random.shuffle(ys)
    m.push(9)
    heapq.heapify(ys)
    heapq.heappush(ys, 0)
    m.push(10)
    print(sorted(ys), len(ys))
    m.drop()


def main() -> None:
    m: Any = importlib.import_module("shares")
    fs: list[Callable[[Any], None]] = [var_in_dict, any_var, any_dict, inner, inner_kept, attr, module_gives, callback, appends, dict_of_module]
    for f in fs:
        f(m)
    for f in (own, marked, hooks, others, typed):
        f(m)
    print(shares_api.store.xs)


main()
