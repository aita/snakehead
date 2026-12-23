# error: 10:20: Self type is only allowed in annotations within class definition (in an Enum's method it is not supported yet)
"""Self in an Enum's method is not supported yet."""
from enum import Enum
from typing import Self


class C(Enum):
    A = 1

    def f(self) -> Self:
        return self


print(C.A.f())
