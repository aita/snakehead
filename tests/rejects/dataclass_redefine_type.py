# error: 12:5: field a redefines a base class's field of type int with type str
from dataclasses import dataclass


@dataclass
class Base:
    a: int


@dataclass
class P(Base):
    a: str
