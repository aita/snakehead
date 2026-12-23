# error: 9:5: functools.cache is supported only as
from functools import cache, lru_cache


def f(x: int) -> int:
    return x


g = cache(f)
print(g(1))
