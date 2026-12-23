"""Classes declared below another module's, after its functions are checked: what those do with
an object of the class above does what the class below defines."""

from dataclasses import dataclass

from shapes import A, Bag, grow, same, show, within


@dataclass
class B(A):
    m: int


class Loud(Bag):
    def __len__(self) -> int:
        return 10 * len(self.xs)

    def __iadd__(self, other: list[int]) -> Bag:
        self.xs += other + other
        return self


show(B(1, 2))
print(same(B(1, 2), B(1, 3)), same(B(1, 2), B(1, 2)), same(A(1), B(1, 2)))
print(within(B(1, 2), [B(1, 3)]), within(B(1, 2), [A(1), B(1, 2)]))
print(grow(Loud([1])), grow(Loud([])), grow(Bag([1])), grow(None))
