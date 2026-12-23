# error: 7:17: `in` on a list[A] is not supported yet: a class below the elements' defines __eq__
from lib.below_eq import A, within


class B(A):
    def __eq__(self, other: object) -> bool:
        return isinstance(other, B)


print(within(B(), [B()]))
