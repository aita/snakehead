"""Class defaults by the object's own class (the second review): an object whose
__init__ skipped a dataclass's reads, for a field it has not set, the class attribute CPython
3.14 finds on the object's class and then its bases, whatever the static type of the expression.
Each class below is a skipping subclass (Skip*) of one shape, its object read through a variable
of the topmost dataclass's type:
- A: a subclass dataclass overriding the default;
- B: a subclass dataclass adding a default to a field declared without one;
- a redeclaration without a default, or with a default_factory: the base's default still found;
- a redeclaration with field(init=False, default=...): that default;
- three levels, and a plain class between two dataclasses;
- C: slots=True: no class attribute (the slot descriptor takes the name), so not readable; a
  slots dataclass over a non-slots one hides the base's default, and a non-slots dataclass over a
  slots one is readable only where it declares the default again.
hasattr(), a read guarded by it, getattr() with a default and by a computed name, a read
through a Protocol, a computed hasattr(), repr(), += and a
class pattern; vars() lists only what the object set (not taken of a slots object, which Snakehead
rejects at run time)."""

from dataclasses import dataclass, field
from typing import Protocol


class HasY(Protocol):
    y: str


@dataclass
class B:
    x: int
    y: str = "d"


@dataclass
class OverrideT(B):
    y: str = "t"


class SkipOverride(OverrideT):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class NoDefault:
    x: int


@dataclass
class AddT(NoDefault):
    x: int = 5


class SkipAdd(AddT):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class Redeclare(B):
    y: str


class SkipRedeclare(Redeclare):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class Factory(B):
    y: str = field(default_factory=lambda: "f")


class SkipFactory(Factory):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class InitFalse(B):
    y: str = field(init=False, default="i")


class SkipInitFalse(InitFalse):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class Level2(OverrideT):
    z: int = 0


@dataclass
class Level3(Level2):
    y: str = "v"


class SkipLevel2(Level2):
    def __init__(self) -> None:
        self.s = 1


class SkipLevel3(Level3):
    def __init__(self) -> None:
        self.s = 1


class Plain(B):
    pass


@dataclass
class OverPlain(Plain):
    y: str = "p"


class SkipPlain(Plain):
    def __init__(self) -> None:
        self.s = 1


class SkipOverPlain(OverPlain):
    def __init__(self) -> None:
        self.s = 1


@dataclass(slots=True)
class Slots:
    x: int
    y: str = "d"


class SkipSlots(Slots):
    def __init__(self) -> None:
        self.s = 1


@dataclass(slots=True)
class SlotsOverB(B):
    z: int = 0


class SkipSlotsOverB(SlotsOverB):
    def __init__(self) -> None:
        self.s = 1


@dataclass
class OverSlots(Slots):
    z: int = 0


@dataclass
class OverSlotsAgain(Slots):
    y: str = "t"


class SkipOverSlots(OverSlots):
    def __init__(self) -> None:
        self.s = 1


class SkipOverSlotsAgain(OverSlotsAgain):
    def __init__(self) -> None:
        self.s = 1


def names_b(o: B) -> list[str]:
    out: list[str] = []
    for k, v in vars(o).items():
        out.append(k)
    return out


def shape(o: B) -> str:
    match o:
        case B(y=yy):
            return "y=" + yy
        case _:
            return "no y"


def y_of(h: HasY) -> str:
    return h.y


def show(name: str, o: B) -> None:
    y = o.y if hasattr(o, "y") else "-"
    by_name = getattr(o, ["y"][0], "?")
    print(name, hasattr(o, "y"), hasattr(o, ["y"][0]), y, getattr(o, "y", "?"), shape(o), names_b(o))
    print("  by name", by_name if isinstance(by_name, str) else "", "protocol", y_of(o) if hasattr(o, "y") else "-")


def main() -> None:
    show("override", SkipOverride())
    t: OverrideT = SkipOverride()
    print("override as T", t.y)
    a: NoDefault = SkipAdd()
    print("add", hasattr(a, "x"), a.x if hasattr(a, "x") else -1)
    show("redeclare", SkipRedeclare())
    show("factory", SkipFactory())
    show("init=False", SkipInitFalse())
    show("level2", SkipLevel2())
    show("level3", SkipLevel3())
    show("plain", SkipPlain())
    show("over plain", SkipOverPlain())
    sb: B = SkipSlotsOverB()
    print("slots over B", hasattr(sb, "y"), hasattr(sb, ["y"][0]), getattr(sb, "y", "?"), shape(sb))
    s: Slots = SkipSlots()
    print("slots", hasattr(s, "y"), hasattr(s, ["y"][0]))
    o: Slots = SkipOverSlots()
    print("over slots", hasattr(o, "y"), hasattr(o, "z"), o.z if hasattr(o, "z") else -1)
    g: Slots = SkipOverSlotsAgain()
    print("over slots again", hasattr(g, "y"), g.y if hasattr(g, "y") else "-")
    r = SkipOverride()
    r.x = 1
    print(repr(r), names_b(r))
    r.y += "!"
    print(repr(r), names_b(r))


if __name__ == "__main__":
    main()
