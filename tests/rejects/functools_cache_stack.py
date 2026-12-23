# error: 5:2: functools.cache with another
from functools import cache, lru_cache


@cache
@cache
def f(x: int) -> int:
    return x


print(f(1))
