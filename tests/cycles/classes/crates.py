"""Crate derives from boxes.Box (bound when this top runs) and reads the field Box's
__init__ makes."""
from typing import Final

import boxes

BASE: Final = 3


class Crate(boxes.Box):
    def size(self) -> int:
        return self.n * 10
