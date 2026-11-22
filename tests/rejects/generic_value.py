# error: 10:31: the generic function ident can only be called here: as a value it is not supported yet
from collections.abc import Callable


def ident[T](x: T) -> T:
    return x


def main() -> None:
    f: Callable[[int], int] = ident
    print(f(1))
