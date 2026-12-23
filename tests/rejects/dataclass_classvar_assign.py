# error: 12:9: LIMIT is a constant of the class P: assigning it is not supported
from dataclasses import dataclass
from typing import ClassVar


@dataclass
class P:
    x: int
    LIMIT: ClassVar[int] = 3

    def grow(self) -> None:
        self.LIMIT = 4
