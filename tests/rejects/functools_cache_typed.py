# error: 5:32: lru_cache(typed=True)
from functools import cache, lru_cache


@lru_cache(maxsize=None, typed=True)
def f(x: int) -> int:
    return x


print(f(1))
