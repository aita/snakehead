# error: 12:5: x overrides P.x, a property, with a method: not supported
"""A property overridden by a method (or the reverse) is not supported."""


class P:
    @property
    def x(self) -> int:
        return 1


class Q(P):
    def x(self) -> int:
        return 2
