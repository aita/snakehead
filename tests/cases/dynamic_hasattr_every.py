# SPDX-License-Identifier: MIT
# snakehead: mode=python
"""hasattr() of the names that every object, class, function and generator has."""


class Plain:
    def m(self):
        return 1


class Below(Plain):
    x = 3


class Slots:
    __slots__ = ("a",)


def numbers():
    yield 1


def shown(o, names):
    print([n for n in names if hasattr(o, n)], [n for n in names if not hasattr(o, n)])


ALL = ("__class__", "__doc__", "__module__", "__eq__", "__hash__", "__init__", "__repr__", "__dict__", "__call__", "__len__", "__iter__", "m", "x")
shown(Plain(), ALL)
shown(Below(), ALL)
shown(Slots(), ALL)
shown(Plain, ("__name__", "__mro__", "__bases__", "__init__", "m", "x", "__dict__", "__nothing__"))
shown(Below, ("__name__", "__qualname__", "__base__", "m", "x", "y"))
shown(numbers, ("__name__", "__call__", "__code__", "__defaults__", "__closure__", "__iter__", "name"))
shown(Plain().m, ("__self__", "__func__", "__name__", "__call__", "__len__"))
shown(numbers(), ("send", "__next__", "__iter__", "__name__", "__len__"))
shown(ValueError("a"), ("args", "__cause__", "__context__", "__traceback__", "__class__", "code"))
shown(None, ("__class__", "__bool__", "x"))
