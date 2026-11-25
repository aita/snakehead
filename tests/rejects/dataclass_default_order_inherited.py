# error: 12:5: non-default argument 'b' follows default argument 'a'
from dataclasses import dataclass


@dataclass
class Base:
    a: int = 0


@dataclass
class P(Base):
    b: int
