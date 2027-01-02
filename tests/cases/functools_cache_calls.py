"""Recursion depth, tracebacks and exceptions of cached functions."""

from collections.abc import Callable
from enum import Enum
from functools import cache, lru_cache


class Color(Enum):
    RED = 1
    BLUE = 2


@cache
def deep(n: int) -> int:
    return 0 if n == 0 else 1 + deep(n - 1)


@lru_cache(None)
def pick(c: Color, xs: tuple[int, str], flag: bool = False) -> list[int]:
    print("pick", c.name, xs, flag)
    return [xs[0]]


@lru_cache(maxsize=1)
def again(n: int) -> int:
    print("again", n)
    return n if n == 0 else again(n - 1) + 1


@cache
def maybe(s: str | None, k: int | None = None) -> str | None:
    print("maybe", s, k)
    return s


@cache
def now() -> int:
    print("now")
    return 7


def apply(f: Callable[[int], int], n: int) -> int:
    return f(n) + f(n)


def main() -> None:
    print(deep(150))  # (a deep one: functools_cache_depth.py)
    a = pick(Color.RED, (1, "x"))
    a.append(5)
    print(
        pick(Color.RED, (1, "x")),
        pick(Color.BLUE, (1, "x"), flag=True),
        pick(Color.RED, (1, "x"), False),
    )
    print(again(3), again(3), again.cache_info())
    print(maybe(None), maybe(None), maybe("a", 1), maybe("a", k=1), maybe("a", 1))
    print(now(), now(), now.cache_info())
    print(apply(again, 2), again.cache_info())
    again.cache_clear()
    print(again.cache_info())


@cache
def fail(n: int) -> int:
    if n == 0:
        raise KeyError("zero")
    return fail(n - 1)


main()
try:
    deep.cache_clear()
    deep(1_000_000)  # (more than any stack holds: a release build needs some 130 bytes a call)
except RecursionError as e:
    print("RecursionError", e)
fail(2)
