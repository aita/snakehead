# error: 10:5: an augmented assignment to a A is not supported yet: B of module __main__, a class below it, defines __iadd__
from lib.below_iop import A, f


class B(A):
    def __iadd__(self, o: int) -> "B":
        self.n += 100 * o
        return self


b = B()
f(b)
print(b.n)
