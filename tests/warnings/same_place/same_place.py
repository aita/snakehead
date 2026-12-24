"""Two modules with a recursive function at the same place: each has its warning. A constant power above every int with
a fraction has none; a yield in a match statement's case, inside a with, is inside it."""
from collections.abc import Iterator
from contextlib import nullcontext

import far
import near


def each(n: int) -> Iterator[int]:
    match n:
        case 0:
            pass
        case _:
            with nullcontext(n) as m:
                yield m


def main(x: float) -> None:
    print(near.down(3), far.down(4), x**1e30, x**2.0)
    print(list(each(2)))


if __name__ == "__main__":
    main(0.5)
