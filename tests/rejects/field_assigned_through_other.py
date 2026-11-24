# error: 15:12: this value may be None
class Leaf:
    def __init__(self, v: int) -> None:
        self.v = v


class Box:
    def __init__(self) -> None:
        self.leaf: Leaf | None = None


def swap(a: Box, b: Box) -> int:
    a.leaf = Leaf(1)
    b.leaf = None   # a and b may be one object: a.leaf may be None now
    return a.leaf.v
