# SPDX-License-Identifier: MIT
from enum import Enum, IntEnum


class Mode(Enum):
    ON = "on"
    OFF = "off"

    def flip(self) -> "Mode":
        return Mode.OFF if self == Mode.ON else Mode.ON


class Size(IntEnum):
    S = 1
    M = 2
