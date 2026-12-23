# error: 6:6: functools.cache on a method
from functools import cache, lru_cache


class C:
    @cache
    def m(self, x: int) -> int:
        return x


print(C().m(1))
