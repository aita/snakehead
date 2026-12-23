# error: 5:2: a cached function's parameters are its key
from functools import cache, lru_cache


@cache
def f(x: list[int]) -> int:
    return len(x)


print(f([1]))
