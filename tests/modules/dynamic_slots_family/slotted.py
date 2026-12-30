from dataclasses import dataclass


class Base:
    __slots__ = ("a",)

    def __init__(self, a: int) -> None:
        self.a = a


@dataclass(slots=True)
class Data:
    x: int


class Free:
    def __init__(self) -> None:
        self.f = 1
