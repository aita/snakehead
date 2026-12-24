"""The type statement (PEP 695): `type Name = T`."""
from collections.abc import Callable
from dataclasses import dataclass
from typing import Literal, assert_never

type Shape = Circle | Rect
type Shapes = list[Shape]
type Number = int | float
type Mode = Literal["fast", "slow"]
type Step = Callable[[int], int]
type Table = dict[str, Pair]
type Pair = tuple[int, str]
type Same = Circle
type Maybe = Shape | None


@dataclass
class Circle:
    r: float


@dataclass
class Rect:
    w: float
    h: float


def area(s: Shape) -> float:
    match s:
        case Circle(r):
            return 3 * r * r
        case Rect(w, h):
            return w * h
        case _:
            assert_never(s)


def total(xs: Shapes) -> float:
    return sum([area(x) for x in xs], 0.0)


def speed(m: Mode) -> int:
    return 2 if m == "fast" else 1


def twice(f: Step, x: int) -> int:
    return f(f(x))


def first(m: Maybe = None) -> str:
    return "none" if m is None else f"{area(m)}"


class Held:
    def __init__(self, t: Table) -> None:
        self.t = t
        self.last: Maybe = None

    def put(self, k: str, v: Pair) -> Shapes:
        self.t[k] = v
        out: Shapes = []
        return out


def size(n: Number) -> str:
    return "int" if isinstance(n, int) else "float"


type = 3
type += 1
print(type)
c: Same = Circle(1.0)
print(total([c, Rect(2.0, 3.0)]), speed("fast"), twice(lambda x: x * 3, 2), first(), first(c))
h = Held({"a": (1, "x")})
print(h.put("b", (2, "y")), h.t, size(1), size(1.5))
