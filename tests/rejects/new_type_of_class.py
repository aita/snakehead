# error: 9:18: NewType of a C is not supported yet (of int, float, str and bytes it is)
from typing import NewType


class C:
    pass


D = NewType("D", C)
x: D = D(C())
