# error: 5:2: "override" used with a non-method
from typing import override


@override
def f(x: int) -> int:
    return x
