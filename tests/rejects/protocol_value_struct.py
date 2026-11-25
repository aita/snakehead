# error: 19:16: Dot does not conform to the Protocol Shape: Dot is a value struct
from typing import Protocol

class Shape(Protocol):
    name: str

    def area(self) -> float: ...

from dataclasses import dataclass

@dataclass(frozen=True)
class Dot:
    name: int

    def area(self) -> float:
        return 0.0

def main() -> None:
    s: Shape = Dot(1)
    print(s.area())
