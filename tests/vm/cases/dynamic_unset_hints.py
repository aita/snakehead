# SPDX-License-Identifier: MIT
# snakehead: mode=python
# A local with a hint, and a def in a branch: the hint stays, also for typed code that is given the value, and a read that may come
# before the local is set tests a flag (Semantic.Unset_locals), UnboundLocalError; in a closure, NameError.
import io
from collections.abc import Callable, Iterator
from contextlib import contextmanager


def size(d: dict[str, int]) -> int:
    return len(d)


def apply(g: Callable[[int], int], x: int) -> int:
    return g(x)


def count(g: list[list[int]]) -> int:
    return len(g)


def m(x):
    match x:
        case 1:
            d: dict[str, int] = {"a": 1}
        case _:
            d: dict[str, int] = {}
    return size(d)


def c(k):
    if k:
        def g(x: int) -> int:
            return x + k
    r = 0
    if k > 1:
        r = apply(g, 3)
    return r, apply(g, 1)


def it(k):
    if k:
        def gen(z: int) -> Iterator[int]:
            yield z
            yield k
    return list(gen(2))


def cm(k):
    try:
        @contextmanager
        def held(z: int) -> Iterator[int]:
            yield z
    finally:
        pass
    if k:
        q: int = 3
        q += 1
    else:
        with held(5) as w:
            return w
    return q


def aug(k):
    if k:
        t: int = 1
    t += 1
    return t


def whiles(k):
    if k:
        t: int = 3
    out = []
    while t > 0:
        out.append(t)
        t -= 1
    return out


def gen(k):
    if k:
        t: int = 3
        yield t
    yield t


def ors(k):
    if k:
        t: str = "s"
    return k == 0 or t, (t if k else "none"), [t for _ in range(k)]


def clos(k):
    if k:
        t: int = 4

    def show():
        return t

    def deeper():
        return [lambda: t]
    r = [show, deeper()[0]]
    if k > 1:
        t = 5
    return [f() for f in r]


def later(k):
    if k:
        def g(x: int) -> int:
            return x

    def h():
        return g(3)
    return h()


def lists(k):
    with io.StringIO(""):
        g: list[list[int]] = []
        g.append([k])
    return count(g)


def forever(k):
    while True:
        def out(s, end=k):
            return s + end
        if out(1):
            break
    return out(2), out("a", "b")


def called(k):
    if k > 1:
        def n(k):
            return k + 1
    return n(2)


for fn in (m, c, it, cm, aug, whiles, ors, clos, later, lists, forever, called):
    for k in (2, 1, 0):
        try:
            print(fn.__name__, fn(k))
        except NameError as e:
            print(fn.__name__, type(e).__name__, e)
for k in (1, 0):
    try:
        print(list(gen(k)))
    except NameError as e:
        print(e)
