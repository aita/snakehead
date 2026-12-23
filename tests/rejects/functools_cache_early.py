# error: 5:1: f is defined only later
from functools import cache, lru_cache


print(f(1))


@cache
def f(x: int) -> int:
    return x
