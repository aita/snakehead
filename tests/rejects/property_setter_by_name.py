# error: 20:5: setattr() with a computed name of an object that may have the property P.x, which has a setter, is not supported yet: write x.x = v
"""setattr() with a computed name does not run a property's setter yet, so it is rejected where
the object may have one."""


class P:
    def __init__(self) -> None:
        self.y = 0

    @property
    def x(self) -> int:
        return self.y

    @x.setter
    def x(self, v: int) -> None:
        self.y = v


def store(p: P, name: str) -> None:
    setattr(p, name, 3)


store(P(), "x")
