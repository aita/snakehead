# error: 6:25: an Any value must be narrowed before iterating it
from typing import Any


def g(x: Any) -> None:
    print(list(map(str, x)))
