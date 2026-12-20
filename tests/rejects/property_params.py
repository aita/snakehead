# error: 7:5: a property's getter takes self alone
"""A property's getter takes self alone."""


class P:
    @property
    def x(self, k: int) -> int:
        return k
