# error: 14:16: x is a property: read it without calling it
"""super().x of a property is read, not called."""


class P:
    @property
    def x(self) -> int:
        return 1


class Q(P):
    @property
    def x(self) -> int:
        return super().x()
