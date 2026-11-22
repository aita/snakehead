"""Enums: members with int values, auto() or str values; .name and .value;
comparison by == and is; iteration in definition order; len(); dict keys and
set elements; fields of classes and dataclasses (a value one too); printing as CPython
does; IntEnum and StrEnum members as ints and strs; methods; State["NAME"]. The last line looks a member up by a value no member has (ValueError)."""
import sys
from dataclasses import dataclass
from enum import Enum, IntEnum, StrEnum, auto
from typing import Final


class State(Enum):
    """What a unit is doing."""
    IDLE = auto()
    WALKING = auto()
    ATTACKING = 10
    DEAD = auto()


class Mode(Enum):
    FAST = "fast"
    SAFE = "safe"


class Level(IntEnum):
    LOW = 1
    MID = auto()
    HIGH = 10

    def doubled(self) -> int:
        return self * 2

    def above(self, other: "Level") -> bool:
        return self > other


class Color(StrEnum):
    RED = auto()
    GREEN = "g"

    def shout(self) -> str:
        return self.upper() + "!"


class Dir(Enum):
    NORTH = 0
    EAST = 1
    SOUTH = 2
    WEST = 3

    def turned(self) -> "Dir":
        return Dir((self.value + 1) % 4)

    def opposite(self) -> "Dir":
        return self.turned().turned()

    def label(self, prefix: str = "to") -> str:
        return f"{prefix} {self.name.lower()}"


def weight(n: int) -> int:
    return n * 100


def greet(s: str) -> str:
    return "hi " + s


START: Final = State.IDLE


@dataclass
class Order:
    target: int
    mode: Mode


@dataclass(frozen=True)
class Tile:
    x: int
    kind: Mode


class Unit:
    def __init__(self, name: str) -> None:
        self.name = name
        self.state = START
        self.hp = 3

    def hit(self) -> None:
        if self.state is State.DEAD:
            return
        self.hp -= 1
        self.state = State.DEAD if self.hp == 0 else State.ATTACKING


def next_state(s: State) -> State:
    if s == State.IDLE:
        return State.WALKING
    if s is State.WALKING:
        return State.ATTACKING
    return s


def describe(s: State, m: Mode = Mode.SAFE) -> str:
    return f"{s.name}={s.value} in {m.value} mode"


def main() -> None:
    for s in State:
        print(s, repr(s), s.name, s.value)
    print(len(State), len(Mode), State.DEAD.value)
    print(next_state(State.IDLE), next_state(State.WALKING), next_state(State.DEAD))
    print(describe(State.WALKING), describe(State.DEAD, Mode.FAST))
    u = Unit("orc")
    for _ in range(4):
        u.hit()
        print(u.name, u.state, u.hp)
    counts: dict[State, int] = {}
    for s in [State.IDLE, State.DEAD, State.IDLE, State.WALKING]:
        counts[s] = counts.get(s, 0) + 1
    print(counts)
    seen = {Mode.FAST}
    print(Mode.FAST in seen, Mode.SAFE in seen, len(seen))
    print([Mode.SAFE, Mode.FAST], f"{Mode.FAST!r} {Mode.SAFE}")
    o = Order(7, Mode.FAST)
    print(o, o.mode == Mode.FAST, o.mode != Mode.SAFE)
    t = Tile(2, Mode.SAFE)
    print(t.x, t.kind, t.kind is Mode.SAFE)
    print(str(State.WALKING), State(10), Mode("safe"))
    print(Level.MID, repr(Level.MID), Level.HIGH + 1, Level.LOW == len("a"), Level.MID < Level.HIGH, weight(Level.HIGH))
    print(Level.MID.doubled(), Level.HIGH.above(Level.LOW), Level.LOW.above(Level.MID), f"{Level.HIGH}-{Level.MID:03d}")
    print(Color.RED, repr(Color.GREEN), Color.RED.value, Color.GREEN == "G".lower(), Color.RED + "dish", greet(Color.GREEN))
    print(Color.RED.shout(), Color.GREEN.upper(), len(Color.RED), f"[{Color.RED}]")
    d = Dir.WEST
    print(d.turned(), d.opposite(), d.label(), Dir.NORTH.label("go"), d.turned().label(prefix="back"))
    name = "SOUTH" if len(sys.argv) > 0 else "NORTH"
    print(Dir["EAST"], Dir[name], Level["HIGH"].value, Color[name.replace("SOUTH", "GREEN")])
    print(-Level.HIGH, +Level.MID, ~Level.LOW, abs(Level.LOW), -Level.MID * 2)
    print(State(len(sys.argv) + 2))


if __name__ == "__main__":
    main()
