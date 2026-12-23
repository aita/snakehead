# error: 6:6: functools.cache on a nested
from functools import cache, lru_cache


def g() -> int:
    @cache
    def f(x: int) -> int:
        return x

    return f(1)


print(g())
