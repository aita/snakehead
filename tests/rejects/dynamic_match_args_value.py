# error: 15:7: D.__match_args__ of a dataclass below a class with one of its own is not supported yet
# snakehead: mode=python
from dataclasses import dataclass


class Base:
    __match_args__ = ("a",)
    a = 1


@dataclass
class D(Base):
    c: int = 5

print(D.__match_args__)
