"""Starred targets: `a, *rest, z = v` of lists, tuples, dicts, iterators and ranges, into names,
fields and items, in loops and comprehensions; the ValueError of too few values, and one
that leaves the program."""

from collections.abc import Iterator


class P:
    def __init__(self, xs: list[int]) -> None:
        self.a, *self.b = xs


def gen(n: int) -> Iterator[int]:
    for i in range(n):
        yield i * i


def lists(xs: list[int]) -> None:
    first, *rest = xs
    print(first, rest)
    *init, last = xs
    print(init, last)
    a, *mid, z = xs
    print(a, mid, z)
    (*every,) = xs
    print(every, every == xs)
    [p, q, *r] = xs
    print(p, q, r)


def others(t: tuple[int, ...], u: tuple[int, str, float], d: dict[str, int]) -> None:
    b, *s = t
    print(b, s)
    c2, *v2, e2 = u
    print(c2, v2, e2)
    (*k,) = d
    print(k)
    *o, q = gen(5)
    print(o, q)
    *w, z = range(3)
    print(w, z)
    q1, *q2 = (1, 2, 3)
    print(q1, q2)
    for h, *i in [(1, 2, 3), (4, 5, 6)]:
        print(h, i)
    for h2, *i2 in [[7, 8, 9], [1]]:
        print(h2, i2)
    print([j for _, *j in [[1, 2, 3], [4]]])
    x, (y, *ys) = 1, [2, 3, 4]
    print(x, y, ys)


def targets() -> None:
    p = P([1, 2, 3])
    print(p.a, p.b)
    xs = [10, 20, 30]
    xs[1], *p.b = xs
    print(xs, p.b)
    xs, *_ = [xs, [5]]
    fl: list[float] = []
    x4, *fl = 1, 2.0, 3.5
    print(x4, fl)
    rest = [0]
    n, *rest = xs
    print(n, rest)


def short(xs: list[int]) -> None:
    try:
        a, b, *c = xs
        print(a, b, c)
    except ValueError as e:
        print("ValueError", e)


def main() -> None:
    lists([1, 2, 3, 4])
    others((1, 2, 3), (1, "a", 2.5), {"a": 1, "b": 2})
    targets()
    short([])
    short([1])
    short([1, 2])
    a, *b = gen(0)
    print(a, b)


main()
