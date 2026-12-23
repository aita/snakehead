# error: 7:5: the overloads of f need an implementation: a def of it without @overload after them
from typing import overload


class C:
    @overload
    def f(self, x: int) -> int: ...
    @overload
    def f(self, x: str) -> str: ...


print(C())
