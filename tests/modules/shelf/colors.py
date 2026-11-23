"""No __all__: `from colors import *` binds the names that do not start with _."""
from enum import Enum
from typing import Final

RED: Final = 1
GREEN: Final = 2
_BASE: Final = 10


class Shade(Enum):
    LIGHT = 1
    DARK = 2


def mix(a: int, b: int) -> int:
    return a * _BASE + b
