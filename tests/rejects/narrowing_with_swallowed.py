# error: 18:12: this value may be None
class Swallow:
    def __enter__(self) -> None:
        pass

    def __exit__(self, t: object, v: object, tb: object) -> bool:
        return True


class Node:
    def __init__(self, v: int) -> None:
        self.v = v


def unguarded(n: Node | None) -> int:
    with Swallow():
        assert n is not None
    return n.v


print(unguarded(None))
