"""Decorated methods: ParamSpec ones, ones with arguments, a stack, properties, overrides."""

from abc import ABC, abstractmethod
from collections.abc import Callable
from functools import wraps


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    @wraps(f)
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print("call", f.__name__)
        r = f(*args, **kwargs)
        print("done", f.__name__)
        return r

    return wrapper


def times(n: int) -> Callable[[Callable[["C", int], int]], Callable[["C", int], int]]:
    def deco(f: Callable[["C", int], int]) -> Callable[["C", int], int]:
        def inner(c: "C", x: int) -> int:
            t = 0
            for _ in range(n):
                t += f(c, x)
            return t + c.k

        return inner

    return deco


def note(n: str | None) -> Callable[[Callable[["C"], str]], Callable[["C"], str]]:
    def deco(f: Callable[["C"], str]) -> Callable[["C"], str]:
        def inner(self: "C") -> str:
            if n is not None:
                return n.upper() + f(self)
            return f(self)

        return inner

    return deco


class C:
    def __init__(self, k: int) -> None:
        self.k = k

    @log
    def add(self, x: int, y: int = 2, *, z: int = 3) -> int:
        return self.k + x + y + z

    @times(3)
    def m(self, x: int) -> int:
        self.k += 1
        return x + self.k

    @log
    @times(2)
    def both(self, x: int) -> int:
        return x * 10

    @property
    @note("ab")
    def name(self) -> str:
        return "c" + str(self.k)

    @times(1)
    def more(self, x: int, y: int = 7, *rest: int) -> int:
        return x + y + len(rest)

    @note(None)
    def plain(self) -> str:
        return "plain"

    @log
    def fact(self, n: int) -> int:
        return 1 if n <= 1 else n * self.fact(n - 1)

    @log
    def say(self) -> None:
        print("hi", self.k)

    @log
    def __str__(self) -> str:
        return f"C({self.k})"


class D(C):
    @log
    def add(self, x: int, y: int = 2, *, z: int = 3) -> int:
        return super().add(x, y, z=z) * 2

    def fact(self, n: int) -> int:
        return super().fact(n) + 1


class A(ABC):
    @abstractmethod
    @log
    def go(self) -> int:
        return 5


class B(A):
    @log
    def go(self) -> int:
        return super().go() + 1


def main() -> None:
    for c in [C(1), D(2)]:
        print(c.add(1), c.add(1, z=9))
        print(c.m(5), c.both(3), c.name, c.plain(), c.more(1))
        print(c.fact(3))
        c.say()
        print(c, str(c))
    print(B().go())
    print(C(1).add(y=1, x=2))


main()
