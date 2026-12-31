"""Dicts whose keys are no strs and no ints, which the VM holds as those of dynamic code: a list in a tuple stays that
list, a value of a Protocol is read by its members, and a view of one unpacks."""
from typing import Protocol


class Source[T](Protocol):
    def get(self) -> T: ...


class Queue:
    def get(self) -> int:
        return 3


def tuples() -> None:
    d: dict[float, tuple[list[int], str]] = {}
    xs = [1, 2]
    d[1.0] = (xs, "x")
    xs.append(3)
    print(xs, d[1.0], d)
    d[1.0][0].append(4)
    print(xs, d)
    e: dict[float, list[list[int]]] = {1.0: [xs]}
    xs.append(5)
    print(e, e[1.0][0] is xs)


def protocols() -> None:
    d: dict[float, Source[int]] = {1.0: Queue()}
    print(d[1.0].get(), [s.get() for s in d.values()])


def views() -> None:
    d: dict[float, int] = {1.0: 1, 2.0: 2}
    a, b = d.values()
    x, y = d
    (p, q), (r, s) = d.items()
    print(a, b, x, y, p, q, r, s)
    seen = d.values()
    print([v + 1 for v in seen], len(seen))


def changed() -> None:
    d: dict[float, int] = {1.0: 1, 2.0: 2}
    try:
        for k in d:
            d[k + 10] = 1
    except RuntimeError as e:
        print(e)
    try:
        for k in reversed(d.keys()):
            print(k)
            d[k + 100] = 1
    except RuntimeError as e:
        print(e)


tuples()
protocols()
views()
changed()
