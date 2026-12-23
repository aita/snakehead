# error: 10:12: == on A, a dataclass with a subclass that has an __eq__ written there, is not supported yet
from lib.below_generated_eq import A, same


class C(A):
    def __eq__(self, other: object) -> bool:
        return True


print(same(C(1), C(3)))
