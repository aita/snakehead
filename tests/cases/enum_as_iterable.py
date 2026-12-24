"""An Enum's class as the iterable of a built-in: list(), sorted(), zip() and the others."""
import itertools
from enum import Enum, Flag, IntEnum, StrEnum


class Color(Enum):
    RED = 3
    GREEN = 1
    BLUE = 2
    CRIMSON = 3   # (an alias: no member of its own)


class Level(IntEnum):
    LOW = 1
    MID = 5
    HIGH = 9


class Perm(Flag):
    R = 4
    W = 2
    X = 1
    RW = 6



class Word(StrEnum):
    PEAR = "pear"
    FIG = "fig"


def pair(c: Color, n: int) -> str:
    return c.name * n


print(list(Color), tuple(Color), len(Color))
print(list(zip(Color, "abc")), list(zip(Level, Color)))
for i, c in enumerate(Color, 1):
    print(i, c, end=" ")
print(sorted(Color, key=lambda c: c.value), sorted(Level, key=lambda v: -v))
for c, n in zip(Color, [7, 8, 9]):
    print(c.name, n, end=" ")
for c in reversed(Color):
    print(c.name, end=" ")
print(list(reversed(Color)), list(enumerate(Level)))
print(list(map(lambda c: c.name.lower(), Color)), list(filter(lambda c: c.value > 1, Color)))
print(max(Color, key=lambda c: c.value), min(Color, key=lambda c: c.value))
print(len(set(Color)), Color.RED in set(Color), len(frozenset(Color)))
print([*Color], [Color.RED, *Color][1:], [*Level, Level.LOW])
print(sorted(Level), sorted(Level, reverse=True), min(Level), max(Level), sorted(Word), min(Word), max(Word))
print(sorted([Level.HIGH, Level.LOW, Level.HIGH]), max([Level.LOW, Level.MID]))
it = iter(Color)
print(next(it), next(it), next(it, None), next(it, None))
xs = [Color.BLUE]
print(xs)
members = list(Color)
members.pop()
print(members, list(Color))
print(list(Perm), len(Perm), list(zip(Perm, "xyz")))
print(list(map(pair, Color, [1, 2, 3])))
print({c: i for i, c in enumerate(Color)}, dict(zip(Color, [7, 8, 9])))
print(len(list(itertools.product(Color, Color))), len(list(itertools.combinations(Color, 2))))
print(list(itertools.chain(Color, [Color.RED])), list(itertools.islice(Level, 2)))
