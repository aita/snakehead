# error: 5:2: @final cannot be used with non-method functions
from typing import final


@final
def f(x: int) -> int:
    return x
