"""Dataclasses made in two phases (a __post_init__ that may raise) across inheritance: the
subclass inheriting the raising __post_init__, a subclass with a __post_init__ of its own
that does not raise (made in two phases too, as its base is), an ordinary class calling such
a dataclass's __init__ through super(); and frozen dataclasses (value structs) whose
__init__ takes the fields in another order (keyword-only) or leaves one out (init=False)."""
from dataclasses import KW_ONLY, dataclass, field


class BadValue(Exception):
    def __init__(self, what: str) -> None:
        super().__init__()
        self.what = what


@dataclass
class Meter:
    name: str
    value: float
    history: list[float] = field(default_factory=list, init=False)

    def __post_init__(self) -> None:
        if self.value < 0:
            raise BadValue(self.name + " is negative")
        self.history.append(self.value)


@dataclass
class Gauge(Meter):
    unit: str = "V"


@dataclass
class Dial(Meter):
    ticks: int = 10

    def __post_init__(self) -> None:
        self.history.append(float(self.ticks))


class Panel(Gauge):
    def __init__(self, name: str, value: float) -> None:
        self.label = name.upper()
        super().__init__(name, value, "A")


@dataclass(frozen=True)
class Box:
    w: int
    _: KW_ONLY
    depth: int = 1
    h: int


@dataclass(frozen=True)
class Spot:
    x: int
    y: int
    z: int = field(default=7, init=False)


def make(name: str, value: float) -> None:
    try:
        g = Gauge(name, value)
        print(g, g.history)
    except BadValue as e:
        print("error:", e.what)


def main() -> None:
    make("v", 1.5)
    make("w", -1.0)
    d = Dial("d", -5.0, 3)
    print(d, d.history)
    try:
        p = Panel("p", 2.0)
        print(p, p.label, p.history)
        Panel("q", -2.0)
    except BadValue as e:
        print("error:", e.what)
    b = Box(2, h=3)
    print(b, Box(1, h=2, depth=5), b == Box(2, h=3, depth=1))
    s = Spot(1, 2)
    print(s, s.z, s == Spot(1, 2))


if __name__ == "__main__":
    main()
