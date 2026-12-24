# What a function changes and allocates (theories/Effects.v): the compiler's side-effect levels and
# its word that a function allocates nothing (which @noalloc reads), checked. An __init__ is pure:
# what it writes to is its own object.
from dataclasses import dataclass

from snakehead.pragma import noalloc


class Gauge:
    def __init__(self, level: int) -> None:
        self.level = 0
        self.peak = 0
        if level > 0:
            self.level = level
            self.peak = level

    def set(self, level: int) -> None:
        self.level = level

    def above(self, level: int) -> bool:
        return self.level > level


@dataclass
class Span:
    lo: int
    hi: int


def empty(s: Span) -> bool:
    return s.lo >= s.hi


def made(level: int) -> bool:
    return Gauge(level).above(3)


def listed(level: int) -> list[int]:
    return [level, level]


def text(level: int) -> str:
    return f"<{level}>"


def shown(level: int) -> None:
    print(text(level))


@noalloc
def framed(level: int) -> bool:
    s = Span(level, 10)
    return empty(s)


@noalloc
def reset(g: Gauge) -> None:
    g.set(0)


def same[T: (int, str)](a: T, b: T) -> T:
    return a + b


g = Gauge(5)
reset(g)
shown(g.level)
print(made(4), made(2), framed(3), framed(30), listed(2), same("a", "b"), same(1, 2))
