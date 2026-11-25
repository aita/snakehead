# error: 17:28: Box does not conform to the Protocol Shape: its attribute name is of type int, where Shape's is of type str
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

class Box:
    def __init__(self) -> None:
        self.name = 1

    def area(self) -> float:
        return 1.0

def main() -> None:
    shapes: list[Shape] = [Box()]
    print(len(shapes))
