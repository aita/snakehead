# SPDX-License-Identifier: MIT
"""A collection may run in a key function of sort, sorted, min and max: the elements set aside, the keys made so
far, the key function's captures and the best so far outlive it (tests/corpus_test.py --stress)."""
from __future__ import annotations

from collections.abc import Callable


class Item:
    def __init__(self, name: str, rank: int) -> None:
        self.name = name
        self.rank = rank


def junk(n: int) -> int:
    made = [str(i) + "-junk" for i in range(n)]
    return len(made)


def text_key(x: Item) -> str:
    junk(3)
    return x.name + "/" + str(x.rank)


def fresh(n: int) -> list[Item]:
    return [Item("n" + str((i * 7) % n), i) for i in range(n)]


def names(xs: list[Item]) -> str:
    return " ".join([x.name + str(x.rank) for x in xs])


def with_capture(prefix: str, n: int) -> Callable[[Item], str]:
    table = [prefix + str(i) for i in range(n)]
    return lambda x: table[x.rank % len(table)] + str(junk(2))


def raising(x: Item) -> str:
    junk(2)
    if x.rank == 5:
        raise ValueError("rank " + str(x.rank))
    return x.name + "!"


def ordered[T](xs: list[T], key: Callable[[T], str]) -> list[T]:
    return sorted(xs, key=key)


def adding(xs: list[Item]) -> str:
    def key(x: Item) -> str:
        if x.rank == 3:
            xs.append(Item("late" + str(junk(2)), 99))
        return x.name + "?"

    try:
        xs.sort(key=key)
    except ValueError as e:
        return str(e) + " " + names(xs)
    return "sorted"


def rounds(n: int) -> int:
    """Long enough that a mark is under way while the keys are computed, and the lists are used after."""
    total = 0
    for i in range(n):
        xs = fresh(40)
        xs.sort(key=text_key, reverse=i % 2 == 0)
        ys = sorted(xs, key=lambda x: (str(x.rank % 5) + "k", -x.rank))
        total += len(xs[0].name) + ys[0].rank + min(ys, key=text_key).rank + max(xs, key=text_key).rank
    return total


def main() -> None:
    xs = fresh(12)
    xs.sort(key=text_key)
    print(names(xs))
    xs.sort(key=text_key, reverse=True)
    print(names(xs))
    print(names(sorted(fresh(9), key=lambda x: (x.name[1:] + "z", x.rank))))
    print(names(sorted(fresh(9), key=with_capture("p", 4))))
    print(names(ordered(fresh(8), text_key)))
    print(sorted([5, 3, 9, 1 << 70, -(1 << 70)], key=lambda v: (v % 7) * (1 << 65) + junk(2)))
    print(min(fresh(10), key=text_key).rank, max(fresh(10), key=text_key).rank)
    print(min(fresh(10), key=with_capture("q", 3)).rank, max(["b", "aa", "c"], key=lambda s: s * 3 + str(junk(2))))
    print(min("x" + str(junk(1)), "a" + str(junk(2)), "m" + str(junk(3)), key=lambda s: s + str(junk(2))))
    print(max(Item("p" + str(junk(1)), 1), Item("q" + str(junk(1)), 2), Item("o", 3), key=text_key).name)
    ys = fresh(10)
    try:
        ys.sort(key=raising)
    except ValueError as e:
        print(e, names(ys))
    try:
        print(min(ys, key=raising).name)
    except ValueError as e:
        print("min:", e)
    print(adding(fresh(8)))
    # a sort in a key
    nested = sorted([[3, 1, 2], [9, 8], [0]], key=lambda v: "".join([str(i) for i in sorted(v, key=lambda i: str(i) + str(junk(1)))]))
    print(nested)
    print(rounds(60))


if __name__ == "__main__":
    main()
