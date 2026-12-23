"""Decorators whose wrappers hold try statements, loops, lambdas and comprehensions; a function whose
parameters have the names of the wrapper's own variables."""

from collections.abc import Callable


def retry(times: int) -> Callable[[Callable[[str], int]], Callable[[str], int]]:
    def deco(f: Callable[[str], int]) -> Callable[[str], int]:
        def wrapper(s: str) -> int:
            last = ""
            for i in range(times):
                try:
                    return f(s)
                except ValueError as e:
                    last = str(e)
                    print("retry", i, last)
            raise RuntimeError(last)

        return wrapper

    return deco


@retry(times=2)
def parse(s: str) -> int:
    return int(s)


def timed[**P, R](f: Callable[P, R]) -> Callable[P, R]:
    def wrapper(*args: P.args, **kwargs: P.kwargs) -> R:
        names = [n for n in ("a", "b")]
        g: Callable[[int], int] = lambda k: k + len(names)
        try:
            return f(*args, **kwargs)
        finally:
            print("after", f.__name__, g(1))

    return wrapper


@timed
def total(xs: list[int], *, start: int = 0) -> int:
    return sum(xs) + start


@timed
def squares(n: int) -> list[int]:
    return [i * i for i in range(n)]


def positive(f: Callable[[int], bool]) -> Callable[[int], bool]:
    def check(x: int) -> bool:
        return x > 0 and f(x)

    return check


@positive
def even(x: int) -> bool:
    return x % 2 == 0


print(parse("12"), total([1, 2]), total([1], start=5), squares(3))
print([x for x in [-2, 1, 2] if even(x)], list(filter(even, [1, 2, 4])))
try:
    parse("x")
except RuntimeError as e:
    print("gave up", e)


@timed
def clash(args: list[int], names: str, k: int = 1, g: int = 2, f: int = 3) -> str:
    return f"{args} {names} {k} {g} {f}"


print(clash([1], "n"), clash(names="m", args=[2], f=5))
