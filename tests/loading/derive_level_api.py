# SPDX-License-Identifier: MIT
"""Classes whose properties with setters, static and class methods a loaded module's have their own of (plugins/derive_level.py)."""


class Knob:
    def __init__(self, v: float = 0.0) -> None:
        self._v = v

    @property
    def value(self) -> float:
        return self._v

    @value.setter
    def value(self, v: float) -> None:
        self._v = v

    @staticmethod
    def unit() -> str:
        return "mm"

    @classmethod
    def make(cls, v: float) -> "Knob":
        return cls(v)

    @classmethod
    def label(cls) -> str:
        return "knob"

    def text(self) -> str:
        return f"{self.value}{self.unit()} {self.label()}"


def turn(k: Knob, v: float) -> float:
    k.value = v
    k.value += 1
    return k.value


def text(k: Knob) -> str:
    return f"{k.value}{k.unit()} {k.label()} {k.text()}"




class Unit:
    """All of it by class."""
    scale = 1

    def __init__(self, n: int, name: str = "u") -> None:
        self.n = n
        self.name = name

    @classmethod
    def of(cls, n: int) -> "Unit":
        return cls(n * cls.factor(), name=cls.__name__)

    @staticmethod
    def factor(by: int = 2) -> int:
        return by

    @classmethod
    def pair(cls, *ns: int) -> "list[Unit]":
        return [cls.of(n) for n in ns]

    @classmethod
    def total(cls, a: float, b: float = 1.5) -> float:
        return a + b + cls.scale

    def again(self) -> "Unit":
        return self.of(self.n)


def units(u: Unit) -> str:
    return " ".join(f"{type(x).__name__} {x.n} {x.name}" for x in [u, u.of(1), u.again(), *u.pair(1, 2)]) + f" {u.total(1.0)} {u.factor()} {u.factor(5)}"


class Shape:
    def __init__(self, name: str) -> None:
        self.name = name

    def area(self) -> float:
        return 1.0

    def text(self) -> str:
        return f"{self.name} {self.area()}"


def shape(s: Shape) -> str:
    return s.text() + "!"
