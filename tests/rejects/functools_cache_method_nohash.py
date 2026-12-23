# error: 6:6: a cached function's parameters are its key
from functools import cache, lru_cache


class C:
    @cache
    def m(self, x: int) -> int:
        return x


print(C().m(1))
