# error: 12:1: a dataclass deriving from a generic dataclass is not supported yet
"""A dataclass deriving from a generic dataclass is not supported yet (an ordinary class is)."""
from dataclasses import dataclass


@dataclass
class Event[T]:
    payload: T


@dataclass
class IntEvent(Event[int]):
    at: int


print(IntEvent(1, 2))
