"""== on lists, dicts, sets and tuples; nested tuples and frozen dataclasses as keys; fixed-width
keys and printed containers; key=None; builtins of empty literals; a comparison chain whose later
operand needs statements; iterating and len() of a Flag value: each as CPython gives it."""
from dataclasses import dataclass
from enum import Flag, IntFlag
from typing import Final

from snakehead import f32, i16, u32, u64, u8, wrap_u64

THIRD: Final = f32(1.0 / 3.0)
NEG: Final = f32(-2.5 * 3)
SMALL: Final = i16(100 + 20)


@dataclass(frozen=True)
class Cell:
    x: int
    y: int


@dataclass(frozen=True)
class Tag:
    rank: int
    cell: Cell
    weight: int


class Color(Flag):
    BLUE = 4
    RED = 1
    GREEN = 2
    PURPLE = 5


class Perm(IntFlag):
    R = 4
    W = 2
    X = 1


class Oops(Exception):
    pass


def middle(n: int) -> int:
    print("middle", n)
    if n < 0:
        raise Oops()
    return n


def count(n: int) -> int:
    print("count", n)
    return n


def equality() -> None:
    a = [1, 2, 3]
    b = [1, 2, 3]
    print(a == b, a != b, a == [1, 2], [[1], [2]] == [[1], [2]])
    s = {3, 1, 2}
    t = {1, 2, 3}
    print(s == t, s != t, s == {1, 2}, {"a", "b"} == {"b", "a"})
    print({1: "a", 2: "b"} == {2: "b", 1: "a"}, {1: "a"} != {1: "b"})
    print((1, "a", 2.5) == (1, "a", 2.5), (1, 2) != (1, 3))
    cells = {Cell(1, 2), Cell(3, 4)}
    print(cells == {Cell(3, 4), Cell(1, 2)}, [Cell(1, 2)] == [Cell(1, 2)])
    print({0.0, 1.5} == {-0.0, 1.5})


def keys() -> None:
    grid: dict[tuple[tuple[int, int], str], int] = {}
    grid[((1, 2), "a")] = 5
    grid[((1, 2), "b")] = 6
    grid[((1, 2), "a")] += 10
    print(grid, ((1, 2), "a") in grid, ((2, 1), "a") in grid)
    seen = {(1, (2, (3, "x")))}
    print((1, (2, (3, "x"))) in seen, (1, (2, (3, "y"))) in seen)
    where: dict[Cell, str] = {Cell(0, 0): "origin"}
    where[Cell(1, 1)] = "one"
    where[Cell(0, 0)] = "zero"
    print(where[Cell(0, 0)], len(where), Cell(1, 1) in where, Cell(2, 2) in where)
    tags = {Tag(1, Cell(1, 2), 5), Tag(1, Cell(1, 2), 5), Tag(2, Cell(1, 2), 5)}
    print(len(tags), Tag(2, Cell(1, 2), 5) in tags, Tag(2, Cell(1, 3), 5) in tags)
    print(sorted([c.x for c in where]))


def fixed() -> None:
    small: dict[i16, str] = {i16(-3): "minus three", i16(7): "seven"}
    print(small[i16(-3)], i16(7) in small, small)
    big: set[u64] = {wrap_u64(-3), u64(1)}
    print(wrap_u64(-3) in big, wrap_u64(-4) in big)
    ws: list[u32] = [u32(1), u32(4000000000)]
    print(ws, [u8(255)], {u32(3): [wrap_u64(-1)]}, (u32(9), f32(0.5)))
    fs: dict[f32, int] = {f32(0.25): 1}
    print(fs[f32(0.25)], f32(0.5) in fs)
    print(THIRD, NEG, SMALL, [THIRD])


def no_key() -> None:
    xs = [3, 1, 2]
    xs.sort(key=None)
    print(xs, sorted([5, 4], key=None, reverse=True), min(xs, key=None), max([1, 9], key=None))


def empty() -> None:
    print(any([]), all([]), len([]), len({}), len(()), sum([]), any(set()), all(dict()))


def chains() -> None:
    n = 2
    print(0 < len([c for c in "abc"]) <= 3, 0 < n < len([c for c in "ab"]))
    print(5 < count(1) < count(2), 0 < count(3) < count(4) < count(1) < count(9))
    print(5 < count(1) < count(2) < count(3), 0 < count(1) < count(2) < count(3) < count(0))
    for k in [2, -1, 5]:
        try:
            print(1 < middle(k) < 3, 9 < k < middle(k))
        except Oops:
            print("oops", k)
    words = ["a", "bb"]
    print("a" < words[0] + "b" <= "ab" < max(words, key=len))


def flags() -> None:
    v = Color.BLUE | Color.RED
    print(len(v), len(Color(0)), len(Color.PURPLE), len(Color.GREEN))
    for c in v:
        print(c)
    print([c for c in Color.PURPLE | Color.GREEN])
    p = Perm.R | Perm.X | 8
    print(len(p), [m for m in p])


def main() -> None:
    equality()
    keys()
    fixed()
    no_key()
    empty()
    chains()
    flags()


if __name__ == "__main__":
    main()
