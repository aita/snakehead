"""Reflection's step 2, typed containers: reflect.get_list() and reflect.get_dict() read a field
declared list[T] or dict[K, V] (or that | None), exactly, as the object's own container."""
from dataclasses import dataclass, field
from enum import Enum
from typing import Any

from snakehead import reflect


class Color(Enum):
    RED = 1
    BLUE = 2


@dataclass
class Point:
    x: int = 0


@dataclass
class Bag:
    xs: list[int] = field(default_factory=list)
    names: dict[str, float] = field(default_factory=dict)
    anys: list[Any] = field(default_factory=list)
    points: list[Point] = field(default_factory=list)
    colors: list[Color] = field(default_factory=list)
    counts: dict[int, str] = field(default_factory=dict)
    maybe: list[str] | None = None
    n: int = 0
    loose: Any = None


def read_all(b: Bag, name: str) -> None:
    try:
        print(name, reflect.get_list(b, name, int))
    except (TypeError, AttributeError) as e:
        print(name, type(e).__name__, e)


b = Bag()
xs = reflect.get_list(b, "xs", int)
xs.append(3)
xs.append(4)
print(b.xs)
d = reflect.get_dict(b, "names", str, float)
d["a"] = 1.5
print(b.names)
a: list[Any] = reflect.get_list(b, "anys", Any)
a.append("s")
print(len(b.anys))
ps = reflect.get_list(b, "points", Point)
ps.append(Point(7))
print(b.points[0].x)
cs = reflect.get_list(b, "colors", Color)
cs.append(Color.BLUE)
print(b.colors)
c = reflect.get_dict(b, "counts", int, str)
c[2] = "two"
print(b.counts)
b.loose = [1]
for name in ["xs", "n", "maybe", "nope", "names", "colors", "loose", "__dict__"]:
    read_all(b, name)
b.maybe = ["q"]
m = reflect.get_list(b, "maybe", str)
m.append("r")
print(b.maybe)
try:
    print(reflect.get_dict(b, "names", str, int))
except TypeError as e:
    print(e)
try:
    print(reflect.get_dict(b, "names", int, float))
except TypeError as e:
    print(e)
try:
    print(len(reflect.get_list(b, "points", Bag)))
except TypeError as e:
    print(e)
