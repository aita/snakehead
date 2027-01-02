# snakehead: mode=python
from typing import Protocol


class HasArea(Protocol):
    def area(self): ...
