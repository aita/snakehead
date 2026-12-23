# error: 10:7: f.cache_parameters of a cached
from functools import cache, lru_cache


@cache
def f(x: int) -> int:
    return x


print(f.cache_parameters())
