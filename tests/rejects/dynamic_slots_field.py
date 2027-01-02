# error: 12:9: b is not in the __slots__ of S: assigning it raises AttributeError
# snakehead: mode=python
"""A method of dynamic code sets a name that is in no __slots__ of its class."""


class S:
    __slots__ = ("a",)

    def __init__(self, a):
        self.a = a
        # (CPython's AttributeError, when it runs)
        self.b = 1


print(S(1).a, S("x").a)
