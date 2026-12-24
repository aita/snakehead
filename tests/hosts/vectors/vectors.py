"""The CPython twin of the vectors test's host API (vectors.hpp, vectors.pyi)."""
from __future__ import annotations

_compared = 0


def comparisons() -> int:
    return _compared


class Vec:
    def __init__(self, x: float = 0.0, y: float = 0.0) -> None:
        self.x = x
        self.y = y

    # (an operator answers NotImplemented for a type its C++ does not take, so that the other operand's
    # class is asked)
    def __add__(self, other: Vec) -> Vec:
        return Vec(self.x + other.x, self.y + other.y) if isinstance(other, Vec) else NotImplemented

    def __sub__(self, other: Vec) -> Vec:
        return Vec(self.x - other.x, self.y - other.y) if isinstance(other, Vec) else NotImplemented

    def __mul__(self, other: float) -> Vec:
        return Vec(self.x * other, self.y * other) if isinstance(other, (int, float)) else NotImplemented

    def __rmul__(self, other: float) -> Vec:
        return self * other

    def __rsub__(self, other: float) -> Vec:
        return Vec(other - self.x, other - self.y) if isinstance(other, (int, float)) else NotImplemented

    def __neg__(self) -> Vec:
        return Vec(-self.x, -self.y)

    def __eq__(self, other: object) -> bool:
        global _compared
        if not isinstance(other, Vec):
            return NotImplemented
        _compared += 1
        return self.x == other.x and self.y == other.y

    def __len__(self) -> int:
        return 2

    def __getitem__(self, index: int) -> float:
        return [self.x, self.y][index]

    def dot(self, o: Vec) -> float:
        return self.x * o.x + self.y * o.y


class Marker(Vec):
    def __init__(self, id: int = 0, x: float = 0.0, y: float = 0.0) -> None:
        super().__init__(x, y)
        self.id = id


class Cell:
    def __init__(self, col: int = 0, row: int = 0) -> None:
        self.col = col
        self.row = row

    def __eq__(self, other: object) -> bool:
        if not isinstance(other, Cell):
            return NotImplemented
        return self.col == other.col and self.row == other.row

    def __hash__(self) -> int:
        return self.col * 1000 + self.row

    def __sub__(self, other: Cell) -> int:
        return abs(self.col - other.col) + abs(self.row - other.row)

    def __add__(self, other: int) -> Cell:
        if other < 0:
            raise ValueError(f"a cell plus {other}")
        return Cell(self.col + other, self.row)


class Shape:
    def __init__(self, size: float = 0.0) -> None:
        self.size = size

    def __eq__(self, other: object) -> bool:
        return self is other

    def __hash__(self) -> int:
        return 0


class Circle(Shape):
    def __eq__(self, other: object) -> bool:
        return isinstance(other, Circle) and self.size == other.size

    def __hash__(self) -> int:
        return int(self.size)


class Body:
    def __init__(self, pos: Vec | None = None) -> None:
        self._pos = pos
        self._sets = 0
        self.goal: Vec | None = None
        self.cap: float | None = None

    @property
    def pos(self) -> Vec:
        assert self._pos is not None
        return self._pos

    @pos.setter
    def pos(self, value: Vec) -> None:
        self._pos = value
        self._sets += 1

    @property
    def sets(self) -> int:
        return self._sets


class Row:
    def __init__(self) -> None:
        self._n = 3

    def __len__(self) -> int:
        return self._n

    def __getitem__(self, index: int) -> Cell:
        i = list(range(self._n))[index]
        return Cell(i, i * i)

    def resize(self, to: int) -> None:
        self._n = to


class Track:
    def __init__(self, length: float = 1.0) -> None:
        self._end = Vec(length, 0.0)

    def end(self) -> Vec:
        return self._end
