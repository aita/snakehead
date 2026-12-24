# error: 15:5: the overloaded method C.f as a value is not supported yet: call it
from typing import overload


class C:
    @overload
    def f(self, x: int) -> int: ...
    @overload
    def f(self, x: str) -> str: ...
    def f(self, x: int | str) -> int | str:
        return x


c = C()
g = c.f
