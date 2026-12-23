"""The frames of decorated functions: the wrapper's under its own name and lines, then the
function's; the last exception is uncaught."""

from collections.abc import Callable


def guard(f: Callable[[int], int]) -> Callable[[int], int]:
    def checked(x: int) -> int:
        if x < 0:
            raise ValueError("negative")
        return f(x)

    return checked


def kept(f: Callable[[int], int]) -> Callable[[int], int]:
    n = [0]

    def remembered(x: int) -> int:
        n[0] += 1
        return f(x)

    return remembered


@guard
def root(x: int) -> int:
    if x > 100:
        raise KeyError(x)
    return x


@kept
@guard
def other(x: int) -> int:
    return 10 // x


def show(f: Callable[[int], int], x: int) -> None:
    try:
        print(f(x))
    except (ValueError, KeyError) as e:
        print(type(e).__name__, e)


show(root, 3)
show(root, -1)
show(root, 200)
print(other(5))
print(other(0))
