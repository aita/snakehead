"""match statements in the flow of a program: a subject with effects evaluated once, a field of
self as the subject, captures that stay bound after the match (and are bound even where the
guard then fails, as CPython binds them), a match in a loop with break and continue, a match in
a generator, nested matches, a str subject, an IntEnum, and a union narrowed case by case."""
from dataclasses import dataclass
from enum import Enum, IntEnum
from typing import Iterator


class Level(IntEnum):
    LOW = 1
    HIGH = 2


class State(Enum):
    IDLE = 1
    RUNNING = 2
    DONE = 3


@dataclass
class Move:
    dx: int
    dy: int


@dataclass
class Say:
    text: str


@dataclass
class Quit:
    code: int


def next_value(n: int) -> int:
    print("evaluating", n)
    return n * 10


class Machine:
    def __init__(self) -> None:
        self.state = State.IDLE
        self.steps = 0

    def step(self) -> str:
        match self.state:
            case State.IDLE:
                self.state = State.RUNNING
                return "start"
            case State.RUNNING if self.steps < 2:
                self.steps += 1
                return f"run {self.steps}"
            case State.RUNNING:
                self.state = State.DONE
                return "finish"
            case State.DONE:
                return "done"


def guard_binds(n: int) -> int:
    k = -1
    match n:
        case k if k > 100:
            return 0
        case _:
            pass
    return k


def evaluated_once(n: int) -> str:
    match next_value(n):
        case 10:
            return "ten"
        case 20:
            return "twenty"
        case other:
            return f"other {other}"


def run(commands: list[Move | Say | Quit]) -> tuple[int, int, int]:
    x = 0
    y = 0
    code = 0
    for c in commands:
        match c:
            case Move(dx=0, dy=0):
                continue
            case Move(dx, dy):
                x += dx
                y += dy
            case Say(text) if text == "":
                print("(silence)")
            case Say(text):
                print("say", text)
            case Quit(code=code):
                break
    return (x, y, code)


def tokens(words: list[str]) -> Iterator[str]:
    for w in words:
        match w:
            case "+" | "-":
                yield "op " + w
            case "(" | ")":
                yield "paren"
            case _ if w.isdigit():
                yield "number " + w
            case _:
                yield "name " + w


def nested(v: int | str | None, w: int | None) -> str:
    match v:
        case int(n) if n > 0:
            match w:
                case None:
                    return f"positive {n}, no w"
                case m:
                    return f"positive {n}, w {m}"
        case int():
            return "not positive"
        case str(s):
            return "text " + s
        case None:
            return "none"


def level(lv: Level) -> str:
    match lv:
        case Level.LOW:
            return "low"
        case Level.HIGH:
            return "high"


def main() -> None:
    m = Machine()
    for _ in range(6):
        print(m.step())
    print(guard_binds(7), guard_binds(700))
    print(evaluated_once(1), evaluated_once(2), evaluated_once(3))
    print(run([Move(1, 2), Move(0, 0), Say(""), Say("hi"), Move(3, 3), Quit(4), Move(100, 100)]))
    print(run([Move(1, 1)]))
    out: list[str] = []
    for t in tokens(["(", "a", "+", "12", ")", "-"]):
        out.append(t)
    print(out)
    print(nested(5, None), nested(5, 6), nested(-1, None), nested("x", 1), nested(None, None))
    print(level(Level.LOW), level(Level.HIGH))


if __name__ == "__main__":
    main()
