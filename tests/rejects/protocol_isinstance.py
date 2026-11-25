# error: 14:26: isinstance() with a Protocol is not supported
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

class Box:
    def __init__(self) -> None:
        self.name = "box"

def f(x: Box | int) -> bool:
    return isinstance(x, Shape)
