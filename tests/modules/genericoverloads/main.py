# SPDX-License-Identifier: MIT
"""Generic overloads (picks.py): the first that takes the arguments is the call's."""

import picks
from picks import Bag, apply, choice


def half(n: int) -> float:
    return n / 2


def main() -> None:
    print(choice("abc"), choice([1, 2]) + 1, picks.choice(["x", "y"]))
    b = Bag()
    print(b.pick("abc"), b.pick([1.5, 2.5], last=True), b.pick([b, b]).n)
    b.pick(None)
    print(apply(None, 3), apply(lambda n: "s" * n, 3), apply(half, 4))
    try:
        choice([1])
    except IndexError as e:
        print(e)


print(choice("top"), choice([True, False]))
main()
