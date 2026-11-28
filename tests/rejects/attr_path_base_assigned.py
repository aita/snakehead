# error: 21:15: this value may be None
class Leaf:
    def __init__(self, v: int) -> None:
        self.v = v


class Mid:
    def __init__(self) -> None:
        self.leaf: Leaf | None = None


class Top:
    def __init__(self) -> None:
        self.mid = Mid()


def f(t: Top) -> None:
    if t.mid.leaf is not None:
        # a new object on the path: its leaf was not tested
        t.mid = Mid()
        print(t.mid.leaf.v)
