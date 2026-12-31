# snakehead: dynamic
# Typed functions, methods and constructors that take Callables, called through Anys with functions of dynamic code.
from collections.abc import Callable
from typing import Any


def twice(f: Callable[[int], int], x: int) -> int:
    return f(f(x))


def maybe(f: Callable[[str], None] | None) -> str:
    if f is None:
        return "none"
    f("called")
    return "some"


class Box:
    def __init__(self, f: Callable[[int], str]) -> None:
        self.text = f(4)

    def show(self, g: Callable[[str], str]) -> str:
        return g(self.text)


def main() -> None:
    t: Any = twice
    m: Any = maybe
    b: Any = Box
    double: Any = lambda n: n * 2
    show: Any = lambda n: f"<{n}>"
    say: Any = lambda s: print(s)
    for r in (t(double, 5), m(None), m(say)):
        if isinstance(r, (int, str)):
            print(r)
    x: Any = b(show)
    r2: Any = x.show(show)
    if isinstance(r2, str):
        print(r2)
    for bad in (3, "x"):
        try:
            t(bad, 1)
        except TypeError as err:
            print("TypeError")


main()
