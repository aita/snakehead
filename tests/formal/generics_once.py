# Generic functions, each checked once with its type parameters abstract: a call of another (or
# of itself) by its signature with the type arguments put in, a type the slice has no rules for
# (Iterator[T]) as a parameter more, one no call instantiates, and one whose instances have no
# end where it is not called. A tuple's elements returned: the tuple's own borrow says nothing
# of them.
from collections.abc import Iterator


class P:
    def __init__(self, n: int) -> None:
        self.n = n


def pick[T](a: T, b: T, first: bool) -> T:
    return a if first else b


def wrap[T](x: T) -> list[T]:
    return [x]


def both[A, B](a: A, b: B) -> tuple[list[A], list[B]]:
    return (wrap(a), pick(wrap(b), wrap(b), True))


def swap[A, B](p: tuple[A, B]) -> tuple[B, A]:
    return (p[1], p[0])


def back[A, B](p: tuple[A, B]) -> tuple[A, B]:
    return swap(swap(p))


def head[T](xs: Iterator[T], d: T) -> T:
    for x in xs:
        return x
    return d


def heads[T](xs: list[T], d: T) -> T:
    return head(iter(xs), d)


def nth[T](xs: list[T], k: int, d: T) -> T:
    if k == 0:
        return head(iter(xs), d)
    return nth(xs, k - 1, d)


def unused[T](x: T) -> list[list[T]]:
    return wrap(wrap(x))


def deep[T](x: T, n: int) -> int:
    return 0 if n == 0 else deep([x], n - 1)


def same[T](x: T | None, d: T) -> T:
    return d if x is None else x


def second(p: tuple[P, P]) -> P:
    return p[1]


def main() -> None:
    a, b = both(1, "x")
    print(a, b, back((1, "y")), heads([2], 3), heads(["s"], "t"), nth([1.5], 2, 0.5))
    print(back((P(1), P(2)))[0].n, second((P(3), P(4))).n, same(None, 5))


main()
