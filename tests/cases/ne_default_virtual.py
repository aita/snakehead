"""!= through a base class whose subclass writes __ne__: the base gets object's __ne__
(not __eq__), which the subclass's overrides, so a != b calls the __ne__ of a's class, as in
CPython, whatever the static type says. A base whose __eq__ takes object, one whose __eq__
takes Any, and a __ne__ that takes object and narrows it to the base class.
"""
from typing import Any


class Base:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Base):
            return False
        return self.v == other.v


class Sub(Base):
    def __ne__(self, other: Any) -> bool:
        print("Sub.__ne__")
        if isinstance(other, Base):
            return self.v != other.v
        return True


class Plain(Base):
    pass


class AnyBase:
    def __init__(self, v: int) -> None:
        self.v = v

    def __eq__(self, other: Any) -> bool:
        if isinstance(other, AnyBase):
            return self.v == other.v
        return False


class Typed(AnyBase):
    def __ne__(self, other: object) -> bool:
        print("Typed.__ne__")
        return not isinstance(other, AnyBase) or self.v != other.v


class Deeper(Typed):
    def __ne__(self, other: object) -> bool:
        print("Deeper.__ne__")
        return True


def differ(x: Base, y: Base) -> bool:
    return x != y


def main() -> None:
    a: Base = Sub(1)
    b: Base = Base(1)
    p: Base = Plain(2)
    print(a != b, a == b, b != p, p != b, b != Base(1))
    print(differ(a, b), differ(b, b), differ(p, a))
    xs: list[AnyBase] = [Typed(1), AnyBase(1), Deeper(1)]
    for x in xs:
        print(x != AnyBase(1), x != AnyBase(3))


main()
