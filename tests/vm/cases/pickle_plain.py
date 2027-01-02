# snakehead: mode=python
"""pickle.dumps() and loads() on the VM's quick way (runtime/vm/pickle.inc) and off it: tuples, what is shared, what holds itself, objects."""
import binascii
import pickle
from dataclasses import dataclass
from typing import Any


@dataclass
class Point:
    x: int
    y: float
    name: str


@dataclass
class Group:
    points: list[Point]
    first: Point | None


class Plain:
    def __init__(self, a: int) -> None:
        self.a = a
        self.b = str(a)


def there_and_back(v: Any) -> None:
    for protocol in range(6):
        data = pickle.dumps(v, protocol)
        again = pickle.loads(data)
        print(protocol, len(data), binascii.crc32(data), pickle.dumps(again, protocol) == data)


def main() -> None:
    there_and_back((1, "a"))
    there_and_back(((), (1,), (1, 2), (1, 2, 3), (1, 2, 3, 4), ((((5,),),),)))
    there_and_back([None, True, False, 0, 255, 256, 65535, 65536, -1, -(2**31), 2**31, 2**62, -(2**63), 2**64, 10**40, -(10**40), 1.5, float("inf"), "é", "\ud800", b"", b"\xff" * 300, "x" * 300])
    there_and_back({"a": [1, 2], "b": {"c": (1, [2])}, 3: "three", None: 1.5, (1, 2): "t"})
    there_and_back(list(range(2500)))
    there_and_back({str(i): i for i in range(2300)})
    shared: list[Any] = [1]
    t = ("in", shared)
    there_and_back([shared, shared, t, t, "s", "s"])
    knot: list[Any] = []
    knot.append(knot)
    again = pickle.loads(pickle.dumps(knot))
    assert isinstance(again, list)
    print(again[0] is again)
    xs = [1, 2, 3]
    there_and_back(xs)
    there_and_back([(1, "a"), (2, "b")])
    points: list[Point] = [Point(i, i / 2, f"p{i}") for i in range(5)]
    there_and_back(points)
    there_and_back(Group(points, points[0]))
    there_and_back([Plain(3), Plain(4)])
    back = pickle.loads(pickle.dumps(Group(points, points[1])))
    assert isinstance(back, Group) and back.first is not None
    back.points[1].x = 99
    print(back.first.x, back.points[4])


main()
