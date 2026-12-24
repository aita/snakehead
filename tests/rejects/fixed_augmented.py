# error: 10:9: this would store a plain float in f32: assign f32(...) of the result
from snakehead.types import f32


class Unit:
    def __init__(self) -> None:
        self.speed = f32(0.5)

    def faster(self) -> None:
        self.speed += 1.0
