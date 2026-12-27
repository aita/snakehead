# error: 15:5: of_field can reach its end without returning a int
from enum import Enum


class Color(Enum):
    RED = 1
    GREEN = 2
    BLUE = 3


class Box:
    def __init__(self, c: Color) -> None:
        self.c = c

    def of_field(self) -> int:
        if self.c is Color.RED:
            return 1
        self.c = Color.RED
        if self.c is not Color.RED:
            return 2
