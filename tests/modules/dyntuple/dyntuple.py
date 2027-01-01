# SPDX-License-Identifier: MIT
# snakehead: mode=python
# An object of a typed module's NamedTuple in dynamic code: a tuple too
import ntm
from ntm import N


def t(f):
    try:
        print(f())
    except Exception as e:
        print(type(e).__name__, e)


def un(n):
    a, b = n
    return (b, a)


def star(*a):
    return a


def main():
    n = [ntm.mk()][0]
    m = [ntm.mk()][0]
    for f in (lambda: n, lambda: str(n), lambda: [n], lambda: n.a, lambda: n[0], lambda: n[-1], lambda: n[2], lambda: n[0:1], lambda: n["a"],
              lambda: len(n), lambda: list(n), lambda: tuple(n), lambda: un(n), lambda: star(*n), lambda: [x for x in n]):
        t(f)
    for f in (lambda: n == m, lambda: n == (1, "b"), lambda: (1, "b") == n, lambda: n != m, lambda: n != (1, "b"), lambda: n == [1, "b"],
              lambda: n < (2, "a"), lambda: (0,) < n, lambda: n < m, lambda: n <= m, lambda: max(n, (0, 5)), lambda: n < 3,
              lambda: hash(n) == hash((1, "b")), lambda: {n: 1}[(1, "b")], lambda: {(1, "b"): 2}[n], lambda: {n, m, (1, "b")},
              lambda: (1, "b") in [n], lambda: [n].index((1, "b")), lambda: [(1, "b")].count(n), lambda: [n] == [(1, "b")], lambda: (n,) == ((1, "b"),)):
        t(f)
    for f in (lambda: n + (3,), lambda: (3,) + n, lambda: n + m, lambda: n * 2, lambda: 2 * n, lambda: n + [1], lambda: [1] + list(n),
              lambda: 1 in n, lambda: "z" in n, lambda: isinstance(n, tuple), lambda: isinstance(n, N), lambda: isinstance(n, (int, tuple)), lambda: isinstance((1, "b"), N),
              lambda: isinstance(n, list), lambda: isinstance(n, object)):
        t(f)
    for f in (lambda: n._asdict(), lambda: n._replace(a=5), lambda: n._replace(), lambda: n._replace(z=5), lambda: n._fields, lambda: n.index("b"), lambda: n.count(1),
              lambda: n.nope, lambda: n.nope(), lambda: "%d %s" % n, lambda: f"{n}", lambda: f"{n!r:>20}", lambda: "{0} {1}".format(n, 1), lambda: bool(n), lambda: not n,
              lambda: type(n).__name__, lambda: type(n) is N, lambda: type(n) is tuple, lambda: sorted([N(2, "a"), n]), lambda: sum((n, n), ()),
              lambda: dict([n]), lambda: list(zip(n, n)), lambda: list(enumerate(n)), lambda: list(reversed(n)), lambda: next(iter(n)), lambda: min(n[:1]),
              lambda: getattr(n, "a"), lambda: getattr(n, "zz", 7), lambda: hasattr(n, "_fields"), lambda: n.__len__(),
              lambda: any(n), lambda: n is n, lambda: [*n, *n], lambda: (*n, 0), lambda: ntm.take(n), lambda: ntm.pair(n), lambda: ntm.anys(n), lambda: n | {}, lambda: -n):
        t(f)
    try:
        n.a = 3
    except AttributeError as e:
        print("AttributeError")
    try:
        n[0] = 3
    except TypeError as e:
        print(e)
    try:
        del n[0]
    except TypeError as e:
        print(e)
    for i, x in enumerate(n):
        print(i, x)
    k = n
    k += (1,)
    print(k, n)


main()
