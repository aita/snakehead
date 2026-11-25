# error: 11:1: P derives from Base, whose __init__ the __init__ @dataclass generates does not call
from dataclasses import dataclass


class Base:
    def __init__(self) -> None:
        self.n = 0


@dataclass
class P(Base):
    x: int
