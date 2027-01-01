# Texts whose making runs the program's __repr__, which makes objects: what is made before is kept meanwhile.
from dataclasses import dataclass


class Shown:
    def __init__(self, x: int) -> None:
        self.x = x
        self.seen: list[str] = []

    def __repr__(self) -> str:
        self.seen.append("s" * self.x + str(self.x))
        return f"<{self.seen[-1]}:{len(self.seen)}>"

    def twice(self) -> str:
        return f"{self} {len(self.seen)} {self}"


class Named(Shown):
    def __str__(self) -> str:
        return "named " + repr(self)


@dataclass
class Three:
    a: Shown
    b: Shown
    c: Shown
    d: int = 4


def joined(a: Shown, b: Shown) -> str:
    return str(a) + str(b) + f"{a}{b}"


def both(t: Three) -> list[str]:
    return [str(t), repr(t), f"{t} {t}"]


xs: list[Shown] = [Shown(1), Named(2), Shown(3)]
print([x.twice() for x in xs])
print(joined(xs[0], xs[1]), joined(xs[1], xs[2]))
three = Three(xs[0], xs[1], xs[2])
print(both(three))
print(f"{xs} {three} {(xs[0], xs[1])} { {1: xs[2], 2: xs[0]} }")
print("%s %r %s" % (xs[1], xs[1], three), "{} {!r}".format(three, xs[0]))
