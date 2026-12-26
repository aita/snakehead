"""A built-in type called with nothing gives its empty value, a container's with its type written too."""

from collections.abc import Callable
from dataclasses import dataclass, field


@dataclass
class Totals:
    names: list[str] = field(default_factory=list)
    count: int = field(default_factory=int)


def label(name: str = str(), n: int = int(), on: bool = bool()) -> str:
    return f"{name!r} {n} {on}"


def joined(parts: list[str]) -> str:
    out = str()
    for p in parts:
        out += p
    return out


def mean(xs: list[float]) -> float:
    total = float()
    for x in xs:
        total += x
    return total / len(xs) if xs else float()


print(repr(str()), int(), float(), bool(), bytes(), bytearray())
xs: list[int] = list()
d: dict[str, int] = dict()
s: set[int] = set()
t: tuple[int, ...] = tuple()
f: frozenset[int] = frozenset()
xs.append(1)
d["a"] = int() + 1
print(xs, d, s, t, f, len(str()), len(tuple()))
print(list[int](), dict[str, int](), set[int](), tuple[int, ...](), frozenset[int]())
ys = list[int]()
ys.append(3)
table = dict[str, list[int]]()
table["x"] = ys
seen = set[str]()
seen.add("q")
print(ys, table, seen, label(), label("b", 2, True))
print(joined(["a", "b"]), repr(joined([])), mean([1.0, 2.0]), mean([]))
print([str() for _ in range(2)], sum([[1], [2]], list[int]()), Totals())
make: Callable[[], str] = str
print(repr(make()), not bool())
