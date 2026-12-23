"""The program's own decorators as values: what they run at the def, the state they keep (a cache),
decorators with arguments, a stack of them, a generic one, and recursion through the decorated
name."""

from collections.abc import Callable


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    print("twice")

    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


def repeat(n: int) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    print("repeat", n)

    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        def wrapper(x: int) -> int:
            for _ in range(n):
                x = f(x)
            return x

        return wrapper

    return deco


def memo(f: Callable[[int], int]) -> Callable[[int], int]:
    cache: dict[int, int] = {}

    def wrapper(n: int) -> int:
        if n not in cache:
            cache[n] = f(n)
        return cache[n]

    return wrapper


@twice
@repeat(3)
def inc(x: int) -> int:
    return x + 1


@memo
def fib(n: int) -> int:
    return n if n < 2 else fib(n - 1) + fib(n - 2)


def log[R](f: Callable[[int], R]) -> Callable[[int], R]:
    def wrapper(x: int) -> R:
        print("call", x)
        return f(x)

    return wrapper


@log
def s(x: int) -> str:
    return str(x) * 2


def main() -> None:
    print(inc(1), fib(40), s(4))


main()
