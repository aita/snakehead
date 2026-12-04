# A type parameter inferred through a `C[T] | None` parameter given a C[int] (not an
# optional) or None, and a generic class's own constructor taking `Node[T] | None`


class Box[T]:
    def __init__(self, v: T) -> None:
        self.v = v


class Node[T]:
    def __init__(self, v: T, nxt: "Node[T] | None" = None) -> None:
        self.v = v
        self.nxt = nxt

    def total(self) -> int:
        n = 0
        cur: Node[T] | None = self
        while cur is not None:
            n += 1
            cur = cur.nxt
        return n


class Holder[T]:
    def __init__(self, b: Box[T] | None) -> None:
        self.b = b


def get[T](b: Box[T] | None, d: T) -> T:
    if b is None:
        return d
    return b.v


def main() -> None:
    print(get(Box(3), 0), get(None, "d"), get(Box("x"), "y"))
    n = Node(1, Node(2, Node(3)))
    print(n.v, n.total(), n.nxt is None)
    s = Node("a")
    print(s.v, s.nxt is None)
    h = Holder(Box(2.5))
    print(h.b is None, h.b.v if h.b is not None else 0.0)


if __name__ == "__main__":
    main()
