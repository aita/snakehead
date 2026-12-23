# error: 11:5: peek() uses A, which is defined only later in the module's top (line 9): CPython raises NameError here (define it before this line)
"""A function the class body calls reads the class, whose name is bound once the body ends."""


def peek() -> int:
    return A.x


class A:
    x = 5
    y = peek()


print(A.y)
