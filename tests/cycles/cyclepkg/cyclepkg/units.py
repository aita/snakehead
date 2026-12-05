"""Unit, whose method takes world's World: `from . import world` while world is still
initialising (CPython finds it in sys.modules)."""
from . import world


class Unit:
    def __init__(self, name: str) -> None:
        self.name = name

    def place(self, w: world.World) -> None:
        w.add(self)
