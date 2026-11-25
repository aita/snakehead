# error: 10:1: deriving from the frozen dataclass Base is not supported yet
from dataclasses import dataclass


@dataclass(frozen=True)
class Base:
    a: int


class P(Base):
    def twice(self) -> int:
        return self.a * 2
