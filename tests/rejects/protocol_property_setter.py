# error: 10:5: a property's setter in a Protocol is not supported yet: declare an attribute
from typing import Protocol


class P(Protocol):
    @property
    def name(self) -> str: ...

    @name.setter
    def name(self, v: str) -> None: ...
