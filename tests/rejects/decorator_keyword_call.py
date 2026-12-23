# error: 18:13: x is a positional-only parameter: pass it by position
from collections.abc import Callable


def twice(f: Callable[[int], int]) -> Callable[[int], int]:
    def wrapper(x: int) -> int:
        return f(f(x))

    return wrapper


@twice
def f(x: int) -> int:
    return x


def main() -> None:
    print(f(x=1))
