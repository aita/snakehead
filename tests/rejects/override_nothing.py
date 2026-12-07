# error: 12:5: Method "stp" is marked as an override, but no base method was found with this name
from typing import override


class Node:
    def step(self) -> int:
        return 1


class Leaf(Node):
    @override
    def stp(self) -> int:
        return 2
