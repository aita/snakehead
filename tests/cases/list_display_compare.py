"""A list display compared with a list of a class (`xs == [b]`, b of a subclass): the display is
typed from the other operand, as mypy types it."""
class A:
    pass


class B(A):
    pass


def f(xs: list[A], b: B) -> bool:
    return xs == [b]


def g(xs: list[A], b: B) -> bool:
    return xs != [b, b]


b = B()
print(f([b], b), f([A()], b), g([b], b), g([b, b], b))
