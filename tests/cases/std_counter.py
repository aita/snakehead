"""collections.Counter from snakehead's standard modules, against CPython's."""

import collections
from collections import Counter


def show(c: Counter[str]) -> None:
    print(c, len(c), c.total(), list(c))


def main() -> None:
    c = Counter("abracadabra")
    show(c)
    c.update("zzz")
    c.update({"a": 10})
    c.update(Counter("q"))
    show(c)
    c.subtract("ab")
    c.subtract({"r": 5})
    c.subtract(Counter("cc"))
    show(c)
    print(c.most_common(), c.most_common(0), c.most_common(-1), c.most_common(100))
    c["new"] += 1
    c["new"] += 1
    c["a"] -= 100
    del c["b"]
    del c["nope"]
    show(c)
    print("a" in c, "b" in c, c.get("b"), c.get("b", 7), c.pop("new"), bool(c), bool(Counter("")))
    print(sorted(Counter("hello").elements()), list(Counter({"x": 2, "y": 0, "z": -1}).elements()))
    x = Counter(a=3, b=1)
    y = Counter({"a": 1, "b": 2, "c": -1})
    print(x + y, x - y, x | y, x & y, y - x)
    print(x == y, x != y, x <= y, x >= y, x < x + y, x > x - y, Counter(a=1) == Counter(a=1, b=0))
    z = x.copy()
    z += y
    print(z)
    z -= x
    print(z)
    z |= x
    print(z)
    z &= y
    print(z, x, y)
    print(x == {"a": 3, "b": 1}, {"a": 3} == x, dict(x), sorted(x.items()), sorted(x), max(x.values()))
    for k, n in x.items():
        print(k, n)
    for k, n in Counter("the cat the dog the end".split()).most_common(1):
        print(k, n)
    ints = collections.Counter([3, 1, 3, 2, 3, 1])
    print(ints, ints[3], ints[99], sum(ints.values()), list(reversed(ints)))
    pairs = Counter([(1, "a"), (1, "a"), (2, "b")])
    print(pairs)
    e: Counter[int] = Counter()
    for i in range(10):
        e[i % 3] += 1
    print(e, Counter(range(3)), Counter(i % 2 for i in range(5)))
    e.clear()
    print(e, e.setdefault(5, 6), e)
    try:
        e.pop(1234)
    except KeyError as err:
        print("KeyError", err)
    try:
        for k2 in e:
            e[k2 + 1] = 0
    except RuntimeError as err2:
        print(err2)


main()
