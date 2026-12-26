# error: 12:5: the property x of B has the name of a field of its base class A (line 7): not supported yet (make it a property of A too)
"""A property under the name of a base's field: CPython runs the setter in the base's __init__."""


class A:
    def __init__(self) -> None:
        self.x = 1


class B(A):
    @property
    def x(self) -> int:
        return 5

    @x.setter
    def x(self, v: int) -> None:
        print("set", v)


print(B().x)
