# error: 17:5: Box does not conform to the Protocol Shape: it has no method area
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

class Box:
    def __init__(self) -> None:
        self.name = "box"

def show(s: Shape) -> None:
    print(s.area())

def main() -> None:
    show(Box())
