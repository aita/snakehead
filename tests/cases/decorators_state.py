"""Decorators evaluated from the top down and applied from the bottom up, one that gives back its
function, a counter (nonlocal), and decorators of nested functions that are locals or closures."""

from collections.abc import Callable

seen: list[str] = []


def note(tag: str) -> Callable[[Callable[[int], int]], Callable[[int], int]]:
    seen.append("make " + tag)

    def deco(f: Callable[[int], int]) -> Callable[[int], int]:
        seen.append("apply " + tag)
        return f

    return deco


def counted(f: Callable[[int], int]) -> Callable[[int], int]:
    calls = 0

    def wrapper(x: int) -> int:
        nonlocal calls
        calls += 1
        return f(x) * 100 + calls

    return wrapper


@note("a")
@note("b")
def one(x: int) -> int:
    return x


@counted
def two(x: int) -> int:
    return x


def outer(k: int) -> int:
    def scaled(f: Callable[[int], int]) -> Callable[[int], int]:
        def wrapper(x: int) -> int:
            return f(x) * k

        return wrapper

    @scaled
    @counted
    def inner(x: int) -> int:
        return x + k

    return inner(1) + inner(2)


def main() -> None:
    print(seen, one(3), two(1), two(1), outer(3))


if __name__ == "__main__":
    main()
