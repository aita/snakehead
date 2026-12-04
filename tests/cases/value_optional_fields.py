"""A field `T | None` of a value struct T (a frozen dataclass of values) holds T or None.

It was typed before the classes were known to be value structs, as a null pointer: the C++ did
not compile. Now it is a union, as a parameter or a local of that type is.
"""

from dataclasses import dataclass


@dataclass(frozen=True)
class Reg:
    num: int


@dataclass(frozen=True)
class Mem:
    base: Reg | None
    disp: int

    def with_base(self, base: Reg | None) -> "Mem":
        return Mem(base, self.disp)


@dataclass
class Slot:
    reg: Reg | None = None


def describe(m: Mem) -> str:
    if m.base is None:
        return "no base"
    return "base " + str(m.base.num)


def main() -> None:
    m = Mem(Reg(3), 8)
    print(m.disp)
    n = Mem(None, 4)
    print(n.base is None, m.base is None, m.base is not None)
    print(m)
    print(n)
    print(describe(m), describe(n), describe(n.with_base(Reg(5))), describe(m.with_base(None)))
    print(m == Mem(Reg(3), 8), m == n)
    s = Slot()
    print(s, s.reg is None)
    s.reg = Reg(7)
    print(s)


if __name__ == "__main__":
    main()
