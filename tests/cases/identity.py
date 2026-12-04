"""`is` and `is not` between objects: the same object, not equal ones (__eq__ is not
called), through a base class's type, with None on either side of an optional, in a
condition and as a value."""


class Node:
    def __init__(self, name: str) -> None:
        self.name = name
        self.parent: Node | None = None

    def __eq__(self, other: object) -> bool:
        print("eq called")
        return isinstance(other, Node) and other.name == self.name


class Leaf(Node):
    pass


def root_of(n: Node) -> Node:
    while n.parent is not None:
        n = n.parent
    return n


def main() -> None:
    a = Node("a")
    b = Node("a")
    leaf = Leaf("x")
    leaf.parent = a
    print(a is b, a is not b, a == b)
    print(a is a, root_of(leaf) is a, root_of(a) is a)
    base: Node = leaf
    print(base is leaf, leaf is base, leaf is not a)
    print(leaf.parent is a, a.parent is leaf, b.parent is a)
    seen: list[Node] = [a, b]
    print([n.name for n in seen if n is b])
    same = seen[0] is a
    print(same)
    # objects that live in the function's frame (they do not escape)
    p = Node("p")
    q = p
    r = Leaf("r")
    print(p is q, p is r, r is not q)


if __name__ == "__main__":
    main()
