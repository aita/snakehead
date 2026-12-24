# The calls of __eq__ that a dict's display, a store and update() make are CPython's: the table of a
# display is sized at once, and a dataclass's generated __hash__ is that of the tuple of its fields.
from dataclasses import dataclass


class K:
    def __init__(self, x: int, h: int) -> None:
        self.x = x
        self.h = h

    def __hash__(self) -> int:
        return self.h

    def __eq__(self, o: object) -> bool:
        if isinstance(o, K):
            LOG.append(self.x * 100 + o.x)
            return self.x == o.x
        return False


@dataclass(frozen=True)
class P:
    k: K
    n: int


LOG: list[int] = []


def main() -> None:
    d = {P(K(1, 1), 1): 1, P(K(2, 1), 1): 1, P(K(3, 1), 1): 1, P(K(4, 1), 1): 1, P(K(5, 1), 1): 1, P(K(6, 1), 1): 1, P(K(7, 1), 1): 1}
    print(LOG)
    LOG.clear()
    d[P(K(11, 1), 1)] = 3
    print(LOG)
    LOG.clear()
    d.update({P(K(1, 1), 1): 1, P(K(2, 1), 1): 1})
    print(LOG)
    LOG.clear()
    d2 = {P(K(i, 1), 1): i for i in range(9)}
    print(LOG)


main()
