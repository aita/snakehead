"""SPEC.md 4.3 rows 5, 8 and 8a where CPython may answer otherwise (cpython-may-diff): tuples holding
floats sorted, or compared as min/max keys; NamedTuples and ordered dataclasses with float fields;
list index/count/remove of floats, a tuple's index/count and `in` of a dict's values;
dicts of floats compared; a float raised to a power in place. Floats alone sorted are CPython's
order (row 9), and a dataclass's __eq__ compares field by field as CPython 3.13+ does: no
warning."""
from dataclasses import dataclass
from typing import NamedTuple


class Vec(NamedTuple):
    x: float
    y: float


@dataclass(order=True)
class Item:
    w: float
    n: int


@dataclass
class Plain:
    w: float


class Box:
    def __init__(self) -> None:
        self.v = 2.0


def either(a: list[float] | str, b: list[float] | str) -> bool:
    return a == b


def main() -> None:
    ps = [(1.0, 2), (0.5, 1)]
    ps.sort()
    ps.sort(key=lambda p: (p[1], p[0]))
    print(sorted(ps), sorted(ps, key=lambda p: (p[0], p[1])), min(ps), max(ps))
    print(min(ps, key=lambda p: (p[1], p[0])), max((1.0, 2), (0.5, 1), key=lambda p: p))
    fs = [2.0, 1.0]
    fs.sort()
    print(sorted(fs), min(fs), fs.index(1.0), fs.count(2.0))
    fs.remove(2.0)
    a = Vec(1.0, 2.0)
    print(a == Vec(1.0, 2.0), a < Vec(1.0, 3.0))
    print(Item(1.0, 1) < Item(1.0, 2), Plain(1.0) == Plain(1.0))
    d = {"a": 1.0}
    print(d == {"a": 1.0})
    x = 2.0
    x **= 0.5
    b = Box()
    b.v **= 1.5
    fs[0] **= 0.5
    print(x, b.v, fs)
    t: tuple[float, ...] = (1.0, 2.0)
    print(t.index(2.0), t.count(1.0), 1.0 in d.values())
    print(either([1.0], "a"))


if __name__ == "__main__":
    main()
