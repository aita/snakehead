# error: 10:9: Shape is a Protocol: it cannot be made
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

def main() -> None:
    s = Shape()
