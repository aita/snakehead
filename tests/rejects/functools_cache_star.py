# error: 5:2: a cached function with *args
from functools import cache, lru_cache


@cache
def f(*xs: int) -> int:
    return len(xs)


print(f(1))
