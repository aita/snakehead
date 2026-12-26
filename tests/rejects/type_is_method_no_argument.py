# error: 6:27: a function whose result is a TypeIs[T] takes the value it tells of as its first argument
from typing import TypeIs


class C:
    def f(self) -> TypeIs[int]:
        return True
