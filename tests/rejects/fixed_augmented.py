# error: 10:9: this would store a plain int in i32: assign i32(...) of the result, which checks the range
from snakehead import i32


class Unit:
    def __init__(self) -> None:
        self.hp = i32(3)

    def heal(self) -> None:
        self.hp += 1
