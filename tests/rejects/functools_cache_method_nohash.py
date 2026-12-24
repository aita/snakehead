# error: 9:6: a cached function's parameters are its key
from functools import cache, lru_cache


class C:
    def __eq__(self, o: object) -> bool:
        return isinstance(o, C)

    @cache
    def m(self, x: int) -> int:
        return x


print(C().m(1))
