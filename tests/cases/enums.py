"""Enums: members with int values, auto() or str values; .name and .value;
comparison by == and is; iteration in definition order; len(); dict keys and
set elements; fields of classes and dataclasses (a value one too); printing as CPython
does. The last line looks a member up by a value no member has (ValueError)."""
import sys
from dataclasses import dataclass
from enum import Enum, auto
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
    print(State(len(sys.argv) + 2))


if __name__ == "__main__":
    main()
