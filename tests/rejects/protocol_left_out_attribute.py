# error: 19:7: I cannot be made: neither its body nor its __init__ gives it the attribute y, which the Protocol Q among its bases only names (CPython makes the object, which has none)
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
