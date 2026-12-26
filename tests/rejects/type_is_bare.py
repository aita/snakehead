# error: 5:21: TypeIs needs the type it tells of: TypeIs[T]
from typing import TypeIs


def f(x: object) -> TypeIs:
    return True
