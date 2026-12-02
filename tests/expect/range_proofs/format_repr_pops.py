# expect: IndexError: list index out of range
# expect-cpython: IndexError
# expect-line: 21
"""Kept by the range proofs (R1): an f-string of a list whose items' __repr__ pops."""


class Holder:
    def __init__(self, items: list[int]) -> None:
        self.items = items

    def __repr__(self) -> str:
        self.items.pop()
        return "h"


def f(xs: list[int]) -> int:
    hs = [Holder(xs)]
    total = 0
    for i in range(len(xs)):
        s = f"{hs}"
        total += xs[i] + len(s)  # raises
    return total


def main() -> None:
    print(f([1, 2, 3]))


if __name__ == "__main__":
    main()
