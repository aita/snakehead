"""Names of functools and of the built-ins that a cached function's module uses for its own."""

import functools
from functools import cache, lru_cache, wraps


@lru_cache(maxsize=2)
def f(len: int, int_: str = "a") -> int:
    return len * 2


@cache
def h(x: str) -> int:
    return len(x)


def len(x: str) -> int:
    return -1


def g(cache: dict[int, int], k: int) -> int:
    return cache[k]


def local() -> int:
    lru_cache = [1, 2, 3]
    wraps = [cache for cache in lru_cache]
    return sum(cache * 2 for cache in wraps) + lru_cache[0]


class C:
    def __init__(self, cache: int) -> None:
        self.cache = cache


print(f(1), f(2), f(3), f(1), f.cache_info(), h("abc"), h("abc"))
print(g({1: 5}, 1), C(4).cache, local())
print(f.cache_info().currsize)
