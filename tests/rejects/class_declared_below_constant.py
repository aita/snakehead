# error: 7:5: B declares the field x, which is a constant of the class A: not supported yet (leave the declaration out, or rename one)
class A:
    x = 3


class B(A):
    x: int


print(B().x)
