"""Containers and unpacking, grouped: list methods and slices, tuples and tuple comparison,
dict methods and dict unpacking, set operations and frozenset keys; unpacking into names,
nested targets and for targets; comprehensions; and the iterator builtins enumerate, zip,
map, filter, iter, reversed."""
from collections.abc import Iterator


def numbers(n: int) -> Iterator[int]:
    for i in range(n):
        yield i


def lists() -> None:
    xs = [3, 1, 4, 1, 5]
    xs.append(9)
    xs.insert(0, 0)
    print(xs, len(xs), xs.count(1), xs.index(4), 5 in xs)
    xs.remove(1)
    print(xs)
    print(xs.pop(), xs.pop(0), xs)
    xs.extend([7, 8])
    xs.reverse()
    print(xs)
    ys = xs.copy()
    ys.sort()
    print(xs, ys, sorted(xs), xs + [1], [0] * 2)
    xs += [6]
    xs *= 2
    print(xs)
    xs.clear()
    print(xs)


def tuples() -> None:
    t = (1, "a")
    print(t, t[0], t[-1], t + (3, "c"))
    tn = (1, 2)
    un = (1, 3)
    print(tn < un, tn == (1, 2), tn + un, 2 in tn)
    a, b = t
    print(a, b)
    (c, (d, e)) = (1, (2, 3))
    print(c, d, e)


def dicts() -> None:
    d1 = {"a": 1, "b": 2}
    print(d1.get("a"), d1.get("z"), d1.get("z", 9))
    d1.setdefault("c", 3)
    d1.setdefault("a", 100)
    print(d1)
    print(d1.pop("a"), d1.pop("z", -1), d1)
    d2 = d1.copy()
    d2.update({"b": 20, "d": 4})
    print(d1, d2)
    print({**d1, "e": 5})
    print(len(d1), "b" in d1, "z" not in d1)
    for k in d1:
        print("key", k)
    for k, v in d1.items():
        print("item", k, v)


def sets() -> None:
    s = {1, 2}
    s.add(3)
    s.discard(1)
    s.remove(2)
    print(sorted(s), 3 in s)
    s.clear()
    print(sorted(s))
    fs = frozenset([1, 2, 3])
    print(sorted(fs), len(fs), 2 in fs)
    m = {fs: "set"}
    print(m[frozenset([3, 2, 1])])
    u = frozenset([3, 4])
    v = frozenset([3, 5])
    print(sorted(fs | u), sorted(fs & v), sorted(fs - u), fs.issubset(fs))


def unpacking() -> None:
    t3 = (1, 2, 3)
    a, b, c = t3
    print(a, b, c)
    for i, (x, y) in enumerate([(1, 2), (3, 4)]):
        print(i, x, y)


def comprehensions() -> None:
    comp = [x * x for x in range(6) if x % 2 == 0]
    pairs = [(x, y) for x in range(3) for y in range(x)]
    dcomp = {k: len(k) for k in ["a", "bb"]}
    scomp = {x % 3 for x in range(10)}
    print(comp, pairs, dcomp, sorted(scomp))
    print([y for (x, y) in pairs])
    print([[y for y in range(x)] for x in range(3)], sum(sum(r) for r in [[1, 2], [3]]))


def iterators() -> None:
    print(list(enumerate(["a", "b"])), list(enumerate(["a", "b"], 5)))
    print(list(zip([1, 2, 3], ["a", "b"])))
    print(list(map(lambda x: x + 1, [1, 2, 3])))
    print(list(filter(lambda x: x > 1, [1, 2, 3])))
    print(list(iter([4, 5])), list(reversed([1, 2, 3])))
    print(dict(zip(["a", "b"], [1, 2])))
    print(next(iter([7, 8])), next(iter([7]), -1))
    print(sorted(frozenset([1, 2])))
    g = numbers(3)
    print(list(g))


def main() -> None:
    lists()
    tuples()
    dicts()
    sets()
    unpacking()
    comprehensions()
    iterators()


main()
