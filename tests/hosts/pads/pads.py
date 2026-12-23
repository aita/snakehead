"""The CPython twin of the pads test's host API (pads.hpp, pads.pyi)."""
from __future__ import annotations


class Pad:
    def __init__(self, id: int = 0, x: float = 0.0) -> None:
        self.id = id
        self.x = x


class Pads:
    def __init__(self) -> None:
        self._all: list[Pad] = []

    def __len__(self) -> int:
        return len(self._all)

    def __getitem__(self, index: int) -> Pad:
        return self._all[index]

    def plug(self, p: Pad) -> None:
        self._all.append(p)

    def unplug(self) -> None:
        self._all.pop()


class NamedPads(Pads):
    def total(self) -> int:
        return sum(p.id for p in self._all)


class Slots:
    def __init__(self, n: int = 0) -> None:
        self._n = n

    def __len__(self) -> int:
        return self._n

    def __getitem__(self, index: int) -> Pad:
        i = range(self._n)[index] if -self._n <= index < self._n else [0][self._n + 1]
        return Pad(i, i * 0.5)


class Names:
    def __len__(self) -> int:
        return 3

    def __getitem__(self, index: int) -> str:
        return ["left", "right", "start"][index]


class Axes:
    def __init__(self) -> None:
        self.broken = -1

    def __len__(self) -> int:
        return 4

    def __getitem__(self, index: int) -> float:
        value = [0.0, 0.25, 0.5, 0.75][index]
        if index == self.broken:
            raise ValueError(f"axis {index} is broken")
        return value

    def break_at(self, i: int) -> None:
        self.broken = i


class Seats:
    def __init__(self) -> None:
        self._first: Pad | None = None

    def __len__(self) -> int:
        return 2

    def __getitem__(self, index: int) -> Pad | None:
        return [self._first, None][index]

    def sit(self, p: Pad) -> None:
        self._first = p


class Odd:
    def __len__(self) -> int:
        return -1


class Plain:
    def len(self) -> int:
        return 7

    def at(self, i: int) -> int:
        return i * 10
