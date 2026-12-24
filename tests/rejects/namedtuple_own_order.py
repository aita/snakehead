# error: 11:5: a NamedTuple's own __lt__ is not supported yet: it is ordered as the tuple it is
from typing import NamedTuple

from snakehead.types import Ordered


class V(NamedTuple):
    a: int
    b: int

    def __lt__(self, o: tuple[int, ...]) -> bool:
        return self.b < o[1]


def least[T: Ordered](x: T, y: T) -> T:
    return x if x < y else y


p, q = V(1, 9), V(2, 3)
print(p < q, least(p, q), min(p, q), sorted([p, q]))
