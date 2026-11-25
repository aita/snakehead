# error: 17:16: Box does not conform to the Protocol Shape: its method area is () -> int, where Shape's is () -> float
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

class Box:
    def __init__(self) -> None:
        self.name = "box"

    def area(self) -> int:
        return 1

def main() -> None:
    s: Shape = Box()
    print(s.area())
