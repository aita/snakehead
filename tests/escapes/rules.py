"""Escape analysis rules: which objects live in their function's frame.
rules.txt is the expected `snakehead check --report=escapes` output."""
from dataclasses import dataclass
from typing import Callable, Iterator


@dataclass
class Box:
    n: int


@dataclass
class Big:
    a0: float
    a1: float
    a2: float
    a3: float
    a4: float
    a5: float
    a6: float
    a7: float
    a8: float
    a9: float
    b0: float
    b1: float
    b2: float
    b3: float
    b4: float
    b5: float
    b6: float
    b7: float
    b8: float
    b9: float
    c0: float
    c1: float
    c2: float
    c3: float
    c4: float
    c5: float
    c6: float
    c7: float
    c8: float
    c9: float
    d0: float
    d1: float
    d2: float
    d3: float
    d4: float
    d5: float
    d6: float
    d7: float
    d8: float
    d9: float
    e0: float
    e1: float
    e2: float
    e3: float
    e4: float
    e5: float
    e6: float
    e7: float
    e8: float
    e9: float
    f0: float
    f1: float
    f2: float
    f3: float
    f4: float
    f5: float
    f6: float
    f7: float
    f8: float
    f9: float
    g0: float
    g1: float
    g2: float
    g3: float


class Boom(Exception):
    pass


class Registered:
    def __init__(self, registry: list["Registered"]) -> None:
        self.n = 1
        registry.append(self)


class Holder:
    def __init__(self) -> None:
        self.kept: Box | None = None

    def keep(self, b: Box) -> None:
        self.kept = b

    def peek(self, b: Box) -> int:
        return b.n


def read(b: Box) -> int:
    return b.n


def bump(b: Box) -> None:
    b.n += 1


def identity(b: Box) -> Box:
    return b


def frames(k: int) -> int:
    a = Box(k)                     # frame: only read
    bump(a)                        # a borrowed parameter
    t = read(Box(2))               # frame: a temporary argument
    print(Box(3))                  # frame: printing borrows
    total = 0
    for i in range(3):
        c = Box(i)                 # frame: in a loop, held only by c
        total += read(c)
    return a.n + t + total


def heaps(h: Holder) -> Box:
    r = Box(1)                     # heap: returned
    s = Box(2)
    h.keep(s)                      # heap: Holder.keep keeps it
    xs = [Box(3)]                  # heap: stored in a list literal
    best = Box(0)
    for i in range(3):
        c = Box(i)                 # heap: best holds it too
        if i > 1:
            best = c
    f: Callable[[], int] = lambda: s.n
    print(len(xs), best.n, f(), identity(Box(4)).n)   # identity returns it: kept
    big = Big(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0,
              0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0)
    print(big.g3, Registered([]).n)  # heap: too big; its __init__ keeps self
    return r


def gen(n: int) -> Iterator[int]:
    b = Box(n)                     # heap: in a generator
    yield b.n


def fails() -> None:
    raise Boom()                   # heap: an exception


def main() -> None:
    print(frames(1), heaps(Holder()).n, Holder().peek(Box(5)))
    for g in gen(2):
        print(g)
    try:
        fails()
    except Boom:
        print("boom")


if __name__ == "__main__":
    main()
