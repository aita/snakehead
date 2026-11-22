"""Integers: snakehead::Int and where it becomes std::int64_t.

- range() counters are std::int64_t, wrapped in snakehead::Int(...) where arithmetic
  on them must be checked;
- folded constants (Final) are std::int64_t, their arithmetic folded and proven;
- // and % follow Python's floor semantics; int / int is a float;
- xs[i] in `for i in range(len(xs))` is unchecked when the loop keeps the length;
- a counter used after its loop, or assigned in it, is an ordinary snakehead::Int.
"""
from typing import Final

STEP: Final = 3
LIMIT: Final = STEP * 4 + 1


def triangle(n: int) -> int:
    total = 0
    for i in range(n):
        total += i
    return total


def mixed(n: int) -> float:
    acc = 0.0
    for i in range(1, n, 2):
        acc += i / n + float(i * STEP)
    return acc


def floors() -> None:
    for a in [-7, -1, 0, 1, 7]:
        print(a // 2, a % 3, -a // 3, a % -4)


def weighted(xs: list[int]) -> int:
    s = 0
    for i in range(len(xs)):
        s += (i + 1) * xs[i]
    return s


def last_index(xs: list[int], target: int) -> int:
    found = -1
    for i in range(len(xs)):
        if xs[i] == target:
            found = i
    return found


def countdown(n: int) -> int:
    steps = 0
    for k in range(n, 0, -1):
        steps += k % STEP
    return steps


def main() -> None:
    print(triangle(LIMIT), mixed(5), weighted([3, 1, 4, 1, 5]))
    floors()
    print(last_index([2, 7, 2, 9], 2), countdown(10), LIMIT * 2)
    k = -7
    for i in range(-2, 3):
        print(abs(i), abs(k * i), abs(-LIMIT))


if __name__ == "__main__":
    main()
