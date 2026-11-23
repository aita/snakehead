# error: 10:9: the generic function ident needs a function type here
from collections.abc import Callable


def ident[T](x: T) -> T:
    return x


def main() -> None:
    f = ident
    g: Callable[[int], int] = f
    print(g(1))
