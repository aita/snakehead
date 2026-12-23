"""Cached and decorated methods whose class and name run together the same way."""

from collections.abc import Callable
from functools import cache

import seplib


def loud[**P](f: Callable[P, str]) -> Callable[P, str]:
    def w(*args: P.args, **kwargs: P.kwargs) -> str:
        return f(*args, **kwargs) + "!"

    return w


class A(seplib.A):
    @cache
    def x(self) -> str:
        return "A.x"

    @loud
    def B_e(self) -> str:
        return "A.B_e"


class A_B(A):
    @cache
    def c(self, k: int) -> str:
        return f"A_B.c {self.n} {k}"

    @loud
    def e(self) -> str:
        return "A_B.e"


b = A_B(2)
print(b.B_c(1), b.c(1), b.x(), b.B_e(), b.e(), A_B.c.cache_info())
