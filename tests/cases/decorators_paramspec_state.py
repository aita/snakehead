"""ParamSpec decorators that keep something for each function they decorate, on functions and on methods,
and other decorators that do on methods."""

from collections.abc import Callable
from functools import wraps

order: list[str] = []


def count[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    n = 0

    @wraps(f)
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        nonlocal n
        n += 1
        print(f.__name__, "call", n)
        return f(*args, **kwargs)

    return wrapper


def register[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    """registers"""
    order.append(f.__name__)
    print("registering", f.__name__)

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        return f(*args, **kwargs)

    return wrapper


def once[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    last: R | None = None

    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        nonlocal last
        if last is None:
            last = f(*args, **kwargs)
        return last

    return wrapper


def history[**P, R](
    limit: int, label: str = "h"
) -> Callable[[Callable[P, R]], Callable[P, R]]:
    def deco(f: Callable[P, R]) -> Callable[P, R]:
        results: list[R] = []
        first = f"{label}:{limit}"
        room = limit * 2

        def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
            nonlocal first

            def note(r: R) -> int:
                nonlocal room
                room -= 1
                results.append(r)
                return room

            r = f(*args, **kwargs)
            left = note(r)
            print(first, results[-limit:], left)
            first = label
            return r

        return wrapper

    return deco


@count
def add(x: int, y: int = 2, *, n: int = 0) -> int:
    return x + y + n


@register
@count
def shout(s: str) -> str:
    return s.upper()


@once
def compute(k: int) -> int:
    print("computing", k)
    return k * k


@history(2)
def half(x: float) -> float:
    return x / 2


@history(limit=1, label="names")
@count
def name(first: str, results: int) -> str:
    return first * results


@count
def nothing(n: int) -> None:
    if n > 0:
        nothing(n - 1)


def twice_at_most(f: Callable[["Shape", int], int]) -> Callable[["Shape", int], int]:
    left = 2

    def wrapper(s: "Shape", k: int) -> int:
        nonlocal left
        if left == 0:
            return -1
        left -= 1
        return f(s, k)

    return wrapper


class Shape:
    def __init__(self, side: int) -> None:
        self.side = side

    @count
    def area(self) -> int:
        return self.side * self.side

    @property
    @once
    def label(self) -> str:
        return f"side {self.side}"

    @twice_at_most
    def scale(self, k: int) -> int:
        self.side *= k
        return self.side


class Cube(Shape):
    @count
    def area(self) -> int:
        return 6 * super().area()


def main() -> None:
    print(order)
    print(add(1), add(1, y=5), add(x=2, n=10))
    print(shout("a"), shout(s="b"))
    print(compute(3), compute(4))
    print([half(x) for x in (1.0, 2.0, 3.0)])
    print(name("ab", 2), name(first="c", results=3))
    nothing(2)
    a, b = Shape(2), Cube(3)
    print(a.area(), b.area(), a.area())
    # (one for all the objects of the class, as in CPython)
    print(a.label, b.label)
    print(a.scale(2), b.scale(2), a.scale(2), a.side)


main()
