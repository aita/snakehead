# error: 7:10: functools.cache on a method of a class inside
from functools import cache, lru_cache


def f() -> int:
    class C:
        @cache
        def m(self, x: int) -> int:
            return x

    return C().m(1)


print(f())
