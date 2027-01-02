# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""make(T, x) of snakehead.types in python mode: what it makes prints as CPython's, and takes values of its type alone from then on."""
import json
from collections import deque

import lib
from snakehead.types import make


def tried(f):
    try:
        return f()
    except TypeError as e:
        return f"TypeError: {e}"


def refused(change, back):
    """A change that CPython alone makes, and takes back"""
    try:
        change()
    except TypeError:
        return "refused"
    back()
    return "refused"


def lists():
    xs = make(list[float], [0, 0])
    print(xs, lib.total(xs), type(xs).__name__)
    print(refused(lambda: xs.append("a"), xs.pop), refused(lambda: xs.insert(0, None), lambda: xs.pop(0)), xs)
    xs.append(2.5)
    h = lib.Holds(xs)
    print(h.xs is xs, h.xs)
    ys = make(list[int])
    print(ys, refused(lambda: ys.append("a"), ys.pop))
    ys.extend([3, 1])
    ys.sort()
    print(ys, ys[0] + 1)
    given = [1, 2]
    zs = make(list[int], given)
    zs.append(3)
    print(given, zs)
    print(make(list[int], [True, 2]), make(list[str], "abc"), make(list[int], range(3)), make(list[int], (x for x in (4, 5))))
    print(make(list[int | None], [1, None, True]), make(list[float | str], [1, "a"]), make(list[int | float], [1, 2.5, True]), make(list[bool | float], [True, 2]))
    print(make(list[tuple[float, str]], [(0, "a")]), make(list[lib.Shape], [lib.Circle()]) != [])
    rows = make(list[list[float]], json.loads("[[1], [2, 3]]"))
    print(rows, rows[0], refused(lambda: rows[0].append("a"), lambda: rows[0].pop()), refused(lambda: rows.append(5), rows.pop))
    rows[0].append(0.5)
    rows.append([1.5])
    for row in rows:
        row[0] = 9.0
    print(rows)


def loose():
    zs = make(list[int], [1, True], fixed_type=False)
    zs.append("a")
    print(zs)
    rows = make(list[list[float]], [[1]], fixed_type=False)
    rows[0].append("x")
    rows.append(2)
    print(rows)
    d = make(dict[str, list[float]], {"a": [1]}, fixed_type=False)
    d["a"].append(None)
    d[5] = 1
    print(d)


def tables():
    d = make(dict[str, list[float]], {"a": [0, 1]})
    print(d, d["a"][1], refused(lambda: d["a"].append("x"), lambda: d["a"].pop()))
    d["b"] = [2.5]
    d["a"].append(0.5)
    print(d, sorted(d))
    e = make(dict[int, str])
    e[1] = "x"
    print(e, make(dict[str, int], [("a", True), ("b", 2)]), make(dict[float, int], {1: 1, True: 2, 2.5: 3}))
    print(make(set[int], [True, 5]), make(set[float], {1}), make(frozenset[float], [1]), make(tuple[int, str], (True, "x")), make(tuple[float, ...], range(3)), make(tuple[int, ...]))
    print(make(list[dict[str, float]], [{"a": 1}, {}]))


def deques():
    q = make(deque[float], [1, True])
    print(q, q[0], len(q), isinstance(q, deque), type(q).__name__)
    q.append(2.5)
    q.appendleft(0.5)
    print(list(q), q.popleft(), refused(lambda: q.append("a"), q.pop), refused(lambda: q.appendleft("a"), q.popleft), q)
    print(make(deque[int]), make(deque[int], [1, 2, 3], 2), make(deque[int], [1, 2, 3], maxlen=2))
    p = make(deque[float], [1], fixed_type=False)
    p.append("a")
    print(p)


def objects():
    b = make(lib.Box[str], "a", n=2)
    print(b.v, b.n, type(b).__name__)
    print(tried(lambda: lib.floats([1, 2.5, True])), tried(lambda: lib.floats("a")), tried(lambda: lib.floats(5)))


def errors():
    print(tried(lambda: make(list[int], ["a"])))
    print(tried(lambda: make(list[int], [1.5])))
    print(tried(lambda: make(list[int], 5)))
    print(tried(lambda: make(list[int], None)))
    print(tried(lambda: make(tuple[int, str], (1,))))
    print(tried(lambda: make(dict[str, int], {1: 1})))
    print(tried(lambda: make(dict[str, list[int]], {"a": [None]})))
    print(tried(lambda: make(list[lib.Circle], [lib.Shape()])))


if __name__ == "__main__":
    lists()
    loose()
    tables()
    deques()
    objects()
    errors()
