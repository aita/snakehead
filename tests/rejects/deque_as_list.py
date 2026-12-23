# error: 10:11: expected list[int], got deque[int]
from collections import deque


def total(xs: list[int]) -> int:
    return sum(xs)


def main() -> None:
    total(deque([1]))


main()
