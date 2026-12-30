# error: 4:5: A declares the field x, which is a constant of the class A: not supported yet (leave the declaration out, or rename one)
class A:
    x = 3
    x: int


print(A().x)
