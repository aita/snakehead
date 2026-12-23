"""A class A whose method B_c is cached, for a class A_B with a method c."""

from functools import cache


class A:
    def __init__(self, n: int) -> None:
        self.n = n

    def __hash__(self) -> int:
        return self.n

    def __eq__(self, o: object) -> bool:
        return isinstance(o, A) and o.n == self.n

    @cache
    def B_c(self, k: int) -> str:
        return f"A.B_c {self.n} {k}"

    def B_d(self) -> str:
        return "A.B_d"
