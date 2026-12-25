# error: 8:5: n is a property of the class B, and A declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)
class A:
    n: int


class B(A):
    @property
    def n(self) -> int:
        return 1


def read(a: A) -> int:
    return a.n


print(read(B()))
