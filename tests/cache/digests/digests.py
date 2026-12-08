"""A small program whose functions use the code that lowering names from a place: a nested
function (a closure struct), a comprehension (a hidden temporary), a for/else (a `broke` flag)
and a generic class (a method). tests/cache_test.py builds it with --timings, adds a line above
its functions and checks that no function's digest changes (B6)."""
from collections.abc import Callable


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item

    def get(self) -> T:
        return self.item


def double_all(xs: list[int]) -> list[int]:
    return [x * 2 for x in xs]


def make_adder(n: int) -> Callable[[int], int]:
    def add(x: int) -> int:
        return x + n
    return add


def first_even(xs: list[int]) -> int:
    for x in xs:
        if x % 2 == 0:
            return x
    else:
        return -1


def main() -> None:
    add = make_adder(10)
    print(add(Box(3).get()), double_all([1, 2, 3]), first_even([1, 3]))


if __name__ == "__main__":
    main()
