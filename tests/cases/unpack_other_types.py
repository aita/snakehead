# SPDX-License-Identifier: MIT
"""Unpacking into names whose type is wider than the value's: each is assigned as a statement of its
own assigns it (`a, b = b, a` where a is an int | None that a test made an int)."""


def f(a: int | None, b: int | None) -> None:
    if a is not None:
        a, b = b, a
    print(a, b)
    if a is not None and b is not None:
        (a, b), c = (b, a), a
        print(a, b, c)


class A:
    pass


class B(A):
    pass


def g(p: A) -> A:
    if isinstance(p, B):
        p, q = A(), p
        print(type(q).__name__)
    return p


f(1, None)
f(None, 2)
f(1, 2)
print(type(g(A())).__name__, type(g(B())).__name__)


def h(s: str | int, x: float, xs: list[tuple[int, str]]) -> None:
    n = 5
    if isinstance(s, int):
        n, s = s, "was int"
    print(n, s)
    x, n = n, 7
    print(x > 1, n)
    s, t = xs[0]
    print(s, t)
    s, (n, x) = "k", (n + 1, 2)
    print(s, n, x == 2.0)
    if isinstance(s, str):
        s, n = len(s), n
        print(s, n)


h(3, 1.5, [(8, "e")])
h("z", 1.5, [(8, "e")])
o: int | None = None
w: int | None = 3
if w is not None:
    o, w = w, o
print(o, w)
