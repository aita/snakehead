# error: 11:9: Cannot assign to class variable "made" via instance (a ClassVar of Counter)
"""A ClassVar is not assigned through an object (mypy)."""

from typing import ClassVar


class Counter:
    made: ClassVar[int] = 0

    def start(self) -> None:
        self.made = 1


Counter().start()
