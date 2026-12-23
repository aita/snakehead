# error: 10:6: functools.cache with another decorator
from functools import cache, lru_cache


class C:
    def __hash__(self) -> int:
        return 1

    @property
    @cache
    def m(self) -> int:
        return 1


print(C().m)
