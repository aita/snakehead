from enum import Enum, IntEnum


class Color(Enum):
    RED = 1
    BLUE = 2

    def other(self) -> "Color":
        return Color.BLUE if self == Color.RED else Color.RED


class Level(IntEnum):
    LOW = 1
    HIGH = 5


def darker(c: Color) -> Color:
    return Color.BLUE
