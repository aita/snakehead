# error: 17:19: replace() of a Base, a class with subclasses, is not supported yet
from dataclasses import dataclass, replace


@dataclass
class Base:
    a: int


@dataclass
class P(Base):
    b: int = 0


def main() -> None:
    x: Base = P(1)
    print(replace(x, a=2))
