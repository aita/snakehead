"""A module of the report program that uses the host API too (both modules import counter)."""
from counter import add, total


class Tally:
    def __init__(self, name: str) -> None:
        self.name = name
        self.added = 0

    def add_all(self, xs: list[int]) -> int:
        for x in xs:
            add(x)
            self.added += x
        return total()
