# error: 3:5: A declares the field x, which is a method of the class A: not supported yet (leave the declaration out, or rename one)
class A:
    x: int

    def x(self) -> int:
        return 3


print(A())
