"""dict.get(k), update() and copy(), and set()/dict() from existing containers.

d.get(k) is None when the key is absent (an object type's pointer, or an int | None union for a
value), update() copies another dict's entries in, copy() makes a new dict, set(xs) makes a set
of a list, a set or a frozenset, and dict(d) copies a dict. A get() of a dict whose values are a
union needs a default (tests/rejects/dict_get_union.py)."""
from collections.abc import Iterator
from dataclasses import dataclass


@dataclass(frozen=True)
class Point:
    x: int
    y: int


class Box:
    def __init__(self, n: int) -> None:
        self.n = n


def gen(n: int) -> Iterator[int]:
    i = 0
    while i < n:
        yield i
        i += 1


def main() -> None:
    counts: dict[str, int] = {"a": 1, "b": 2}
    print(counts.get("a"), counts.get("z"))
    # keys()/values() outside a for loop: lists in insertion order (CPython's are live views)
    print(list(counts.keys()), list(counts.values()))
    missing = counts.get("z")
    if missing is None:
        print("missing")
    found = counts.get("b")
    if found is not None:
        print("found", found + 10)
    # an object value: None is the null pointer
    boxes: dict[str, Box] = {"b": Box(3)}
    box = boxes.get("b")
    if box is not None:
        print(box.n)
    print(boxes.get("q") is None)
    # a str, a tuple and a list value: a union with None
    names: dict[str, str] = {"a": "x"}
    a = names.get("a")
    if a is not None:
        print(a.upper())
    print(names.get("z") is None)
    points: dict[str, Point] = {"p": Point(1, 2)}
    p = points.get("p")
    if p is not None:
        print(p)
    print(points.get("q") is None)
    lists: dict[str, list[int]] = {"l": [1, 2]}
    l = lists.get("l")
    if l is not None:
        print(l, len(l))
    print(lists.get("m") is None)
    # update: another dict's entries, its keys in its order; an old key keeps its place
    d: dict[str, int] = {"a": 1, "b": 2}
    d.update({"b": 20, "c": 3})
    print(d)
    # copy: a new dict, which changing does not reach the old one
    e = d.copy()
    e["a"] = 100
    e["z"] = 9
    print(d, e)
    # set(xs): a list, a set (a copy), a frozenset, a tuple[T, ...] and an iterator
    xs = [3, 1, 2, 1]
    s = set(xs)
    print(sorted(s), len(s))
    xs.append(9)
    print(sorted(s), sorted(set(xs)))
    print(sorted(set(s)), sorted(set(frozenset([5, 6]))), sorted(set(tuple(xs))))
    print(sorted(set(gen(4))))
    # empty set() and dict() take their type from where they go
    empty: set[int] = set()
    ed: dict[str, int] = dict()
    print(sorted(empty), len(empty), ed, len(ed))
    # dict(d): a copy
    base: dict[str, int] = {"a": 1}
    other = dict(base)
    other["b"] = 2
    print(base, other)


if __name__ == "__main__":
    main()
