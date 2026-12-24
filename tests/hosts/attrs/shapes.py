"""The CPython twin of the attrs test's host API (shapes.cppm, shapes.pyi)."""
from __future__ import annotations


class Tag:
    def __init__(self, id: int = 0) -> None:
        if id < 0:
            raise ValueError("a tag's id is not negative")
        self.id = id


class Point:
    def __init__(self, x: float = 0.0, y: float = 0.0) -> None:
        self.x = x
        self.y = y
        self.hits = 0
        self.cell = (0, 0)
        self._zoom = 1.0
        self._limit: float | None = None
        self._rank: int | None = None
        self.note: str | None = None
        self._level = 0
        self._title = ""
        self._sets = 0

    def norm2(self) -> float:
        return self.x * self.x + self.y * self.y

    @property
    def limit(self) -> float | None:
        return self._limit

    @limit.setter
    def limit(self, value: float | None) -> None:
        if value is not None and value < 0.0:
            raise ValueError("a limit below 0")
        self._limit = value

    @property
    def rank(self) -> int | None:
        return self._rank

    @rank.setter
    def rank(self, value: int | None) -> None:
        if value is not None and not -(2**63) <= value < 2**63:
            raise OverflowError("int too big to convert")
        self._rank = value

    @property
    def area(self) -> float:
        return self.x * self.y

    def width_of(self, text: str = "pt") -> int:
        return len(text.encode())

    def step(self) -> None:
        pass

    @property
    def zoom(self) -> float:
        return self._zoom

    @zoom.setter
    def zoom(self, value: float) -> None:
        if not value > 0.0:
            raise ValueError(f"zoom must be positive, got {value:f}")
        self._zoom = float(value)
        self._sets += 1

    @property
    def level(self) -> int:
        return self._level

    @level.setter
    def level(self, value: int) -> None:
        self._level = value
        self._sets += 1

    @property
    def title(self) -> str:
        return self._title

    @title.setter
    def title(self, value: str) -> None:
        self._title = value
        self._sets += 1

    @property
    def sets(self) -> int:
        return self._sets


class Labeled(Point):
    def __init__(self, tag: Tag | None = None, x: float = 0.0, y: float = 0.0) -> None:
        super().__init__(x, y)
        self.tag = tag

    def tagged(self) -> bool:
        return self.tag is not None

    @property
    def label(self) -> Tag | None:
        return self.tag

    @label.setter
    def label(self, value: Tag | None) -> None:
        self.tag = value

    def tag_id(self) -> int:
        return self.tag.id if self.tag is not None else -1


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def bump(self) -> None:
        self.n += 1

    def plus(self, k: int) -> int:
        if not -(2**63) <= k < 2**63:
            raise OverflowError("int too big to convert")
        return self.n + k


counter = Counter()


def scaled(n: int | None = None, by: int = 2) -> int | None:
    if n is not None and not -(2**63) <= n < 2**63:
        raise OverflowError("int too big to convert")
    return None if n is None else n * by


def half(x: float | None) -> float | None:
    return None if x is None else x / 2.0


def greet(name: str | None, loud: bool | None = None) -> str | None:
    if name is None:
        return None
    return "HELLO" if loud else name
