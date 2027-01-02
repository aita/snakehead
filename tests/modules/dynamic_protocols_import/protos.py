# snakehead: mode=python
"""Protocols that another module takes."""

from typing import Protocol, runtime_checkable

@runtime_checkable
class HasX(Protocol):
    x: int

@runtime_checkable
class Goes(Protocol):
    def go(self): ...
