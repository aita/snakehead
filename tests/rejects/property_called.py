# error: 11:7: x is a property: read it without calling it
"""A property is read, not called."""


class P:
    @property
    def x(self) -> int:
        return 1


print(P().x())
