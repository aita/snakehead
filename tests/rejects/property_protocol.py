# error: 7:6: a property in a Protocol is not supported yet
"""A property in a Protocol is not supported yet."""
from typing import Protocol


class HasX(Protocol):
    @property
    def x(self) -> int: ...
