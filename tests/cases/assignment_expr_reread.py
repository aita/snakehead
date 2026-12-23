# SPDX-License-Identifier: MIT
"""Assignment expressions whose name the forms around them read again: match, comprehensions, a
property set through a call."""


def g(x: int) -> str:
    match x:
        case _ if (x := x + 5) > 9:
            return f"big {x}"
        case 1:
            return f"one {x}"
        case k if (k := k + 1) == 3:
            return f"three {k} {x}"
        case _:
            return f"other {x}"


def t(x: int) -> str:
    match (x, (x := 2)):
        case (1, z):
            return f"a {z} {x}"
        case (z, w):
            return f"b {z} {w} {x}"


def comps(xs: list[int]) -> None:
    x, n = 0, 0
    print([(n := v) + n for v in xs], n)
    print([x + (x := v) + x for v in xs if (x := x + 1) > 0], x)
    print([v for v in xs if (xs := [9]) or v], xs)
    print([[(x := x + a) for a in xs] + [x] for _ in range(2)], x)
    print({(n := v): (x := n) + n for v in xs}, x + (x := 1) + n)


class P:
    def __init__(self, v: int) -> None:
        self._v = v

    @property
    def v(self) -> int:
        return self._v

    @v.setter
    def v(self, z: int) -> None:
        print("set", self._v, z)
        self._v = z


def make(k: int) -> P:
    print("make", k)
    return P(k)


def num(k: int) -> int:
    print("num", k)
    return k


print([g(k) for k in (0, 1, 2, 3, 5)], t(1), t(3))
comps([1, 2, 3])
make(1).v = num(2)
make(3).v += num(4)


class Holder:
    kinds = "h"

    def __init__(self, n: int) -> None:
        self.n = n
        self.items = [n, n + 1, n + 2]
        self.box = P(n)


def texts() -> None:
    x = 1
    print(
        "{} {}".format(x, (x := 4)),
        "{0} {k} {0}".format(x, k=(x := 5)),
        "{:{}}|".format(x, (x := 6)),
    )
    w = 6
    print("%*d|" % (w, (w := 5)), "%.*f|" % (w, (w := 2) / 3), "%s %s" % (w, (w := 1)))
    s = "abcdef"
    print(s[len(s := "ab") :], s)
    print(s[(x := 1) :] + s[x - 1 : x], s[x], s.replace(s, (s := "z") + s) + s)
    b = b"abcd"
    print(b[len(b := b"xy") :], b)
    xs = [1, 2, 3]
    print(xs[len(xs := [7]) :], xs[:] + (xs := []) + xs)


def stores() -> None:
    a = P(1)
    old = a
    a.v = (a := P(2)).v
    print(old.v, a.v)
    a.v += (a := P(7)).v
    print(a.v)
    h = Holder(1)
    first = h
    h.n += (h := Holder(3)).n + 5
    print(first.n, h.n)
    h.box.v = (h := Holder(4)).n
    print(h.box.v)
    i = 0
    xs = [10, 20, 30]
    xs[i] += (i := 2)
    xs[i] = (i := 1)
    xs[i], xs[i - 1] = i, (i := 2)
    print(xs, i)
    h.items[i] += (i := 0) + len(h.items)
    print(h.items, i)
    d = {1: 1, 2: 2}
    d[i + 1] += (i := 1)
    d[i] = (i := 2)
    print(d, d.setdefault(i, (i := 3)), d.get(i, i))
    n = 0
    for v in range(i, (i := 5)):
        n += v
    print(n, i)


texts()
stores()
