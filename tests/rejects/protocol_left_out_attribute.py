# error: 19:7: I cannot be made: it names the Protocol Q among its bases and has not what it asks for: it has no attribute y
from typing import Protocol


class Q(Protocol):
    y: int

    def s(self) -> int: ...


class I(Q):
    def __init__(self) -> None:
        self.z = 1

    def s(self) -> int:
        return 3


print(I().s())
