# error: 13:20: this value may be None
class Leaf:
    def __init__(self, v: int) -> None:
        self.v = v


class T:
    def __init__(self) -> None:
        self.leaf: Leaf | None = Leaf(1)

    def f(self) -> int:
        if self.leaf:   # truthiness narrows no local yet, nor a field
            return self.leaf.v
        return 0
