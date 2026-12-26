# expect: TypeError: C.is_node() gave True for a value that is not of its TypeIs[Node]
# expect-line: 21
"""As type_is_wrong.py, of a method that says yes of what is None."""
from typing import TypeIs


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


class C:
    def is_node(self, x: Node | None) -> TypeIs[Node]:
        return True


def main() -> None:
    c = C()
    nodes: list[Node | None] = [Node(3), None]
    for v in nodes:
        if c.is_node(v):
            print(v.n)


main()
