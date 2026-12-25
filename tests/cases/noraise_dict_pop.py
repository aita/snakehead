# SPDX-License-Identifier: MIT
"""A key of a dict's pop() and an element of a set's add() is an int of any size, no machine word: no OverflowError."""

from snakehead import noraise


@noraise
def taken(d: dict[int, int], k: int) -> int:
    return d.pop(k, 0)


@noraise
def added(s: set[int], k: int) -> int:
    s.add(k)
    return len(s)


def at(xs: list[int], i: int) -> int:
    try:
        return xs.pop(i)
    except OverflowError:
        return -1


def main() -> None:
    d = {2**70: 5, 1: 2}
    print(taken(d, 2**70), taken(d, 2**71), d)
    print(added({1}, 2**70), at([1, 2], 0))


main()
