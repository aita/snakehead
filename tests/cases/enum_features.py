"""Enums beyond plain members: Flag and IntFlag (combinations with | & ^ ~, `in`, truth,
names of combinations, iteration over the members of one bit), aliases, static and class
methods, properties, __str__ and __repr__. The last line makes a Flag of a value with a bit
no member has (ValueError)."""
from enum import Enum, Flag, IntFlag, auto


class Perm(Flag):
    R = auto()
    W = auto()
    X = auto()
    RW = R | W


class Mode(IntFlag):
    A = 1
    B = 2
    C = 8


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3
    CRIMSON = 1
    LIME = 2

    @staticmethod
    def parse(s: str) -> "Color":
        return Color[s.upper()]

    @classmethod
    def first(cls) -> "Color":
        for c in cls:
            return c
        return cls.RED

    @classmethod
    def count(cls) -> int:
        return len(cls)

    @property
    def warm(self) -> bool:
        return self is Color.RED

    def mix(self, other: "Color") -> str:
        return self.name + "+" + other.name


class Suit(Enum):
    HEARTS = "h"
    SPADES = "s"

    def __str__(self) -> str:
        return self.name.lower()

    def __repr__(self) -> str:
        return "Suit(" + self.value + ")"


def describe(p: Perm) -> str:
    out = ""
    for m in Perm:
        n = m.name
        if m in p:
            out += n if n is not None else "?"
    return out


def main() -> None:
    rw = Perm.R | Perm.W
    print(rw, repr(rw), rw.name, rw.value, rw == Perm.RW)
    rx = Perm.X | Perm.R
    print(rx, repr(rx), Perm.R in rx, Perm.W in rx, Perm.W not in rx)
    none = rw & Perm.X
    print(none, repr(none), none.name, bool(none), bool(rw))
    if not none:
        print("empty")
    perms = [p for p in Perm]
    print(~Perm.R, ~rw, rw ^ Perm.RW, Perm(5), Perm["RW"], perms, len(Perm))
    names = [m.name for m in Perm]
    print(describe(rx), describe(Perm.RW), names)
    flags = {Perm.R: "read", rw: "read-write"}
    print(flags[Perm.RW], Perm.R | Perm.W in flags)
    m = Mode.A | Mode.C
    print(m, repr(m), m.name, m + 1, m | 4, repr(Mode.A | 4), ~Mode.A, repr(~Mode.A), Mode(16))
    print(f"{m}", f"{rw}", m & Mode.B, int(Mode.B) * 2, Mode.B * 2)
    colors = [c for c in Color]
    crimson = Color.CRIMSON
    print(crimson, crimson is Color.RED, Color.LIME.name, Color(2), Color["CRIMSON"], len(Color), colors)
    print(Color.parse("blue"), Color.first(), Color.count(), Color.RED.warm, Color.BLUE.warm)
    print(Color.RED.mix(Color.LIME), Color.GREEN.parse("red"))
    print(Suit.HEARTS, repr(Suit.SPADES), [Suit.HEARTS, Suit.SPADES], f"{Suit.SPADES}", str(Suit.HEARTS))
    print(Perm(8))


if __name__ == "__main__":
    main()
