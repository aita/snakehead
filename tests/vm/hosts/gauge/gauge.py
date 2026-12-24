"""The CPython twin of gauge.hpp: what the host does, in Python, so that CPython runs meter.py."""


class Dial:
    def __init__(self, level: float = 0.0, armed: bool = False) -> None:
        self.level = level
        self.ticks = 0
        self.armed = armed
        self._limit = 10.0

    def scaled(self, by: float) -> float:
        return self.level * by

    def tick(self, n: int) -> None:
        self.ticks += n

    def label(self, prefix: str) -> str:
        return prefix + ("+" if self.armed else "-")

    @property
    def limit(self) -> float:
        return self._limit

    @limit.setter
    def limit(self, value: float) -> None:
        if not value > 0.0:
            raise ValueError("limit must be positive")
        self._limit = value

    @property
    def over(self) -> bool:
        return self.level > self._limit


class Panel:
    def __init__(self) -> None:
        self.size = 0
        self._main: Dial | None = None

    def attach(self, d: Dial) -> None:
        self._main = d
        self.size += 1

    def dial(self) -> Dial | None:
        return self._main


class Plate:
    def __init__(self, name: str = "", number: int = 0) -> None:
        self._text = f"{name}-{number}"

    def text(self) -> str:
        return self._text


def make_dial(level: float) -> Dial:
    return Dial(level, True)


def sum_levels(a: Dial, b: Dial) -> float:
    return a.level + b.level
