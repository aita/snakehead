# error: 12:9: Cannot assign to class variable "LIMIT" via instance (a ClassVar of P)
from dataclasses import dataclass
from typing import ClassVar


@dataclass
class P:
    x: int
    LIMIT: ClassVar[int] = 3

    def grow(self) -> None:
        self.LIMIT = 4
