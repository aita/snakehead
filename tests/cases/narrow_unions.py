"""snakehead.narrow over unions and class hierarchies (C6 review): a union of classes with
methods, a class that is a union member's subclass or base, an upcast (always one), an Optional
of a subclass narrowed to its base (TypeError only for None), and a bool narrowed to int."""
from snakehead.types import narrow


class Base:
    def name(self) -> str:
        return "base"


class A(Base):
    def name(self) -> str:
        return "a"


class B(Base):
    def name(self) -> str:
        return "b"


class C(A):
    pass


def pick_a(x: A | B) -> str:
    return narrow(A, x).name()


def pick_a3(x: A | int | None) -> str:
    return narrow(A, x).name()


def up(x: C) -> str:
    return narrow(A, x).name()


def to_base(x: A | None) -> str:
    return narrow(Base, x).name()


def down(x: Base | int) -> str:
    return narrow(A, x).name()


def widen(x: A | int) -> str:
    return narrow(Base, x).name()


def report(f: str) -> None:
    print("TypeError:", f)


def main() -> None:
    print(pick_a(A()), pick_a(C()))
    try:
        pick_a(B())
    except TypeError as e:
        report(str(e))
    print(pick_a3(A()))
    vs: list[A | int | None] = [3, None]
    for v in vs:
        try:
            pick_a3(v)
        except TypeError as e:
            report(str(e))
    print(up(C()))
    print(to_base(A()), to_base(C()))
    try:
        to_base(None)
    except TypeError as e:
        report(str(e))
    print(down(A()), down(C()))
    ws: list[Base | int] = [B(), 5]
    for w in ws:
        try:
            down(w)
        except TypeError as e:
            report(str(e))
    print(widen(A()))
    try:
        widen(7)
    except TypeError as e:
        report(str(e))
    flag = True
    print(narrow(int, flag) + 1)


main()
