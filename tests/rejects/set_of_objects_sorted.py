# error: 14:12: sorted() of a set[K] is not supported yet
class K:
    def __init__(self, x: int) -> None:
        self.x = x

    def __hash__(self) -> int:
        return self.x

    def __lt__(self, o: "K") -> bool:
        return self.x < o.x


def f(s: set[K]) -> list[K]:
    return sorted(s)
