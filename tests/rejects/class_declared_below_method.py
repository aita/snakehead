# error: 8:5: B declares the field x, which is a method of the class A: not supported yet (leave the declaration out, or rename one)
class A:
    def x(self) -> int:
        return 3


class B(A):
    x: int


print(B())
