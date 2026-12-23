"""Decorators that only wrap, written into the functions they decorate (docs/design/decorators.md):
functools.wraps, constant arguments, stacks, ParamSpec with names, defaults, *args and keywords,
a result of None, and f.__name__."""

import functools
from collections.abc import Callable
from functools import wraps


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    """doc"""

    @wraps(f)
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


def add(n: int, m: int = 1) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def inner(x: int) -> int:
            total = f(x)
            for _ in range(m):
                total += n
            return total

        return inner

    return deco


def log[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    @functools.wraps(f)
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        print("call", f.__name__)
        r: R = f(*args, **kwargs)
        print("done")
        return r

    return wrapper


def shout[**P](mark: str) -> Callable[[Callable[P, str]], Callable[P, str]]:
    def deco(f: Callable[P, str]) -> Callable[P, str]:
        def wrapper(*args: P.args, **kwargs: P.kwargs) -> str:
            return f(*args, **kwargs).upper() + mark

        return wrapper

    return deco


@twice
def inc(x: int) -> int:
    return x + 1


@twice
@add(10, m=2)
def dec(x: int) -> int:
    return x - 1


@log
def area(w: int, h: int = 2, *more: int, unit: str = "cm") -> str:
    return f"{w * h + sum(more)}{unit}"


@log
@shout("!")
def greet(name: str) -> str:
    return "hi " + name


@log
def nothing() -> None:
    print("nothing")


@twice
def down(n: int) -> int:
    return 0 if n <= 0 else down(n - 1)


def main() -> None:
    print(inc(1), dec(5), down(3))
    print(area(3), area(3, 4, 5, 6, unit="m"), area(w=2, h=3))
    print(greet("bob"), greet(name="al"))
    nothing()
    g = inc
    print([g(i) for i in range(3)], list(map(inc, [5, 6])))


main()
