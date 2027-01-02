# SPDX-License-Identifier: MIT
# snakehead: mode=python
# What is done with a None that came where a hint of dynamic code says another type: CPython's own error, or its value.
from typing import Callable


def num(i: int) -> int | None:
    return i if i > 0 else None


def tried(f: Callable[[], object]) -> None:
    try:
        print("gives", f())
    except (TypeError, AttributeError) as e:
        print(type(e).__name__, e)


def f(a: int, b: int) -> int:
    return a * b


def s(a: str) -> str:
    return a.upper()


def ix(xs: list[int], i: int) -> int:
    return xs[i]


def it(xs: list[int]) -> int:
    t = 0
    for x in xs:
        t += x
    return t


def lst(i: int) -> list[int] | None:
    return [1, 2] if i else None


def cmp(a: int, b: int) -> bool:
    return a < b


def cond(a: int) -> str:
    return "t" if a else "f"


def fmt(a: float, b: str) -> str:
    return f"{a}:{b}:{a!r}"


def word(i: int) -> str | None:
    return "w" if i else None


def fl(i: int) -> float | None:
    return 1.5 if i else None


def cat(a: str, b: str) -> str:
    return a + b


def neg(a: int) -> int:
    return -a


def rng(a: int) -> int:
    return len(range(a))


def call(f: Callable[[], int]) -> int:
    return f()


def mk(i: int) -> Callable[[], int] | None:
    return (lambda: 4) if i else None


for i in (0, 1):
    tried(lambda: f(num(i), 2))
    tried(lambda: f(2, num(i)))
    tried(lambda: s(word(i)))
    tried(lambda: ix(lst(i), 0))
    tried(lambda: ix([5, 6], num(i)))
    tried(lambda: it(lst(i)))
    tried(lambda: cmp(num(i), 3))
    tried(lambda: cmp(3, num(i)))
    tried(lambda: cond(num(i)))
    tried(lambda: fmt(fl(i), word(i)))
    tried(lambda: cat(word(i), "x"))
    tried(lambda: cat("x", word(i)))
    tried(lambda: neg(num(i)))
    tried(lambda: rng(num(i)))
    tried(lambda: call(mk(i)))
