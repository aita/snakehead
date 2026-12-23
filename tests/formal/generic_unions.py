# Generic functions with a union of a type parameter (T | None, Callable[[], T] | None), each
# checked once: where an instance's union is another type than the generic one's with T's type
# put in (T a class, or a union itself), the union is a parameter more, and a member read from
# it an opaque part.
from collections.abc import Callable


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def same[T](x: T | None, d: T) -> T:
    if x is None:
        return d
    return x


def outer[T](x: T | None, d: T) -> T:
    return same(x, d)


class Lazy[T]:
    def __init__(self, make: Callable[[], T] | None, x: T) -> None:
        self.make = make
        self.x = x

    def get(self) -> T:
        make = self.make
        if make is not None:
            self.x = make()
        return self.x


def seven() -> int:
    return 7


def eight() -> int:
    return 8


def maybe(n: int) -> int | str | None:
    if n == 0:
        return None
    return n if n > 1 else "one"


def main() -> None:
    p = P(1)
    print(outer(None, p).n, outer(p, P(2)).n, outer(None, 3), same(maybe(0), "d"), same(maybe(2), "d"))
    print(Lazy(seven, 1).get(), Lazy(eight, 1).get(), Lazy(None, 1).get(), Lazy(lambda: P(4), p).get().n)


main()
