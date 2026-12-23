# error: 8:20: lru_cache's maxsize
from functools import cache, lru_cache


N = 3


@lru_cache(maxsize=N)
def f(x: int) -> int:
    return x


print(f(1))
