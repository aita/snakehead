# SPDX-License-Identifier: MIT
"""Fields of several words of objects that threads share (docs/design/threads-gc.md section 16): a reader sees the words of one store, whatever
their number and wherever they lie, and what they refer to is there; a class of two words is held by value, one of three is not."""
import threading
from dataclasses import dataclass


class Vec:
    def __init__(self, x: float, y: float) -> None:
        self.x = x
        self.y = y


class Three:
    def __init__(self, x: float, y: float, z: float) -> None:
        self.x = x
        self.y = y
        self.z = z


@dataclass(frozen=True)
class Four:
    a: int
    b: int
    c: int
    d: int


class Base:
    def __init__(self) -> None:
        self.flag = True
        self.first = (0, 0)

    def turn(self) -> None:
        self.flag = not self.flag


class Body(Base):
    """Fields at odd and at even places, under a class with a method of its own."""

    def __init__(self) -> None:
        super().__init__()
        self.count = 0
        self.pos = Vec(0.0, 0.0)
        self.odd = 1
        self.vel = Vec(0.0, 0.0)
        self.far = Three(0.0, 1.0, 2.0)
        self.named: tuple[str, int] = ("0", 0)
        self.four = Four(0, 1, 2, 3)
        self.either: tuple[int, int] | None = None
        self.mixed: int | str = 0
        self.big: tuple[int, int] = (10**30, -(10**30))

    def turn(self) -> None:
        self.odd += 2


BODIES = [Body() for _ in range(8)]
WRONG: list[str] = []
STOP = threading.Event()


def write(sign: int, rounds: int) -> None:
    for i in range(rounds):
        n = sign * i
        b = BODIES[i % 8]
        b.pos = Vec(float(n), -float(n))
        b.vel = Vec(b.pos.x, float(sign))
        b.far = Three(float(n), float(n) + 1.0, float(n) + 2.0)
        b.first = (n, -n)
        b.named = (str(n), n)
        b.four = Four(n, n + 1, n + 2, n + 3)
        b.either = None if i % 5 == 0 else (n, n)
        b.mixed = str(n) if i % 2 == 0 else n
        b.big = (10**30 + n, -(10**30) - n)
        b.turn()


def read() -> None:
    while not STOP.is_set():
        for b in BODIES:
            p = b.pos
            if p.x != -p.y:
                WRONG.append("pos")
            t = b.far
            if t.y != t.x + 1.0 or t.z != t.x + 2.0:
                WRONG.append("far")
            k, m = b.first
            if k != -m:
                WRONG.append("first")
            s, v = b.named
            if s != str(v):
                WRONG.append("named")
            f = b.four
            if f.b != f.a + 1 or f.c != f.a + 2 or f.d != f.a + 3:
                WRONG.append("four")
            e = b.either
            if e is not None and e[0] != e[1]:
                WRONG.append("either")
            x = b.mixed
            if isinstance(x, str) and x != str(int(x)):
                WRONG.append("mixed")
            g, h = b.big
            if g != -h:
                WRONG.append("big")


def main() -> None:
    readers = [threading.Thread(target=read) for _ in range(2)]
    writers = [threading.Thread(target=write, args=(sign, 6000)) for sign in (1, -1)]
    for t in readers + writers:
        t.start()
    for t in writers:
        t.join()
    STOP.set()
    for t in readers:
        t.join()
    write(1, 16)   # (one thread again)
    last = BODIES[7]
    print(last.pos.x, last.far.z, last.first, last.named, last.four, last.either, last.mixed, last.big, last.vel.y)
    print(sorted(set(WRONG)))


main()
