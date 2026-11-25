# error: 11:1: cannot inherit frozen dataclass from a non-frozen one
from dataclasses import dataclass


@dataclass
class Base:
    a: int


@dataclass(frozen=True)
class P(Base):
    b: int
