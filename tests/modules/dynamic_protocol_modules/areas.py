# snakehead: dynamic
from typing import Protocol


class HasArea(Protocol):
    def area(self): ...
