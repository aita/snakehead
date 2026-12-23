# error: 7:34: a A as a condition is not supported yet: B of module __main__, a class below A, defines __len__
from lib.below_filter import A, f


class B(A):
    def __len__(self) -> int:
        return 0


print(f([B()]))
