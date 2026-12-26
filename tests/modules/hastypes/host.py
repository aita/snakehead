# SPDX-License-Identifier: MIT
from math import sqrt
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from engine import Engine


def ticks() -> int:
    return int(sqrt(9.0))


def run(e: "Engine") -> int:
    return e.go()
