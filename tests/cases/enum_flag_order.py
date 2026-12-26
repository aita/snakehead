# The names of a Flag value's text are its single-bit members in the order they are defined, as CPython's (Lib/enum.py:
# _iter_member_by_def_ where that is not ascending, else by bit, which is then the same order): str(), repr(), .name,
# a loop over a value, and an IntFlag's bits that no member has.
from enum import Flag, IntFlag, auto


class Down(Flag):
    R = 4
    W = 2
    X = 1
    RW = 6
    NONE = 0


class Mixed(Flag):
    B = 2
    D = 8
    A = 1
    C = 4
    AA = 1


class Up(Flag):
    A = auto()
    B = auto()
    C = auto()


class Bits(IntFlag):
    HIGH = 16
    LOW = 1
    MID = 4


def down() -> None:
    v = Down.X | Down.R
    print(v, repr(v), v.name, f"{v}", v.value)
    print(Down(7), repr(Down(7)), Down(3), Down(5), Down(6), Down.RW, Down(0), repr(Down.R & Down.W))
    print(~Down.R, repr(~Down.X), Down.RW ^ Down.R, Down.RW | Down.X, len(Down), Down.R in v, Down.W in v)
    for m in Down(7):
        print(m, m.name, m.value)
    for m in Down:
        print(m)


def mixed() -> None:
    v = Mixed(15)
    print(v, repr(v), v.name, Mixed(3), Mixed(12), Mixed.AA, ~Mixed.D, len(Mixed))
    for m in v:
        print(m)


def up() -> None:
    v = Up.C | Up.A
    print(v, repr(v), Up(7), ~Up.B, len(Up))
    for m in Up(7):
        print(m)


def bits() -> None:
    v = Bits.MID | Bits.HIGH
    print(repr(v), int(v), v.name)
    print(repr(Bits(1 | 16 | 8)), repr(Bits(64 | 4 | 16)), repr(Bits(8)), repr(~Bits.LOW), repr(Bits.LOW | 2), Bits(21))
    for m in Bits(1 | 4 | 16 | 32):
        print(repr(m))


def main() -> None:
    down()
    mixed()
    up()
    bits()


main()
