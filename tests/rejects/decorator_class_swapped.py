# error: 10:2: a class decorator must give back the class it is given
class A:
    pass


def swap(cls: type[A]) -> type[A]:
    return A


@swap
class B(A):
    pass


print(type(B()).__name__)
