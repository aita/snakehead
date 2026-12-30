# error: 5:28: TypeIs[list[str]] is not supported: no test shows the types of a container's items while the program runs (list[Any] and dict[str, Any] can be tested)
from typing import TypeIs


def f(x: object) -> TypeIs[list[str]]:
    return isinstance(x, list)
