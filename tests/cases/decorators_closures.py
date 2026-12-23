"""Closures in the wrappers of a decorator on several functions: each function has its own."""

from collections.abc import Callable


def wrap[**P, R](fn: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        g: Callable[[], R] = lambda: fn(*args, **kwargs)
        return g()

    return w


def kept[**P, R](fn: Callable[P, R]) -> Callable[P, R]:
    def w(*args: P.args, **kwargs: P.kwargs) -> R:
        xs = []

        def add() -> None:
            xs.append(fn(*args, **kwargs))

        add()
        add()
        print(len(xs), xs[0])
        return xs[1]

    return w


def scaled(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def w(x: int) -> int:
            def inner(y: int) -> int:
                return f(y) * n

            g: Callable[[int], int] = lambda q: q + n
            return inner(x) + g(0)

        return w

    return deco


def ordered(f: Callable[[int], int]) -> Callable[[int], int]:
    def w(x: int) -> int:
        print(sorted([3, 1, 2, x], key=lambda q: f(q)))
        return f(x)

    return w


@wrap
def one(x: int) -> int:
    return x


@wrap
def two(s: str, k: int = 3) -> str:
    return s * k


@wrap
def bad(x: float) -> float:
    if x > 1:
        raise ValueError(x)
    return x


@kept
def three(x: int) -> int:
    return x + 1


@kept
def four(s: str) -> str:
    return s + "!"


@scaled(1)
def a(x: int) -> int:
    return x


@scaled(100)
def b(x: int) -> int:
    return x


@ordered
def up(x: int) -> int:
    return x


@ordered
def down(x: int) -> int:
    return -x


print(one(5), two("ab"), one(6))
print(three(1), four("a"))
print(a(1), b(1))
print(up(5), down(5))
bad(0.5)
bad(2.0)
