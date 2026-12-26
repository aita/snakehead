"""The program's own module of tests/loading/own_names_app.py: Dice makes a member of the name of a private one of our standard
library's (docs/classes.md), so every class of the program has its _index and _next under another name inside."""
import random


class Node:
    def __init__(self, n: int) -> None:
        self._index = n

    def _next(self) -> str:
        return "node"


class Dice(random.Random):
    def __init__(self) -> None:
        super().__init__(1)
        self._index = 2

    def _next(self) -> str:
        return "dice " + str(self._index)


def total(n: Node, d: Dice) -> int:
    return n._index + d._index
