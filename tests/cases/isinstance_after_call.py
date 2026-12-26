"""A test of a field, or of a variable that functions share, after a call that may have changed it since the test
before: it is made, not known from that one."""


class Node:
    def __init__(self, v: int | str) -> None:
        self.v = v

    def flip(self) -> None:
        self.v = 1

    def kind(self) -> str:
        if isinstance(self.v, int):
            return "int"
        self.flip()
        if isinstance(self.v, str):
            return "str"
        return "changed"

    def still(self) -> str:
        if isinstance(self.v, int):
            return "int"
        elif isinstance(self.v, str):
            return "str"
        return "?"


class Tree:
    def __init__(self, kid: "Tree | None") -> None:
        self.kid = kid

    def clear(self) -> None:
        self.kid = None

    def by_isinstance(self) -> str:
        if self.kid is None:
            return "none"
        self.clear()
        if isinstance(self.kid, Tree):
            return "tree"
        return "cleared"

    def by_none(self) -> str:
        if self.kid is None:
            return "none"
        self.clear()
        if self.kid is not None:
            return "tree"
        return "cleared"


def shared(v: int | str) -> str:
    def swap() -> None:
        nonlocal v
        v = "s" if isinstance(v, int) else 1

    if isinstance(v, int):
        return "int"
    swap()
    if isinstance(v, str):
        return "str"
    return "swapped"


def in_loop(nodes: list[Node]) -> list[str]:
    out: list[str] = []
    first = nodes[0]
    if isinstance(first.v, int):
        return out
    for n in nodes:
        out.append("str" if isinstance(first.v, str) else "int")
        n.flip()
    return out


print(Node("a").kind(), Node("a").still(), Node(1).still())
print(Tree(Tree(None)).by_isinstance(), Tree(Tree(None)).by_none())
print(shared("a"), shared(1))
print(in_loop([Node("a"), Node("b")]))
