"""World holds units; units.py imports this module back to name World."""
from . import units
from .units import Unit


class World:
    def __init__(self) -> None:
        self.units: list[Unit] = []

    def add(self, u: Unit) -> None:
        self.units.append(u)

    def spawn(self, name: str) -> Unit:
        u = units.Unit(name)
        u.place(self)
        return u

    def names(self) -> str:
        return ", ".join(u.name for u in self.units)
