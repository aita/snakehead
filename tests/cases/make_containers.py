# SPDX-License-Identifier: MIT
# make(T, x) of snakehead.types in typed code: a new container of the type written, ints made floats and bools ints in it; is_type(x, T) of a union
from collections import deque
from collections.abc import Iterator

from snakehead.types import is_type, make, narrow


class Box[T]:
    def __init__(self, v: T, n: int = 0) -> None:
        self.v = v
        self.n = n


def counted(n: int) -> Iterator[int]:
    for i in range(n):
        print("gives", i)
        yield i


def lists(n: int, ints: list[int]) -> None:
    print(make(list[float], [0, n]), make(list[float], ints), make(list[float], (i for i in ints)), make(list[int]))
    print(make(list[float], [*ints, n]), make(list[float], range(n)), make(list[float], [i + 1 for i in ints]), make(list[float], counted(2)))
    same = make(list[int], ints)
    same.append(9)
    print(ints, same, same is ints)
    print(make(list[str], "ab"), make(list[int | None], [1, None]), make(list[float | str], [1, "a"]), make(list[int], (True, n)))
    print(make(list[tuple[float, str]], [(0, "a")]), make(list[list[float]], [ints, [1.5], []]), make(list[list[float]], [[n], [2]]))


def others(n: int, ints: list[int]) -> None:
    d = make(dict[str, list[float]], {"a": [0, n], "b": ints})
    d["a"].append(5.0)
    print(d, make(dict[str, int]))
    pairs = [(1, 2), (3, n)]
    print(make(dict[int, float], pairs), make(dict[int, float], {1: 2}), make(dict[str, float], {"x": n}), make(dict[int, float], {i: i for i in ints}))
    print(make(set[int], [True, 5]), make(set[float], ints), make(frozenset[float], [1]), make(frozenset[int]))
    print(make(tuple[int, str], (True, "x")), make(tuple[float, ...], ints), make(tuple[float, float], (n, 1)))
    print(make(deque[float], [1]), make(deque[float]), make(deque[float], ints, 1), make(dict[str, deque[float]], {"a": [1, n]}))
    print(make(Box[float], 1.5).v, make(Box[float], v=2.5, n=2).v, make(Box[str], "s", 3).n)


def size(x: list[int] | str | None) -> int:
    if is_type(x, list[int]):
        return sum(x)
    return -1 if x is None else len(x)


def first(x: list[int] | str) -> int:
    return narrow(list[int], x)[0]


def main() -> None:
    lists(3, [1, 2])
    others(3, [1, 2])
    print(size([4, 5]), size("abc"), size(None), first([7]))
    try:
        print(first("a"))
    except TypeError as e:
        print(e)


main()
