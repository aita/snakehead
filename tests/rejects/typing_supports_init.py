# error: 6:27: SupportsFloat is supported only as the whole type of a parameter of a module's function or a method (not __init__), in typed code: write int, float or int | float
from typing import SupportsFloat


class C:
    def __init__(self, x: SupportsFloat) -> None:
        self.x = float(x)


print(C(2).x)
