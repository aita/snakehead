# error: 15:7: no overload of C.f takes (float)
from typing import overload


class C:
    @overload
    def f(self, x: int) -> int: ...
    @overload
    def f(self, x: str) -> str: ...
    def f(self, x: int | str) -> int | str:
        return x


c = C()
print(c.f(1.5))
