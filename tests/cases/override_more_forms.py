"""Overrides that mypy takes with another signature than the base's: *more after its parameters, a parameter widened to
object, a result narrower than the base's object. A call through the base runs them."""


class Node:
    def visit(self, value: int) -> object:
        return value

    def size(self, n: int) -> int:
        return n

    def text(self, n: int) -> str:
        return f"node {n}"


class Total(Node):
    def visit(self, value: int, depth: int = 1) -> int:
        return value * depth

    def size(self, n: int, *more: int) -> int:
        return n + sum(more)

    def text(self, n: object) -> str:
        return "an int" if isinstance(n, int) else "another"


class Twice(Total):
    def size(self, n: int, *more: int) -> int:
        return super().size(n, *more) * 2

    def visit(self, value: int, depth: int = 5) -> int:
        return super().visit(value, depth) + 1


class Loud(Node):
    def size(self, n: int, step: int = 3, *more: int, loud: bool = False) -> int:
        if loud:
            print("size", n, step, more)
        return n + step


def through(node: Node) -> str:
    v = node.visit(4)
    seen = v if isinstance(v, int) else -1
    return f"{seen} {node.size(2)} {node.text(7)}"


nodes: list[Node] = [Node(), Total(), Twice(), Loud()]
for node in nodes:
    print(through(node))
print(Total().size(1, 2, 3), Twice().size(1, 2, 3), Total().text("x"), Total().visit(3, 3), Twice().visit(3))
print(Loud().size(1, 2, 9, loud=True))
