"""isinstance() of a value already of the class is True, and its argument runs all the same."""


class Node:
    def __init__(self, n: int) -> None:
        self.n = n


class Leaf(Node):
    pass


def made(n: int) -> Node:
    print("made", n)
    return Leaf(n) if n > 1 else Node(n)


print(isinstance(made(1), Node), isinstance(made(2), Leaf), isinstance(made(1), Leaf))
if not isinstance(made(3), Node):
    print("never")
