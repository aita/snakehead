# SPDX-License-Identifier: MIT
"""Sets and dicts made on the cells that dropped lists filled: a new table's unused places are empty all the same."""

import gc


def fill(n: int) -> int:
    total = 0
    for i in range(n):
        junk = [7 + i + k for k in range(4 + i % 60)]
        total += len(junk)
    return total


def tables(n: int) -> tuple[int, int, int]:
    found = 0
    held = 0
    looked = 0
    for i in range(n):
        some = {i, i + 1, i + 2}
        names = {str(i), "x"}
        by: dict[int, str] = {i: "a", i + 5: "b"}
        more = set(range(i % 40))
        found += (i + 1 in some) + ("x" in names) + (i + 5 in by) + (i + 9 in some) + (i + 9 in by)
        held += len(some) + len(names) + len(by) + len(more)
        for held_one in (more, some, set(by)):
            looked += sum([k for k in sorted(held_one)])
    return found, held, looked


def zeros(n: int) -> int:
    return sum(sum([b for b in bytearray(k)]) for k in range(n))


def main() -> None:
    for _ in range(3):
        print(fill(3000))
        gc.collect()
        print(tables(300), zeros(300))


main()
