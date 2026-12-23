"""match, isinstance, hasattr and op= on objects of classes deriving from Box[int]."""
from dataclasses import dataclass


@dataclass
class Box[T]:
    x: T


class IntBox(Box[int]):
    def twice(self) -> int:
        return self.x * 2


class Big(IntBox):
    pass


def f(b: Box[int] | None) -> str:
    match b:
        case Big():
            return "big"
        case IntBox(x=3):
            return "three"
        case IntBox() as i:
            return "int " + str(i.twice())
        case Box(x):
            return "box " + str(x)
        case None:
            return "none"


def g(i: IntBox) -> int:
    match i:
        case Box(x=v):
            return v


print(f(Big(1)), f(IntBox(3)), f(IntBox(4)), f(Box(5)), f(None), g(IntBox(6)))
b: Box[int] = IntBox(8)
b.x += 1
b.x //= 2
half = Box(7.5)
half.x //= 2
print(half.x, isinstance(b, IntBox), isinstance(b, Big), type(b) is IntBox)
print(hasattr(b, "twice"), getattr(b, "x"), b.x, [type(k).__name__ for k in [b, Box(1), Big(2)]])
