# SPDX-License-Identifier: MIT
"""Functions of a loaded module called by its name, m.f(x), again and again from one place, and lists that nobody else holds put into dicts that typed code and dynamic
code both have (tests/loading_test.py; plugins/named.py)."""
import importlib
import sys
from typing import Any

sys.path.insert(0, sys.argv[1])
shared: dict[int, list[str]] = {}


def loop(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        t += m.add(i)
        t -= m.two(i, 1)
        t += m.two(i, c=3)
        t += m.two(a=i, b=2, c=i)
        t += m.bump()
    return t


def refuses(m: Any, n: int) -> int:
    t = 0
    for i in range(n):
        try:
            t += m.raises(i)
        except ValueError as e:
            t += 100 * e.args[0]
        try:
            m.add()
        except TypeError as e:
            t += len(str(e))
        try:
            m.add(1, 2)
        except TypeError as e:
            t += len(str(e))
        try:
            m.none(i)
        except AttributeError as e:
            t += len(str(e))
        try:
            m.count(i)
        except TypeError as e:
            t += len(str(e))
    return t


def values(m: Any, n: int) -> None:
    for i in range(n):
        x = [m.add(1.5), m.add(True), m.add(2**70), m.typed(i), m.many(), m.many(1, *[2, 3], a=1, **{"b": 2}), m.make(i)(2), list(m.steps(3)), m.seven(1, 2.5, "c", None, "e", [i], ())]
        if i == n - 1:
            print(x, m.nine(1, 2, 3, 4, 5, 6, 7, 8, i), m.Pair(i, "b").b)


def down(m: Any, n: int) -> int:
    return m.deep(lambda k: down(m, k), n)


# (two modules in turn at one place)
def turns(ms: list[Any], n: int) -> list[Any]:
    return [ms[i % 2].look({i: 1}) for i in range(n)]


class Other:
    def look(self, d: Any) -> Any:
        return "other", len(d)


def lists(m: Any) -> None:
    shared[1] = ["own"]
    print(m.look(shared))
    d: Any = shared
    for k in range(3):
        shared.setdefault(k, []).append("typed")
        d.setdefault(k, []).append("dynamic")
        d.setdefault(k, ["not used"]).append("again")
    m.put(shared, 5)
    shared[5].append("typed")
    shared.setdefault(5, []).append("typed")
    shared.setdefault(6, []).append("typed")
    d[7] = []
    d[7].append("dynamic")
    shared[7].append("typed")
    m.keep(shared)
    m.more(7, "module")
    m.more(8, "module")
    shared.setdefault(8, []).append("typed")
    print(shared, m.look(shared))
    n: dict[str, list[list[str]]] = {}
    m.nested(n)
    n["n"][0].append("typed")
    n["n"][1].append("typed")
    n["m"][0].append("typed")
    print(n)
    # (one that is not put in, as the key is there, is as free as before)
    mine: Any = ["mine"]
    print(d.setdefault(1, mine) is mine)
    mine.append("more")
    print(mine, shared[1])


def main() -> None:
    m: Any = importlib.import_module("named")
    print(loop(m, 3000), refuses(m, 300), down(m, 40))
    values(m, 50)
    print(turns([m, Other()], 6))
    m.count = 5
    print(m.bump(), m.count)
    m.later = lambda x: x * 3
    print([m.later(i) for i in range(3)])
    m.later = lambda x: x * 4
    print([m.later(i) for i in range(3)])
    lists(m)
    late: Any = None
    for _ in range(3):
        try:
            late = importlib.import_module("named_late")
        except RuntimeError as e:
            print(e)
            continue
        print(late.first(), late.second())


main()
