# error: 7:5: n is a method of the class B, and A declares it as a field, which has no value of a class yet: not supported (give it a value there, or leave the declaration out)
class A:
    n: int


class B(A):
    def n(self) -> int:
        return 1


print(B())
