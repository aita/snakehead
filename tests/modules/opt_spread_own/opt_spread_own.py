# SPDX-License-Identifier: MIT
"""Loops over deques where a class of the program's has an __iter__ of its own, which each may be."""

from collections import deque
from collections.abc import Iterator


class Loud(deque[int]):
    def __iter__(self) -> Iterator[int]:
        print("own")
        return iter([7])


def total(d: deque[int]) -> int:
    t = 0
    for x in d:
        t += x
    for x in reversed(d):
        t = t * 10 + x
    return t


def main() -> None:
    loud = Loud()
    loud.append(1)
    loud.append(2)
    for one in loud:
        print(one)
    print(total(loud), total(deque([1, 2, 3])))


main()
