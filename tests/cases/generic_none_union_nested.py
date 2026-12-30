# A generic function's or method's `T | None` with T bound to a union or a class, itself and nested in another type:
# one flat union, as Python's is.
from collections.abc import Callable


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def get[T](self, x: T | None, d: T) -> T:
        if x is None:
            return d
        return x

    def first[T](self, x: T | None) -> T | None:
        return x


def pair[T](x: T | None, n: int) -> tuple[T | None, int]:
    return (x, n)


def each[T](x: T | None, f: Callable[[T | None], int]) -> list[T | None]:
    return [x, None] if f(x) > 1 else [None]


def u(n: int) -> int | str:
    if n > 1:
        return n
    return "a"


def mk(n: int) -> Node | None:
    if n > 1:
        return Node(n)
    return None


def main() -> None:
    print(pair(u(2), 1), pair(u(0), 2))
    print(Box().get(u(2), u(0)), Box().get(u(0), u(2)))
    r = Box().first(mk(3))
    print(r is None, r.v if r is not None else 0, Box().first(mk(0)) is None)
    n, k = pair(mk(2), 5)
    print(n.v if n is not None else 0, k)
    print([x is None for x in each(mk(4), lambda x: 0 if x is None else x.v)], [x is None for x in each(mk(1), lambda x: 0 if x is None else x.v)])


if __name__ == "__main__":
    main()
