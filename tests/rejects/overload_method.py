# error: 5:6: overloaded methods are not supported yet (overloaded module functions are)
from typing import overload

class C:
    @overload
    def f(self, x: int) -> int: ...
    @overload
    def f(self, x: str) -> str: ...
    def f(self, x: int | str) -> int | str:
        return x
