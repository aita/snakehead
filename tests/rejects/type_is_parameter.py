# error: 5:37: TypeIs[T] is not supported: what the type parameter stands for is not known while the program runs
from typing import TypeIs


def f[T](x: object, t: T) -> TypeIs[T]:
    return True
