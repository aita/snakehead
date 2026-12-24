# error: 8:16: Static methods cannot use Self type
"""mypy: Static methods cannot use Self type."""
from typing import Self


class A:
    @staticmethod
    def f() -> Self:
        return A()


A.f()
