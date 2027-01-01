# recursion through function values: each must still raise RecursionError, not overflow the stack
from __future__ import annotations
from collections.abc import Callable
from dataclasses import dataclass


def each(xs: list[int], f: Callable[[int], None]) -> None:
    for x in xs:
        f(x)


def twice(xs: list[int], f: Callable[[int], None]) -> None:
    each(xs, f)
    each(xs, f)


def a(n: int) -> None:                      # a -> twice -> each -> closure -> a
    twice([n], lambda k: a(k + 1))


def named(n: int) -> None:                  # by a function's name
    each([n], named)


def apply(f: Callable[[int], None], n: int) -> None:
    f(n)


def b(n: int) -> None:                      # a closure that calls through what it captured
    def inner(k: int) -> None:
        apply(c, k)
    apply(inner, n)


def c(n: int) -> None:
    b(n + 1)


@dataclass
class Box:
    f: Callable[[int], None]


def stored(box: Box, n: int) -> None:       # through a field
    apply(box.f, n + 1)


def choose(n: int, f: Callable[[int], None] | None) -> None:
    if f is not None:
        f(n)
    else:
        choose(n, lambda k: choose(k, None))


def replaced(f: Callable[[int], None], n: int) -> None:   # the parameter assigned
    def again(k: int) -> None:
        replaced(f, k + 1)
    f = again
    f(n)


def wrap(f: Callable[[int], None], n: int) -> None:       # a captured parameter
    def go(k: int) -> None:
        f(k)
    apply(go, n)


def d(n: int) -> None:
    wrap(lambda k: d(k + 1), n)


def deep(name: str, f: Callable[[int], None]) -> None:
    try:
        f(0)
        print(name, "ended")
    except RecursionError:
        print(name, "RecursionError")


def none(n: int) -> None:
    pass


def run() -> None:
    deep("a", a)
    deep("named", named)
    deep("b", b)
    box = Box(none)
    box.f = lambda n: stored(box, n)
    deep("stored", box.f)
    deep("choose", lambda n: choose(n, None))
    deep("replaced", lambda n: replaced(none, n))
    deep("d", d)


run()
