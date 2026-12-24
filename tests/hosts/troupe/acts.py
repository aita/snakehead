"""The classes of the troupe test, which the host makes and calls by name."""
from dataclasses import dataclass
from enum import Enum

from circus import Act

print("acts is imported")
MADE: list[str] = []


class Tempo(Enum):
    SLOW = 1
    FAST = 2


@dataclass
class Prop:
    name: str
    weight: float = 1.5
    _secret: int = 7

    @property
    def label(self) -> str:
        return f"{self.name} ({self.weight})"

    def heavier(self, by: float = 1.0, *more: float) -> "Prop":
        return Prop(self.name, self.weight + by + sum(more, 0.0))


class Juggler(Act):
    def __init__(self, name: str, balls: int = 3) -> None:
        super().__init__(1.0)
        self.name = name
        self.balls = balls
        self.prop: Prop | None = None
        self.seen: dict[int, int] = {}
        MADE.append(name)

    def update(self, dt: float) -> None:
        self.at += dt * self.balls
        if self.balls > 5:
            raise ValueError(f"{self.name} drops {self.balls} balls")

    def give(self, prop: Prop, count: int = 1) -> int:
        self.prop = prop
        self.balls += count
        return self.balls

    def tempo(self) -> Tempo:
        return Tempo.FAST if self.balls > 3 else Tempo.SLOW

    def _hidden(self) -> int:
        return 0


class Star(Juggler):
    """Its update() is Juggler's; it has an on_end() of its own."""

    def on_end(self) -> None:
        print(self.name, "bows")


class Box[T]:
    def __init__(self, item: T) -> None:
        self.item = item


class _Stagehand:
    pass
