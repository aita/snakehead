# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""A class of dynamic code with a property that has a setter, and tuples it gives."""
from typing import Any


class Box:
    def __init__(self) -> None:
        self._level: str | None = "a"
        self.stores: int = 0
        self.anything: Any = None

    @property
    def level(self) -> str | None:
        return self._level

    @level.setter
    def level(self, value: str | None) -> None:
        if value == "bad":
            raise ValueError("no such level")
        self.stores += 1
        self._level = value

    @property
    def fixed(self) -> int:
        return 5


class Loud(Box):
    @property
    def level(self) -> str | None:
        return "loud " + str(self._level)

    @level.setter
    def level(self, value: str | None) -> None:
        self.stores += 10
        self._level = value


def store(o: Any, value: Any) -> None:
    o.level = value


def by_name(o: Any, name: str, value: Any) -> None:
    setattr(o, name, value)


def row(n: int) -> Any:
    return tuple([i * i if i % 2 else str(i) for i in range(n)])


def other(n: int) -> Any:
    return [n] if n else None
