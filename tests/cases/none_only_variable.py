# SPDX-License-Identifier: MIT
"""A variable of the type None given where an object or None is taken: a field, a parameter, a result, a comparison."""

NOTHING: None = None


class Node:
    def __init__(self, n: int, link: 'Node | None') -> None:
        self.n = n
        self.link: Node | None = link


def cut(node: Node) -> 'Node | None':
    node.link = NOTHING
    return NOTHING


def main() -> None:
    here: None = None
    node = Node(1, Node(2, NOTHING))
    print(node.link is None, node.link == NOTHING, NOTHING == node.link)
    print(cut(node) is None, node.link is None, NOTHING == node.link)
    print(node == NOTHING, NOTHING != node)
    node.link = here
    print(Node(3, here).link is None, node.link == here, NOTHING)


main()
