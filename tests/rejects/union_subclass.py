# error: 10:10: B derives from A: isinstance could not tell them apart in a union
class A:
    pass


class B(A):
    pass


def f(v: A | B | int) -> None:
    pass
