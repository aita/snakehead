# error: 15:5: m overrides C.m, one of them
from functools import cache, lru_cache


class C:
    def __hash__(self) -> int:
        return 1

    @cache
    def m(self, x: int) -> int:
        return x


class D(C):
    def m(self, x: int) -> int:
        return 2


print(D().m(1))
