# error: 16:16: super().m() of a method under
from functools import cache, lru_cache


class C:
    def __hash__(self) -> int:
        return 1

    @cache
    def m(self, x: int) -> int:
        return x


class D(C):
    def n(self, x: int) -> int:
        return super().m(x)


print(D().n(1))
