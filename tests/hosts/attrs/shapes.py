"""The CPython twin of the attrs test's host API (shapes.cppm, shapes.pyi)."""
from __future__ import annotations


class Tag:
    def __init__(self, id: int = 0) -> None:
        self.id = id


class Point:
    def __init__(self, x: float = 0.0, y: float = 0.0) -> None:
        self.x = x
        self.y = y
        self.hits = 0
        self.cell = (0, 0)

    def norm2(self) -> float:
        return self.x * self.x + self.y * self.y

    @property
    def area(self) -> float:
        return self.x * self.y

    def width_of(self, text: str = "pt") -> int:
        return len(text.encode())

    def step(self) -> None:
        pass


class Labeled(Point):
    def __init__(self, tag: Tag | None = None, x: float = 0.0, y: float = 0.0) -> None:
        super().__init__(x, y)
        self.tag = tag

    def tagged(self) -> bool:
        return self.tag is not None

    @property
    def label(self) -> Tag | None:
        return self.tag

    def tag_id(self) -> int:
        return self.tag.id if self.tag is not None else -1


class Counter:
    def __init__(self) -> None:
        self.n = 0

    def bump(self) -> None:
        self.n += 1


counter = Counter()
