"""Reflection's step 2, properties by name: getattr() and hasattr() run the getter (a
subclass's override too), an AttributeError it raises is hasattr()'s False and getattr()'s
default, another goes on; setattr() of a read-only property is CPython's AttributeError, and
reflect.get()/set() say it is not a field."""
from dataclasses import dataclass
from typing import Any

from snakehead import reflect


@dataclass
class Rect:
    w: float
    h: float

    @property
    def area(self) -> float:
        return self.w * self.h

    @property
    def broken(self) -> int:
        raise AttributeError("no broken")

    @property
    def bad(self) -> int:
        raise ValueError("bad getter")

    @property
    def nums(self) -> list[int]:
        return [1, 2]


class Square(Rect):
    def __init__(self, s: float) -> None:
        super().__init__(s, s)

    @property
    def area(self) -> float:
        return 100.0


def show(o: Rect, n: str) -> None:
    try:
        v = getattr(o, n)
        if isinstance(v, float):
            print(n, "=", v)
        else:
            print(n, "is something")
    except AttributeError as e:
        print(n, "AttributeError", e)
    except ValueError as e:
        print(n, "ValueError", e)
    try:
        print("has", n, hasattr(o, n))
    except ValueError as e:
        print("has", n, "ValueError", e)
    d: Any = "dflt"
    try:
        w = getattr(o, n, d)
        print("or", n, isinstance(w, str))
    except ValueError as e:
        print("or", n, "ValueError", e)


for o in [Rect(2.0, 3.0), Square(4.0)]:
    for n in ["area", "broken", "bad", "w"]:
        show(o, n)
r = Rect(1.0, 1.0)


def write(o: Rect, n: str) -> None:
    try:
        setattr(o, n, 3.0)
    except AttributeError as e:
        print(e)


write(r, "area")
try:
    reflect.set(r, "area", 3.0)
except (AttributeError, TypeError) as e:
    print(type(e).__name__, e)
try:
    reflect.get(r, "area", float)
except (AttributeError, TypeError) as e:
    print(type(e).__name__, e)
print([f.name for f in reflect.fields(r)])
for k, v in vars(r).items():
    print(k)
