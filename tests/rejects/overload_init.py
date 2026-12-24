# error: 7:5: overloads of __init__ are not supported yet
from typing import overload


class C:
    @overload
    def __init__(self, x: int) -> None: ...
    @overload
    def __init__(self, x: str) -> None: ...
    def __init__(self, x: int | str) -> None:
        self.x = x


print(C(1).x)
