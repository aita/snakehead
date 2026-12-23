"""Cached functions another module calls."""

from dataclasses import dataclass
from functools import cache, lru_cache


@cache
def square(x: int, name: str = "n") -> int:
    print("square", x, name)
    return x * x


@lru_cache(maxsize=1)
def _private(x: int) -> int:
    print("private", x)
    return x


def through(x: int) -> int:
    return _private(x) + square(x)


@dataclass(frozen=True)
class Shape:
    n: int

    @cache
    def area(self, k: int = 1) -> int:
        print("area", self.n, k)
        return self.n * k
