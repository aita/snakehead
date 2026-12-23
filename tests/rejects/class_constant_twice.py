# error: 7:5: n is assigned twice in the body of class A: not supported yet
"""A name bound twice in a class body is not supported yet."""


class A:
    n = 1
    n = 2


print(A.n)
