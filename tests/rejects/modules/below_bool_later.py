# error: 7:21: a A | None as a condition is not supported yet: B of module __main__, a class below A, defines __bool__
from lib.below_bool import A, g


class B(A):
    def __bool__(self) -> bool:
        return False


g(B())
