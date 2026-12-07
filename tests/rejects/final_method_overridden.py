# error: 12:5: Cannot override final attribute "step" (previously declared in base class "Node")
from typing import final


class Node:
    @final
    def step(self) -> int:
        return 1


class Leaf(Node):
    def step(self) -> int:
        return 2
