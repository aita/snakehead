# error: 10:14: n is a constant of the class B, and A declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)
class A:
    n: int

    def go(self) -> int:
        return self.n


class B(A):
    n: int = 5


print(B().go())
